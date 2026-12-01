# frozen_string_literal: true

require "fileutils"
require "securerandom"

require_relative "../disk_image"
require_relative "../host_arch"

module VagrantPlugins
  module VZ
    module Action
      # Copies the box's disks into the machine's data dir as raw images and
      # gives the machine its identity (id and MAC address).
      class Import
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          config  = machine.provider_config
          driver  = machine.provider.driver
          box     = machine.box

          # Checked before anything is copied: a disk for the other
          # architecture imports fine and then just won't boot.
          declared = box.metadata && box.metadata["architecture"]
          if HostArch.mismatch?(declared)
            raise Errors::BoxArchMismatch, box: box.name, box_arch: HostArch.normalize(declared),
                                           host_arch: HostArch.host
          end

          sources = DiskImage.box_disks(box.directory, box.metadata)
          raise Errors::BoxDiskNotFound, path: box.directory.to_s if sources.empty?

          machine.ui.info(I18n.t("vagrant_vz.importing", name: box.name, provider: box.provider))
          FileUtils.mkdir_p(driver.data_dir)

          sources.each_with_index do |src, index|
            format = DiskImage.detect_format(src)
            if format != "raw" && !Vagrant::Util::Which.which(config.qemu_img_path)
              raise Errors::QemuImgNotFound, path: config.qemu_img_path, disk_format: format
            end

            machine.ui.detail(I18n.t("vagrant_vz.importing_disk", src: src.basename, disk_format: format))
            DiskImage.import(src, driver.disk_path(index), qemu_img: config.qemu_img_path)
          end

          # Native vz boxes may ship an EFI variable store; otherwise vfkit
          # creates a fresh one on first boot.
          box_efi = box.directory.join("efi-variable-store")
          FileUtils.cp(box_efi, driver.efi_store_path) if box_efi.file?

          driver.mac_path.write(config.mac_address || Driver.generate_mac)
          machine.id = SecureRandom.uuid

          @app.call(env)
        rescue DiskImage::Error => e
          cleanup(driver)
          raise Errors::DiskImportFailed, message: e.message
        rescue StandardError
          cleanup(driver) if driver && machine.id.nil?
          raise
        end

        private

        def cleanup(driver)
          driver.disks.each { |d| FileUtils.rm_f(d) }
          FileUtils.rm_f(driver.efi_store_path)
          FileUtils.rm_f(driver.mac_path)
        end
      end
    end
  end
end
