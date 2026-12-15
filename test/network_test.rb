# frozen_string_literal: true

require "pathname"
require "tmpdir"
require "test_helper"
require "vagrant-vz/vfkit_command"
require "vagrant-vz/network"

class NetworkTest < Minitest::Test
  Network = VagrantPlugins::VZ::Network

  FakeDriver = Struct.new(:data_dir, :mac_address, :ip_path)
  FakeConfig = Struct.new(:gvproxy_path)

  def test_supported_backends
    assert Network.supported?(:nat)
    assert Network.supported?("nat")
    assert Network.supported?(:gvproxy)
    assert Network.supported?("gvproxy")
    refute Network.supported?(:unknown)
  end

  def test_nat_vfkit_device
    Dir.mktmpdir do |dir|
      driver = FakeDriver.new(Pathname.new(dir), "52:54:00:12:34:56", Pathname.new(dir).join("ip"))
      net = Network.build(:nat, driver, FakeConfig.new("gvproxy"))
      assert_equal :nat, net.name
      assert_equal "virtio-net,nat,mac=52:54:00:12:34:56", net.vfkit_device("52:54:00:12:34:56")
    end
  end

  def test_gvproxy_vfkit_device_and_command
    Dir.mktmpdir do |dir|
      driver = FakeDriver.new(Pathname.new(dir), "52:54:00:12:34:56", Pathname.new(dir).join("ip"))
      net = Network.build(:gvproxy, driver, FakeConfig.new("/opt/homebrew/bin/gvproxy"))
      assert_equal :gvproxy, net.name
      device = net.vfkit_device("52:54:00:12:34:56")
      assert_includes device, "virtio-net,unixSocketPath="
      assert_includes device, ",mac=52:54:00:12:34:56"
      assert_operator net.vfkit_socket_path.bytesize, :<, 104

      cmd = net.command("/opt/homebrew/bin/gvproxy")
      assert_equal "/opt/homebrew/bin/gvproxy", cmd.first
      assert_includes cmd, "-listen-vfkit"
      assert_includes cmd, "unixgram://#{net.vfkit_socket_path}"
      # gvproxy's own SSH forward is off; SSH is forwarded through the API.
      assert_includes cmd.each_cons(2).to_a, ["-ssh-port", "-1"]
    end
  end

  def test_unsupported_backend_raises
    Dir.mktmpdir do |dir|
      driver = FakeDriver.new(Pathname.new(dir), "52:54:00:12:34:56", Pathname.new(dir).join("ip"))
      assert_raises(ArgumentError) { Network.build(:bogus, driver, FakeConfig.new("gvproxy")) }
    end
  end
end
