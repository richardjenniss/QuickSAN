#!/bin/bash
# vm.sh <dir> <mode: bios|uefi|pxe|pxe-uefi> <iscsi port> [mem]   Starts a test VM in the background.
D=$1 MODE=$2 PORT=$3 MEM=${4:-1024} OUT=${OUT:-$HOME/iscsi-iso/out}
mkdir -p "$D"; cd "$D" || exit 1
for d in sata nvme virtio usbhdd scsi; do
  truncate -s 0 $d.img; truncate -s 64M $d.img; printf "MARK-$d" | dd of=$d.img conv=notrunc status=none
done
cp "$OUT/iscsi-export.iso" stick.img; truncate -s 128M stick.img
B="bootindex=1" N=""
A=(-machine q35 -m "$MEM" -smp 2 -accel tcg,thread=multi -cpu max -display none -vga std
  -serial file:serial.log -monitor unix:mon.sock,server,nowait -daemonize -pidfile pid
  -device ahci,id=ah -drive if=none,id=d1,file=sata.img,format=raw -device ide-hd,drive=d1,bus=ah.0,serial=SATA0001
  -drive if=none,id=d2,file=nvme.img,format=raw -device nvme,drive=d2,serial=NVME0001
  -drive if=none,id=d3,file=virtio.img,format=raw -device virtio-blk-pci,drive=d3,serial=VIRT0001
  -device virtio-scsi-pci,id=vs -drive if=none,id=d5,file=scsi.img,format=raw -device scsi-hd,drive=d5,bus=vs.0
  -device qemu-xhci,id=x -drive if=none,id=d4,file=usbhdd.img,format=raw -device usb-storage,bus=x.0,drive=d4,serial=USBHDD01,id=hdd)
case $MODE in
  bios|uefi) A+=(-drive if=none,id=st,file=stick.img,format=raw -device usb-storage,bus=x.0,drive=st,id=stick,bootindex=1) ;;
  pxe) N=",tftp=$OUT/netboot,bootfile=${BOOTFILE:-boot.ipxe}"; NB=,bootindex=1 ;;
  pxe-uefi) N=",tftp=$OUT/netboot,bootfile=shimx64.efi"; NB=,bootindex=1 ;;
esac
case $MODE in *uefi)
  cp /usr/share/OVMF/OVMF_VARS_4M.ms.fd vars.fd
  A+=(-machine smm=on -global driver=cfi.pflash01,property=secure,value=on
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.ms.fd -drive if=pflash,format=raw,file=vars.fd) ;;
esac
A+=(-netdev "user,id=n1,hostfwd=tcp:127.0.0.1:$PORT-:3260$N" -device "e1000e,netdev=n1,mac=52:54:00:aa:bb:01$NB"
  -netdev user,id=n2,net=10.0.9.0/24 -device virtio-net-pci,netdev=n2,mac=52:54:00:aa:bb:02,romfile=)
exec qemu-system-x86_64 "${A[@]}"
