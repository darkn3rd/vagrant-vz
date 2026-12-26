# frozen_string_literal: true

require "pathname"
require "vagrant/action/builder"

module VagrantPlugins
  module VZ
    module Action
      include Vagrant::Action::Builtin

      action_root = Pathname.new(File.expand_path("action", __dir__))
      autoload :Boot,       action_root.join("boot")
      autoload :ConfigureNetworks, action_root.join("configure_networks")
      autoload :Destroy,    action_root.join("destroy")
      autoload :ForceHalt,  action_root.join("force_halt")
      autoload :ForwardPorts, action_root.join("forward_ports")
      autoload :ForwardsPorts, action_root.join("forwards_ports")
      autoload :PrepareForwardedPortCollisionParams, action_root.join("prepare_forwarded_port_collision_params")
      autoload :Import,     action_root.join("import")
      autoload :ResizeDisk, action_root.join("resize_disk")
      autoload :WaitForIP,  action_root.join("wait_for_ip")

      def self.builder
        Vagrant::Action::Builder.new
      end

      def self.message(key)
        I18n.t("vagrant_vz.#{key}")
      end

      def self.action_up
        builder.tap do |b|
          b.use ConfigValidate
          b.use BoxCheckOutdated
          b.use Call, IsState, :not_created do |env, b2|
            if env[:result]
              b2.use HandleBox
              b2.use Import
            end
          end
          b.use action_start
        end
      end

      def self.action_start
        builder.tap do |b|
          b.use Call, IsState, :running do |env, b2|
            if env[:result]
              b2.use Message, message("already_running")
              next
            end

            b2.use Provision
            b2.use SyncedFolderCleanup
            b2.use SyncedFolders
            b2.use SetHostname
            b2.use ResizeDisk
            b2.use ConfigureNetworks
            # Only backends that forward host ports (gvproxy) check them for
            # collisions; the rest of the start runs inside, so the ports
            # Vagrant leases stay reserved until they are forwarded.
            b2.use Call, ForwardsPorts do |env2, b3|
              if env2[:result]
                b3.use PrepareForwardedPortCollisionParams
                b3.use HandleForwardedPortCollisions
              end
              b3.use Boot
              b3.use WaitForIP
              b3.use ForwardPorts
              b3.use WaitForCommunicator, [:running]
            end
          end
        end
      end

      def self.action_halt
        builder.tap do |b|
          b.use ConfigValidate
          b.use Call, IsState, :not_created do |env, b2|
            if env[:result]
              b2.use Message, message("not_created")
              next
            end

            b2.use Call, IsState, :stopped do |env2, b3|
              if env2[:result]
                b3.use Message, message("already_stopped")
                next
              end

              b3.use Call, GracefulHalt, :stopped, :running do |env3, b4|
                b4.use ForceHalt unless env3[:result]
              end
            end
          end
        end
      end

      def self.action_reload
        builder.tap do |b|
          b.use ConfigValidate
          b.use Call, IsState, :not_created do |env, b2|
            if env[:result]
              b2.use Message, message("not_created")
              next
            end

            b2.use action_halt
            b2.use action_start
          end
        end
      end

      def self.action_destroy
        builder.tap do |b|
          b.use Call, IsState, :not_created do |env, b2|
            if env[:result]
              b2.use Message, message("not_created")
              next
            end

            b2.use Call, DestroyConfirm do |env2, b3|
              if env2[:result]
                b3.use ConfigValidate
                b3.use ProvisionerCleanup, :before
                b3.use EnvSet, force_halt: true
                b3.use action_halt
                b3.use Destroy
                b3.use SyncedFolderCleanup
              else
                b3.use Message, message("will_not_destroy")
              end
            end
          end
        end
      end

      def self.action_provision
        running_only do |b|
          b.use Provision
        end
      end

      def self.action_ssh
        running_only do |b|
          b.use SSHExec
        end
      end

      def self.action_ssh_run
        running_only do |b|
          b.use SSHRun
        end
      end

      def self.running_only
        builder.tap do |b|
          b.use ConfigValidate
          b.use Call, IsState, :running do |env, b2|
            unless env[:result]
              b2.use Message, message("not_running")
              next
            end

            yield b2
          end
        end
      end
    end
  end
end
