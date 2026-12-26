# frozen_string_literal: true

module VagrantPlugins
  module VZ
    module Errors
      class VZError < Vagrant::Errors::VagrantError
        error_namespace("vagrant_vz.errors")
      end

      class UnsupportedHost < VZError
        error_key(:unsupported_host)
      end

      class VfkitNotFound < VZError
        error_key(:vfkit_not_found)
      end

      class VfkitStartFailed < VZError
        error_key(:vfkit_start_failed)
      end

      class QemuImgNotFound < VZError
        error_key(:qemu_img_not_found)
      end

      class BoxDiskNotFound < VZError
        error_key(:box_disk_not_found)
      end

      class BoxArchMismatch < VZError
        error_key(:box_arch_mismatch)
      end

      class MachineDiskMissing < VZError
        error_key(:machine_disk_missing)
      end

      class DiskImportFailed < VZError
        error_key(:disk_import_failed)
      end

      class IPNotFound < VZError
        error_key(:ip_not_found)
      end

      class GvproxyNotFound < VZError
        error_key(:gvproxy_not_found)
      end

      class GvproxyStartFailed < VZError
        error_key(:gvproxy_start_failed)
      end

      class GvproxyStopped < VZError
        error_key(:gvproxy_stopped)
      end

      class GvproxyNoLease < VZError
        error_key(:gvproxy_no_lease)
      end

      class ForwardPortFailed < VZError
        error_key(:forward_port_failed)
      end

      class VmnetHelperNotFound < VZError
        error_key(:vmnet_helper_not_found)
      end

      class VmnetHelperStartFailed < VZError
        error_key(:vmnet_helper_start_failed)
      end
    end
  end
end
