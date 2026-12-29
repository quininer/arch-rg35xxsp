#!/bin/bash
# Build an Arch Linux ARM rootfs for the Anbernic RG35XX SP (Allwinner H700).
#
# Runs as an unprivileged user. Package installation happens inside a user
# namespace (unshare -U -r) so files extracted as "root" get proper ownership.
# The ALARM sync databases live inside the target rootfs (self-contained).
set -eu

WS=/home/quininer/workspace/os/rg35xxsp
B="$WS/rootfs-build"
ROOTFS="${1:-$WS/target/rootfs}"

# base system + essentials, from the ALARM repositories
REPO_PKGS=(
  base
  kmod
  dhcpcd
  openssh
  sudo
  nano
  curl
  e2fsprogs
  dosfstools
  usbutils
  which
)

# device packages built locally; installed in one transaction so that
# rocknix-joypad's dependency on linux-rg35xx-sp resolves
LOCAL_PKGS=(
  "$WS/linux-rg35xx-sp/linux-rg35xx-sp-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-rg35xx-sp/linux-rg35xx-sp-dtbs-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-rg35xx-sp/linux-rg35xx-sp-headers-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-firmware-rg35xxsp/linux-firmware-rg35xxsp-1-1-any.pkg.tar.zst"
  "$WS/rocknix-joypad/rocknix-joypad-ac1be0f-1-aarch64.pkg.tar.zst"
)

for f in "${LOCAL_PKGS[@]}"; do
  [[ -f $f ]] || { echo "missing local package: $f" >&2; exit 1; }
done

rm -rf "$ROOTFS"
mkdir -p "$ROOTFS/var/lib/pacman"

unshare -U -r -- bash -c "
  set -e
  pacman -Sy --config '$B/pacman.conf' -r '$ROOTFS' -b '$ROOTFS/var/lib/pacman'
  pacman -S  --config '$B/pacman.conf' -r '$ROOTFS' -b '$ROOTFS/var/lib/pacman' \
      --noconfirm --needed ${REPO_PKGS[*]}
  pacman -U  --config '$B/pacman.conf' -r '$ROOTFS' -b '$ROOTFS/var/lib/pacman' \
      --noconfirm ${LOCAL_PKGS[*]}
  '$B/configure-rootfs.sh' '$ROOTFS'
  # single-uid namespace: files belonging to non-root users could not be
  # chowned during extraction; an embedded rootfs wants everything as root
  chown -Rh root:root '$ROOTFS'
  # a few files ship without a read bit (e.g. the setgid dbus launch helper);
  # let the owner read everything so tar/mke2fs can consume the tree
  chmod -R u+r '$ROOTFS'
"

echo "rootfs built at: $ROOTFS"
