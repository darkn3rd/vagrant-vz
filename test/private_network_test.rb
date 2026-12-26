# frozen_string_literal: true

require "test_helper"
require "vagrant-vz/private_network"

class PrivateNetworkTest < Minitest::Test
  Net = VagrantPlugins::VZ::PrivateNetwork

  def test_from_config_keeps_fixed_ipv4_and_names_the_rest
    networks, ignored = Net.from_config([
      [:forwarded_port, { guest: 22, host: 2222 }],
      [:private_network, { ip: "192.168.56.10", id: "x", protocol: "tcp" }],
      [:private_network, { type: "dhcp" }],
      [:private_network, { ip: "fd00::10" }],
      [:public_network, {}]
    ])
    assert_equal ["192.168.56.10"], networks.map(&:ip)
    assert_equal %i[private_network public_network], ignored
  end

  def test_subnet_from_the_address
    net = Net.new(ip: "192.168.56.10")
    assert_equal %w[255.255.255.0 192.168.56.1 192.168.56.254], [net.netmask, net.first_address, net.last_address]
  end

  def test_netmask_as_a_mask_or_a_prefix
    ["255.255.0.0", "16", 16].each do |mask|
      net = Net.new(ip: "10.5.6.7", netmask: mask)
      assert_equal %w[255.255.0.0 10.5.0.1 10.5.255.254], [net.netmask, net.first_address, net.last_address]
    end
  end

  def test_auto_config_can_be_turned_off
    assert_predicate Net.new(ip: "10.0.0.2"), :auto_config?
    refute_predicate Net.new(ip: "10.0.0.2", auto_config: false), :auto_config?
  end

  def test_mac_addresses_are_stable_and_distinct
    macs = [["/a", 0], ["/a", 1], ["/b", 0]].map { |dir, index| Net.mac_address(dir, index) }
    assert_equal 3, macs.uniq.size
    assert_equal macs.first, Net.mac_address("/a", 0)
    assert_match(/\A52:54(:\h\h){4}\z/, macs.first)
  end
end
