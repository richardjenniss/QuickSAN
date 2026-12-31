# QuickSAN

Boots from USB, CD or the network, runs entirely from RAM, and exports every disk in the machine as an iSCSI target on port 3260. Built from Debian 13 (trixie) packages with the 7.x kernel from trixie-backports, for 64-bit PCs. The ISO is about 36 MB. Needs about 512 MB of RAM.

**Anyone who can reach the machine can read and overwrite its disks**, unless you set a login or read-only mode below.

Download: [iscsi-export.iso](https://github.com/richardjenniss/QuickSAN/raw/main/iso/iscsi-export.iso) (kernel 7.3.8). It has been tested in QEMU virtual machines, not yet on real hardware.

## Write it to a USB drive
Linux or macOS: `sudo dd if=iscsi-export.iso of=/dev/sdX bs=4M` (this erases the drive). Windows: Rufus in "DD image" mode, or balenaEtcher.

## Connect from another Linux machine
    iscsiadm -m discovery -t sendtargets -p <ip on the screen>
    iscsiadm -m node -T <target name> -p <ip> --login

Only connect one computer to a disk at a time, unless the filesystem on it is made for sharing.

## Options
Add these to the `linux` line in the boot menu (press `e`), or to `grub.cfg` / `boot.ipxe`. To make them permanent in the ISO, edit `build.sh` and rebuild.

| Option | Effect |
|---|---|
| `iscsi_ro=1` | Export all disks read-only |
| `iscsi_chap=user:password` | Require a login. Windows needs a 12 to 16 character password |

## Network boot
Copy the contents of `out/netboot/` (made by `build.sh`, see below) to the root of your TFTP server and point DHCP at one of these:

| Client | Boot file |
|---|---|
| UEFI | `shimx64.efi` |
| BIOS | `grub-bios.pxe` |
| iPXE | `boot.ipxe` |

When network booted, no USB drive is excluded. A stick carrying this image is still skipped.

## What is not exported
The boot drive, any other stick carrying this image, and CD/DVD drives. If the boot drive is pulled before it was recognised, USB disks, memory cards and other removable disks are held back until it is plugged in again.

## Not included
Wi-Fi, and Fibre Channel or hardware iSCSI cards. RAID and LVM are not assembled: the underlying disks are exported as they are.

## Rebuild
On Debian or Ubuntu:

    sudo apt install xorriso mtools dosfstools kmod cpio xz-utils grub-common debian-archive-keyring
    ./build.sh

This downloads the current packages and writes to `out/`. Rebuild now and then to pick up kernel security fixes. `test/run.sh` boots the result in QEMU over BIOS, UEFI with Secure Boot, and the network, and checks the exports.

## Third-party software
The ISO contains unmodified Debian packages: the Linux kernel, BusyBox, GRUB, shim, and firmware from Debian's non-free-firmware section. Each keeps its own licence. `iso/packages.txt` lists the exact versions, and their source is at https://snapshot.debian.org.
