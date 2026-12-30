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
# As root this is the plain wiki flow. As an unprivileged user both tools
# switch to their -N unshare modes (a user namespace maps the calling user
# to root); the outer namespace lets the build remove and fix up files the
# plain user cannot touch. The ALARM sync databases live inside the target
# rootfs (self-contained).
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
)

# device packages built locally; installed in one transaction so that
# rocknix-joypad's dependency on linux-rg35xxsp resolves
LOCAL_PKGS=(
  "$WS/linux-rg35xxsp/linux-rg35xxsp-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-rg35xxsp/linux-rg35xxsp-dtbs-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-rg35xxsp/linux-rg35xxsp-headers-7.3.11-1-aarch64.pkg.tar.zst"
  "$WS/linux-firmware-rg35xxsp/linux-firmware-rg35xxsp-1-1-any.pkg.tar.zst"
  "$WS/rocknix-joypad/rocknix-joypad-ac1be0f-1-aarch64.pkg.tar.zst"
  "$WS/u-boot-rg35xxsp/u-boot-rg35xxsp-2026.01-2-aarch64.pkg.tar.zst"
  "$WS/rg35xxsp-quirks/rg35xxsp-quirks-1-2-aarch64.pkg.tar.zst"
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
  install -Dm644 "$B/90-wlan0-powersave-off.rules" \
      "$ROOTFS/usr/lib/udev/rules.d/90-wlan0-powersave-off.rules"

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

    pacstrap -N -C '$conf' -M '$ROOTFS' ${REPO_PKGS[*]}
    pacstrap -N -C '$conf' -M -U '$ROOTFS' ${LOCAL_PKGS[*]}

    arch-chroot -N '$ROOTFS' /bin/bash -s < '$B/configure-rootfs.sh'

    cp '$B/mirrorlist' '$ROOTFS/etc/pacman.d/mirrorlist'
    install -Dm644 '$B/90-wlan0-powersave-off.rules' \
        '$ROOTFS/usr/lib/udev/rules.d/90-wlan0-powersave-off.rules'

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
