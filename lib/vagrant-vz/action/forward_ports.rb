# frozen_string_literal: true

require_relative "../forwarded_ports"

module VagrantPlugins
  module VZ
    module Action
      # Sets up the machine's forwarded ports once the guest has an address.
      # HandleForwardedPortCollisions has already moved any that collided.
      # With Apple's NAT there is nothing to forward, since the host reaches
      # the guest's address directly, so it only says so for ports other
      # than SSH's.
      class ForwardPorts
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          driver  = machine.provider.driver
          network = driver.active_network
          ports   = ForwardedPorts.from_config(machine.config.vm.networks,
                                               ssh_guest_port: machine.config.ssh.guest_port)

          if network.forwards_ports?
            machine.ui.info(I18n.t("vagrant_vz.forwarding_ports"))
            ports.each do |port|
              machine.ui.detail(I18n.t("vagrant_vz.forwarding_port", guest: port[:guest],
                                                                     host: ForwardedPorts.host_address(port),
                                                                     protocol: port[:protocol]))
            end
            driver.forward_ports(ports)
          elsif ports.any? { |port| port[:id] != "ssh" }
            machine.ui.warn(I18n.t("vagrant_vz.forwarded_ports_ignored", ip: driver.ip_address))
          end

          @app.call(env)
        end
      end
    end
  end
end
