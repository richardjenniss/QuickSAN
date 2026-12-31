#!/bin/bash
# Builds the bootable iSCSI export image from Debian packages. Root not needed.
# Usage: ./build.sh [work-dir] [output-dir]
# Needs (Debian/Ubuntu): xorriso mtools dosfstools kmod cpio xz-utils
#                        grub-common debian-archive-keyring
set -euo pipefail
export PATH=$PATH:/usr/sbin:/sbin LC_ALL=C
SRC=$(cd "$(dirname "$0")" && pwd)
WORK=$(realpath -m "${1:-$SRC/work}") OUT=$(realpath -m "${2:-$SRC/out}")
SUITE=trixie KERNEL_SUITE=trixie-backports LABEL=ISCSIEXPORT
KEY=/usr/share/keyrings/debian-archive-keyring.gpg
FIRMWARE="firmware-misc-nonfree firmware-realtek firmware-bnx2 firmware-bnx2x firmware-qlogic firmware-linux-free firmware-intel-misc"
export SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(date +%s)}

say() { echo "== $*"; }

say "Downloading Debian packages"
mkdir -p "$WORK"/apt/{state/lists/partial,cache/archives/partial} "$WORK/debs" "$OUT"
cat > "$WORK/apt/sources.list" <<X
deb [signed-by=$KEY] https://deb.debian.org/debian $SUITE main non-free-firmware
deb [signed-by=$KEY] https://deb.debian.org/debian $SUITE-updates main non-free-firmware
deb [signed-by=$KEY] https://deb.debian.org/debian $KERNEL_SUITE main non-free-firmware
deb [signed-by=$KEY] https://deb.debian.org/debian-security $SUITE-security main non-free-firmware
X
: > "$WORK/apt/status"
cat > "$WORK/apt/apt.conf" <<X
Dir::State "$WORK/apt/state"; Dir::State::status "$WORK/apt/status"; Dir::Cache "$WORK/apt/cache";
Dir::Etc::sourcelist "$WORK/apt/sources.list"; Dir::Etc::sourceparts "/dev/null";
Dir::Etc::trusted "/dev/null"; Dir::Etc::trustedparts "/dev/null";
APT::Architecture "amd64"; APT::Architectures {"amd64";}; Acquire::Languages "none";
APT::Default-Release "$KERNEL_SUITE"; // newer kernel and firmware where it has them
X
export APT_CONFIG=$WORK/apt/apt.conf
apt-get update -qq -o APT::Sandbox::User=root
KVER=$(apt-cache show --no-all-versions linux-image-amd64 | grep '^Depends:' | grep -o 'linux-image-[0-9][^ ,]*' | sed 's/linux-image-//')
# Backports splits the kernel up: signed kernel, drivers, and their index files.
KPKG=linux-modules-$KVER
rm -rf "${WORK:?}/x"
X=$WORK/x; mkdir "$X"
cd "$WORK/debs"
for p in "$KPKG" linux-binary-$KVER linux-base-$KVER busybox-static shim-signed grub-efi-amd64-signed grub-pc-bin $FIRMWARE; do
  v=$(apt-cache policy "$p" | awk '/Candidate:/{print $2}'); v=${v//:/%3a}
  ls "${p}_${v}"_*.deb >/dev/null 2>&1 || apt-get download -qq -o APT::Sandbox::User=root "$p"
  f=$(ls "${p}_${v}"_*.deb)
  mkdir "$X/$p"; dpkg-deb -x "$f" "$X/$p"
  echo "$f"
done > "$OUT/packages.txt"

say "Selecting drivers"
cp -a "$X/linux-binary-$KVER/." "$X/linux-base-$KVER/." "$X/$KPKG/"
KDIR=$X/$KPKG/usr/lib/modules/$KVER
ln -sfn usr/lib "$X/$KPKG/lib"
depmod -b "$X/$KPKG" "$KVER"
R=$WORK/root; rm -rf "${WORK:?}/root"
mkdir -p "$R"/{bin,sbin,etc,dev,proc,sys,run,tmp,var,lib/modules/$KVER,lib/firmware}
cd "$KDIR"
# Everything that can hold a disk, reach a wired network, or type on a keyboard.
want() {
  local d=kernel/drivers
  { find $d/ata $d/nvme/host $d/nvme/common $d/virtio $d/message/fusion $d/mmc $d/usb/storage \
    $d/usb/host $d/usb/core $d/usb/common $d/scsi $d/block $d/net/ethernet $d/net/usb $d/net/phy \
    $d/net/mdio $d/net/pcs $d/net/vmxnet3 $d/net/hyperv $d/hv $d/misc/cardreader $d/pci/controller \
    $d/target/iscsi $d/acpi -name '*.ko*' 2>/dev/null || true; } |
  grep -vE '/scsi/(be2iscsi|bfa|bnx2fc|bnx2i|csiostor|cxgbi|device_handler|fcoe|fnic|libfc|lpfc|pcmcia|qedf|qedi|qla2xxx|qla4xxx|snic|scsi_debug|iscsi|libiscsi|ch\.|st\.|sg\.|ses\.|xen-scsifront)' |
  grep -vE '/block/(aoe|brd|drbd|floppy|loop|nbd|null_blk|rbd|ublk|xen-blkback|zram)' |
  grep -vE '/ethernet/(mellanox/mlxsw|marvell/(prestera|octeon)|netronome|cavium|pensando|fungible)' |
  grep -vE '/ata/pata_legacy|/target/iscsi/cxgbit|/usb/(ipheth|hso|sierra_net|qmi_wwan|huawei_cdc_ncm|cdc_mbim|cdc-phonet)' |
  grep -vE '/acpi/(apei|nfit|acpi_ipmi|acpi_video|video|acpi_dbg|acpi_configfs|platform_profile|ec_sys|acpi_pad|acpi_extlog|acpi_tad)|nd_'
  find $d/net/virtio_net.ko* $d/net/xen-netfront.ko* $d/net/mii.ko* $d/net/net_failover.ko* \
    $d/target/target_core_mod.ko* $d/target/target_core_iblock.ko* \
    $d/hid/hid.ko* $d/hid/hid-generic.ko* $d/hid/hid-hyperv.ko* $d/hid/usbhid/usbhid.ko* \
    $d/input/serio/hyperv-keyboard.ko* $d/input/serio/i8042.ko* $d/input/keyboard/atkbd.ko* 2>/dev/null || true
  # Checksums and login hashes that drivers ask for by name at run time
  find kernel -name '*.ko*' | grep -E '/(crc32c|libcrc32c|crc32|crct10dif|crc-t10dif|crc64|md5|sha1|sha256)[^/]*\.ko'
}
# Add what each driver depends on, including "soft" dependencies.
declare -A DEP SEEN BYNAME SOFT
while IFS=: read -r m d; do DEP[$m]=$d; n=${m##*/}; n=${n%%.ko*}; BYNAME[${n//-/_}]=$m; done < modules.dep
while read -r _ m rest; do
  for w in $rest; do case $w in pre:|post:) ;; *) SOFT[$m]+=" $w" ;; esac; done
