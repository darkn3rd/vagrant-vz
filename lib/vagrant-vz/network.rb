# frozen_string_literal: true

require "digest"
require "json"
require "fileutils"
require "pathname"
require "tmpdir"

require_relative "dhcp_leases"
require_relative "forwarded_ports"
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

        # Whether the backend forwards host ports to the guest (so forwarded
        # ports, and the port collision checks, apply).
        def forwards_ports? = false

        # Sets up forwarded ports (see ForwardedPorts) once the guest has an
        # address; returns the ports forwarded. Backends where the host
        # reaches the guest directly forward nothing.
        def forward_ports(_ports)
          []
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

      # gvproxy (gvisor-tap-vsock), the user-space network Podman uses on
      # macOS. Each machine gets its own gvproxy process and so its own
      # private 192.168.127.0/24 network: the guest leases 192.168.127.2 or
      # above from gvproxy's DHCP server, 192.168.127.1 is the gateway and
      # DNS server, and 192.168.127.254 reaches the host's own 127.0.0.1.
      # The guest's outbound traffic becomes ordinary connections made by
      # the gvproxy process, so it needs no root, no entitlement and no
      # macOS Local Network permission, and it follows the host's VPN.
      #
      # vfkit sends the guest's Ethernet frames to gvproxy over a unixgram
      # socket. The host reaches the guest only through forwarded ports,
      # SSH's included, which are set up through gvproxy's HTTP API once
      # the guest has leased an address.
      #
      # gvproxy's own -ssh-port forward is turned off ("-ssh-port -1"): it
      # only goes to 192.168.127.2, which gvproxy reserves for Podman's MAC
      # (5a:94:ef:e4:0c:ee), and it would have every gvproxy listen on
      # 127.0.0.1:2222.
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
        def self.locate(setting, path_env: ENV.fetch("PATH", ""), known: KNOWN_PATHS)
          candidates = setting ? [setting.to_s] : ["gvproxy", *known]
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
        # Present while the running gvproxy has this machine's forwarded
        # ports set up. forwarded_ports.json itself stays after halt, so the
        # machine gets the same host ports next time and other machines
        # don't take them meanwhile.
        def active_path   = @driver.data_dir.join("gvproxy.forwarding")

        def forwards_ports? = true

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
          cmd = command(binary)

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
          ForwardedPorts.delete(@driver.data_dir)
        end

        # The guest is up on the network once gvproxy's DHCP server has
        # leased it an address. (Checking a forwarded localhost port says
        # nothing: gvproxy accepts connections there whether or not the
        # guest is up.)
        def discover_ip(port: 22)
          _ = port
          raise Errors::GvproxyStopped, log: log_tail unless running_pid

          ip = leased_ip
          @driver.ip_path.write(ip) if ip
          ip
        end

        # SSH goes to the forwarded "ssh" port, on the host's loopback, so
        # it needs no proxy command and no Local Network permission.
        def ssh_info(guest_port: 22)
          _ = guest_port
          return nil unless active_path.file?

          ssh = ForwardedPorts.load(@driver.data_dir).find { |port| port[:id] == "ssh" }
          return nil unless ssh

          host = ssh[:host_ip].nil? || ssh[:host_ip] == "0.0.0.0" ? "127.0.0.1" : ssh[:host_ip]
          { host: host, port: ssh[:host] }
        end

        # Forwards each port's host address to the guest's leased address,
        # through gvproxy's API. gvproxy refuses a host port something else
        # already listens on; that is reported with the port, not retried.
        def forward_ports(ports)
          ip = @driver.ip_path.file? ? @driver.ip_path.read.strip : leased_ip
          raise Errors::GvproxyStopped, log: log_tail unless ip

          ports.each do |port|
            UnixHttp.request(api_socket_path, "POST", "/services/forwarder/expose",
                             { local: ForwardedPorts.host_address(port), remote: "#{ip}:#{port[:guest]}",
                               protocol: port[:protocol] })
          rescue UnixHttp::Error => e
            raise Errors::ForwardPortFailed, host: ForwardedPorts.host_address(port), guest: port[:guest],
                                             protocol: port[:protocol], reason: e.message
          end
          ForwardedPorts.save(@driver.data_dir, ports)
          active_path.write(ip)
          ports
        end

        # The address gvproxy's DHCP server leased to this machine's MAC.
        def leased_ip
          leases = JSON.parse(UnixHttp.request(api_socket_path, "GET", "/services/dhcp/leases"))
          leases.find { |_ip, mac| mac.to_s.casecmp?(@driver.mac_address.to_s) }&.first
        rescue UnixHttp::Error, JSON::ParserError
          nil
        end

        private

        def short_socket(suffix)
          hash = Digest::SHA1.hexdigest(@driver.data_dir.to_s)[0, 12]
          name = "vagrant-vz-gv-#{suffix}-#{hash}.sock"
          path = File.join(Dir.tmpdir, name)
          path.bytesize < 100 ? path : File.join("/tmp", name)
        end

        def wait_until_ready(pid)
          deadline = Time.now + self.class::START_TIMEOUT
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
                log: "gvproxy did not open its sockets within #{self.class::START_TIMEOUT}s\n#{tail}"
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
          FileUtils.rm_f(active_path)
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
