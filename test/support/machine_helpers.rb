# frozen_string_literal: true

require "fileutils"
require "pathname"
require "tmpdir"
require "vagrant-vz/errors"
require "vagrant-vz/driver"

# A throwaway machine (data dir, provider config, driver) for tests that
# drive the network backends and the driver without Vagrant or a VM.
module MachineHelpers
  FAKE_VMNET_HELPER = File.expand_path("../fixtures/fake-vmnet-helper", __dir__)
  FAKE_GVPROXY = File.expand_path("../fixtures/fake-gvproxy", __dir__)
  MAC = "52:54:00:aa:bb:cc"

  ProviderConfig = Struct.new(:network, :gvproxy_path, :vmnet_helper_path, :vfkit_path, :cpus, :memory, :rosetta,
                              :rosetta_install, :gui, :extra_args, keyword_init: true)
  Machine = Struct.new(:data_dir, :provider_config)

  def config(**overrides)
    ProviderConfig.new(network: :gvproxy, gvproxy_path: FAKE_GVPROXY,
                       vmnet_helper_path: FAKE_VMNET_HELPER, vfkit_path: "vfkit", cpus: 1, memory: 512,
                       rosetta: false, rosetta_install: true, gui: false, extra_args: [],
                       **overrides)
  end

  # Yields a driver for a machine in a fresh data dir with a MAC address,
  # and stops anything the test left running.
  def with_machine(cfg = config)
    Dir.mktmpdir("vz-test") do |dir|
      data_dir = Pathname.new(dir)
      data_dir.join("mac").write(MAC)
      driver = VagrantPlugins::VZ::Driver.new(Machine.new(data_dir, cfg))
      begin
        yield driver, data_dir
      ensure
        VagrantPlugins::VZ::Network::Gvproxy.new(driver, cfg).stop
        VagrantPlugins::VZ::VmnetHelper.started(data_dir).each(&:stop)
      end
    end
  end

  # Sets the fake gvproxy's environment for the block.
  def with_env(vars)
    saved = vars.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    vars.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| ENV[key] = value }
  end

  def alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end
end
