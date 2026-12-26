# frozen_string_literal: true

require_relative "host_arch"
require_relative "network"

module VagrantPlugins
  module VZ
    class Config < Vagrant.plugin("2", :config)
      # Number of virtual CPUs.
      attr_accessor :cpus
      # Memory in MiB.
      attr_accessor :memory
      # Grow the boot disk to this many GiB before boot (never shrinks).
      attr_accessor :disk_size
      # Open a vfkit window with a virtio-gpu display, keyboard and pointer.
      attr_accessor :gui
      # Expose Rosetta to the guest under this mount tag (Apple Silicon only).
      # Off by default; true means the tag "rosetta".
      attr_accessor :rosetta
      # With rosetta on, let macOS offer to install Rosetta if it is missing.
      # When false and Rosetta is not installed, the VM fails to start.
      attr_accessor :rosetta_install
      # Network backend: :nat (default, Apple built-in NAT) or :gvproxy.
      attr_accessor :network
      # gvproxy binary for vz.network = :gvproxy: a path, or a name looked up
      # on PATH. When nil, gvproxy is looked for on PATH and then where
      # Podman installs it (see Network::Gvproxy::KNOWN_PATHS).
      attr_accessor :gvproxy_path
      # vmnet-helper binary, for private networks. When nil it is looked for
      # in VmnetHelper::KNOWN_PATHS.
      attr_accessor :vmnet_helper_path
      # Fixed MAC address for the NAT interface; generated when nil.
      attr_accessor :mac_address
      # Path or name of the vfkit binary.
      attr_accessor :vfkit_path
      # Path or name of qemu-img, used to convert non-raw box disks.
      attr_accessor :qemu_img_path
      # Seconds to wait for the guest to get an address and accept SSH.
      attr_accessor :ip_timeout
      # Extra arguments appended verbatim to the vfkit command line.
      attr_accessor :extra_args

      def initialize
        @cpus            = UNSET_VALUE
        @memory          = UNSET_VALUE
        @disk_size       = UNSET_VALUE
        @gui             = UNSET_VALUE
        @rosetta         = UNSET_VALUE
        @rosetta_install = UNSET_VALUE
        @network         = UNSET_VALUE
        @gvproxy_path    = UNSET_VALUE
        @vmnet_helper_path = UNSET_VALUE
        @mac_address     = UNSET_VALUE
        @vfkit_path      = UNSET_VALUE
        @qemu_img_path   = UNSET_VALUE
        @ip_timeout      = UNSET_VALUE
        @extra_args      = UNSET_VALUE
      end

      def finalize!
        @cpus            = 2 if @cpus == UNSET_VALUE
        @memory          = 2048 if @memory == UNSET_VALUE
        @disk_size       = nil if @disk_size == UNSET_VALUE
        @gui             = false if @gui == UNSET_VALUE
        @rosetta         = false if @rosetta == UNSET_VALUE
        @rosetta         = "rosetta" if @rosetta == true
        @rosetta_install = true if @rosetta_install == UNSET_VALUE
        @network         = :nat if @network == UNSET_VALUE
        @network         = @network.to_sym if @network.is_a?(String)
        @gvproxy_path    = nil if @gvproxy_path == UNSET_VALUE
        @vmnet_helper_path = nil if @vmnet_helper_path == UNSET_VALUE
        @mac_address     = nil if @mac_address == UNSET_VALUE
        @vfkit_path      = "vfkit" if @vfkit_path == UNSET_VALUE
        @qemu_img_path   = "qemu-img" if @qemu_img_path == UNSET_VALUE
        @ip_timeout      = 180 if @ip_timeout == UNSET_VALUE
        @extra_args      = [] if @extra_args == UNSET_VALUE
        @extra_args      = Array(@extra_args).map(&:to_s)
      end

      def validate(_machine)
        errors = _detected_errors

        errors << "vz.cpus must be a positive integer" unless positive_int?(@cpus)
        errors << "vz.memory must be an integer number of MiB, at least 256" \
          unless @memory.is_a?(Integer) && @memory >= 256
        errors << "vz.disk_size must be a positive integer number of GiB" \
          unless @disk_size.nil? || positive_int?(@disk_size)
        errors << "vz.ip_timeout must be a positive integer" unless positive_int?(@ip_timeout)
        if @mac_address && @mac_address !~ /\A\h{2}(:\h{2}){5}\z/
          errors << "vz.mac_address must look like 52:54:00:12:34:56"
        end
        if @rosetta && !(@rosetta.is_a?(String) && !@rosetta.empty?)
          errors << "vz.rosetta must be true, false or a mount tag string"
        end
        if @rosetta && !apple_silicon?
          errors << "vz.rosetta needs an Apple Silicon Mac; this one is Intel"
        end
        unless [true, false].include?(@rosetta_install)
          errors << "vz.rosetta_install must be true or false"
        end
        unless Network.supported?(@network)
          supported = Network::SUPPORTED.map(&:to_s).join(", ")
          errors << "vz.network must be one of: #{supported} (got #{@network.inspect})"
        end

        { "VZ Provider" => errors }
      end

      private

      def apple_silicon? = HostArch.apple_silicon?

      def positive_int?(value)
        value.is_a?(Integer) && value.positive?
      end
    end
  end
end
