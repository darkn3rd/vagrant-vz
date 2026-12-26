# vagrant-vz

A [Vagrant](https://www.vagrantup.com/) provider for Apple's
Virtualization.framework (VZ) on macOS, built on
[vfkit](https://github.com/crc-org/vfkit).

Each machine is a vfkit process that boots a raw disk image with EFI. By
default it joins macOS's built-in NAT network and is reached over SSH at the
address the macOS DHCP server gave it; with `vz.network = :gvproxy` it uses
gvproxy's user-space network instead and is reached through forwarded ports,
as with VirtualBox. Machines can also share a private network with fixed
addresses. Host folders are shared with virtio-fs.

## Requirements

- macOS 13 or later (EFI boot of Linux guests needs it)
- Vagrant 2.3 or later
- vfkit: `brew install vfkit`
- qemu-img, only to use boxes whose disks are not raw (for example `libvirt`
  boxes): `brew install qemu`
- gvproxy, only for `vz.network = :gvproxy`: it comes with Podman,
  `brew install podman` (see [gvproxy](#gvproxy))
- vmnet-helper and macOS 26 or later, only for `private_network` (see
  [Private networks](#private-networks))

Both Apple Silicon and Intel Macs are supported. A box must match the Mac's
architecture (arm64 or amd64), and `vz.rosetta` is rejected on Intel.

Tested on:

| Mac | macOS | vfkit | Vagrant (its Ruby) | vagrant-vz | What was run |
| --- | --- | --- | --- | --- | --- |
| Apple Silicon | 26.7.3 | 0.6.4 | 2.4.9 (3.3.8) | 0.1.1 | `make smoke-libvirt` and `make smoke-raw` pass with the arm64 `hako/ubuntu-26.04` box; `make smoke-network` passes with `hako/ubuntu-26.04-docker` and gvproxy 0.9.0 |
| Intel | 26.6.2 | 0.6.4 | 2.4.9 (not recorded) | 0.1.1 | `make smoke-libvirt` and `make smoke-raw` pass with the amd64 `hako/ubuntu-26.04` box; before `vz.network`, so `make smoke-network` has not been run |

macOS 13 is the documented minimum, but only the versions in this table have been
run. Add a row when you test another Mac. Vagrant runs plugins on the Ruby it
bundles, which `/opt/vagrant/embedded/bin/ruby -v` shows; it matters because
some bugs are in that Ruby rather than in Vagrant or the plugin.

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

[example_vagrantfile/Vagrantfile](example_vagrantfile/Vagrantfile) lists every
option with its default and a comment on what it does; copy the lines you need.

## Boxes

The provider accepts two box formats, preferring the first:

- **`vz`**: a raw `box.img` plus `metadata.json`. See
  [example_box/README.md](example_box/README.md).
- **`libvirt`**: existing arm64 (or x86_64 on Intel Macs) libvirt boxes. Their
  qcow2 disks are converted to raw with qemu-img on the first `vagrant up`.
  The guest must be able to boot with EFI and bring up DHCP on a virtio-net
  interface, which most cloud-image based boxes do.

A box has to be built for this Mac's architecture, because Virtualization.framework
only runs guests of the host's own. If a box's `metadata.json` names the other
one (`arm64` on an Intel Mac, or `amd64` on Apple Silicon), `vagrant up` stops
with an error before it imports anything.

Raw disks are copied with an APFS clone (`cp -c`), and converted disks are
written sparse, so a new machine takes almost no extra space until the guest
writes to it.

## Configuration

| Option            | Default      | Description                                                              |
|-------------------|--------------|--------------------------------------------------------------------------|
| `cpus`            | `2`          | Virtual CPUs                                                             |
| `memory`          | `2048`       | Memory in MiB                                                            |
| `disk_size`       | `nil`        | Grow the boot disk to this many GiB before boot; never shrinks           |
| `gui`             | `false`      | Open a vfkit window with a display, keyboard and pointer                 |
| `network`         | `:nat`       | `:nat` (Apple's NAT) or `:gvproxy`; see [Networking](#networking)        |
| `gvproxy_path`    | `nil`        | gvproxy binary for `:gvproxy`; `nil` searches PATH and Podman's install  |
| `vmnet_helper_path` | `nil`      | vmnet-helper binary for `private_network`; `nil` looks where Homebrew and its installer put it |
| `mac_address`     | generated    | MAC address of the network interface                                     |
| `ip_timeout`      | `180`        | Seconds to wait for the guest to get an address                          |
| `rosetta`         | `false`      | `true` or a mount tag: share Rosetta with the guest (Apple Silicon); see [Rosetta](#rosetta) |
| `rosetta_install` | `true`       | With `rosetta` on, let macOS offer to install Rosetta if it's missing    |
| `vfkit_path`      | `"vfkit"`    | vfkit binary                                                             |
| `qemu_img_path`   | `"qemu-img"` | qemu-img binary                                                          |
| `extra_args`      | `[]`         | Extra arguments appended to the vfkit command line                       |

`disk_size` only grows the image. The guest has to grow its partition and
filesystem, which cloud-init's `growpart` does on boot in most cloud images.

## Networking

Each machine has a virtual network card (virtio-net) for SSH and the internet,
plus one for each [private network](#private-networks). What the first is
plugged into is chosen with `vz.network`:

| | `:nat` (default) | `:gvproxy` |
| --- | --- | --- |
| What runs the network | macOS itself, through Virtualization.framework | a `gvproxy` process per machine, started by the plugin |
| Guest subnet | `192.168.64.0/24` (set by macOS) | `192.168.127.0/24`, private to the machine |
| Guest address | from macOS's DHCP server (`bootpd`) | from gvproxy's DHCP server, usually `192.168.127.3` |
| Gateway and DNS | `192.168.64.1`, the Mac's `bridge100` interface | `192.168.127.1`, inside gvproxy |
| Host reaches the guest | directly at its address, every port | only through forwarded ports on the host |
| Vagrant's SSH | `<guest-ip>:22` through `/usr/bin/nc` | `127.0.0.1:2222` (or the next free port) |
| `forwarded_port` | ignored (use `<guest-ip>:<port>`) | supported, with collision detection |
| Guest reaches another machine (without a private network) | no; macOS isolates the VMs on its NAT | through the host: `192.168.127.254:<the other machine's forwarded port>` |
| Guest reaches services on the host | `192.168.64.1:<port>` | `192.168.127.254:<port>` (`host.containers.internal`), the host's own `127.0.0.1` |
| Needs macOS Local Network permission | yes, for the terminal app | no |
| Needs root or special entitlements | no | no |
| Extra software | none | gvproxy (`brew install podman`) |

Neither one needs root. Before macOS 26, using vmnet.framework directly, as
QEMU does, needs root or an entitlement Apple only grants on request, which is
why tools such as socket_vmnet run a privileged helper. vfkit doesn't use
vmnet directly: it asks Virtualization.framework for a NAT attachment, and the
framework's own Apple-signed service sets up the network. vfkit only needs the
`com.apple.security.virtualization` entitlement, which any signed binary can
have. gvproxy needs no privileges at all, since it is an ordinary program
that makes ordinary connections on the guest's behalf.

### Apple's NAT (`:nat`)

The default. macOS runs a small network for VMs: the Mac is `192.168.64.1` on
its `bridge100` interface, its DHCP server (`bootpd`) hands out addresses and
records them in `/var/db/dhcpd_leases`, and traffic out to the internet is NAT'd
through the Mac's own connection. The Mac reaches the guest directly, so every
port the guest listens on is available at `<guest-ip>:<port>` with no
forwarding.

To find the guest, the plugin collects candidate addresses for its MAC from
the ARP table and `/var/db/dhcpd_leases`, and uses the first one that accepts
connections on the SSH port. (Guests often hold two leases: an early one from
the firmware or initramfs, and the one the booted OS asked for, which DHCP
clients such as systemd-networkd record under a DUID rather than the MAC.)

macOS treats `192.168.64.0/24` as a local network, and its Local Network
privacy setting blocks programs that are not Apple-signed from connecting to
it, Vagrant's bundled Ruby included. So SSH goes through `/usr/bin/nc` as a
proxy command; setting `config.ssh.proxy_command` overrides it. The terminal
app you run Vagrant from can need the permission too. If `vagrant up` boots the
VM and then fails with "No address for the VM ... accepted SSH connections",
and `nc -vz <guest-ip> 22` in that same terminal says "No route to host", allow
the app under System Settings, Privacy & Security, Local Network, then quit and
reopen it. On an Intel Mac running macOS 26.6.2, `nc` itself failed this way
from iTerm2.

macOS marks each VM's port on `bridge100` as private, so **VMs on Apple's NAT
can't reach each other**, only the Mac and the internet. For machines that
need to talk to each other, add a [private network](#private-networks), or use
`:gvproxy` and forwarded ports (below).

### gvproxy

`vz.network = :gvproxy` plugs the network card into
[gvproxy](https://github.com/containers/gvisor-tap-vsock), the user-space
network stack Podman uses on macOS. The plugin starts one gvproxy per machine,
next to its vfkit process, and vfkit passes the guest's Ethernet frames to it
over a unix socket. gvproxy plays every part of a small private network:

- `192.168.127.1` is the gateway, DHCP server and DNS server. The guest
  usually gets `192.168.127.3`.
- When the guest connects out, gvproxy makes the same connection from the
  Mac as an ordinary program, so it follows the Mac's DNS, VPN and proxy
  settings, and needs no Local Network permission.
- `192.168.127.254` (`host.containers.internal`) reaches the Mac's own
  `127.0.0.1`, so the guest can use services that only listen on the Mac's
  loopback.

Nothing outside reaches the guest unless a port is forwarded, as with
VirtualBox's NAT. Vagrant's SSH port is one: it forwards `127.0.0.1:2222` to
the guest's port 22 (`config.ssh.guest_port` if set). Add others with
`forwarded_port`:

```ruby
config.vm.provider :vz do |vz|
  vz.network = :gvproxy
end
config.vm.network "forwarded_port", guest: 80, host: 8080
config.vm.network "forwarded_port", guest: 5432, host: 5432, host_ip: "127.0.0.1"
```

Ports are forwarded once the guest has its address. Before boot, Vagrant
checks each host port; one that's taken stops `vagrant up`, unless it has
`auto_correct: true` (SSH's always does), in which case it moves to a free port
in `config.vm.usable_port_range` (2200 to 2250 by default). A machine keeps its
ports across `halt` and `up`, and while it's halted other machines won't take
them. Without `host_ip`, a port is forwarded on every interface of the Mac,
as with other providers.

In a multi-machine Vagrantfile each machine has its own gvproxy and its own
`192.168.127.0/24`, isolated from the others, and each gets its own SSH port
(2222, then 2200, 2201 and so on). Machines reach each other through the Mac:
from one guest, `192.168.127.254:<port>` is the Mac's loopback, where the other
machine's forwarded ports are.

```ruby
config.vm.define "db" do |db|
  db.vm.network "forwarded_port", guest: 5432, host: 15432, host_ip: "127.0.0.1"
end
config.vm.define "app" do |app|
  # in the app guest: postgres://192.168.127.254:15432
end
```

gvproxy isn't usually on PATH: Podman keeps it in a libexec directory. The
plugin looks on PATH, then at `/opt/homebrew/opt/podman/libexec/podman/gvproxy`
and `/usr/local/opt/podman/libexec/podman/gvproxy` (Homebrew's podman) and
`/opt/podman/bin/gvproxy` (the podman.io installer). `brew install podman`
is enough; Podman itself doesn't need to be set up or running. Set
`vz.gvproxy_path` to use another gvproxy, such as `gvproxy-darwin` from the
[gvisor-tap-vsock releases](https://github.com/containers/gvisor-tap-vsock/releases).
`scripts/doctor` shows which one it finds.

The network a machine booted with is saved with it, so `vagrant halt` and
`vagrant destroy` stop the right gvproxy even if `vz.network` has changed since.
gvproxy also stops when its VM does, including when the guest powers itself
off, the next time Vagrant looks at the machine.

### Private networks

Give machines a `private_network` with a fixed address to put them on a subnet
together:

```ruby
config.vm.define "web" do |web|
  web.vm.network "private_network", ip: "192.168.56.11"
end
config.vm.define "db" do |db|
  db.vm.network "private_network", ip: "192.168.56.12"
end
```

Every machine that names the same subnet can reach the others, and so can the
Mac, which takes the first address (`192.168.56.1`). This works across
projects, and with either `vz.network`. Each private network is an extra
network card with no route to the internet; the first card still provides that,
and SSH.

It needs [vmnet-helper](https://github.com/nirs/vmnet-helper), which runs
without root on macOS 26:

```bash
brew tap nirs/vmnet-helper
brew trust nirs/vmnet-helper
brew install vmnet-helper
```

The plugin starts one vmnet-helper per private network of each machine, and
stops it with the machine. macOS creates the network with the first and removes
it with the last.

- The netmask is `255.255.255.0` unless `netmask:` says otherwise. Addresses
  must be in a private range (`10.0.0.0/8`, `172.16.0.0/12` or
  `192.168.0.0/16`), and not in `192.168.64.0/24` or `192.168.127.0/24`, which
  the first card uses.
- `auto_config: false` attaches the card but leaves its address to you.
- `type: "dhcp"`, IPv6 addresses and `public_network` aren't supported, and get
  a warning.
- VirtualBox also uses `192.168.56.0/24` for its private networks. Don't run
  machines from both on the same subnet at once.
- If the Mac can't reach a machine's private address but the machines reach each
  other, allow your terminal app under System Settings, Privacy & Security,
  Local Network.

## Rosetta

On Apple Silicon, Rosetta can run x86_64 Linux programs in an arm64 guest,
much faster than emulation. It's off by default. Turn it on with:

```ruby
config.vm.provider :vz do |vz|
  vz.rosetta = true
end
```

This shares Rosetta's Linux runtime with the guest as a virtio-fs device
tagged `rosetta`. If Rosetta isn't installed on the Mac yet, macOS offers to
install it when the VM starts (`vz.rosetta_install = false` makes the start
fail instead). The guest then has to mount the share and register it with the
kernel's binfmt_misc, so that x86_64 programs run through it:

```bash
sudo mkdir -p /mnt/rosetta
sudo mount -t virtiofs rosetta /mnt/rosetta
echo ':rosetta:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00:\xff\xff\xff\xff\xff\xfe\xfe\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/mnt/rosetta/rosetta:OCF' |
  sudo tee /proc/sys/fs/binfmt_misc/register
```

The `F` flag keeps it working inside containers, so
`docker run --platform linux/amd64` uses Rosetta too. Boxes built for this,
such as `hako/ubuntu-26.04-docker`, do it at boot and turn `vz.rosetta` on in
their own Vagrantfile. Rosetta isn't available on Intel Macs, where
`vz.rosetta` is rejected.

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
| `mac`                | MAC address of the network interface      |
| `ip`                 | Guest address for the current boot        |
| `network`            | Network backend the machine booted with   |
| `vfkit.pid`          | pid of the running vfkit process          |
| `vfkit.log`          | vfkit output; look here when boot fails   |
| `console.log`        | Guest serial console                      |
| `gvproxy.pid`        | pid of the machine's gvproxy (`:gvproxy`) |
| `gvproxy.log`        | gvproxy output (`:gvproxy`)               |
| `vmnet0.pid`, `vmnet0.log`, ... | pid and output of the vmnet-helper for each private network |
| `forwarded_ports.json` | Host ports forwarded last boot (`:gvproxy`); kept while halted |

vfkit's REST API socket, used to query and stop the VM, and the sockets of
gvproxy and vmnet-helper are in the per-user temp directory because unix socket paths are
limited to 104 bytes.

## Troubleshooting

Start with the doctor:

```bash
scripts/doctor
```

It checks everything the provider needs and changes nothing. It prints ✓, ⚠ or ✗ for
each item, then a **To fix** list with the commands to run, and exits 1 if anything
failed; warnings don't fail it. `NO_COLOR=1` turns off colour, `VFKIT=/path/to/vfkit`
checks a vfkit other than the one on `PATH`, and `GVPROXY=/path/to/gvproxy` checks a
specific gvproxy.

| Section | Checks |
| --- | --- |
| Platform | macOS 13 or later, hardware virtualization |
| vfkit | Installed, and signed with the virtualization entitlement |
| Vagrant and the plugin | Vagrant 2.3 or later; `vagrant-vz` installed, and whether it matches the checkout's version |
| Tools the provider uses | `qemu-img`; the macOS `nc`, `arp`, `ssh` and `cp`; the DHCP lease file |
| gvproxy | Optional: found where the provider looks for it, else a warning (only `vz.network = :gvproxy` needs it) |
| vmnet-helper | Optional: found where the provider looks for it, else a warning (only `private_network` needs it) |
| Boxes | Downloaded `vz` and `libvirt` boxes for this Mac's architecture |
| Running VMs | Each vfkit process the provider started, and its project; flags VMs Vagrant isn't tracking, or whose project folder is gone, with the `kill` command to stop them |

When a VM fails to start, look at `vfkit.log` and `console.log` in its machine folder
(see [Machine files](#machine-files)).

## Development

| Make | mise | What it does |
| --- | --- | --- |
| `make test` | `mise run test` | Run the unit tests |
| `make smoke-libvirt` | `mise run smoke-libvirt` | Boot a libvirt box with the installed plugin |
| `make smoke-raw` | `mise run smoke-raw` | Boot a native `vz` box with the installed plugin |
| `make smoke-network` | `mise run smoke-network` | Boot two machines with gvproxy, then with Apple's NAT, using this checkout |
| `make build` | `mise run build` | Build `pkg/vagrant-vz-<version>.gem` |
| `make install` | `mise run install` | Build the gem and install it into Vagrant |
| `make uninstall` | `mise run uninstall` | Remove the plugin from Vagrant |
| `make doctor` | `mise run doctor` | Run `scripts/doctor` |
| `make clean` | `mise run clean` | Delete `pkg/` |

`mise run deps` installs Vagrant, vfkit and QEMU if they're missing, and
`mise run versions` prints the versions in use.

The unit tests run on plain Ruby, without Vagrant or a VM. They cover DHCP
lease parsing, disk format detection and conversion, the vfkit command line,
forwarded ports, and the network backends and the driver's lifecycle: gvproxy
against a fake gvproxy (`test/fixtures/fake-gvproxy`) that opens the same
sockets and answers the same API calls, including each way starting it can
fail, private networks against a fake vmnet-helper, and what the driver cleans up when the VM stops or fails to start.

The two smoke tests boot a real VM, one for each way the plugin imports a
disk. `make smoke-libvirt` boots a libvirt-format box, whose qcow2 disk is
converted to raw. `make smoke-raw` builds a native `vz` box from that same
disk and boots it, which clones the raw disk. Each one checks SSH, the guest's
architecture, that a file written to the virtiofs share appears on the host,
and that halt, a second boot and destroy work and leave no vfkit process
behind. They test the installed plugin, so run `make install` first, and run
them from a terminal app that is allowed under Local Network in System Settings
(see [Networking](#networking)). They use `hako/ubuntu-26.04`
unless you set `BOX` and `BOX_URL` to another libvirt box with a build for
your Mac's architecture.

`make smoke-network` checks networking end to end. It builds the gem from
the checkout and installs it into a throwaway `VAGRANT_HOME`, so it doesn't
touch your own plugins, and uses a `vz` box you already have
(`hako/ubuntu-26.04-docker` unless `BOX` says otherwise), so it needs no
internet. With gvproxy it boots two machines and checks their separate SSH
ports, a forwarded port from the host and from the other machine, that a
taken host port stops `vagrant up`, that a machine keeps its SSH port across
halt and up, and that halting stops gvproxy, even after `vz.network` changes.
Then it boots them on Apple's NAT and checks SSH and the forwarded-port
warning. Both times it checks that the machines and the Mac reach each other
on a private network, which needs vmnet-helper. Run it from a terminal app allowed under Local Network.

## Releasing

The version lives in `lib/vagrant-vz/version.rb`. To release:

1. Bump `VERSION`, commit, and push.
2. Check that the release can go ahead:

   ```bash
   make check-release
   ```

   It fails if there are uncommitted, untracked or unpushed changes, if the branch has no
   upstream, if the tag already exists, or if the version is already on RubyGems. It
   warns, without failing, when you're not on `main`.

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
