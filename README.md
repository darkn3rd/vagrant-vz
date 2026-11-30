# vagrant-vz

A [Vagrant](https://www.vagrantup.com/) provider for Apple's
Virtualization.framework (VZ) on macOS, built on
[vfkit](https://github.com/crc-org/vfkit).

Each machine is a vfkit process that boots a raw disk image with EFI, joins
macOS's built-in NAT network, and is reached over SSH at the address the
macOS DHCP server gave it. Host folders are shared with virtio-fs.

## Requirements

- macOS 13 or later (EFI boot of Linux guests needs it)
- Vagrant 2.3 or later
- vfkit: `brew install vfkit`
- qemu-img, only to use boxes whose disks are not raw (for example `libvirt`
  boxes): `brew install qemu`

## Install

From a checkout:

```bash
gem build vagrant-vz.gemspec
vagrant plugin install ./vagrant-vz-0.1.0.gem
```

## Usage

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/ubuntu-26.04"

  config.vm.provider :vz do |vz|
    vz.cpus      = 4
    vz.memory    = 4096   # MiB
    vz.disk_size = 40     # GiB, grows the boot disk before boot
  end
end
```

```bash
vagrant up --provider vz
vagrant ssh
vagrant halt
vagrant destroy
```

Supported commands: `up`, `halt`, `reload`, `destroy`, `ssh`, `ssh-config`,
`provision`, `status`.

## Boxes

The provider accepts two box formats, preferring the first:

- **`vz`**: a raw `box.img` plus `metadata.json`. See
  [example_box/README.md](example_box/README.md).
- **`libvirt`**: existing arm64 (or x86_64 on Intel Macs) libvirt boxes. Their
  qcow2 disks are converted to raw with qemu-img on the first `vagrant up`.
  The guest must be able to boot with EFI and bring up DHCP on a virtio-net
  interface, which most cloud-image based boxes do.

Raw disks are copied with an APFS clone (`cp -c`), and converted disks are
written sparse, so a new machine takes almost no extra space until the guest
writes to it.

## Configuration

| Option          | Default      | Description                                                         |
|-----------------|--------------|---------------------------------------------------------------------|
| `cpus`          | `2`          | Virtual CPUs                                                        |
| `memory`        | `2048`       | Memory in MiB                                                       |
| `disk_size`     | `nil`        | Grow the boot disk to this many GiB before boot; never shrinks      |
| `gui`           | `false`      | Open a vfkit window with a display, keyboard and pointer            |
| `rosetta`       | `false`      | `true` or a mount tag: share Rosetta with the guest (Apple Silicon) |
| `mac_address`   | generated    | MAC address of the NAT interface                                    |
| `ip_timeout`    | `180`        | Seconds to wait for the guest to get an address and accept SSH      |
| `vfkit_path`    | `"vfkit"`    | vfkit binary                                                        |
| `qemu_img_path` | `"qemu-img"` | qemu-img binary                                                     |
| `extra_args`    | `[]`         | Extra arguments appended to the vfkit command line                  |

`disk_size` only grows the image. The guest has to grow its partition and
filesystem, which cloud-init's `growpart` does on boot in most cloud images.

## Networking

Machines use vfkit's NAT device (`virtio-net,nat`) on the `192.168.64.0/24`
network that macOS manages. The provider collects candidate addresses for the
guest's MAC from the ARP table and `/var/db/dhcpd_leases`, and uses the first
one that accepts connections on the SSH port. (Guests often hold two leases: an
early one from the firmware or initramfs, and the one the booted OS asked for,
which DHCP clients such as systemd-networkd record under a DUID rather than the
MAC.) Services in the guest can be used directly at `<guest-ip>:<port>`.

macOS Local Network privacy blocks connections to the guest from programs that
are not Apple-signed, and that includes Vagrant's bundled Ruby. To get around
this, SSH connections go through `/usr/bin/nc` as a proxy command, which is
exempt. Setting `config.ssh.proxy_command` overrides it.

Not supported yet: `forwarded_port`, `private_network` and `public_network`.

## Synced folders

`virtiofs` is the default synced folder type for this provider. The devices
are attached when vfkit starts, and the folders are mounted with
`mount -t virtiofs` once SSH is up. Other types still work, for example:

```ruby
config.vm.synced_folder ".", "/vagrant", type: "rsync"
```

In the guest, files in a virtiofs share show up as owned by the user reading
them, so the `vagrant` user can read and write the project directory.

## Machine files

Everything about a machine lives in `.vagrant/machines/<name>/vz/`:

| File                 | Contents                                  |
|----------------------|-------------------------------------------|
| `disk0.img`, ...     | Raw disks; `disk0.img` boots              |
| `efi-variable-store` | EFI NVRAM                                 |
| `mac`                | MAC address of the NAT interface          |
| `vfkit.pid`          | pid of the running vfkit process          |
| `vfkit.log`          | vfkit output; look here when boot fails   |
| `console.log`        | Guest serial console                      |

vfkit's REST API socket, used to query and stop the VM, is in the per-user
temp directory because unix socket paths are limited to 104 bytes.

## Development

```bash
ruby -Ilib -Itest -e 'Dir["test/*_test.rb"].each { |f| require_relative f }'
```

The unit tests cover the parts that do not need Vagrant: DHCP lease parsing,
disk format detection and conversion, and the vfkit command line.

## License

MIT. See [LICENSE](LICENSE).
