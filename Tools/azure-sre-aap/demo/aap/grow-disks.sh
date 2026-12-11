#!/usr/bin/env bash
# Grows the RHEL LVM layout of an AAP host. The Azure RHEL 9 image ships rootvg with a 1 GiB /home and leaves the
# rest of the OS disk unallocated; rootless Podman (AAP images, containers, PostgreSQL) and the bundle live in /home.
# Run as root: bash grow-disks.sh <tmp size> <var size>. Idempotent: absolute sizes for /, /tmp and /var,
# then /home takes all remaining space.
set -euo pipefail

tmp_size="${1:-14G}"
var_size="${2:-24G}"

pv=$(pvs --noheadings -o pv_name,vg_name | awk '$2 == "rootvg" { print $1; exit }')
[[ -n "$pv" ]] || { echo 'Volume group rootvg not found; this is not the expected RHEL LVM image.' >&2; exit 1; }
disk="/dev/$(lsblk -dno pkname "$pv")"   # -d: without it lsblk also lists the LVs inside the partition
part=$(cat "/sys/class/block/$(basename "$pv")/partition")

command -v growpart >/dev/null || dnf -y -q install cloud-utils-growpart
command -v sgdisk >/dev/null || dnf -y -q install gdisk
# A disk larger than the image keeps its backup GPT header at the old end; move it, or growpart cannot extend.
sgdisk -e "$disk" || true
growpart "$disk" "$part" || true   # exits 1 with NOCHANGE when the partition already fills the disk
pvresize "$pv"

grow() {
  local lv="/dev/rootvg/$1" target="${2%G}" current
  current=$(lvs --noheadings --units g --nosuffix -o lv_size "$lv" | tr -d ' ')
  if awk -v c="$current" -v t="$target" 'BEGIN { exit !(c < t) }'; then
    lvextend -r -L "${target}G" "$lv"
  else
    echo "$lv already ${current}G"
  fi
}
grow rootlv 4G
grow tmplv "$tmp_size"
grow varlv "$var_size"

free=$(vgs --noheadings --units g --nosuffix -o vg_free rootvg | tr -d ' ')
if awk -v f="$free" 'BEGIN { exit !(f >= 1) }'; then
  lvextend -r -l +100%FREE /dev/rootvg/homelv
fi
df -h / /home /tmp /var
