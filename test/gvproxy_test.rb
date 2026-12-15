# frozen_string_literal: true

require "json"
require "test_helper"
require_relative "support/machine_helpers"

# The gvproxy backend against a fake gvproxy (test/fixtures/fake-gvproxy):
# starting and stopping it, finding the guest's lease, forwarding ports,
# and each way it can fail.
class GvproxyTest < Minitest::Test
  include MachineHelpers

  Gvproxy = VagrantPlugins::VZ::Network::Gvproxy
  Errors  = VagrantPlugins::VZ::Errors

  # Gives up quickly in the test where gvproxy never opens its sockets.
  class QuickGvproxy < Gvproxy
    START_TIMEOUT = 0.5
  end

  def gvproxy(driver, cfg = config) = Gvproxy.new(driver, cfg)

  # -- locating the binary -------------------------------------------------

  def test_locate_uses_the_configured_path
    assert_equal FAKE_GVPROXY, Gvproxy.locate(FAKE_GVPROXY, path_env: "", known: [])
  end

  def test_locate_looks_a_configured_name_up_on_path
    assert_equal FAKE_GVPROXY, Gvproxy.locate("fake-gvproxy", path_env: File.dirname(FAKE_GVPROXY), known: [])
  end

  def test_locate_falls_back_to_known_paths
    assert_equal FAKE_GVPROXY, Gvproxy.locate(nil, path_env: "", known: ["/nonexistent/gvproxy", FAKE_GVPROXY])
  end

  def test_locate_returns_nil_when_nothing_is_installed
    assert_nil Gvproxy.locate(nil, path_env: "", known: ["/nonexistent/gvproxy"])
    assert_nil Gvproxy.locate("/nonexistent/gvproxy", path_env: "", known: [])
  end

  # -- start and stop --------------------------------------------------------

  def test_start_and_stop
    with_machine do |driver, data_dir|
      net = gvproxy(driver)
      pid = net.start
      assert alive?(pid)
      assert File.socket?(net.vfkit_socket_path)
      assert File.socket?(net.api_socket_path)
      assert_includes data_dir.join("gvproxy.log").read, "-ssh-port -1"

      net.stop
      sleep 0.2
      refute alive?(pid), "stop ends gvproxy"
      refute data_dir.join("gvproxy.pid").exist?
      refute File.exist?(net.vfkit_socket_path)
      refute File.exist?(net.api_socket_path)
    end
  end

  def test_start_replaces_a_gvproxy_left_running
    with_machine do |driver|
      first = gvproxy(driver).start
      second = gvproxy(driver).start
      sleep 0.2
      refute alive?(first)
      assert alive?(second)
    end
  end

  def test_stop_with_nothing_running_is_harmless
    with_machine do |driver|
      gvproxy(driver).stop
      gvproxy(driver).destroy
    end
  end

  def test_stop_leaves_an_unrelated_process_alone
    with_machine do |driver, data_dir|
      other = Process.spawn("sleep", "30")
      data_dir.join("gvproxy.pid").write(other.to_s)
      gvproxy(driver).stop
      assert alive?(other), "a pid file pointing at another process must not kill it"
    ensure
      Process.kill("KILL", other)
      Process.wait(other)
    end
  end

  # -- failures ----------------------------------------------------------------

  def test_missing_binary_says_where_it_looked
    with_machine(config(gvproxy_path: "/nonexistent/gvproxy")) do |driver|
      error = assert_raises(Errors::GvproxyNotFound) { gvproxy(driver, config(gvproxy_path: "/nonexistent/gvproxy")).start }
      assert_includes error.extra_data[:searched], "/nonexistent/gvproxy"
    end
  end

  def test_gvproxy_that_exits_at_once
    with_env("FAKE_GVPROXY_MODE" => "exit") do
      with_machine do |driver, data_dir|
        error = assert_raises(Errors::GvproxyStartFailed) { gvproxy(driver).start }
        assert_includes error.extra_data[:log], "cannot listen"
        refute data_dir.join("gvproxy.pid").exist?
      end
    end
  end

  def test_gvproxy_that_never_opens_its_sockets
    with_env("FAKE_GVPROXY_MODE" => "hang") do
      with_machine do |driver, data_dir|
        net = QuickGvproxy.new(driver, config)
        error = assert_raises(Errors::GvproxyStartFailed) { net.start }
        assert_includes error.extra_data[:log], "did not open its sockets"
        refute data_dir.join("gvproxy.pid").exist?, "the stuck gvproxy is stopped"
      end
    end
  end

  # -- the guest's lease -------------------------------------------------------

  def test_discover_ip_finds_the_lease_for_this_mac
    leases = { "192.168.127.1" => "5a:94:ef:e4:0c:dd", "192.168.127.3" => MAC.upcase }
    with_env("FAKE_GVPROXY_LEASES" => JSON.dump(leases)) do
      with_machine do |driver, data_dir|
        gvproxy(driver).start
        assert_equal "192.168.127.3", driver.discover_ip
        assert_equal "192.168.127.3", data_dir.join("ip").read
      end
    end
  end

  def test_discover_ip_is_nil_until_the_guest_leases_an_address
    with_env("FAKE_GVPROXY_LEASES" => JSON.dump({ "192.168.127.1" => "5a:94:ef:e4:0c:dd" })) do
      with_machine do |driver|
        gvproxy(driver).start
        assert_nil gvproxy(driver).discover_ip
      end
    end
  end

  def test_discover_ip_fails_when_gvproxy_has_stopped
    with_machine do |driver|
      assert_raises(Errors::GvproxyStopped) { gvproxy(driver).discover_ip }
    end
  end

  # -- forwarded ports and ssh_info ------------------------------------------

  def ssh_and_web
    [{ id: "ssh", host_ip: "127.0.0.1", host: 2200, guest: 22, protocol: "tcp" },
     { id: "web", host_ip: nil, host: 8080, guest: 80, protocol: "tcp" }]
  end

  def test_forward_ports_and_ssh_info
    Dir.mktmpdir do |tmp|
      record = File.join(tmp, "exposed")
      leases = JSON.dump({ "192.168.127.3" => MAC })
      with_env("FAKE_GVPROXY_LEASES" => leases, "FAKE_GVPROXY_RECORD" => record) do
        with_machine do |driver, data_dir|
          net = gvproxy(driver)
          net.start
          assert_nil net.ssh_info, "no ssh_info before the ports are forwarded"

          driver.discover_ip
          net.forward_ports(ssh_and_web)
          exposed = File.readlines(record).map { |line| JSON.parse(line) }
          assert_equal [{ "local" => "127.0.0.1:2200", "remote" => "192.168.127.3:22", "protocol" => "tcp" },
                        { "local" => "0.0.0.0:8080", "remote" => "192.168.127.3:80", "protocol" => "tcp" }],
                       exposed
          assert_equal({ host: "127.0.0.1", port: 2200 }, net.ssh_info)
          assert_equal ssh_and_web, VagrantPlugins::VZ::ForwardedPorts.load(data_dir)

          net.stop
          assert_nil net.ssh_info, "no ssh_info once gvproxy is stopped"
          assert_equal ssh_and_web, VagrantPlugins::VZ::ForwardedPorts.load(data_dir),
                       "the ports stay recorded after halt, so they stay reserved"
        end
      end
    end
  end

  def test_forward_port_failure_names_the_port
    leases = JSON.dump({ "192.168.127.3" => MAC })
    with_env("FAKE_GVPROXY_LEASES" => leases, "FAKE_GVPROXY_BUSY" => "8080") do
      with_machine do |driver|
        net = gvproxy(driver)
        net.start
        driver.discover_ip
        error = assert_raises(Errors::ForwardPortFailed) { net.forward_ports(ssh_and_web) }
        assert_equal "0.0.0.0:8080", error.extra_data[:host]
        assert_includes error.extra_data[:reason], "address already in use"
      end
    end
  end

  def test_destroy_forgets_the_ports
    with_machine do |driver, data_dir|
      VagrantPlugins::VZ::ForwardedPorts.save(data_dir, ssh_and_web)
      data_dir.join("gvproxy.log").write("old")
      gvproxy(driver).destroy
      assert_equal [], VagrantPlugins::VZ::ForwardedPorts.load(data_dir)
      refute data_dir.join("gvproxy.log").exist?
    end
  end
end
