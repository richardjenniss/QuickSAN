# Shared helpers. State lives in /run:
#   net/<if>      pid of the DHCP client      export/<disk>  exported disk
#   skip/<disk>   disk not exported, and why  bootmedia      boot stick was seen
export PATH=/sbin:/bin
LABEL=ISCSIEXPORT
CFG=/sys/kernel/config/target
IQN=iqn.2026-12.local.iscsi

karg() { # value of kernel option $1
  local w
  for w in $(cat /proc/cmdline); do
    case $w in "$1"=*) echo "${w#*=}"; return 0 ;; esac
  done
  return 1
}

unexport() { # $1 = disk name; reads its record
  local iqn seq dev size ro t
  read -r iqn seq size ro < "/run/export/$1" || return
  t=$CFG/iscsi/$iqn/tpgt_1; dev=$CFG/core/iblock_0/$1
  [ -d "$t" ] && {
    echo 0 > "$t/enable"
    rm -f "$t/lun/lun_0/disk"
    rmdir "$t"/np/* "$t/lun/lun_0" "$t" "$CFG/iscsi/$iqn"
  } 2>/dev/null
  [ -d "$dev" ] && rmdir "$dev"
  rm -f "/run/export/$1"
}
