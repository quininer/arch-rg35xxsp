#!/bin/bash
# Configure a freshly pacstrapped rootfs, Arch Wiki style. build-rootfs.py
# pipes this into "arch-chroot -N <rootfs> /bin/bash -s"; arch-chroot's -N
# mode attaches proc/sys/dev/run/tmp itself, so this script only contains
# the configuration that runs inside the chroot.
set -eu
echo rg35xxsp > /etc/hostname
cat > /etc/hosts <<'EOF'
127.0.0.1 localhost
127.0.1.1 rg35xxsp
::1 localhost ip6-localhost ip6-loopback
EOF

# default user: gamer, no password. uid/gid 1000 are pinned to match
# mkimage.py's hardcoded home ownership. useradd -m is not used: its skel
# copy fchowns each new file, which fails in the single-uid build namespace
# and aborts the whole copy silently, leaving one empty file. The home is
# created by hand until the build namespace maps more uids; the build
# chowns the home back to gamer afterwards anyway.
groupadd -g 1000 gamer
useradd -u 1000 -g 1000 -N -s /bin/bash gamer
passwd -d gamer
install -dm700 /home/gamer
cp -a --no-preserve=ownership /etc/skel/. /home/gamer/
chmod 700 /home/gamer

# Arch's default pam auth stack carries nullok, so the passwordless gamer
# account can log in on the tty; let it run sudo as well
echo 'gamer ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-gamer
chmod 440 /etc/sudoers.d/10-gamer

# SD card layout: p1 = vfat boot (label BOOT), p2 = ext4 root (label
# rootfs). By LABEL, not /dev/mmcblk0pN: the board has two card slots
# and the mmc numbering could shift. Written by hand instead of genfstab:
# the rootfs is built as a plain directory here, the partitions only come
# into existence inside the image mkimage.py assembles.
cat > /etc/fstab <<'FSTAB'
LABEL=BOOT    /boot  vfat  rw  relatime  0 2
LABEL=rootfs  /      ext4  rw  relatime  0 1
FSTAB

# generate en_US.UTF-8 (uncomment it in locale.gen first) and make it default
sed -i 's/^#en_US\.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/locale.conf

# leave machine-id empty so systemd generates a per-device one on first boot
: > /etc/machine-id
install -d /var/lib/dbus
ln -sfn /etc/machine-id /var/lib/dbus/machine-id

# pacman config for the target: standard paths, ALARM repos
cat > /etc/pacman.conf <<'PACMAN'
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
PACMAN

# enable network + ssh + wifi + the WiFi probe retry on boot; the dbus
# broker (for upower) comes enabled with its package's vendor symlinks
systemctl enable dhcpcd dropbear iwd rg35xxsp-wifi-retry
systemctl enable systemd-timesyncd

# key-only SSH: dropbear has no config file, so repeat the unit's
# ExecStart with -s (disable password logins) added
mkdir -p /etc/systemd/system/dropbear.service.d
cat > /etc/systemd/system/dropbear.service.d/override.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/bin/dropbear -F -P /run/dropbear.pid -R -s
EOF

# dropbear host keys: the package ships none; bake one in at build time
# (the same key on every flashed card)
install -dm700 /etc/dropbear
dropbearkey -t ed25519 -f /etc/dropbear/dropbear_ed25519_host_key

# niri autostart: log gamer in on tty1 and start the session from the
# login shell (the Arch Wiki's getty recipe; when niri exits the shell
# comes back, so the device stays usable without SSH)
mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf <<'EOF'
[Service]
ExecStart=
ExecStart=-agetty --noreset --noclear --autologin gamer - ${TERM}
EOF

cat > /home/gamer/.bash_profile <<'EOF'
# start the niri session on tty1 when no display server is running
if [ -z "$WAYLAND_DISPLAY" ] && [ "$XDG_VTNR" = "1" ]; then
  niri-session -l
fi
EOF
# the file inherits the home's ownership (both created by the configure
# user); chowning to gamer explicitly would fail in a namespace that does
# not map uid 1000
chmod 644 /home/gamer/.bash_profile
