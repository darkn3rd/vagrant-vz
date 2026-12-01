# frozen_string_literal: true

require "shellwords"

require_relative "vfkit_command"

module VagrantPlugins
  module VZ
    # Shares host directories over virtio-fs. vfkit attaches the devices when
    # the VM boots (see Action::Boot); this class only mounts them in the
    # guest once SSH is up. Needs a guest kernel with virtiofs (Linux 5.4+).
    class SyncedFolder < Vagrant.plugin("2", :synced_folder)
      def usable?(machine, raise_error = false)
        return true if machine.provider_name == :vz
        raise Vagrant::Errors::SyncedFolderUnusable, type: "virtiofs" if raise_error

        false
      end

      def prepare(_machine, _folders, _opts); end

      def enable(machine, folders, _opts)
        machine.ui.info(I18n.t("vagrant_vz.mounting_folders"))
        folders.each do |id, data|
          tag = VfkitCommand.mount_tag(id)
          guestpath = data[:guestpath]
          options = Array(data[:mount_options])
          option_flag = options.empty? ? "" : " -o #{options.join(",").shellescape}"

          machine.ui.detail("#{data[:hostpath]} => #{guestpath}")
          machine.communicate.sudo(
            "mkdir -p #{guestpath.shellescape} && " \
            "(mountpoint -q #{guestpath.shellescape} || " \
            "mount -t virtiofs#{option_flag} #{tag} #{guestpath.shellescape})"
          )
        end
      end

      def disable(machine, folders, _opts)
        return unless machine.communicate.ready?

        folders.each_value do |data|
          machine.communicate.sudo("umount #{data[:guestpath].shellescape}", error_check: false)
        end
      end

      def cleanup(_machine, _opts); end
    end
  end
end
