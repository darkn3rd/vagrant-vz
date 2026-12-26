# frozen_string_literal: true

require "pathname"

module VagrantPlugins
  module VZ
    # Background processes that belong to a machine, each tracked by a pid
    # file. Used for vmnet-helper.
    module HostProcess
      module_function

      # Starts cmd in its own process group, so it outlives Vagrant and a
      # Ctrl-C aimed at Vagrant doesn't reach it. Its output is appended to
      # log_path. Returns the pid, also written to pid_path.
      def spawn(cmd, pid_path:, log_path:, chdir:)
        pid = File.open(log_path, "a") do |log|
          log.puts("==> #{Time.now} #{cmd.join(" ")}")
          log.flush
          Process.spawn(*cmd, in: File::NULL, out: log, err: log, pgroup: true, chdir: chdir.to_s)
        end
        Process.detach(pid)
        Pathname.new(pid_path).write(pid.to_s)
        pid
      end

      # The pid in pid_path if that process is alive and its command line
      # contains marker (one of the machine's own socket paths). That guards
      # against a stale pid file whose pid now belongs to something else, and
      # against another machine's process.
      def running_pid(pid_path, marker)
        path = Pathname.new(pid_path)
        return nil unless path.file?

        pid = path.read.to_i
        pid if pid.positive? && alive?(pid) && command(pid).include?(marker)
      end

      def alive?(pid)
        Process.kill(0, pid)
        true
      rescue Errno::ESRCH
        false
      rescue Errno::EPERM
        true
      end

      # SIGTERM, then SIGKILL if it's still there after timeout seconds.
      def terminate(pid, timeout: 5)
        signal(pid, "TERM")
        return if wait_for_exit(pid, timeout)

        signal(pid, "KILL")
        wait_for_exit(pid, timeout)
      end

      def wait_for_exit(pid, timeout)
        deadline = Time.now + timeout
        while alive?(pid)
          return false if Time.now > deadline

          sleep 0.1
        end
        true
      end

      def tail(log_path, lines = 20)
        path = Pathname.new(log_path)
        path.file? ? path.readlines.last(lines).join : ""
      end

      def signal(pid, sig)
        Process.kill(sig, pid)
      rescue Errno::ESRCH
        nil
      end

      def command(pid)
        IO.popen(["/bin/ps", "-ww", "-p", pid.to_s, "-o", "command="], err: File::NULL, &:read).to_s
      end
    end
  end
end
