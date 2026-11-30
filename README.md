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

```bash
vagrant plugin install vagrant-vz
```

From a checkout, build the gem and install that instead:

```bash
make install
```

Then check that this Mac is ready:

```bash
scripts/doctor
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

## Troubleshooting

Start with the doctor:

```bash
scripts/doctor
```

It checks everything the provider needs and changes nothing. It prints ✓, ⚠ or ✗ for
each item, then a **To fix** list with the commands to run, and exits 1 if anything
failed; warnings don't fail it. `NO_COLOR=1` turns off colour, and `VFKIT=/path/to/vfkit`
checks a vfkit other than the one on `PATH`.

| Section | Checks |
| --- | --- |
| Platform | macOS 13 or later, hardware virtualization |
| vfkit | Installed, and signed with the virtualization entitlement |
| Vagrant and the plugin | Vagrant 2.3 or later; `vagrant-vz` installed, and whether it matches the checkout's version |
| Tools the provider uses | `qemu-img`; the macOS `nc`, `arp`, `ssh` and `cp`; the DHCP lease file |
| Boxes | Downloaded `vz` and `libvirt` boxes for this Mac's architecture |
| Running VMs | Each vfkit process the provider started, and its project; flags VMs Vagrant isn't tracking, or whose project folder is gone, with the `kill` command to stop them |

When a VM fails to start, look at `vfkit.log` and `console.log` in its machine folder
(see [Machine files](#machine-files)).

## Development

| Make | mise | What it does |
| --- | --- | --- |
| `make test` | `mise run test` | Run the unit tests |
| `make build` | `mise run build` | Build `pkg/vagrant-vz-<version>.gem` |
| `make install` | `mise run install` | Build the gem and install it into Vagrant |
| `make uninstall` | `mise run uninstall` | Remove the plugin from Vagrant |
| `make doctor` | `mise run doctor` | Run `scripts/doctor` |
| `make clean` | `mise run clean` | Delete `pkg/` |

`mise run deps` installs Vagrant, vfkit and QEMU if they're missing, and
`mise run versions` prints the versions in use.

The unit tests cover the parts that do not need Vagrant: DHCP lease parsing,
disk format detection and conversion, and the vfkit command line.

## Releasing

The version lives in `lib/vagrant-vz/version.rb`. To release:

1. Bump `VERSION`, commit, and push.
2. Check that the release can go ahead:

   ```bash
   make check-release
   ```

   It fails if there are uncommitted, untracked or unpushed changes, if the tag already
   exists, or if the version is already on RubyGems.

3. Release:

   ```bash
   make release
   ```

   This runs `check-release` and `test`, then:

   | Make | What it does |
   | --- | --- |
   | `make publish` | `gem push` to RubyGems; asks for your MFA code |
   | `make tag` | Creates the annotated `v<version>` tag and pushes it |
   | `make github-release` | Creates the GitHub release with the gem attached and generated notes |

   Each step can also be run on its own, or with `mise run`.

Publishing needs a RubyGems API key with the **Push rubygem** scope in
`~/.gem/credentials`, and `gh` signed in to GitHub. A pushed version can't be replaced,
only yanked, so a fix needs a new version.

## License

MIT. See [LICENSE](LICENSE).
