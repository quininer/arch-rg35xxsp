#!/bin/bash
# Assemble the full SD card image for the RG35XX SP, following ROCKNIX's
# H700 image layout: u-boot-sunxi-with-spl.bin at 8KiB (sector 16), a FAT32
# boot partition (kernel Image, dtb.img, extlinux/extlinux.conf) starting at
# sector 32768, and the ext4 rootfs after it.
#
# No loop devices or mounts here: the partitions are built as bare files
# (mke2fs -d, mkfs.vfat/mcopy) and merged into the disk image with dd.
# Usage: mkimage.sh [rootfs] [outdir]
set -eu

B="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WS="$(dirname "$B")"
ROOTFS="${1:-$WS/target/rootfs}"
OUT="${2:-$WS/target}"
mkdir -p "$OUT"
IMG="$OUT/rg35xxsp-sdcard.img"

KVER=7.3.11-arch1-1-rg35xxsp
DTB=sun50i-h700-anbernic-rg35xx-sp
BOOT_PART_START=32768          # sectors; u-boot lives before this, at sector 16
BOOT_SIZE_MB=256
ROOTFS_LABEL=rootfs

KERNEL_PKG="$WS/linux-rg35xxsp/linux-rg35xxsp-7.3.11-1-aarch64.pkg.tar.zst"
UBOOT_PKG="$WS/u-boot-rg35xxsp/u-boot-rg35xxsp-2026.01-2-aarch64.pkg.tar.zst"
DTB_PKG="$WS/linux-rg35xxsp/linux-rg35xxsp-dtbs-7.3.11-1-aarch64.pkg.tar.zst"

for f in "$KERNEL_PKG" "$UBOOT_PKG" "$DTB_PKG"; do
  [[ -f $f ]] || { echo "missing: $f" >&2; exit 1; }
done

[[ -d $ROOTFS ]] || { echo "rootfs not found: $ROOTFS (build it with build-rootfs.sh first)" >&2; exit 1; }
[[ -x $B/fix-gamer-uid.sh ]] || { echo "not executable: $B/fix-gamer-uid.sh" >&2; exit 1; }

# KVER is the kernelrelease inside the packages; the file names carry
# pkgver-pkgrel, which need not match it — fail early on drift
tar tf "$KERNEL_PKG" "usr/lib/modules/$KVER/Image" >/dev/null ||
  { echo "drift: $KERNEL_PKG has no usr/lib/modules/$KVER/Image" >&2; exit 1; }
tar tf "$DTB_PKG" "usr/lib/modules/$KVER/dtb/allwinner/$DTB.dtb" >/dev/null ||
  { echo "drift: $DTB_PKG has no usr/lib/modules/$KVER/dtb" >&2; exit 1; }

TMP=$(mktemp -d -p "$OUT")
trap 'rm -rf "$TMP"' EXIT

USED_MB=$(du -sm "$ROOTFS" | cut -f1)
ROOT_SIZE_MB=$(( USED_MB + USED_MB / 2 + 256 ))
TOTAL_MB=$(( BOOT_PART_START / 2048 + BOOT_SIZE_MB + ROOT_SIZE_MB ))

BOOT_PART_END=$(( BOOT_PART_START + BOOT_SIZE_MB * 2048 - 1 ))
ROOT_PART_START=$(( BOOT_PART_END + 1 ))
ROOT_PART_END=$(( TOTAL_MB * 2048 - 1 ))

# sparse disk, msdos label, two primary partitions (as ROCKNIX)
dd if=/dev/zero of="$IMG" bs=1M count=0 seek="$TOTAL_MB" status=none
parted -s "$IMG" mklabel msdos
parted -s "$IMG" -a min unit s mkpart primary fat32 "$BOOT_PART_START" "$BOOT_PART_END"
parted -s "$IMG" -a min unit s mkpart primary ext4 "$ROOT_PART_START" "$ROOT_PART_END"
parted -s "$IMG" set 1 boot on

# rootfs partition: ext4 straight from the tree
truncate -s $(( (ROOT_PART_END - ROOT_PART_START + 1) * 512 )) "$TMP/part2.ext4"
unshare -U -r mke2fs -q -F -t ext4 -m 0 -L "$ROOTFS_LABEL" -d "$ROOTFS" "$TMP/part2.ext4"
"$B/fix-gamer-uid.sh" "$TMP/part2.ext4" "$ROOTFS"
e2fsck -n "$TMP/part2.ext4"
dd if="$TMP/part2.ext4" of="$IMG" bs=512 seek="$ROOT_PART_START" \
  conv=fsync,notrunc status=none

# boot partition: FAT32 with kernel, device tree and extlinux config
tar -xf "$UBOOT_PKG" -C "$TMP" usr/share/bootloader/u-boot-sunxi-with-spl.bin
tar -xf "$DTB_PKG" -C "$TMP" "usr/lib/modules/$KVER/dtb/allwinner/$DTB.dtb"
tar -xf "$KERNEL_PKG" -C "$TMP" "usr/lib/modules/$KVER/Image"
mv "$TMP/usr/lib/modules/$KVER/Image" "$TMP/Image"
cp "$TMP/usr/lib/modules/$KVER/dtb/allwinner/$DTB.dtb" "$TMP/dtb.img"

truncate -s $(( BOOT_SIZE_MB * 2048 * 512 )) "$TMP/part1.fat"
mkfs.vfat -F 32 -n BOOT "$TMP/part1.fat"
mmd -i "$TMP/part1.fat" ::/extlinux
mcopy -i "$TMP/part1.fat" "$TMP/Image" ::/Image
mcopy -i "$TMP/part1.fat" "$TMP/dtb.img" ::/dtb.img
cat > "$TMP/extlinux.conf" <<EOF
LABEL rg35xxsp
  LINUX /Image
  FDT /dtb.img
  APPEND root=LABEL=$ROOTFS_LABEL rw rootwait console=ttyS0,115200 console=tty0
EOF
mcopy -i "$TMP/part1.fat" "$TMP/extlinux.conf" ::/extlinux/extlinux.conf
fsck.fat -n "$TMP/part1.fat"
dd if="$TMP/part1.fat" of="$IMG" bs=512 seek="$BOOT_PART_START" \
  conv=fsync,notrunc status=none

# u-boot at 8KiB on the raw disk, before the first partition
dd if="$TMP/usr/share/bootloader/u-boot-sunxi-with-spl.bin" of="$IMG" \
  bs=1K seek=8 conv=fsync,notrunc status=none

sha256sum "$IMG" > "$IMG.sha256"
echo "image: $IMG ($(du -h "$IMG" | cut -f1))"
parted -s "$IMG" unit s print
