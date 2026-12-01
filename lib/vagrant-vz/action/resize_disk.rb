# frozen_string_literal: true

require_relative "../disk_image"

module VagrantPlugins
  module VZ
    module Action
      # Grows the boot disk to vz.disk_size GiB. The guest still has to grow
      # its partition and filesystem; cloud-init's growpart does this on most
      # cloud images.
      class ResizeDisk
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          size = machine.provider_config.disk_size
          if size
            disk = machine.provider.driver.disk_path(0)
            case DiskImage.grow(disk, size)
            when :grown
              machine.ui.info(I18n.t("vagrant_vz.disk_grown", size: size))
            when :smaller
              machine.ui.warn(I18n.t("vagrant_vz.disk_not_shrunk", size: size))
            end
          end

          @app.call(env)
        end
      end
    end
  end
end
