#!/bin/bash
# Package the built rootfs into a tarball and a standalone ext4 image.
# Usage: package-rootfs.sh [rootfs] [outdir]
set -eu
B="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WS="$(dirname "$B")"
ROOTFS="${1:-$WS/target/rootfs}"
OUT="${2:-$WS/target}"
mkdir -p "$OUT"
FIX_UID="$B/fix-gamer-uid.sh"

# Tarball: record everything as root:root (matches the chown -R fixup and how
# the tree will look once flashed). --numeric-owner avoids name lookups.
tar --owner=0 --group=0 --numeric-owner \
    -czf "$OUT/rg35xxsp-rootfs.tar.gz" -C "$ROOTFS" .
"$B/fix-tar-gamer-uid.py" "$OUT/rg35xxsp-rootfs.tar.gz"
echo "tarball: $OUT/rg35xxsp-rootfs.tar.gz ($(du -h "$OUT/rg35xxsp-rootfs.tar.gz" | cut -f1))"

# ext4 image without mounting (no loop devices here): mke2fs -d populates the
# filesystem directly from the directory tree.
USED_MB=$(du -sm "$ROOTFS" | cut -f1)
SIZE_MB=$(( USED_MB + USED_MB / 2 + 256 ))
dd if=/dev/zero of="$OUT/rg35xxsp-rootfs.img" bs=1M count="$SIZE_MB" status=none
unshare -U -r mke2fs -q -F -t ext4 -m 0 -L rootfs -d "$ROOTFS" "$OUT/rg35xxsp-rootfs.img"
"$FIX_UID" "$OUT/rg35xxsp-rootfs.img" "$ROOTFS"
echo "image:   $OUT/rg35xxsp-rootfs.img (${SIZE_MB}M, rootfs used ${USED_MB}M)"
