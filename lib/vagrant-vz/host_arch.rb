# frozen_string_literal: true

module VagrantPlugins
  module VZ
    # Which architecture this Mac boots, and whether a box built for another
    # one can run here. Virtualization.framework only runs guests of the
    # host's own architecture, and a disk for the other one doesn't fail with
    # an error: vfkit starts, finds nothing the EFI can boot, and exits.
    # Kept free of Vagrant so it can be tested on its own.
    module HostArch
      # Spellings boxes use for the two architectures, mapped to the names
      # Vagrant uses.
      NAMES = {
        "arm64" => "arm64", "aarch64" => "arm64",
        "amd64" => "amd64", "x86_64" => "amd64", "x64" => "amd64"
      }.freeze

      module_function

      # "arm64" on Apple Silicon, "amd64" on Intel. Asks the kernel, since
      # Ruby's own architecture can be x86_64 under Rosetta on Apple Silicon.
      def host
        apple_silicon? ? "arm64" : "amd64"
      end

      def apple_silicon?
        IO.popen(["/usr/sbin/sysctl", "-n", "hw.optional.arm64"], err: File::NULL, &:read).strip == "1"
      rescue SystemCallError
        false
      end

      # The Vagrant name for a box's declared architecture, or nil when the
      # box doesn't declare one or names one this check doesn't know.
      def normalize(name)
        NAMES[name.to_s.strip.downcase]
      end

      # True only when the box clearly declares the other architecture.
      # Anything unknown or missing is left for the guest to sort out.
      def mismatch?(declared, host_arch = host)
        arch = normalize(declared)
        !arch.nil? && arch != host_arch
      end
    end
  end
end
