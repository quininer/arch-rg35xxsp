#!/bin/bash
# Configure a freshly pacstrapped rootfs, Arch Wiki style. mkrootfs pipes
# this into "arch-chroot -r <rootfs> /bin/bash -s"; arch-chroot attaches
# proc/sys/dev/run/tmp itself, so this script only contains the configuration
# that runs inside the chroot.
set -eu
echo rg35xxsp > /etc/hostname
cat > /etc/hosts <<'EOF'
127.0.0.1 localhost
127.0.1.1 rg35xxsp
::1 localhost ip6-localhost ip6-loopback
EOF

# default user: gamer, no password. uid/gid 1000 are pinned for the image.
groupadd -g 1000 gamer
useradd -m -u 1000 -g 1000 -N -s /bin/bash gamer
usermod -aG wheel gamer
passwd -d gamer
chmod 700 /home/gamer

# Arch's default pam auth stack carries nullok, so the passwordless gamer
# account can log in on the tty; let it run sudo as well
echo 'gamer ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-gamer
chmod 440 /etc/sudoers.d/10-gamer

# SD card layout: p1 = vfat boot (label BOOT), p2 = ext4 root (label
# rootfs). By LABEL, not /dev/mmcblk0pN: the board has two card slots
# and the mmc numbering could shift. Written by hand instead of genfstab:
# the rootfs is built as a plain directory here, the partitions only come
# into existence inside the image mkimg assembles.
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

# iwd provides WiFi and DHCP; systemd-resolved provides DNS.
install -dm755 /etc/iwd
cat > /etc/iwd/main.conf <<'EOF'
[General]
EnableNetworkConfiguration=true

[Network]
NameResolvingService=systemd
EOF
ln -sfn /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
systemctl enable dropbear iwd rg35xxsp-wifi-retry rg35xxsp-keymap
systemctl enable systemd-resolved systemd-timesyncd

# key-only SSH: dropbear has no config file, so repeat the unit's
# ExecStart with -s (disable password logins) added
mkdir -p /etc/systemd/system/dropbear.service.d
cat > /etc/systemd/system/dropbear.service.d/override.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/bin/dropbear -F -P /run/dropbear.pid -R -s
EOF

# dropbear -R generates a per-device host key on first start; do not bake
# a key into the image.
install -dm700 /etc/dropbear
rm -f /etc/dropbear/dropbear_*_host_key

# niri autostart: log gamer in on tty1 and start the session from the
# login shell (the Arch Wiki's getty recipe; when niri exits the shell
# comes back, so the device stays usable without SSH)
mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf <<'EOF'
[Service]
ExecStart=
ExecStart=-agetty --noreset --noclear --autologin gamer - ${TERM}
EOF

# the drop-in only configures getty@tty1; enable it explicitly instead of
# relying on systemd's .INSTALL to enable the template's default instance
systemctl enable getty@tty1

cat > /home/gamer/.bash_profile <<'EOF'
# start the niri session on tty1 when no display server is running
if [ -z "$WAYLAND_DISPLAY" ] && [ "$XDG_VTNR" = "1" ]; then
  niri-session -l
fi
EOF
chown gamer:gamer /home/gamer/.bash_profile
chmod 644 /home/gamer/.bash_profile

# PipeWire audio: enable the user services for all users. --global puts the
# enablement symlinks in /etc/systemd/user, so the systemd user instance
# started at gamer's login picks them up (pipewire.service also pulls in
# pipewire.socket via its Also=). pipewire-alsa only redirects the PCM
# playback path; the suspend hook's amixer still talks to the hardware card.
systemctl --global enable pipewire.service pipewire-pulse.service wireplumber.service

# zram0: disksize is 25% of RAM; mem_limit and lz4 follow ROCKNIX H700.
install -dm755 /usr/local/bin
cat > /usr/local/bin/rg35xxsp-zram <<'EOF'
#!/bin/sh
set -eu

modprobe zsmalloc 2>/dev/null || true
modprobe zram num_devices=1 2>/dev/null || true

i=0
while [ ! -b /dev/zram0 ] && [ "$i" -lt 50 ]; do
    sleep 0.1
    i=$((i + 1))
done
[ -b /dev/zram0 ] || exit 1

if grep -q zram0 /proc/swaps; then
    exit 0
fi

total_mem_kb=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
total_mem_mb=$((total_mem_kb / 1024))
zram_size_mb=$((total_mem_mb * 25 / 100))

echo lz4 > /sys/block/zram0/comp_algorithm
echo $((zram_size_mb * 1024 * 1024)) > /sys/block/zram0/disksize
echo $((total_mem_mb / 2))M > /sys/block/zram0/mem_limit
mkswap /dev/zram0 >/dev/null
swapon -p 100 /dev/zram0
EOF
chmod 755 /usr/local/bin/rg35xxsp-zram

cat > /etc/systemd/system/rg35xxsp-zram.service <<'EOF'
[Unit]
Description=Configure zram swap
DefaultDependencies=no
After=systemd-modules-load.service
Before=swap.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/rg35xxsp-zram
RemainAfterExit=yes

[Install]
WantedBy=swap.target
EOF
systemctl enable rg35xxsp-zram.service rg35xxsp-memory-tuning.service
