# frozen_string_literal: true

module VagrantPlugins
  module VZ
    module Action
      class Destroy
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          machine.ui.info(I18n.t("vagrant_vz.destroying"))
          machine.provider.driver.destroy
          machine.id = nil
          @app.call(env)
        end
      end
    end
  end
end
