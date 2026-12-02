#!/usr/bin/env bash
# Runs inside WSL2 (as root) after Windows has attached the USB stick with
# `wsl --mount \\.\PHYSICALDRIVE<N> --bare`. Mounts the stick's Linux root
# partition, copies a clean LF checkout of nvdriver to /opt/nvdriver, installs
# nvdriver-autorun.service so the full setup runs once on the next boot, then
# unmounts. Nothing is formatted or repartitioned.
#
# Usage: stage_usb_from_wsl.sh <disk-size-bytes> <windows-repo-path-in-wsl>
set -Eeuo pipefail

DISK_BYTES="${1:?disk size in bytes required}"
SRC_REPO="${2:?source repo path required}"
MNT=/mnt/nvdriver-usb
GITHUB_URL=https://github.com/zapabob/nvdriver.git

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
die() { log "ERROR: $*"; exit 1; }

cleanup() {
  if mountpoint -q "$MNT"; then
    sync || true
    umount "$MNT" || log "WARN: umount $MNT failed"
  fi
}
trap cleanup EXIT

[ "$(id -u)" -eq 0 ] || die "must run as root inside WSL"

modprobe usb-storage 2>/dev/null || true

# Wait up to 15s for the usbipd-attached disk to appear with the exact size; refuse anything ambiguous.
CANDIDATES=()
for _ in $(seq 1 15); do
  mapfile -t CANDIDATES < <(lsblk -dbno NAME,SIZE,TYPE | awk -v s="$DISK_BYTES" '$2==s && $3=="disk"{print $1}')
  if [ "${#CANDIDATES[@]}" -eq 1 ]; then
    break
  fi
  sleep 1
done
[ "${#CANDIDATES[@]}" -eq 1 ] || die "expected exactly 1 disk of $DISK_BYTES bytes, found ${#CANDIDATES[@]}: ${CANDIDATES[*]:-none}"
DISK="/dev/${CANDIDATES[0]}"
log "USB disk in WSL: $DISK"
partprobe "$DISK" 2>/dev/null || true
udevadm settle 2>/dev/null || sleep 2
lsblk -o NAME,FSTYPE,LABEL,SIZE,PARTTYPE "$DISK"

# Linux root = largest partition with a Linux root filesystem (ext4/ext3/xfs/btrfs).
# WSL2 has no udevd, so lsblk PARTTYPE/FSTYPE may be blank; probe each partition directly with blkid.
ROOT_PART=""
FSTYPE=""
while read -r _sz pname; do
  [ -n "$pname" ] || continue
  fs="$(blkid -o value -s TYPE "/dev/$pname" 2>/dev/null || true)"
  log "  probe /dev/$pname: fs=${fs:-unknown}"
  case "$fs" in
    ext4|ext3|xfs|btrfs)
      ROOT_PART="$pname"
      FSTYPE="$fs"
      break
      ;;
    crypto_LUKS)
      die "/dev/$pname is LUKS-encrypted; unlock it on Linux instead"
      ;;
  esac
done < <(lsblk -bnlo SIZE,NAME,TYPE "$DISK" | awk '$3=="part"{print $1, $2}' | sort -rn)

[ -n "$ROOT_PART" ] || die "no mountable Linux root filesystem (ext4/ext3/xfs/btrfs) found on $DISK"
ROOT_DEV="/dev/$ROOT_PART"
log "Root partition: $ROOT_DEV (fs=$FSTYPE)"

mkdir -p "$MNT"
if [ "$FSTYPE" = "btrfs" ]; then
  # Common distro layouts keep / in subvolume @.
  mount -t btrfs -o subvol=@ "$ROOT_DEV" "$MNT" 2>/dev/null || mount -t btrfs "$ROOT_DEV" "$MNT"
else
  mount -t "$FSTYPE" "$ROOT_DEV" "$MNT"
fi
[ -f "$MNT/etc/os-release" ] || die "$ROOT_DEV does not look like a Linux root (no /etc/os-release)"
log "Target OS: $(. "$MNT/etc/os-release"; echo "${PRETTY_NAME:-unknown}")"
[ -d "$MNT/etc/systemd/system" ] || die "target has no systemd (/etc/systemd/system missing)"

# Fresh LF checkout of the committed HEAD (no Windows CRLF, no build artifacts).
DEST="$MNT/opt/nvdriver"
if [ -d "$DEST/.git" ]; then
  log "Updating existing $DEST"
  git -C "$DEST" fetch --depth 1 "file://$SRC_REPO" HEAD
  git -C "$DEST" -c core.autocrlf=false checkout -f FETCH_HEAD
elif [ -e "$DEST" ]; then
  die "$DEST exists but is not a git checkout; refusing to overwrite"
else
  mkdir -p "$MNT/opt"
  git -c core.autocrlf=false clone --depth 1 "file://$SRC_REPO" "$DEST"
fi
git -C "$DEST" remote set-url origin "$GITHUB_URL"
chown -R 0:0 "$DEST"
chmod +x "$DEST/tools/linux_usb_auto_setup_and_verify.sh" "$DEST/install.sh"
log "Repo staged at /opt/nvdriver ($(git -C "$DEST" rev-parse --short HEAD))"

# Install and enable the one-shot unit offline (symlink == systemctl enable).
UNIT=nvdriver-autorun.service
install -m 0644 "$DEST/tools/linux-autorun/$UNIT" "$MNT/etc/systemd/system/$UNIT"
mkdir -p "$MNT/etc/systemd/system/multi-user.target.wants"
ln -sfn "/etc/systemd/system/$UNIT" "$MNT/etc/systemd/system/multi-user.target.wants/$UNIT"
# Reset attempt counter / done marker from any earlier staging.
rm -rf "$MNT/var/lib/nvdriver-autorun"
log "Enabled $UNIT for the next boot"

sync
log "USB staging complete."
