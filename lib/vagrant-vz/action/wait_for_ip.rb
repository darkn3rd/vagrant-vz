# frozen_string_literal: true

module VagrantPlugins
  module VZ
    module Action
      # Waits until one of the guest's candidate addresses (DHCP lease or ARP
      # entry) accepts connections on the SSH port, so ssh_info has a host.
      class WaitForIP
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          driver  = machine.provider.driver
          timeout = machine.provider_config.ip_timeout
          port    = machine.config.ssh.guest_port || 22

          machine.ui.info(I18n.t("vagrant_vz.waiting_for_ip"))
          deadline = Time.now + timeout
          ip = nil
          loop do
            return if env[:interrupted]

            ip = driver.discover_ip(port: port)
            break if ip

            unless driver.running?
              raise Errors::VfkitStartFailed, log: driver.log_tail
            end
            if Time.now > deadline
              error = driver.active_network.name == :gvproxy ? Errors::GvproxyNoLease : Errors::IPNotFound
              raise error, mac: driver.mac_address, timeout: timeout,
                           console: driver.console_log_path.to_s
            end

            sleep 2
          end

          machine.ui.detail(I18n.t("vagrant_vz.ip_found", ip: ip))
          @app.call(env)
        end
      end
    end
  end
end
