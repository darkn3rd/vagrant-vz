# frozen_string_literal: true

module VagrantPlugins
  module VZ
    module Action
      # Runs when the guest did not shut down by itself (or on destroy):
      # stops the VM through vfkit.
      class ForceHalt
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          machine.ui.info(I18n.t("vagrant_vz.force_halting"))
          machine.provider.driver.stop(force: true)
          @app.call(env)
        end
      end
    end
  end
end
