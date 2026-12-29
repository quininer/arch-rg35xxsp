#!/usr/bin/env python
"""Rewrite the gamer home entries of the rootfs tarball to uid/gid 1000.

The tarball is packed with --owner=0 to match the all-root image view, but
the ext4 image hands /home/gamer back to uid 1000 (fix-gamer-uid.sh); keep
the tarball consistent with it.

Usage: fix-tar-gamer-uid.py <tar.gz>
"""
import sys
import tarfile

path = sys.argv[1]
tmp = path + ".tmp"

with tarfile.open(path, "r:gz") as fi, tarfile.open(tmp, "w:gz") as fo:
    for m in fi:
        if m.name.lstrip("./").startswith("home/gamer"):
            m.uid = m.gid = 1000
        fo.addfile(m, fi.extractfile(m) if m.isfile() else None)

import os
os.replace(tmp, path)
