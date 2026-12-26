# frozen_string_literal: true

require "fileutils"
require "json"
require "log4r"
require "socket"
require "timeout"
require "tmpdir"
require "digest"

require_relative "dhcp_leases"
require_relative "forwarded_ports"
require_relative "network"
require_relative "private_network"
require_relative "unix_http"
require_relative "vfkit_command"
require_relative "vmnet_helper"

module VagrantPlugins
  module VZ
    # Runs one machine's vfkit process. Everything about the machine lives in
    # its Vagrant data dir (.vagrant/machines/<name>/vz):
    #
    #   disk0.img ...        raw disks (disk0 boots)
    #   efi-variable-store   EFI NVRAM, created by vfkit on first boot
    #   mac                  MAC address of the NAT interface
    #   ip                   guest address found for the current boot
    #   vfkit.pid            pid of the running vfkit process
    #   vfkit.log            vfkit's own output
    #   vmnet0.pid, .log ... the vmnet-helper of each private network
    #   console.log          guest serial console
    #
    # The REST socket lives in the per-user temp dir instead, because unix
    # socket paths are limited to 104 bytes and project paths can be long.
    class Driver
      STATES = {
        "VirtualMachineStateRunning"  => :running,
        "VirtualMachineStateStopped"  => :stopped,
        "VirtualMachineStatePaused"   => :paused,
        "VirtualMachineStateError"    => :error,
        "VirtualMachineStateStarting" => :starting,
        "VirtualMachineStatePausing"  => :pausing,
        "VirtualMachineStateResuming" => :resuming,
        "VirtualMachineStateStopping" => :stopping
      }.freeze

      START_TIMEOUT = 30
      STOP_TIMEOUT  = 15
      STATE_TTL     = 1.0

      # macOS Local Network privacy stops non-Apple binaries, Vagrant's own
      # Ruby included, from connecting to guests on the vmnet bridge
      # (EHOSTUNREACH), so Apple's nc carries SSH connections and the
      # reachability probes. The terminal app that launched Vagrant can need
      # the same permission: nc fails too when it lacks it.
      NC = "/usr/bin/nc"
      SSH_PROXY_COMMAND = "#{NC} %h %p"

      attr_reader :data_dir

      def initialize(machine)
        @machine  = machine
        @data_dir = Pathname.new(machine.data_dir)
        @logger   = Log4r::Logger.new("vagrant::vz::driver")
      end

      def self.generate_mac
        bytes = Array.new(6) { rand(256) }
        bytes[0] = (bytes[0] & 0xFC) | 0x02 # locally administered, unicast
        bytes.map { |b| format("%02x", b) }.join(":")
      end

      # -- paths ---------------------------------------------------------------

      def disk_path(index) = @data_dir.join("disk#{index}.img")
      def efi_store_path   = @data_dir.join("efi-variable-store")
      def mac_path         = @data_dir.join("mac")
      def ip_path          = @data_dir.join("ip")
      def pid_path         = @data_dir.join("vfkit.pid")
      def log_path         = @data_dir.join("vfkit.log")
      def console_log_path = @data_dir.join("console.log")
      def network_path     = @data_dir.join(Network::BACKEND_FILE)

      def disks
        Dir.glob(@data_dir.join("disk*.img").to_s).sort_by { |p| p[/disk(\d+)\.img\z/, 1].to_i }
      end

      def socket_path
        name = "vagrant-vz-#{Digest::SHA1.hexdigest(@data_dir.to_s)[0, 12]}.sock"
        path = File.join(Dir.tmpdir, name)
        path.bytesize < 100 ? path : File.join("/tmp", name)
      end

      def mac_address
        mac_path.file? ? mac_path.read.strip : nil
      end

      # The backend the Vagrantfile asks for; used to boot.
      def network(config = @machine.provider_config)
        backend = config&.network || :nat
        Network.build(backend, self, config)
      end

      # The backend this machine booted with, saved in its data dir when it
      # started. Everything after boot (finding the guest, ssh_info, halt,
      # destroy) uses it, so changing vz.network while the machine runs
      # can't strand the old backend's helper. Falls back to the
      # Vagrantfile's backend for a machine that never booted.
      def active_network(config = @machine.provider_config)
        saved = Network.saved(@data_dir)
        saved ? Network.build(saved, self, config) : network(config)
      end

      # -- state ---------------------------------------------------------------

      def created?
        disk_path(0).file?
      end

      def state
        return :not_created unless created?

        pid = running_pid
        unless pid
          # vfkit is gone: the guest powered itself off, `vagrant halt`
          # shut it down gracefully, or it crashed. Its network helper has
          # nothing left to serve. This runs on every state query, so the
          # backend's stop only does real work when its helper's pid file
          # is still there.
          active_network.stop
          cleanup_runtime_files
          return :stopped
        end

        STATES.fetch(rest_state, :running)
      end

      def running?
        state == :running
      end

      # The guest's address for this boot. Found once by probing candidates
      # (see #discover_ip) and cached until the VM stops.
      def ip_address(port: 22)
        return ip_path.read.strip if ip_path.file?

        discover_ip(port: port)
      end

      def discover_ip(port: 22)
        active_network.discover_ip(port: port)
      end

      def ssh_info(guest_port: 22)
        active_network.ssh_info(guest_port: guest_port)
      end

      def forward_ports(ports)
        active_network.forward_ports(ports)
      end

      # -- lifecycle -----------------------------------------------------------

      # private_networks: PrivateNetworks, in the order of their cards.
      def start(config, shares: [], private_networks: [])
        # Helpers left by the previous boot, possibly of another backend.
        stop_network_helpers(active_network(config))
        net = network(config)
        Network.save(@data_dir, net.name)
        net.start
        helpers = private_networks.each_with_index.map do |private_network, index|
          VmnetHelper.new(@data_dir, index).tap { |helper| helper.start(private_network, config.vmnet_helper_path) }
        end

        cmd = VfkitCommand.build(
          vfkit:           config.vfkit_path,
          cpus:            config.cpus,
          memory:          config.memory,
          efi_store:       efi_store_path,
          disks:           disks,
          mac:             mac_address,
          net_device:      net.vfkit_device(mac_address),
          private_nics:    private_nics(helpers),
          rest_socket:     socket_path,
          console_log:     console_log_path,
          shares:          shares,
          rosetta:         config.rosetta || nil,
          rosetta_install: config.rosetta_install,
          gui:             config.gui,
          extra_args:      config.extra_args
        )
        @logger.info("Starting vfkit: #{cmd.inspect}")

        FileUtils.rm_f(socket_path)
        FileUtils.rm_f(ip_path)
        log = File.open(log_path, "a")
        log.puts("==> #{Time.now} #{cmd.join(" ")}")
        log.flush
        # A separate process group keeps vfkit alive after Vagrant exits and
        # out of reach of a Ctrl-C aimed at Vagrant.
        pid = Process.spawn(*cmd, in: File::NULL, out: log, err: log,
                                  pgroup: true, chdir: @data_dir.to_s)
        Process.detach(pid)
        log.close
        pid_path.write(pid.to_s)

        wait_until_started(pid)
        pid
      rescue VfkitCommand::NoBootDisk
        stop_network_helpers(net)
        raise Errors::MachineDiskMissing, path: disk_path(0).to_s
      rescue Errno::ENOENT
        stop_network_helpers(net)
        raise Errors::VfkitNotFound, path: config.vfkit_path
      rescue StandardError
        stop_network_helpers(net)
        raise
      end

      # Asks Virtualization.framework to stop the VM: "Stop" sends the guest a
      # power-button request, "HardStop" pulls the plug. Falls back to signals
      # if the REST endpoint is unreachable or vfkit does not exit.
      def stop(force: false)
        pid = running_pid
        if pid
          @cached_state = nil
          begin
            rest_request("POST", "/vm/state", { state: force ? "HardStop" : "Stop" })
          rescue StandardError => e
            @logger.warn("REST stop failed (#{e.message}); signalling vfkit")
            signal(pid, "TERM")
          end

          unless wait_for_exit(pid, STOP_TIMEOUT)
            signal(pid, "TERM")
            signal(pid, "KILL") unless wait_for_exit(pid, 5)
          end
        end
      ensure
        active_network.stop
        cleanup_runtime_files
      end

      def destroy
        stop(force: true)
        active_network.destroy
        ForwardedPorts.delete(@data_dir)
        disks.each { |d| FileUtils.rm_f(d) }
        Dir.glob(@data_dir.join("vmnet*.log").to_s).each { |log| FileUtils.rm_f(log) }
        [efi_store_path, mac_path, ip_path, log_path, console_log_path, network_path].each { |p| FileUtils.rm_f(p) }
      end

      def log_tail(lines = 20)
        return "" unless log_path.file?

        log_path.readlines.last(lines).join
      end

      private

      def private_nics(helpers)
        helpers.each_with_index.map do |helper, index|
          { socket: helper.socket_path, mac: PrivateNetwork.mac_address(@data_dir, index) }
        end
      end

      # After a start that failed; net is nil if it failed before that.
      def stop_network_helpers(net)
        net&.stop
        stop_vmnet_helpers
      end

      # Cheap when the machine has none: it only looks for pid files.
      def stop_vmnet_helpers
        VmnetHelper.started(@data_dir).each(&:stop)
      end

      def wait_until_started(pid)
        deadline = Time.now + START_TIMEOUT
        loop do
          unless alive?(pid)
            cleanup_runtime_files
            raise Errors::VfkitStartFailed, log: log_tail
          end
          return if rest_state == "VirtualMachineStateRunning"
          break if Time.now > deadline

          sleep 0.5
        end
        raise Errors::VfkitStartFailed, log: "vfkit did not report a running VM within " \
                                             "#{START_TIMEOUT}s\n#{log_tail}"
      end

      def wait_for_exit(pid, timeout)
        deadline = Time.now + timeout
        while Time.now < deadline
          return true unless alive?(pid)

          sleep 0.5
        end
        !alive?(pid)
      end

      def running_pid
        return nil unless pid_path.file?

        pid = pid_path.read.to_i
        return nil unless pid.positive? && alive?(pid) && vfkit_process?(pid)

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

      # Guards against a stale pid file pointing at a reused pid.
      def vfkit_process?(pid)
        comm = IO.popen(["/bin/ps", "-p", pid.to_s, "-o", "comm="], err: File::NULL, &:read).to_s
        comm.include?("vfkit")
      end

      def signal(pid, sig)
        Process.kill(sig, pid)
      rescue Errno::ESRCH
        nil
      end

      def cleanup_runtime_files
        stop_vmnet_helpers
        FileUtils.rm_f(pid_path)
        FileUtils.rm_f(socket_path)
        FileUtils.rm_f(ip_path)
        @cached_state = nil
      end

      # Vagrant asks for the state many times a second while it waits for
      # SSH, so a reply is reused for STATE_TTL seconds.
      def rest_state
        if @cached_state && Time.now - @cached_state[1] < STATE_TTL
          return @cached_state[0]
        end

        body = rest_request("GET", "/vm/state")
        state = JSON.parse(body)["state"]
        @cached_state = [state, Time.now]
        state
      rescue StandardError => e
        @logger.debug("REST state query failed: #{e.message}")
        nil
      end

      # vfkit's REST API, over its unix socket.
      def rest_request(method, path, body = nil)
        UnixHttp.request(socket_path, method, path, body)
      end
    end
  end
end
