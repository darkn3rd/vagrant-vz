# Building a `vz` box

A native `vz` box is a tarball with:

| File                 | Required | Notes                                                                                      |
|----------------------|----------|--------------------------------------------------------------------------------------------|
| `metadata.json`      | yes      | `{"provider": "vz", "architecture": "arm64"}`, or `"amd64"` for an Intel Mac               |
| `box.img`            | yes      | Raw disk image that boots with EFI (`\EFI\BOOT\BOOTAA64.EFI` on arm64, `BOOTX64.EFI` on amd64) |
| `efi-variable-store` | no       | vfkit EFI NVRAM; a fresh one is created when missing                                       |
| `Vagrantfile`        | no       | Defaults merged under the user's Vagrantfile                                               |

The box has to match the Mac: arm64 on Apple Silicon, amd64 on Intel. The
`metadata.json` here is the arm64 one; change `architecture` for amd64.

More disks can be listed in `metadata.json` as
`"disks": [{"path": "box.img"}, {"path": "data.img"}]`; the first one boots.

The guest needs the usual Vagrant setup (a `vagrant` user with the insecure
key, passwordless sudo, sshd), DHCP on its virtio-net interface, and, for
shared folders, a kernel with virtiofs.

Start from any cloud image for your Mac's architecture (arm64 or amd64)
converted to raw:

```bash
qemu-img convert -O raw ubuntu-cloud.qcow2 box.img
tar -czf ubuntu-vz.box metadata.json box.img
vagrant box add --name local/ubuntu-vz ubuntu-vz.box
```
