#!/usr/bin/env python
"""Assemble the full SD card image for the RG35XX SP, following ROCKNIX's
H700 image layout: u-boot-sunxi-with-spl.bin at 8KiB (sector 16), a FAT32
boot partition (kernel Image, dtb.img, extlinux/extlinux.conf) starting at
sector 32768, and the ext4 rootfs after it.

No loop devices or mounts here: the partitions are built as bare files
(mke2fs -d, mkfs.vfat/mcopy) and merged into the disk image with dd.

Usage: mkimage.py [rootfs] [outdir]
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from package_files import DTB_PKG, KERNEL_PKG, KVER, UBOOT_PKG

B = Path(__file__).resolve().parent
WS = B.parent
TARGET = (WS / "target").resolve()
ROOTFS = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else TARGET / "rootfs"
OUT = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else TARGET


def die(msg):
    print(msg, file=sys.stderr)
    sys.exit(1)


if not ROOTFS.is_relative_to(TARGET) or ROOTFS == TARGET:
    die(f"rootfs must live under {TARGET}: {ROOTFS}")
if not OUT.is_relative_to(TARGET):
    die(f"outdir must live under {TARGET}: {OUT}")
if OUT.exists() and not OUT.is_dir():
    die(f"outdir is not a directory: {OUT}")
if OUT == ROOTFS or OUT.is_relative_to(ROOTFS):
    die(f"outdir must not be inside rootfs: {OUT}")
IMG = OUT / "rg35xxsp-sdcard.img"


def run(*cmd):
    print("+", *cmd, flush=True)
    try:
        subprocess.run([str(c) for c in cmd], check=True)
    except subprocess.CalledProcessError as e:
        sys.exit(e.returncode)


def run_debugfs(*cmd):
    print("+", *cmd, flush=True)
    result = subprocess.run([str(c) for c in cmd], capture_output=True, text=True)
    errors = [
        line for line in result.stderr.splitlines()
        if not line.startswith("debugfs ")
    ]
    if result.returncode or errors:
        print(result.stdout, file=sys.stderr)
        print(result.stderr, file=sys.stderr)
        sys.exit(result.returncode or 1)
    return result


def quote_debugfs_path(path):
    if any(c in path for c in ('\n', '\r', '"')):
        die(f"unsupported character in rootfs path: {path!r}")
    return f'"{path}"'


def human(nbytes):
    if nbytes < 1024:
        return f"{nbytes} B"
    for unit in ("KiB", "MiB", "GiB", "TiB", "PiB"):
        nbytes /= 1024
        if nbytes < 1024:
            return f"{nbytes:.1f} {unit}"
    return f"{nbytes:.1f} PiB"


DTB = "sun50i-h700-anbernic-rg35xx-sp"
BOOT_PART_START = 32768          # sectors; u-boot lives before this, at sector 16
BOOT_SIZE_MB = 256
ROOTFS_LABEL = "rootfs"

NEEDED_TOOLS = ["parted", "mke2fs", "e2fsck", "debugfs", "mkfs.vfat",
                "fsck.fat", "mcopy", "mmd", "dd", "tar", "unshare"]
missing = [t for t in NEEDED_TOOLS if shutil.which(t) is None]
if missing:
    die("missing tools: " + ", ".join(missing))

for f in (KERNEL_PKG, UBOOT_PKG, DTB_PKG):
    if not f.is_file():
        die(f"missing: {f}")

if not ROOTFS.is_dir():
    die(f"rootfs not found: {ROOTFS} (build it with build-rootfs.py first)")
if not (ROOTFS / "home/gamer").is_dir():
    die(f"gamer home not found in rootfs: {ROOTFS / 'home/gamer'}")

# KVER is the kernelrelease inside the packages; the file names carry
# pkgver-pkgrel, which need not match it — fail early on drift
for pkg, member in (
    (KERNEL_PKG, f"usr/lib/modules/{KVER}/Image"),
    (DTB_PKG, f"usr/lib/modules/{KVER}/dtb/allwinner/{DTB}.dtb"),
):
    if subprocess.run(["tar", "tf", pkg, member], stdout=subprocess.DEVNULL).returncode:
        die(f"drift: {pkg} has no {member}")

OUT.mkdir(parents=True, exist_ok=True)
TMP = Path(tempfile.mkdtemp(dir=OUT))
try:
    # du -sm: allocated space of the tree, hard links counted once,
    # rounded up to MiB
    seen = set()
    blocks = 0
    for dirpath, _, files in os.walk(ROOTFS):
        for target in [dirpath] + [os.path.join(dirpath, n) for n in files]:
            try:
                st = os.lstat(target)
            except FileNotFoundError:
                continue
            if (st.st_dev, st.st_ino) in seen:
                continue
            seen.add((st.st_dev, st.st_ino))
            blocks += st.st_blocks
    used_mb = -(-blocks * 512 // (1024 * 1024))

    root_size_mb = used_mb + used_mb // 2 + 256
    total_mb = BOOT_PART_START // 2048 + BOOT_SIZE_MB + root_size_mb

    boot_part_end = BOOT_PART_START + BOOT_SIZE_MB * 2048 - 1
    root_part_start = boot_part_end + 1
    root_part_end = total_mb * 2048 - 1

    # sparse disk, msdos label, two primary partitions (as ROCKNIX)
    IMG.unlink(missing_ok=True)
    IMG.touch()
    os.truncate(IMG, total_mb * 1024 * 1024)
    run("parted", "-s", IMG, "mklabel", "msdos")
    run("parted", "-s", IMG, "-a", "min", "unit", "s", "mkpart", "primary",
        "fat32", BOOT_PART_START, boot_part_end)
    run("parted", "-s", IMG, "-a", "min", "unit", "s", "mkpart", "primary",
        "ext4", root_part_start, root_part_end)
    run("parted", "-s", IMG, "set", "1", "boot", "on")

    # rootfs partition: ext4 straight from the tree
    part2 = TMP / "part2.ext4"
    part2.touch()
    os.truncate(part2, (root_part_end - root_part_start + 1) * 512)
    run("unshare", "-U", "-r", "mke2fs", "-q", "-F", "-t", "ext4", "-m", "0",
        "-L", ROOTFS_LABEL, "-d", ROOTFS, part2)
    # the build user's uid is not the device's gamer uid (1000), and the
    # namespace does not map it either, so hand the gamer home back to
    # uid 1000 in the image directly; debugfs edits it in place, no mount
    # needed. Batch the commands in a file — debugfs -f runs it whole.
    cmds = TMP / "gamer-uid.cmds"
    gamer_paths = []
    with open(cmds, "w") as f:
        for dirpath, dirnames, filenames in os.walk(ROOTFS / "home/gamer"):
            for name in [dirpath] + [os.path.join(dirpath, n)
                                     for n in dirnames + filenames]:
                rel = "/" + os.path.relpath(name, ROOTFS)
                quoted = quote_debugfs_path(rel)
                gamer_paths.append((rel, quoted))
                f.write(f"set_inode_field {quoted} uid 1000\n")
                f.write(f"set_inode_field {quoted} gid 1000\n")
    run_debugfs("debugfs", "-w", "-f", cmds, part2)
    for rel, quoted in gamer_paths:
        stat = run_debugfs("debugfs", "-R", f"stat {quoted}", part2)
        ownership = re.search(
            r"^\s*User:\s+(\d+)\s+Group:\s+(\d+)",
            stat.stdout,
            re.MULTILINE,
        )
        if ownership is None or ownership.groups() != ("1000", "1000"):
            print(stat.stdout, file=sys.stderr)
            die(f"debugfs ownership verification failed: {rel}")
    run("e2fsck", "-n", part2)
    run("dd", f"if={part2}", f"of={IMG}", "bs=512", f"seek={root_part_start}",
        "conv=fsync,notrunc", "status=none")

    # boot partition: FAT32 with kernel, device tree and extlinux config
    run("tar", "-xf", UBOOT_PKG, "-C", TMP,
        "usr/share/bootloader/u-boot-sunxi-with-spl.bin")
    run("tar", "-xf", DTB_PKG, "-C", TMP,
        f"usr/lib/modules/{KVER}/dtb/allwinner/{DTB}.dtb")
    run("tar", "-xf", KERNEL_PKG, "-C", TMP, f"usr/lib/modules/{KVER}/Image")
    shutil.move(TMP / f"usr/lib/modules/{KVER}/Image", TMP / "Image")
    shutil.copyfile(TMP / f"usr/lib/modules/{KVER}/dtb/allwinner/{DTB}.dtb",
                    TMP / "dtb.img")

    part1 = TMP / "part1.fat"
    part1.touch()
    os.truncate(part1, BOOT_SIZE_MB * 2048 * 512)
    run("mkfs.vfat", "-F", "32", "-n", "BOOT", part1)
    run("mmd", "-i", part1, "::/extlinux")
    run("mcopy", "-i", part1, TMP / "Image", "::/Image")
    run("mcopy", "-i", part1, TMP / "dtb.img", "::/dtb.img")
    (TMP / "extlinux.conf").write_text(
        f"""LABEL rg35xxsp
  LINUX /Image
  FDT /dtb.img
  APPEND root=LABEL={ROOTFS_LABEL} rw rootwait console=ttyS0,115200 console=tty0
""")
    run("mcopy", "-i", part1, TMP / "extlinux.conf", "::/extlinux/extlinux.conf")
    run("fsck.fat", "-n", part1)
    run("dd", f"if={part1}", f"of={IMG}", "bs=512", f"seek={BOOT_PART_START}",
        "conv=fsync,notrunc", "status=none")

    # u-boot at 8KiB on the raw disk, before the first partition
    run("dd", f"if={TMP / 'usr/share/bootloader/u-boot-sunxi-with-spl.bin'}",
        f"of={IMG}", "bs=1K", "seek=8", "conv=fsync,notrunc", "status=none")

    h = hashlib.sha256()
    with open(IMG, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    sha_path = OUT / (IMG.name + ".sha256")
    sha_path.write_text(f"{h.hexdigest()}  {IMG.name}\n")

    print(f"image: {IMG} ({human(IMG.stat().st_blocks * 512)})")
    run("parted", "-s", IMG, "unit", "s", "print")
finally:
    shutil.rmtree(TMP)
