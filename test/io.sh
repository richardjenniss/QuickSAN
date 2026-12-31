#!/bin/bash
# io.sh <dir> <port> <tag> <disk...>  Reads each disk's marker over iSCSI, writes 8 MB, checks it landed on the right disk.
D=$1 P=$2 TAG=$3; shift 3; rc=0
declare -A S=([sata]=qemu-harddisk-sata0001 [nvme]=qemu-nvme-ctrl-nvme0001 [virtio]=virt0001 [usbhdd]=qemu-harddisk-usbhdd01)
S[scsi]=$(sed 's/\x1b\[[0-9;]*[A-Za-z]//g' $D/serial.log | grep -ao 'iscsi:qemu-harddisk-iscsi[^ ]*' | tail -1 | cut -d: -f2 | tr -d '\r')
for d in "$@"; do
  U="iscsi://127.0.0.1:$P/iqn.2026-12.local.iscsi:${S[$d]}/0"
  m=$(timeout 40 qemu-io -r -f raw -c "read -v 0 16" "$U" 2>&1 | grep -o "MARK.[a-z]*" | tr . -)
  dd if=/dev/urandom of=$D/$d.w bs=1M count=8 status=none
  timeout 60 qemu-io -f raw -c "write -s $D/$d.w 1M 8M" -c flush "$U" >/dev/null 2>&1
  if [ "$m" = "MARK-$d" ] && cmp -s <(dd if=$D/$d.img bs=1M skip=1 count=8 status=none) $D/$d.w; then echo "$TAG $d: read and write OK"; else echo "$TAG $d: FAIL (marker '$m')"; rc=1; fi
done; exit $rc
