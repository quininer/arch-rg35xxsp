#!/bin/bash
# Build an Arch Linux ARM rootfs for the Anbernic RG35XX SP (Allwinner H700).
#
# Follows the Arch Wiki installation guide, using its standard tools:
#   1. pacstrap installs the base system from the ALARM repositories,
#      plus the device packages built in this tree
#   2. arch-chroot configures the new system (configure-rootfs.sh)
#   3. mkimage.sh assembles the SD card image (partitions, filesystems and
#      bootloader -- the wiki's post-install steps adapted to file images)
#
# As root this is the plain wiki flow. As an unprivileged user the build
# runs inside one "unshare -U -r -m" namespace (mapping the calling user to
# root), which also allows removing and fixing up files the plain user
# cannot touch; inside it, pacstrap and arch-chroot run in their plain form
# — their -N modes unshare again, and a nested namespace cannot write its
# uid_map here. The ALARM sync databases live inside the target rootfs
# (self-contained).
set -eu

B="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WS="$(dirname "$B")"
ROOTFS="${1:-$WS/target/rootfs}"

# base system + essentials, from the ALARM repositories
REPO_PKGS=(
  base
  kmod
  dhcpcd
  dropbear
  iwd
  iw
  sudo
  nano
  curl
  e2fsprogs
  dosfstools
  usbutils
  which
  # GPU acceleration (panfrost) and battery state over D-Bus
  mesa
  upower
  dbus
  # CJK fonts and the niri Wayland compositor for the device UI
  noto-fonts-cjk
  niri
)

# device packages built locally; installed in one transaction so that
# rocknix-joypad's dependency on linux-rg35xxsp resolves
LOCAL_PKGS=(
  "$WS/linux-rg35xxsp/linux-rg35xxsp-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-rg35xxsp/linux-rg35xxsp-dtbs-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-rg35xxsp/linux-rg35xxsp-headers-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/rocknix-joypad/rocknix-joypad-ac1be0f-2-aarch64.pkg.tar.zst"
  "$WS/u-boot-rg35xxsp/u-boot-rg35xxsp-2026.01-2-aarch64.pkg.tar.zst"
  "$WS/rg35xxsp-quirks/rg35xxsp-quirks-1-3-aarch64.pkg.tar.zst"
)

for f in "${LOCAL_PKGS[@]}"; do
  [[ -f $f ]] || { echo "missing local package: $f" >&2; exit 1; }
done

# runtime pacman config for the build: shared cache and log inside the
# workspace, ALARM mirrors next to this script. (Generated because pacstrap
# copies the config to a private temp file, so relative Include paths would
# not survive.)
conf=$(mktemp)
trap 'rm -f "$conf"' EXIT
cat > "$conf" <<EOF
[options]
HoldPkg     = pacman glibc
Architecture = aarch64
Color
SigLevel    = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 5
CacheDir    = $WS/target/cache
LogFile     = $WS/target/pacman.log
XferCommand = /usr/bin/curl -L -C - -f --retry 3 -o %o %u

[core]
Include = $B/mirrorlist

[extra]
Include = $B/mirrorlist

[alarm]
Include = $B/mirrorlist
EOF

if (( EUID == 0 )); then
  rm -rf "$ROOTFS"
  mkdir -p "$ROOTFS"

  # Arch Wiki: install the base system (the host keyring, which carries the
  # ALARM master keys, is copied into the target; -M keeps the host's
  # mirrorlist out, we install our own below)
  pacstrap -C "$conf" -M "$ROOTFS" "${REPO_PKGS[@]}"

  # device packages built locally, in one transaction so that
  # rocknix-joypad's dependency on linux-rg35xxsp resolves
  pacstrap -C "$conf" -M -U "$ROOTFS" "${LOCAL_PKGS[@]}"

  # Arch Wiki: configure the new system inside arch-chroot
  arch-chroot "$ROOTFS" /bin/bash -s < "$B/configure-rootfs.sh"

  cp "$B/mirrorlist" "$ROOTFS/etc/pacman.d/mirrorlist"

  # an embedded rootfs wants everything as root; a few files ship without a
  # read bit (e.g. the setgid dbus launch helper), let the owner read all
  chown -Rh root:root "$ROOTFS"
  chmod -R u+r "$ROOTFS"
else
  unshare -U -r -m -- bash -c "
    set -e
    # the previous rootfs may hold files the unprivileged user cannot unlink
    # (restrictive directory modes); remove it as namespace root
    rm -rf '$ROOTFS'
    mkdir -p '$ROOTFS'

    pacstrap -C '$conf' -M '$ROOTFS' ${REPO_PKGS[*]}
    pacstrap -C '$conf' -M -U '$ROOTFS' ${LOCAL_PKGS[*]}

    arch-chroot '$ROOTFS' /bin/bash -s < '$B/configure-rootfs.sh'

    cp '$B/mirrorlist' '$ROOTFS/etc/pacman.d/mirrorlist'

    # single-uid namespace: files belonging to non-root users could not be
    # chowned during extraction; an embedded rootfs wants everything as root
    chown -Rh root:root '$ROOTFS'
    chmod -R u+r '$ROOTFS'
  "
fi

# SSH public key for the gamer user; password logins are disabled, so
# without a key the image has no SSH access at all
if [[ -n ${BUILD_SSHPUBKEY:-} ]]; then
  [[ -f $BUILD_SSHPUBKEY ]] || { echo "BUILD_SSHPUBKEY is not a file: $BUILD_SSHPUBKEY" >&2; exit 1; }
  install -dm700 "$ROOTFS/home/gamer/.ssh"
  install -m600 "$BUILD_SSHPUBKEY" "$ROOTFS/home/gamer/.ssh/authorized_keys"
else
  echo "warning: BUILD_SSHPUBKEY unset; the image will have no SSH login" >&2
fi

echo "rootfs built at: $ROOTFS"
