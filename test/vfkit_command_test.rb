# frozen_string_literal: true

require "test_helper"
require "vagrant-vz/vfkit_command"

class VfkitCommandTest < Minitest::Test
  Cmd = VagrantPlugins::VZ::VfkitCommand

  def base
    {
      vfkit: "vfkit", cpus: 4, memory: 4096, efi_store: "/nonexistent/efi",
      disks: ["/d/disk0.img", "/d/disk1.img"], mac: "52:54:00:12:34:56",
      rest_socket: "/tmp/x.sock", console_log: "/d/console.log"
    }
  end

  def test_basic_command
    args = Cmd.build(base)
    assert_equal "vfkit", args.first
    assert_includes args.each_cons(2).to_a, ["--cpus", "4"]
    assert_includes args.each_cons(2).to_a, ["--memory", "4096"]
    assert_includes args, "efi,variable-store=/nonexistent/efi,create"
    assert_includes args, "virtio-blk,path=/d/disk1.img"
    assert_includes args, "virtio-net,nat,mac=52:54:00:12:34:56"
    assert_includes args, "unix:///tmp/x.sock"
    refute_includes args, "--gui"
  end

  def test_no_disks_is_an_error
    assert_raises(Cmd::NoBootDisk) { Cmd.build(base.merge(disks: [])) }
  end

  def test_existing_efi_store_is_not_recreated
    args = Cmd.build(base.merge(efi_store: __FILE__))
    assert_includes args, "efi,variable-store=#{__FILE__}"
  end

  def test_shares_rosetta_and_gui
    args = Cmd.build(base.merge(shares: [{ tag: "t1", path: "/src" }], rosetta: "rosetta", gui: true,
                                extra_args: ["--log-level", "debug"]))
    assert_includes args, "virtio-fs,sharedDir=/src,mountTag=t1"
    assert_includes args, "rosetta,mountTag=rosetta,install"
    assert_includes args, "--gui"
    assert_equal ["--log-level", "debug"], args.last(2)
  end

  def test_rosetta_without_install
    args = Cmd.build(base.merge(rosetta: "rosetta", rosetta_install: false))
    assert_includes args, "rosetta,mountTag=rosetta"
    refute_includes args, "rosetta,mountTag=rosetta,install"
  end

  def test_no_rosetta_device_by_default
    refute(Cmd.build(base).any? { |arg| arg.start_with?("rosetta") })
  end

  def test_custom_net_device
    args = Cmd.build(base.merge(net_device: "virtio-net,unixSocketPath=/tmp/gv.sock,mac=52:54:00:12:34:56"))
    assert_includes args, "virtio-net,unixSocketPath=/tmp/gv.sock,mac=52:54:00:12:34:56"
    refute_includes args, "virtio-net,nat,mac=52:54:00:12:34:56"
  end

  def test_private_nics_follow_the_main_one
    nics = [{ socket: "/tmp/v0.sock", mac: "52:54:00:00:00:01" }, { socket: "/tmp/v1.sock", mac: "52:54:00:00:00:02" }]
    args = Cmd.build(base.merge(private_nics: nics))
    assert_equal ["virtio-net,nat,mac=52:54:00:12:34:56",
                  "virtio-net,unixSocketPath=/tmp/v0.sock,mac=52:54:00:00:00:01",
                  "virtio-net,unixSocketPath=/tmp/v1.sock,mac=52:54:00:00:00:02"], args.grep(/\Avirtio-net/)
  end

  def test_rejects_comma_paths
    assert_raises(ArgumentError) { Cmd.build(base.merge(disks: ["/a,b.img"])) }
  end

  def test_mount_tag_is_short_and_stable
    tag = Cmd.mount_tag("/vagrant")
    assert_equal tag, Cmd.mount_tag("/vagrant")
    assert_operator tag.bytesize, :<=, 36
  end
end
