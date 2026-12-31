#!/bin/bash
# run.sh [out-dir] [work-dir]  Boots the built image every supported way and checks the exports.
# Needs qemu-system-x86, qemu-utils, qemu-block-extra, ovmf, ipxe-qemu, socat.
export OUT=$(realpath "${1:-$(dirname "$0")/../out}"); W=$(mktemp -d "${2:-/tmp}/iscsi-test.XXXX")
cd "$(dirname "$0")" || exit 1
mon() { echo "$2" | socat - "unix:$W/$1/mon.sock" >/dev/null; }
stop() { for v in "$@"; do kill "$(cat "$W/$v/pid")"; done; sleep 1; }
last() { sed 's/\x1b\[2J/\f/g;s/\x1b\[[0-9;]*[A-Za-z]//g' "$W/$1/serial.log" | tr -d '\r' | awk 'BEGIN{RS="\f"}{l=$0}END{print l}'; }
check() { if last "$1" | grep -q "$2"; then echo "$1: $3 OK"; else echo "$1: $3 FAIL"; last "$1"; fi; }
all="sata nvme virtio usbhdd scsi"; I=iqn.2026-12.local.iscsi:qemu-harddisk-sata0001/0

./vm.sh "$W/bios" bios 13260 512; ./vm.sh "$W/uefi" uefi 13261; ./vm.sh "$W/pxe-ipxe" pxe 13262; ./vm.sh "$W/pxe-uefi" pxe-uefi 13263
for v in bios uefi pxe-ipxe pxe-uefi; do ./wait.sh "$W/$v" '5 disk' 110 & done; wait; sleep 3
for v in bios uefi; do check $v 'boot media' 'boot stick excluded'; mon $v "device_del stick"; done
sleep 8; for v in bios uefi; do check $v 'unplug it' 'stick pulled'; done
p=13260; for v in bios uefi pxe-ipxe pxe-uefi; do ./io.sh "$W/$v" $p "$v:" $all & p=$((p + 1)); done; wait
last bios; stop bios uefi pxe-ipxe pxe-uefi

base=$OUT
for v in "chap iscsi_chap=user:secret123456" "ro iscsi_ro=1" "held iscsi_boot=media"; do
  set -- $v; mkdir -p "$W/o-$1"; cp -r "$base/netboot" "$W/o-$1/"; cp "$base/iscsi-export.iso" "$W/o-$1/"
  sed -i "s/quiet/quiet $2/" "$W/o-$1/netboot/boot.ipxe"
done
p=13270; for v in chap ro held; do OUT=$W/o-$v ./vm.sh "$W/$v" pxe $p; p=$((p + 1)); done
BOOTFILE=grub-bios.pxe ./vm.sh "$W/pxe-grub" pxe 13273
for v in chap ro pxe-grub; do ./wait.sh "$W/$v" '5 disk' 110 & done; ./wait.sh "$W/held" 'held back' 110 & wait; sleep 3
rd() { timeout 20 qemu-io -r -f raw -c "read -v 0 16" "iscsi://$1/$I" 2>&1; }
rd 127.0.0.1:13270 | grep -q 'Authentication failure' && echo "chap: no login refused OK" || echo "chap: no login FAIL"
rd user%wrongwrong12@127.0.0.1:13270 | grep -q 'Authentication failure' && echo "chap: wrong password refused OK" || echo "chap: wrong password FAIL"
rd user%secret123456@127.0.0.1:13270 | grep -q 'MARK.sata' && echo "chap: right password OK" || echo "chap: right password FAIL"
rd 127.0.0.1:13271 | grep -q 'MARK.sata' && echo "ro: read OK" || echo "ro: read FAIL"
timeout 20 qemu-io -f raw -c "write 0 4096" "iscsi://127.0.0.1:13271/$I" 2>&1 | grep -q 'write protected' && echo "ro: write refused OK" || echo "ro: write FAIL"
./io.sh "$W/pxe-grub" 13273 "pxe-grub:" sata nvme
check held 'sdc: not exported, held back' 'USB disk held back until boot stick seen'
mon held "drive_add 0 if=none,id=st9,file=$W/held/stick.img,format=raw"; mon held "device_add usb-storage,bus=x.0,drive=st9,id=stick9"
./wait.sh "$W/held" 'boot media' 40; sleep 5; check held '5 disk' 'released after boot stick seen'
stop chap ro held pxe-grub; echo "Logs: $W"
