# frozen_string_literal: true

require "digest"
require "json"
require "fileutils"
require "pathname"
require "socket"
require "tmpdir"

require_relative "dhcp_leases"
require_relative "unix_http"

module VagrantPlugins
  module VZ
    # Pluggable networking backends for vfkit VMs.
    #
    # Currently supported:
    #   :nat     - Apple Virtualization.framework built-in NAT (default)
    #   :gvproxy - gvisor-tap-vsock user-space network stack (opt-in)
    #
    # Future backends (e.g. :vpnkit, :vmnet_helper, :vmnet_broker) can be
    # added by implementing the same interface and registering in BACKENDS.
    module Network
      # Data-dir file naming the backend a machine booted with.
      BACKEND_FILE = "network"
      # Base interface for network backends.
      class Base
        def initialize(driver, config)
          @driver = driver
          @config = config
        end

        def name
          raise NotImplementedError
        end

        # Returns the vfkit --device string for virtio-net.
        def vfkit_device(_mac)
          raise NotImplementedError
        end

        # Starts any host-side network helper before vfkit boots.
        def start; end

        # Stops any host-side network helper after vfkit exits.
        def stop; end

        # Removes persistent logs/state on machine destroy.
        def destroy
          stop
        end

        # Probes and returns the guest's reachable host/IP for SSH, or nil.
        def discover_ip(port: 22)
          raise NotImplementedError
        end

        # Returns the Vagrant ssh_info hash, or nil if not yet reachable.
        def ssh_info(guest_port: 22)
          raise NotImplementedError
        end
      end

      # Apple's built-in NAT via Virtualization.framework (virtio-net,nat).
      class Nat < Base
        def name = :nat

        def vfkit_device(mac)
          "virtio-net,nat,mac=#{mac}"
        end

        def discover_ip(port: 22)
          mac = @driver.mac_address
          return nil unless mac

          candidates = (DhcpLeases.find_ips_in_arp(mac, arp_table) + DhcpLeases.find_ips(mac)).uniq
          ip = candidates.find { |candidate| port_open?(candidate, port) }
          @driver.ip_path.write(ip) if ip
          ip
        end

        def ssh_info(guest_port: 22)
          ip = @driver.ip_path.file? ? @driver.ip_path.read.strip : discover_ip(port: guest_port)
          return nil unless ip

          { host: ip, port: guest_port, proxy_command: Driver::SSH_PROXY_COMMAND }
        end

        private

        def port_open?(ip, port)
          system(Driver::NC, "-z", "-G", "2", ip, port.to_s, out: File::NULL, err: File::NULL)
        end

        def arp_table
          IO.popen(["/usr/sbin/arp", "-an"], err: File::NULL, &:read)
        rescue StandardError
          ""
        end
      end

      # User-space network stack powered by gvproxy (gvisor-tap-vsock).
      # Attaches to vfkit over a unixgram socket. Guest SSH is reached on a
      # localhost port that gvproxy forwards to the address its DHCP server
      # leased to the machine's MAC.
      #
      # gvproxy's own -ssh-port forward only goes to 192.168.127.2, which
      # its DHCP server reserves for MAC 5a:94:ef:e4:0c:ee (the one Podman
      # uses), so a guest with any other MAC gets another address and that
      # forward never connects. It is turned off with "-ssh-port -1", which
      # also stops every gvproxy from listening on 127.0.0.1:2222. The SSH
      # forward is set up through gvproxy's HTTP API instead.
      class Gvproxy < Base
        START_TIMEOUT = 10
        STOP_TIMEOUT  = 5

        # gvproxy usually isn't on PATH: Podman keeps it in a libexec
        # directory. These are Homebrew's podman formula on Apple Silicon
        # and on Intel, then the podman.io installer.
        KNOWN_PATHS = %w[
          /opt/homebrew/opt/podman/libexec/podman/gvproxy
          /usr/local/opt/podman/libexec/podman/gvproxy
          /opt/podman/bin/gvproxy
        ].freeze

        # Where locate looks, in order, as shown in the not-found error.
        def self.search_list(setting)
          setting ? [setting.to_s] : ["gvproxy on PATH", *KNOWN_PATHS]
        end

        # The gvproxy to run: vz.gvproxy_path when set (a path, or a name
        # looked up on PATH), else gvproxy on PATH, else the first of
        # KNOWN_PATHS that exists. nil when there is none.
        def self.locate(setting, path_env: ENV.fetch("PATH", ""))
          candidates = setting ? [setting.to_s] : ["gvproxy", *KNOWN_PATHS]
          candidates.each do |candidate|
            found = if candidate.include?("/")
                      path = File.expand_path(candidate)
                      path if executable_file?(path)
                    else
                      path_env.split(File::PATH_SEPARATOR)
                              .map { |dir| File.join(dir, candidate) }
                              .find { |path| executable_file?(path) }
                    end
            return found if found
          end
          nil
        end

        def self.executable_file?(path)
          File.file?(path) && File.executable?(path)
        end

        def name = :gvproxy

        def pid_path      = @driver.data_dir.join("gvproxy.pid")
        def log_path      = @driver.data_dir.join("gvproxy.log")
        def ssh_port_path = @driver.data_dir.join("gvproxy-ssh-port")
        # Present once the SSH forward is set up in the running gvproxy.
        def forwarded_path = @driver.data_dir.join("gvproxy-ssh-forwarded")

        def vfkit_socket_path
          short_socket("vfkit")
        end

        def api_socket_path
          short_socket("api")
        end

        def vfkit_device(mac)
          "virtio-net,unixSocketPath=#{VfkitCommand.safe(vfkit_socket_path)},mac=#{mac}"
        end

        def command(binary)
          [
            binary,
            "-listen", "unix://#{api_socket_path}",
            "-listen-vfkit", "unixgram://#{vfkit_socket_path}",
            "-ssh-port", "-1"
          ]
        end

        def start
          binary = self.class.locate(@config&.gvproxy_path)
          unless binary
            raise Errors::GvproxyNotFound,
                  searched: self.class.search_list(@config&.gvproxy_path).map { |p| "  #{p}" }.join("\n")
          end

          stop
          ssh_port = allocate_local_port
          cmd = command(binary)

          FileUtils.rm_f(vfkit_socket_path)
          FileUtils.rm_f(api_socket_path)
          ssh_port_path.write(ssh_port.to_s)

          log = File.open(log_path, "a")
          log.puts("==> #{Time.now} #{cmd.join(" ")}")
          log.flush
          pid = Process.spawn(*cmd, in: File::NULL, out: log, err: log,
                                    pgroup: true, chdir: @driver.data_dir.to_s)
          Process.detach(pid)
          log.close
          pid_path.write(pid.to_s)

          wait_until_ready(pid)
          pid
        end

        # Cheap when gvproxy isn't running: no pid file, no ps.
        def stop
          return cleanup_runtime_files unless pid_path.file?

          pid = running_pid
          if pid
            signal(pid, "TERM")
            signal(pid, "KILL") unless wait_for_exit(pid, STOP_TIMEOUT)
          end
        ensure
          cleanup_runtime_files
        end

        def destroy
          stop
          FileUtils.rm_f(log_path)
        end

        # The guest is up on the network once gvproxy's DHCP server has
        # leased it an address; that is also when the SSH forward can be
        # set up. (Checking the forwarded localhost port says nothing:
        # gvproxy accepts connections on it whether or not the guest is up.)
        def discover_ip(port: 22)
          raise Errors::GvproxyStopped, log: log_tail unless running_pid

          local_port = current_ssh_port
          return nil unless local_port

          ip = leased_ip
          return nil unless ip

          forward_ssh(local_port, ip, port)
          @driver.ip_path.write(ip)
          ip
        end

        def ssh_info(guest_port: 22)
          _ = guest_port
          local_port = current_ssh_port
          return nil unless local_port && forwarded_path.file?

          { host: "127.0.0.1", port: local_port }
        end

        # The address gvproxy's DHCP server leased to this machine's MAC.
        def leased_ip
          leases = JSON.parse(UnixHttp.request(api_socket_path, "GET", "/services/dhcp/leases"))
          leases.find { |_ip, mac| mac.to_s.casecmp?(@driver.mac_address.to_s) }&.first
        rescue UnixHttp::Error, JSON::ParserError
          nil
        end

        private

        # Forwards 127.0.0.1:local_port to the guest's SSH port.
        def forward_ssh(local_port, ip, guest_port)
          return if forwarded_path.file?

          UnixHttp.request(api_socket_path, "POST", "/services/forwarder/expose",
                           { local: "127.0.0.1:#{local_port}", remote: "#{ip}:#{guest_port}", protocol: "tcp" })
          forwarded_path.write(ip)
        rescue UnixHttp::Error => e
          raise Errors::GvproxyStartFailed, log: "gvproxy could not forward 127.0.0.1:#{local_port} " \
                                                 "to #{ip}:#{guest_port}: #{e.message}"
        end

        def short_socket(suffix)
          hash = Digest::SHA1.hexdigest(@driver.data_dir.to_s)[0, 12]
          name = "vagrant-vz-gv-#{suffix}-#{hash}.sock"
          path = File.join(Dir.tmpdir, name)
          path.bytesize < 100 ? path : File.join("/tmp", name)
        end

        def allocate_local_port
          server = TCPServer.new("127.0.0.1", 0)
          port = server.addr[1]
          server.close
          port
        end

        def current_ssh_port
          return nil unless ssh_port_path.file?

          port = ssh_port_path.read.to_i
          port.positive? ? port : nil
        end

        def wait_until_ready(pid)
          deadline = Time.now + START_TIMEOUT
          loop do
            unless alive?(pid)
              tail = log_tail
              cleanup_runtime_files
              raise Errors::GvproxyStartFailed, log: tail
            end
            return if File.socket?(vfkit_socket_path) && File.socket?(api_socket_path)
            break if Time.now > deadline

            sleep 0.2
          end
          tail = log_tail
          stop
          raise Errors::GvproxyStartFailed,
                log: "gvproxy did not open its sockets within #{START_TIMEOUT}s\n#{tail}"
        end

        def running_pid
          return nil unless pid_path.file?

          pid = pid_path.read.to_i
          return nil unless pid.positive? && alive?(pid) && this_machines_gvproxy?(pid)

          pid
        end

        def alive?(pid)
          Process.kill(0, pid)
          true
        rescue Errno::ESRCH
          false
        rescue Errno::EPERM
          true
        end

        # Each machine has its own gvproxy, and its command line names this
        # machine's socket. Matching on that, rather than on the process
        # name, guards against a reused pid and never touches another
        # machine's gvproxy.
        def this_machines_gvproxy?(pid)
          args = IO.popen(["/bin/ps", "-p", pid.to_s, "-o", "command="], err: File::NULL, &:read).to_s
          args.include?(vfkit_socket_path)
        end

        def signal(pid, sig)
          Process.kill(sig, pid)
        rescue Errno::ESRCH
          nil
        end

        def wait_for_exit(pid, timeout)
          deadline = Time.now + timeout
          while Time.now < deadline
            return true unless alive?(pid)

            sleep 0.2
          end
          !alive?(pid)
        end

        def cleanup_runtime_files
          FileUtils.rm_f(pid_path)
          FileUtils.rm_f(ssh_port_path)
          FileUtils.rm_f(forwarded_path)
          FileUtils.rm_f(vfkit_socket_path)
          FileUtils.rm_f(api_socket_path)
        end

        def log_tail(lines = 20)
          return "" unless log_path.file?

          log_path.readlines.last(lines).join
        end
      end

      BACKENDS = {
        nat:     Nat,
        gvproxy: Gvproxy
      }.freeze

      SUPPORTED = BACKENDS.keys.freeze

      module_function

      def supported?(name)
        BACKENDS.key?(name.to_sym)
      rescue NoMethodError
        false
      end

      # The backend a machine booted with, from its data dir, or nil.
      def saved(data_dir)
        path = Pathname.new(data_dir).join(BACKEND_FILE)
        name = path.file? ? path.read.strip : ""
        supported?(name) && !name.empty? ? name.to_sym : nil
      end

      def save(data_dir, name)
        Pathname.new(data_dir).join(BACKEND_FILE).write(name.to_s)
      end

      def build(name, driver, config)
        klass = BACKENDS[name.to_sym]
        raise ArgumentError, "unsupported network backend: #{name.inspect}" unless klass

        klass.new(driver, config)
      end
    end
  end
end
