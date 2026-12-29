#!/bin/bash
# Configure a freshly built rootfs. Runs inside the build user namespace, so
# files created here are owned by root. Usage: configure-rootfs.sh <rootfs>
set -eu
R="$1"
B="$(cd "$(dirname "$0")" && pwd)"

echo rg35xxsp > "$R/etc/hostname"

# SD card layout: p1 = vfat boot (u-boot/kernel/dtb), p2 = ext4 root.
# Adjust to match the final image layout.
cat > "$R/etc/fstab" <<'EOF'
/dev/mmcblk0p1  /boot  vfat  rw  relatime  0 2
/dev/mmcblk0p2  /      ext4  rw  relatime  0 1
EOF

echo 'LANG=C.UTF-8' > "$R/etc/locale.conf"

# leave machine-id empty so systemd generates a per-device one on first boot
: > "$R/etc/machine-id"

# pacman config for the target: standard paths, ALARM repos
cat > "$R/etc/pacman.conf" <<'EOF'
[options]
HoldPkg     = pacman glibc
Architecture = aarch64
Color
CheckSpace
SigLevel    = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 5

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[alarm]
Include = /etc/pacman.d/mirrorlist
EOF

cp "$B/mirrorlist" "$R/etc/pacman.d/mirrorlist"

# enable network + ssh on boot
mkdir -p "$R/etc/systemd/system/multi-user.target.wants"
for s in dhcpcd sshd; do
  [[ -f "$R/usr/lib/systemd/system/$s.service" ]] &&
    ln -sf "/usr/lib/systemd/system/$s.service" "$R/etc/systemd/system/multi-user.target.wants/$s.service"
done
