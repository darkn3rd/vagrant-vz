# frozen_string_literal: true

require "log4r"

require_relative "driver"

module VagrantPlugins
  module VZ
    class Provider < Vagrant.plugin("2", :provider)
      def self.usable?(raise_error = false)
        return true if RbConfig::CONFIG["host_os"].include?("darwin")
        raise Errors::UnsupportedHost if raise_error

        false
      end

      def self.installed?
        usable?
      end

      def initialize(machine)
        @machine = machine
        @logger  = Log4r::Logger.new("vagrant::vz::provider")
      end

      def action(name)
        method = "action_#{name}"
        Action.send(method) if Action.respond_to?(method)
      end

      def driver
        @driver ||= Driver.new(@machine)
      end

      def machine_id_changed
        @driver = nil
      end

      def ssh_info
        return nil unless state.id == :running

        port = @machine.config.ssh.guest_port || 22
        ip = driver.ip_address(port: port)
        return nil unless ip

        # config.ssh.proxy_command, when set, still takes precedence.
        { host: ip, port: port, proxy_command: Driver::SSH_PROXY_COMMAND }
      end

      def state
        id = @machine.id.nil? ? :not_created : driver.state
        short = I18n.t("vagrant_vz.states.short_#{id}", default: id.to_s.tr("_", " "))
        long  = I18n.t("vagrant_vz.states.long_#{id}", default: "")
        Vagrant::MachineState.new(id, short, long)
      end

      def to_s
        id = @machine.id.nil? ? "new" : @machine.id
        "VZ (#{id})"
      end
    end
  end
end
