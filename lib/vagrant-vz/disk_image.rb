# frozen_string_literal: true

require "fileutils"
require "open3"
require "pathname"

module VagrantPlugins
  module VZ
    # Box disk discovery and conversion. Virtualization.framework boots raw
    # images, so anything else (qcow2 from libvirt boxes, vmdk, ...) is
    # converted with qemu-img. Raw images are cloned with APFS copy-on-write,
    # which is instant and takes no extra space until the guest writes.
    module DiskImage
      class Error < StandardError; end

      SIGNATURES = [
        [0, "QFI\xFB".b, "qcow2"],
        [0, "KDMV".b, "vmdk"],
        [0, "vhdxfile".b, "vhdx"],
        [0, "conectix".b, "vpc"],
        [64, "\x7F\x10\xDA\xBE".b, "vdi"]
      ].freeze

      module_function

      # Disks listed in a box's metadata.json, falling back to the
      # conventional single-disk names. The first disk is the boot disk.
      def box_disks(box_dir, metadata)
        box_dir = Pathname.new(box_dir)
        listed = Array(metadata && metadata["disks"]).filter_map do |disk|
          path = disk.is_a?(Hash) ? disk["path"] : disk
          box_dir.join(path) if path
        end
        return listed unless listed.empty?

        %w[box.img disk.img].map { |name| box_dir.join(name) }.select(&:file?).first(1)
      end

      def detect_format(path)
        header = File.binread(path.to_s, 128) || "".b
        SIGNATURES.each do |offset, magic, format|
          return format if header.byteslice(offset, magic.bytesize) == magic
        end
        "raw"
      end

      def import(src, dest, qemu_img: "qemu-img")
        src = src.to_s
        dest = dest.to_s
        raise Error, "box disk not found: #{src}" unless File.file?(src)

        FileUtils.rm_f(dest)
        format = detect_format(src)
        if format == "raw"
          clone(src, dest)
        else
          run!(qemu_img, "convert", "-f", format, "-O", "raw", src, dest)
        end
        format
      rescue Error
        FileUtils.rm_f(dest)
        raise
      end

      # `cp -c` asks for an APFS clone; plain copy is the fallback for
      # volumes that cannot clone (e.g. box and project on different disks).
      def clone(src, dest)
        _out, _err, status = Open3.capture3("/bin/cp", "-c", src, dest)
        FileUtils.cp(src, dest) unless status.success?
      end

      # Grows a raw image to `gib` GiB. Returns :grown, :unchanged or
      # :smaller (the image is never shrunk).
      def grow(path, gib)
        wanted = gib * 1024**3
        current = File.size(path.to_s)
        return :unchanged if wanted == current
        return :smaller if wanted < current

        File.truncate(path.to_s, wanted)
        :grown
      end

      def run!(*cmd)
        out, err, status = Open3.capture3(*cmd)
        return out if status.success?

        raise Error, "#{cmd.join(" ")} failed: #{err.strip.empty? ? out.strip : err.strip}"
      rescue Errno::ENOENT
        raise Error, "#{cmd.first} not found"
      end
    end
  end
end
