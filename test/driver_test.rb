# frozen_string_literal: true

require "test_helper"
require_relative "support/machine_helpers"

# The driver's lifecycle without a VM: which network backend it uses, what
# it cleans up when the VM is gone or fails to start, and ssh_info.
class DriverTest < Minitest::Test
  include MachineHelpers

  Network = VagrantPlugins::VZ::Network
  Errors  = VagrantPlugins::VZ::Errors

  def gvproxy_pid(data_dir)
    data_dir.join("gvproxy.pid").read.to_i
  end

  # -- which backend -----------------------------------------------------------

  def test_backend_comes_from_the_vagrantfile_until_the_machine_boots
    with_machine(config(network: :nat)) do |driver|
      assert_equal :nat, driver.active_network.name
    end
  end

  def test_the_saved_backend_wins_after_the_vagrantfile_changes
    with_machine(config(network: :nat)) do |driver, data_dir|
      Network.save(data_dir, :gvproxy)
      assert_equal :nat, driver.network.name, "the Vagrantfile now says :nat"
      assert_equal :gvproxy, driver.active_network.name, "but the machine booted with gvproxy"
    end
  end

  def test_an_unknown_saved_backend_is_ignored
    with_machine(config(network: :nat)) do |driver, data_dir|
      data_dir.join(Network::BACKEND_FILE).write("bogus")
      assert_equal :nat, driver.active_network.name
    end
  end

  # -- cleanup when the VM is gone ---------------------------------------------

  # The guest powered off, or `vagrant halt` shut it down, so vfkit has
  # exited. The next state query also stops gvproxy, even if the Vagrantfile
  # has switched to :nat since.
  def test_state_stops_gvproxy_once_vfkit_is_gone
    with_machine(config(network: :nat)) do |driver, data_dir|
      data_dir.join("disk0.img").write("")
      Network.save(data_dir, :gvproxy)
      Network::Gvproxy.new(driver, config).start
      pid = gvproxy_pid(data_dir)

      assert_equal :stopped, driver.state
      sleep 0.2
      refute alive?(pid)
      refute data_dir.join("gvproxy.pid").exist?
    end
  end

  def test_stop_stops_the_saved_backend_not_the_configured_one
    with_machine(config(network: :nat)) do |driver, data_dir|
      Network.save(data_dir, :gvproxy)
      Network::Gvproxy.new(driver, config).start
      pid = gvproxy_pid(data_dir)

      driver.stop
      sleep 0.2
      refute alive?(pid)
    end
  end

  def test_destroy_removes_the_backend_state
    with_machine do |driver, data_dir|
      Network.save(data_dir, :gvproxy)
      VagrantPlugins::VZ::ForwardedPorts.save(data_dir, [{ id: "ssh", host: 2200 }])
      driver.destroy
      refute data_dir.join(Network::BACKEND_FILE).exist?
      refute data_dir.join(VagrantPlugins::VZ::ForwardedPorts::FILE).exist?
    end
  end

  # -- failed starts -------------------------------------------------------------

  # Each of these starts gvproxy first, then fails before or while
  # starting vfkit; gvproxy must not be left behind.

  def test_start_without_a_disk_stops_gvproxy
    with_machine do |driver, data_dir|
      assert_raises(Errors::MachineDiskMissing) { driver.start(config) }
      assert_equal :gvproxy, Network.saved(data_dir)
      refute data_dir.join("gvproxy.pid").exist?
    end
  end

  def test_start_without_vfkit_stops_gvproxy
    with_machine(config(vfkit_path: "/nonexistent/vfkit")) do |driver, data_dir|
      data_dir.join("disk0.img").write("")
      assert_raises(Errors::VfkitNotFound) { driver.start(config(vfkit_path: "/nonexistent/vfkit")) }
      refute data_dir.join("gvproxy.pid").exist?
    end
  end

  def test_start_without_gvproxy_fails_before_vfkit
    cfg = config(gvproxy_path: "/nonexistent/gvproxy")
    with_machine(cfg) do |driver, data_dir|
      data_dir.join("disk0.img").write("")
      assert_raises(Errors::GvproxyNotFound) { driver.start(cfg) }
      refute data_dir.join("vfkit.pid").exist?, "vfkit never started"
    end
  end

  # -- ssh_info ------------------------------------------------------------------

  def test_nat_ssh_info_uses_the_guest_address_through_nc
    with_machine(config(network: :nat)) do |driver, data_dir|
      data_dir.join("ip").write("192.168.64.7")
      info = driver.ssh_info(guest_port: 2022)
      assert_equal "192.168.64.7", info[:host]
      assert_equal 2022, info[:port], "config.ssh.guest_port is used as is"
      assert_equal "/usr/bin/nc %h %p", info[:proxy_command]
    end
  end

  def test_gvproxy_ssh_info_is_nil_before_forwarding
    with_machine do |driver, data_dir|
      Network.save(data_dir, :gvproxy)
      assert_nil driver.ssh_info
    end
  end
end
