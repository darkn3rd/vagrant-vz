# frozen_string_literal: true

require_relative "../forwarded_ports"

module VagrantPlugins
  module VZ
    module Action
      # Tells Vagrant's HandleForwardedPortCollisions, which runs next, what
      # it can't find out by probing the host:
      #
      # - Host ports other vz machines forwarded last time they ran, in this
      #   project or any other Vagrant knows of (its global machine index).
      #   A halted machine keeps its ports reserved, as VirtualBox's do, so
      #   it can come back up on them.
      # - The host ports this machine used last time, so `auto_correct`
      #   ports such as SSH's stay the same across halt and up.
      #
      # It replaces Vagrant's check of whether a host port is taken, which
      # is wrong on macOS 26 (see ForwardedPorts.in_use?).
      #
      # It also turns on repair, so ports with `auto_correct: true` (SSH's
      # always has it) move to a free port in config.vm.usable_port_range.
      class PrepareForwardedPortCollisionParams
        def initialize(app, _env)
          @app = app
        end

        def call(env)
          machine = env[:machine]
          configured = ForwardedPorts.from_config(machine.config.vm.networks,
                                                  ssh_guest_port: machine.config.ssh.guest_port)

          env[:port_collision_extra_in_use] = ForwardedPorts.reserved(other_machines_ports(machine))
          env[:port_collision_remap]        = ForwardedPorts.remap(configured,
                                                                   ForwardedPorts.load(machine.data_dir))
          env[:port_collision_repair]       = true
          env[:port_collision_port_check]   = ForwardedPorts.method(:in_use?)
          @app.call(env)
        end

        private

        def other_machines_ports(machine)
          machine.env.machine_index.filter_map do |entry|
            next if entry.id == machine.index_uuid
            next unless entry.provider.to_s == "vz" && entry.local_data_path

            dir = Pathname.new(entry.local_data_path).join("machines", entry.name.to_s, "vz")
            ForwardedPorts.load(dir)
          end
        rescue StandardError
          []
        end
      end
    end
  end
end
