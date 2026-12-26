# frozen_string_literal: true

require "digest"
require "fileutils"
require "tmpdir"

require_relative "host_process"

module VagrantPlugins
  module VZ
    # Connects one of a machine's extra network cards to a private network,
    # using vmnet-helper. Each card has its own helper process; helpers given
    # the same subnet are on the same network, which macOS creates with the
    # first of them and removes with the last. The network is "host" mode: the
    # machines and the Mac reach each other, and nothing else.
    class VmnetHelper
      START_TIMEOUT = 10

      # Homebrew's on Apple Silicon and on Intel, then the install script's. Neither is on PATH.
      KNOWN_PATHS = %w[
        /opt/homebrew/opt/vmnet-helper/libexec/vmnet-helper
        /usr/local/opt/vmnet-helper/libexec/vmnet-helper
        /opt/vmnet-helper/bin/vmnet-helper
      ].freeze

      # The vmnet-helper to run: vz.vmnet_helper_path when set, else the
      # first of KNOWN_PATHS that exists. nil when there is none.
      def self.locate(setting, known: KNOWN_PATHS)
        paths = setting ? [File.expand_path(setting.to_s)] : known
        paths.find { |path| File.file?(path) && File.executable?(path) }
      end

      # The helpers a machine has pid files for, whatever its Vagrantfile says
      # now.
      def self.started(data_dir)
        Dir.glob("vmnet*.pid", base: data_dir.to_s).map { |name| new(data_dir, name[/\d+/].to_i) }
      end

      def initialize(data_dir, index)
        @data_dir = data_dir
        @index    = index
      end

      def pid_path    = @data_dir.join("vmnet#{@index}.pid")
      def log_path    = @data_dir.join("vmnet#{@index}.log")

      # In the per-user temp dir, because unix socket paths are limited to
      # 104 bytes and project paths can be long.
      def socket_path
        name = "vagrant-vz-vmnet#{@index}-#{Digest::SHA1.hexdigest(@data_dir.to_s)[0, 12]}.sock"
        path = File.join(Dir.tmpdir, name)
        path.bytesize < 100 ? path : File.join("/tmp", name)
      end

      def command(binary, network)
        [
          binary,
          "--socket", socket_path,
          "--operation-mode", "host",
          "--start-address", network.first_address,
          "--end-address", network.last_address,
          "--subnet-mask", network.netmask
        ]
      end

      # setting is vz.vmnet_helper_path.
      def start(network, setting = nil)
        binary = self.class.locate(setting)
        unless binary
          searched = setting ? [setting] : KNOWN_PATHS
          raise Errors::VmnetHelperNotFound, ip: network.ip, searched: searched.map { |p| "  #{p}" }.join("\n")
        end

        stop
        pid = HostProcess.spawn(command(binary, network), pid_path: pid_path, log_path: log_path,
                                                          chdir: @data_dir)
        wait_until_ready(pid, network)
        pid
      end

      def stop
        pid = HostProcess.running_pid(pid_path, socket_path)
        HostProcess.terminate(pid) if pid
      ensure
        FileUtils.rm_f(pid_path)
        FileUtils.rm_f(socket_path)
      end

      private

      def wait_until_ready(pid, network)
        deadline = Time.now + START_TIMEOUT
        until File.socket?(socket_path)
          if !HostProcess.alive?(pid) || Time.now > deadline
            log = HostProcess.tail(log_path)
            stop
            raise Errors::VmnetHelperStartFailed, ip: network.ip, log: log
          end
          sleep 0.1
        end
      end
    end
  end
end
