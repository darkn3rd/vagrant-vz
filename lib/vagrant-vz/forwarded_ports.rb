# frozen_string_literal: true

require "fileutils"
require "json"
require "pathname"
require "set"
require "socket"

module VagrantPlugins
  module VZ
    # Forwarded ports (`config.vm.network "forwarded_port"`) as the network
    # backends use them. Kept free of Vagrant so it can be tested on its own.
    #
    # A port is a Hash with :id, :host_ip, :host, :guest and :protocol.
    # :host_ip nil means every host interface, as with other providers.
    module ForwardedPorts
      FILE = "forwarded_ports.json"

      module_function

      # The enabled forwarded ports from config.vm.networks. Vagrant always
      # defines one with id "ssh" (guest 22, host 2222 on 127.0.0.1); its
      # guest port follows config.ssh.guest_port when that is set.
      def from_config(networks, ssh_guest_port: nil)
        networks.filter_map do |type, options|
          next unless type == :forwarded_port
          next if options[:disabled]

          guest = options[:guest].to_i
          guest = ssh_guest_port.to_i if options[:id].to_s == "ssh" && ssh_guest_port
          {
            id:       options[:id].to_s,
            host_ip:  blank?(options[:host_ip]) ? nil : options[:host_ip].to_s,
            host:     options[:host].to_i,
            guest:    guest,
            protocol: (options[:protocol] || "tcp").to_s
          }
        end
      end

      # The ports a machine forwarded last time it ran, from its data dir.
      def load(dir)
        path = Pathname.new(dir).join(FILE)
        return [] unless path.file?

        JSON.parse(path.read, symbolize_names: true)
      rescue JSON::ParserError
        []
      end

      def save(dir, ports)
        Pathname.new(dir).join(FILE).write(JSON.pretty_generate(ports))
      end

      def delete(dir)
        FileUtils.rm_f(Pathname.new(dir).join(FILE))
      end

      # Host ports other machines hold, as HandleForwardedPortCollisions
      # wants them: { port => Set of host IPs, "*" for every interface }.
      def reserved(port_lists)
        port_lists.flatten.each_with_object({}) do |port, used|
          next unless port[:protocol].to_s == "tcp"

          (used[port[:host].to_i] ||= Set.new) << (port[:host_ip] || "*")
        end
      end

      # { old host port => host port this machine used last time }, so that
      # a machine keeps its ports across halt and up, matched by id.
      def remap(configured, previous)
        by_id = previous.to_h { |port| [port[:id].to_s, port[:host].to_i] }
        configured.each_with_object({}) do |port, map|
          old = by_id[port[:id]]
          map[port[:host]] = old if old && old != port[:host]
        end
      end

      CONNECT_TIMEOUT = 0.5

      # Whether something on the host accepts connections on host_ip:port
      # (every interface when host_ip is nil), for Vagrant's
      # HandleForwardedPortCollisions to use in place of its own check.
      #
      # Vagrant's check calls Socket.tcp with connect_timeout, which in the
      # Ruby 3.3 bundled with Vagrant 2.4.9 reports a refused connection as
      # a successful one on macOS 26, so every port looks taken. A plain
      # connect with a timeout gets it right.
      def in_use?(host_ip, port)
        TCPSocket.new(host_ip || "0.0.0.0", port, connect_timeout: CONNECT_TIMEOUT).close
        true
      rescue Errno::ECONNREFUSED, Errno::ETIMEDOUT, Errno::EHOSTUNREACH, Errno::ENETUNREACH,
             Errno::EADDRNOTAVAIL, Errno::EACCES, Errno::ENOTCONN, Errno::EALREADY, IO::TimeoutError
        false
      end

      # "127.0.0.1:2222" as gvproxy's forwarder API wants the host side.
      def host_address(port)
        "#{port[:host_ip] || "0.0.0.0"}:#{port[:host]}"
      end

      def blank?(value)
        value.nil? || value.to_s.empty?
      end
    end
  end
end
