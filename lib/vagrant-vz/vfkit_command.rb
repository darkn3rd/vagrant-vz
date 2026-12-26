# frozen_string_literal: true

require "digest"

module VagrantPlugins
  module VZ
    # Builds the vfkit command line. Kept free of Vagrant so it can be tested
    # on its own.
    module VfkitCommand
      # Without a disk vfkit still "boots": it drops into the EFI shell and
      # exits a second later with nothing in its log to explain why.
      class NoBootDisk < ArgumentError; end

      module_function

      # Virtualization.framework limits virtio-fs tags to 36 bytes, so tags
      # are derived from a hash of the synced folder id.
      def mount_tag(folder_id)
        "vagrant-#{Digest::SHA1.hexdigest(folder_id.to_s)[0, 16]}"
      end

      # opts:
      #   :vfkit, :cpus, :memory, :efi_store, :disks, :mac, :net_device,
      #   :private_nics ([{socket:, mac:}], vmnet-helper's sockets),
      #   :rest_socket, :console_log, :shares ([{tag:, path:}]),
      #   :rosetta (tag or nil), :rosetta_install (bool, default true),
      #   :gui (bool), :extra_args
      def build(opts)
        raise NoBootDisk, "no disks to boot from" if Array(opts.fetch(:disks)).empty?

        efi_store = opts.fetch(:efi_store).to_s
        args = [
          opts.fetch(:vfkit),
          "--cpus", opts.fetch(:cpus).to_s,
          "--memory", opts.fetch(:memory).to_s,
          "--bootloader", "efi,variable-store=#{safe(efi_store)}#{",create" unless File.exist?(efi_store)}",
          "--restful-uri", "unix://#{opts.fetch(:rest_socket)}"
        ]

        Array(opts.fetch(:disks)).each do |disk|
          args += ["--device", "virtio-blk,path=#{safe(disk)}"]
        end

        net_device = opts[:net_device] || "virtio-net,nat,mac=#{opts.fetch(:mac)}"
        args += ["--device", net_device]
        Array(opts[:private_nics]).each do |nic|
          args += ["--device", "virtio-net,unixSocketPath=#{safe(nic[:socket])},mac=#{nic[:mac]}"]
        end
        args += ["--device", "virtio-rng"]
        if opts[:console_log]
          args += ["--device", "virtio-serial,logFilePath=#{safe(opts[:console_log])}"]
        end

        Array(opts[:shares]).each do |share|
          args += ["--device", "virtio-fs,sharedDir=#{safe(share[:path])},mountTag=#{share[:tag]}"]
        end

        # ",install" has macOS offer to install Rosetta when it is missing,
        # instead of vfkit failing to start.
        if opts[:rosetta]
          rosetta = "rosetta,mountTag=#{opts[:rosetta]}"
          rosetta += ",install" if opts.fetch(:rosetta_install, true)
          args += ["--device", rosetta]
        end

        if opts[:gui]
          args += [
            "--gui",
            "--device", "virtio-gpu,width=1280,height=800",
            "--device", "virtio-input,keyboard",
            "--device", "virtio-input,pointing"
          ]
        end

        args + Array(opts[:extra_args])
      end

      # vfkit separates device options with commas, so a path containing one
      # cannot be expressed.
      def safe(path)
        path = path.to_s
        raise ArgumentError, "vfkit cannot use paths containing a comma: #{path}" if path.include?(",")

        path
      end
    end
  end
end
