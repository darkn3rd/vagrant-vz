# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "vagrant-vz/disk_image"

class DiskImageTest < Minitest::Test
  Disk = VagrantPlugins::VZ::DiskImage

  def with_file(bytes)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "img")
      File.binwrite(path, bytes)
      yield path, dir
    end
  end

  def test_detects_qcow2
    with_file("QFI\xFB\x00\x00\x00\x03".b + "\x00".b * 120) { |p| assert_equal "qcow2", Disk.detect_format(p) }
  end

  def test_detects_vdi_at_offset
    with_file("\x00".b * 64 + "\x7F\x10\xDA\xBE".b + "\x00".b * 60) { |p| assert_equal "vdi", Disk.detect_format(p) }
  end

  def test_unknown_is_raw
    with_file("\x00".b * 512) { |p| assert_equal "raw", Disk.detect_format(p) }
  end

  def test_import_raw_clones
    with_file("\x00".b * 4096) do |src, dir|
      dest = File.join(dir, "out.img")
      assert_equal "raw", Disk.import(src, dest)
      assert_equal 4096, File.size(dest)
    end
  end

  def test_grow_never_shrinks
    with_file("") do |path|
      File.truncate(path, 2 * 1024**3)
      assert_equal :smaller, Disk.grow(path, 1)
      assert_equal :unchanged, Disk.grow(path, 2)
      assert_equal :grown, Disk.grow(path, 3)
      assert_equal 3 * 1024**3, File.size(path)
    end
  end

  def test_box_disks_prefers_metadata
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "box.img"), "")
      disks = Disk.box_disks(dir, { "disks" => [{ "path" => "box_0.img" }, { "path" => "box_1.img" }] })
      assert_equal %w[box_0.img box_1.img], disks.map { |d| d.basename.to_s }
      assert_equal %w[box.img], Disk.box_disks(dir, {}).map { |d| d.basename.to_s }
    end
  end
end
