# frozen_string_literal: true

require_relative "../private_network"
require_relative "../vfkit_command"

module VagrantPlugins
  module VZ
    module Action
      class Boot
        include Vagrant::Action::Builtin::MixinSyncedFolders

        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          config  = machine.provider_config

          unless Vagrant::Util::Which.which(config.vfkit_path)
            raise Errors::VfkitNotFound, path: config.vfkit_path
          end

          shares = virtiofs_shares(machine)
          machine.ui.info(I18n.t("vagrant_vz.booting", cpus: config.cpus, memory: config.memory))
          networks, = PrivateNetwork.from_config(machine.config.vm.networks)
          machine.provider.driver.start(config, shares: shares, private_networks: networks)

          @app.call(env)
        end

        private

        # virtio-fs devices can only be attached at boot, so the folders that
        # resolve to the virtiofs type are collected here and handed to vfkit.
        def virtiofs_shares(machine)
          folders = synced_folders(machine)[:virtiofs] || {}
          folders.map do |id, data|
            {
              tag:  VfkitCommand.mount_tag(id),
              path: File.expand_path(data[:hostpath], machine.env.root_path)
            }
          end
        end
      end
    end
  end
end