done < <(grep ^softdep modules.softdep)
mapfile -t queue < <(want | sort -u)
i=0
while [ $i -lt ${#queue[@]} ]; do
  m=${queue[$i]}; i=$((i + 1))
  [ -z "${SEEN[$m]:-}" ] || continue
  SEEN[$m]=1
  n=${m##*/}; n=${n%%.ko*}; n=${n//-/_}
  for d in ${DEP[$m]:-}; do queue+=("$d"); done
  for s in ${SOFT[$n]:-}; do s=${BYNAME[${s//-/_}]:-}; [ -z "$s" ] || queue+=("$s"); done
done
# Stored uncompressed: the whole image is compressed once, which is smaller.
# Not stripped: that would break the signatures Secure Boot checks.
M=$R/lib/modules/$KVER
printf '%s\n' "${!SEEN[@]}" | sort > "$WORK/modules.list"
tar -cf - -T "$WORK/modules.list" modules.order modules.builtin modules.builtin.modinfo | tar -xf - -C "$M"
find "$M" -name '*.ko.xz' -print0 | xargs -0 -r -P"$(nproc)" -n 50 unxz
sed -i 's/\.ko\.xz$/.ko/' "$M/modules.order"
depmod -b "$R" "$KVER"
# busybox modprobe ignores soft dependencies, so make them ordinary ones.
awk '
  function nm(p){sub(/.*\//,"",p);sub(/\.ko.*/,"",p);gsub(/-/,"_",p);return p}
  FILENAME==ARGV[1]{ if($1=="softdep"){k=$2;gsub(/-/,"_",k);on=0
      for(i=3;i<=NF;i++){if($i=="pre:"){on=1;continue} if($i=="post:"){on=0;continue}
        if(on){v=$i;gsub(/-/,"_",v);soft[k]=soft[k]" "v}}} next}
  { m=$1;sub(/:$/,"",m);order[++c]=m;path[nm(m)]=m;l=$0;sub(/^[^:]*:/,"",l);dep[m]=l }
  END{ for(i=1;i<=c;i++){m=order[i];l=dep[m];n=split(soft[nm(m)],s," ")
      for(j=1;j<=n;j++) if((s[j] in path) && index(" " l " "," " path[s[j]] " ")==0) l=l " " path[s[j]] dep[path[s[j]]]
      print m ":" l } }' "$M/modules.softdep" "$M/modules.dep" > "$WORK/dep"
mv "$WORK/dep" "$M/modules.dep"
rm -f "${M:?}"/*.bin "${M:?}"/modules.{builtin.modinfo,order,devname,softdep,weakdep}

say "Adding the firmware those drivers ask for"
find "$M" -name '*.ko' -print0 | xargs -0 -n 1 -P"$(nproc)" modinfo -F firmware | sort -u > "$WORK/fw.want"
: > "$WORK/fw.missing"
while read -r f; do
  hit=
  for p in $FIRMWARE; do
    for b in usr/lib/firmware lib/firmware; do
      for s in "$X/$p/$b"/$f; do
        [ -e "$s" ] || continue
        r=${s#"$X/$p/$b/"}; hit=1
        [ -e "$R/lib/firmware/$r" ] || install -Dm644 "$s" "$R/lib/firmware/$r"
      done
    done
  done
  [ -n "$hit" ] || echo "$f" >> "$WORK/fw.missing"
done < "$WORK/fw.want"

say "Packing the RAM image"
install -m755 "$X/busybox-static/usr/bin/busybox" "$R/bin/busybox"
for a in $("$R/bin/busybox" --list); do
  case $a in
    busybox) ;;
    init|modprobe|ip|udhcpc|reboot|poweroff|halt) ln -s ../bin/busybox "$R/sbin/$a" ;;
    *) ln -s busybox "$R/bin/$a" ;;
  esac
done
cp -a "$SRC/rootfs/." "$R/"
chmod 755 "$R/init" "$R"/sbin/{exportd,status-screen,dhcp-event,unexport-all}
echo 'root:x:0:0:root:/:/bin/sh' > "$R/etc/passwd"
find "$R" -exec touch -hd "@$SOURCE_DATE_EPOCH" {} +
(cd "$R" && find . -print0 | sort -z | cpio -0 -o -H newc -R 0:0 --reproducible --quiet) |
  xz --check=crc32 --x86 --lzma2=preset=9e,dict=64MiB > "$WORK/initrd.img"

say "Building the ISO"
I=$WORK/iso; rm -rf "${WORK:?}/iso"; mkdir -p "$I"/{boot/grub,.disk}
cp "$KDIR/vmlinuz" "$I/boot/vmlinuz"
cp "$WORK/initrd.img" "$I/boot/initrd.img"
echo "Bootable iSCSI disk export, Debian $SUITE, kernel $KVER" > "$I/.disk/info"
cat > "$I/boot/grub/grub.cfg" <<'X'
set timeout=2
menuentry "Export all disks over iSCSI" {
  linux /boot/vmlinuz iscsi_boot=media console=ttyS0,115200 console=tty0 consoleblank=0 quiet
  initrd /boot/initrd.img
}
X
# UEFI: Debian's signed shim and GRUB, so Secure Boot can stay on.
SG=$X/grub-efi-amd64-signed/usr/lib/grub/x86_64-efi-signed
SHIM=$X/shim-signed/usr/lib/shim/shimx64.efi.signed
ESP=$WORK/efi.img; rm -f "${WORK:?}/efi.img"
sz=$(( ( $(stat -Lc %s "$SHIM") + $(stat -c %s "$SG/gcdx64.efi.signed") ) / 1024 + 80 ))
mkfs.vfat -C -n EFI "$ESP" $(( (sz + 31) / 32 * 32 )) > /dev/null
mmd -i "$ESP" ::EFI ::EFI/BOOT
mcopy -i "$ESP" "$SHIM" ::EFI/BOOT/BOOTX64.EFI
mcopy -i "$ESP" "$SG/gcdx64.efi.signed" ::EFI/BOOT/grubx64.efi
# BIOS: a small GRUB with only what it needs.
GP=$X/grub-pc-bin/usr/lib/grub/i386-pc
grub-mkimage -d "$GP" -O i386-pc-eltorito -p /boot/grub -o "$I/boot/grub/bios.img" \
  biosdisk iso9660 part_msdos linux normal echo
ISO=$OUT/iscsi-export.iso; rm -f "${OUT:?}/iscsi-export.iso"
xorriso -as mkisofs -quiet -r -V $LABEL -o "$ISO" \
  -b boot/grub/bios.img -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
  --grub2-mbr "$GP/boot_hybrid.img" --protective-msdos-label -partition_offset 16 \
  -append_partition 2 0xef "$ESP" \
  -eltorito-alt-boot -e --interval:appended_partition_2:all:: -no-emul-boot "$I"

say "Collecting the network boot files"
N=$OUT/netboot; rm -rf "${OUT:?}/netboot"; mkdir -p "$N/grub"
cp "$I/boot/vmlinuz" "$I/boot/initrd.img" "$N/"
cp "$SHIM" "$N/shimx64.efi"; cp "$SG/grubnetx64.efi.signed" "$N/grubx64.efi"
cat > "$N/grub/grub.cfg" <<'X'
set timeout=2
menuentry "Export all disks over iSCSI" {
  linux /vmlinuz console=ttyS0,115200 console=tty0 consoleblank=0 quiet
  initrd /initrd.img
}
X
cat > "$N/boot.ipxe" <<'X'
#!ipxe
kernel vmlinuz initrd=initrd.img console=ttyS0,115200 console=tty0 consoleblank=0 quiet
initrd initrd.img
boot
X
grub-mkimage -d "$GP" -O i386-pc-pxe -p "(pxe)/grub" -o "$N/grub-bios.pxe" pxe tftp linux normal echo
(cd "$OUT" && sha256sum iscsi-export.iso > iscsi-export.iso.sha256)
ls -l "$OUT" "$N"
echo "RAM image unpacked: $(du -sm "$R" | cut -f1) MB, drivers: $(find "$M" -name '*.ko' | wc -l), firmware: $(du -sm "$R/lib/firmware" | cut -f1) MB"
