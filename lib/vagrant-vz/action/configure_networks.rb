# frozen_string_literal: true

require_relative "../private_network"

module VagrantPlugins
  module VZ
    module Action
      # Once the machine is up, sets the private networks' addresses in the
      # guest. Before that, says which networks this provider has to ignore.
      class ConfigureNetworks
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          networks, ignored = PrivateNetwork.from_config(machine.config.vm.networks)
          unless ignored.empty?
            machine.ui.warn(I18n.t("vagrant_vz.networks_ignored", types: ignored.join(", ")))
          end

          @app.call(env)
          return if env[:interrupted]

          # Interface 0 is vz.network's; the private ones follow it in the
          # order vfkit was given them.
          settings = networks.each_with_index.filter_map do |network, index|
            next unless network.auto_config?

            { type: :static, ip: network.ip, netmask: network.netmask, interface: index + 1 }
          end
          return if settings.empty?

          machine.ui.info(I18n.t("vagrant_vz.configuring_networks"))
          settings.each { |setting| machine.ui.detail("#{setting[:ip]} (#{setting[:netmask]})") }
          machine.guest.capability(:configure_networks, settings)
        end
      end
    end
  end
end
