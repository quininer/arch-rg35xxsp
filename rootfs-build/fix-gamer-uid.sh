#!/bin/bash
# The rootfs is built in a single-uid user namespace, so every inode ends
# up uid 0 in the ext4 image. Hand the gamer home back to uid 1000 using
# debugfs, which edits the image in place (no mount needed).
# Usage: fix-gamer-uid.sh <ext4-image> <rootfs-tree>
set -eu

IMG=$1
ROOTFS=$2

# debugfs honors only the last -R per invocation, so batch the commands
CMDS=$(mktemp)
trap 'rm -f "$CMDS"' EXIT
while IFS= read -r -d '' p; do
  printf 'set_inode_field %s uid 1000\nset_inode_field %s gid 1000\n' \
    "${p#"$ROOTFS"}" "${p#"$ROOTFS"}" >> "$CMDS"
done < <(find "$ROOTFS/home/gamer" -print0)

debugfs -w -f "$CMDS" "$IMG" >/dev/null
