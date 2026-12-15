# frozen_string_literal: true

require "tmpdir"
require "test_helper"
require "vagrant-vz/forwarded_ports"

class ForwardedPortsTest < Minitest::Test
  Ports = VagrantPlugins::VZ::ForwardedPorts

  # What config.vm.networks holds: Vagrant always adds the "ssh" port.
  NETWORKS = [
    [:forwarded_port, { guest: 22, host: 2222, host_ip: "127.0.0.1", id: "ssh", auto_correct: true }],
    [:forwarded_port, { guest: 80, host: 8080, id: "tcp8080" }],
    [:forwarded_port, { guest: 53, host: 5353, id: "dns", protocol: "udp", host_ip: "" }],
    [:forwarded_port, { guest: 9, host: 9009, id: "off", disabled: true }],
    [:private_network, { ip: "10.0.0.2" }]
  ].freeze

  def test_from_config_keeps_enabled_forwarded_ports
    ports = Ports.from_config(NETWORKS)
    assert_equal %w[ssh tcp8080 dns], ports.map { |p| p[:id] }
    assert_equal({ id: "ssh", host_ip: "127.0.0.1", host: 2222, guest: 22, protocol: "tcp" }, ports[0])
    assert_nil ports[1][:host_ip], "no host_ip means every interface"
    assert_nil ports[2][:host_ip], "an empty host_ip means every interface"
    assert_equal "udp", ports[2][:protocol]
  end

  def test_ssh_guest_port_follows_config_ssh_guest_port
    ports = Ports.from_config(NETWORKS, ssh_guest_port: 2022)
    assert_equal 2022, ports[0][:guest]
    assert_equal 80, ports[1][:guest], "other ports keep their guest port"
  end

  def test_host_address
    assert_equal "127.0.0.1:2222", Ports.host_address({ host_ip: "127.0.0.1", host: 2222 })
    assert_equal "0.0.0.0:8080", Ports.host_address({ host_ip: nil, host: 8080 })
  end

  def test_save_load_and_delete
    Dir.mktmpdir do |dir|
      assert_equal [], Ports.load(dir), "nothing saved yet"
      ports = Ports.from_config(NETWORKS)
      Ports.save(dir, ports)
      assert_equal ports, Ports.load(dir)
      Ports.delete(dir)
      assert_equal [], Ports.load(dir)
    end
  end

  def test_load_ignores_a_corrupt_file
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, Ports::FILE), "{not json")
      assert_equal [], Ports.load(dir)
    end
  end

  def test_reserved_collects_other_machines_tcp_ports
    other_a = [{ id: "ssh", host_ip: "127.0.0.1", host: 2222, protocol: "tcp" }]
    other_b = [{ id: "web", host_ip: nil, host: 8080, protocol: "tcp" },
               { id: "dns", host_ip: nil, host: 5353, protocol: "udp" }]
    reserved = Ports.reserved([other_a, other_b])
    assert_equal Set["127.0.0.1"], reserved[2222]
    assert_equal Set["*"], reserved[8080]
    refute reserved.key?(5353), "Vagrant only checks TCP ports"
  end

  def test_restore_previous_gives_auto_correct_ports_their_previous_host_port
    networks = [
      [:forwarded_port, { guest: 22, host: 2222, id: "ssh", auto_correct: true }],
      [:forwarded_port, { guest: 80, host: 8080, id: "tcp8080" }],
      [:forwarded_port, { guest: 3000, host: 3000, id: "tcp3000", auto_correct: true }]
    ]
    previous = [{ id: "ssh", host: 2200 }, { id: "tcp8080", host: 18080 }]
    Ports.restore_previous(networks, previous)
    assert_equal [2200, 8080, 3000], networks.map { |_, options| options[:host] }
  end

  def test_restore_previous_without_a_previous_boot_changes_nothing
    networks = [[:forwarded_port, { guest: 22, host: 2222, id: "ssh", auto_correct: true }]]
    Ports.restore_previous(networks, [])
    assert_equal 2222, networks[0][1][:host]
  end

  def test_in_use_when_something_listens
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    assert Ports.in_use?("127.0.0.1", port)
    assert Ports.in_use?(nil, port)
  ensure
    server&.close
  end

  def test_not_in_use_when_nothing_listens
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    server.close
    refute Ports.in_use?("127.0.0.1", port)
    refute Ports.in_use?(nil, port)
  end
end
