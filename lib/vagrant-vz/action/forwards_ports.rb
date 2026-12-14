# frozen_string_literal: true

module VagrantPlugins
  module VZ
    module Action
      # Sets env[:result] to whether the backend this boot will use forwards
      # host ports to the guest, so the port collision checks only run when
      # forwarded ports are actually used.
      class ForwardsPorts
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          env[:result] = machine.provider.driver.network(machine.provider_config).forwards_ports?
          @app.call(env)
        end
      end
    end
  end
end
