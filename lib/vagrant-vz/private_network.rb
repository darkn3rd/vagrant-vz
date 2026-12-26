# frozen_string_literal: true

require "digest"
require "ipaddr"
require "socket"

module VagrantPlugins
  module VZ
    # A `config.vm.network "private_network", ip: "..."`: an extra network
    # card with a fixed address, on a subnet shared by every machine that names
    # it and by the Mac. Kept free of Vagrant so it can be tested on its own.
    class PrivateNetwork
      DEFAULT_NETMASK = "255.255.255.0"

      attr_reader :ip, :netmask

      # Splits config.vm.networks into the PrivateNetworks to attach and the
      # types of the ones this provider can't do: public_network, and
      # private_network without a fixed IPv4 address.
      def self.from_config(networks)
        others = networks.reject { |type, _| type == :forwarded_port }
        usable, unusable = others.partition { |type, options| type == :private_network && ipv4?(options[:ip]) }
        [usable.map { |_, options| new(**options.slice(:ip, :netmask, :auto_config)) }, unusable.map(&:first).uniq]
      end

      def self.ipv4?(address)
        !address.nil? && IPAddr.new(address.to_s).ipv4?
      rescue IPAddr::Error
        false
      end

      def initialize(ip:, netmask: nil, auto_config: true)
        @ip          = ip.to_s
        @netmask     = IPAddr.new("0.0.0.0/#{netmask || DEFAULT_NETMASK}").then { |net| prefix_to_mask(net.prefix) }
        @auto_config = auto_config
      end

      # Whether Vagrant should set the address inside the guest.
      def auto_config? = @auto_config != false

      # The Mac's own address on the subnet.
      def first_address = range.first.succ.to_s
      def last_address  = IPAddr.new(range.last.to_i - 1, Socket::AF_INET).to_s

      # The same for a machine's nth card each time it is created, so that
      # recreating machines doesn't use up macOS's DHCP leases.
      def self.mac_address(data_dir, index)
        hex = Digest::SHA1.hexdigest("#{data_dir}-#{index}")
        ["52", "54", *hex[0, 8].scan(/../)].join(":")
      end

      private

      def range = IPAddr.new("#{@ip}/#{@netmask}").to_range

      def prefix_to_mask(prefix)
        IPAddr.new("255.255.255.255").mask(prefix).to_s
      end
    end
  end
end
