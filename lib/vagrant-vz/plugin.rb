# frozen_string_literal: true

module VagrantPlugins
  module VZ
    class Plugin < Vagrant.plugin("2")
      name "vz"
      description <<~DESC
        Provider that runs machines with Apple's Virtualization.framework
        through the vfkit command-line hypervisor.
      DESC

      config(:vz, :provider) do
        require_relative "config"
        Config
      end

      # Native "vz" boxes are preferred; "libvirt" boxes are accepted too and
      # their qcow2 disks are converted to raw images on first `vagrant up`.
      provider(:vz, box_format: %w[vz libvirt], priority: 5) do
        setup_i18n
        require_relative "provider"
        Provider
      end

      # Priority 8 makes virtiofs the default folder type for vz machines,
      # ahead of smb (7), rsync (5) and nfs (5). It is only usable with :vz.
      synced_folder(:virtiofs, 8) do
        setup_i18n
        require_relative "synced_folder"
        SyncedFolder
      end

      def self.setup_i18n
        return if @i18n_loaded

        I18n.load_path << File.expand_path("locales/en.yml", VZ.source_root)
        I18n.reload!
        @i18n_loaded = true
      end
    end
  end
end
