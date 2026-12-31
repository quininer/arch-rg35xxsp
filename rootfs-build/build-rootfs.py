#!/usr/bin/env python
"""Build an Arch Linux ARM rootfs for the Anbernic RG35XX SP (Allwinner H700).

Follows the Arch Wiki installation guide, using its standard tools:
  1. pacstrap installs the base system from the ALARM repositories,
     plus the device packages built in this tree
  2. arch-chroot configures the new system (configure-rootfs.sh)
  3. mkimage.py assembles the SD card image (partitions, filesystems and
     bootloader -- the wiki's post-install steps adapted to file images)

Everything runs rootless: pacstrap and arch-chroot use their -N unshare
modes, which map the calling user to root inside their own namespace, so
the build needs no privileges. The ALARM sync databases live inside the
target rootfs (self-contained).

Usage: build-rootfs.py [rootfs]
"""
import os
import shutil
import shlex
import subprocess
import sys
import tempfile
from pathlib import Path

B = Path(__file__).resolve().parent
WS = B.parent


def die(msg):
    print(msg, file=sys.stderr)
    sys.exit(1)


def run(*cmd, stdin=None):
    try:
        subprocess.run([str(c) for c in cmd], check=True, stdin=stdin)
    except subprocess.CalledProcessError as e:
        sys.exit(e.returncode)


ROOTFS = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else (WS / "target/rootfs").resolve()
if not ROOTFS.is_relative_to(WS / "target") or ROOTFS == WS / "target":
    die(f"rootfs must live under {WS / 'target'}: {ROOTFS}")
if ROOTFS.exists() and not ROOTFS.is_dir():
    die(f"rootfs path is not a directory: {ROOTFS}")

NEEDED_TOOLS = ["pacstrap", "arch-chroot", "unshare", "curl"]
missing = [t for t in NEEDED_TOOLS if shutil.which(t) is None]
if missing:
    die("missing tools: " + ", ".join(missing))


# base system + essentials, from the ALARM repositories
REPO_PKGS = [
    "base",
    "kmod",
    "dhcpcd",
    "dropbear",
    "iwd",
    "iw",
    "sudo",
    "nano",
    "curl",
    "e2fsprogs",
    "dosfstools",
    "usbutils",
    "which",
    # GPU acceleration (panfrost) and battery state over D-Bus
    "mesa",
    "upower",
    "dbus",
    # CJK fonts and the niri Wayland compositor for the device UI
    "noto-fonts-cjk",
    "niri",
]

# device packages built locally; installed in one transaction so that
# rocknix-joypad's dependency on linux-rg35xxsp resolves
LOCAL_PKGS = [
    WS / "linux-rg35xxsp/linux-rg35xxsp-7.3.11-1-aarch64.pkg.tar.zst",
    WS / "linux-rg35xxsp/linux-rg35xxsp-dtbs-7.3.11-1-aarch64.pkg.tar.zst",
    WS / "linux-rg35xxsp/linux-rg35xxsp-headers-7.3.11-1-aarch64.pkg.tar.zst",
    WS / "rocknix-joypad/rocknix-joypad-ac1be0f-2-aarch64.pkg.tar.zst",
    WS / "u-boot-rg35xxsp/u-boot-rg35xxsp-2026.01-2-aarch64.pkg.tar.zst",
    WS / "rg35xxsp-quirks/rg35xxsp-quirks-1-3-aarch64.pkg.tar.zst",
]

for f in LOCAL_PKGS:
    if not f.is_file():
        die(f"missing local package: {f}")

# runtime pacman config for the build: shared cache and log inside the
# workspace, ALARM mirrors next to this script. (Generated because pacstrap
# copies the config to a private temp file, so relative Include paths would
# not survive.)
conf = tempfile.NamedTemporaryFile("w", suffix="-pacman.conf", delete=False)
with conf:
    conf.write(f"""[options]
HoldPkg     = pacman glibc
Architecture = aarch64
Color
SigLevel    = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 5
CacheDir    = {WS}/target/cache
LogFile     = {WS}/target/pacman.log
XferCommand = {shutil.which("curl") or "/usr/bin/curl"} -L -C - -f --retry 3 -o %o %u

[core]
Include = {B}/mirrorlist

[extra]
Include = {B}/mirrorlist

[alarm]
Include = {B}/mirrorlist
""")

try:
    try:
        shutil.rmtree(ROOTFS)
    except FileNotFoundError:
        pass
    except OSError as e:
        die(f"cannot remove stale rootfs {ROOTFS}: {e} "
            "(remove it manually, or build as root)")
    ROOTFS.mkdir(parents=True)

    # Arch Wiki: install the base system (the host keyring, which carries the
    # ALARM master keys, is copied into the target; -M keeps the host's
    # mirrorlist out, we install our own below)
    run("pacstrap", "-N", "-C", conf.name, "-M", ROOTFS, *REPO_PKGS)
    run("pacstrap", "-N", "-C", conf.name, "-M", "-U", ROOTFS, *LOCAL_PKGS)

    # Arch Wiki: configure the new system inside arch-chroot
    with open(B / "configure-rootfs.sh") as fi:
        run("arch-chroot", "-N", ROOTFS, "/bin/bash", "-s", stdin=fi)

    # write the mirrorlist inside the chroot as well: it works regardless
    # of what the tree is owned by at this point
    with open(B / "mirrorlist", "rb") as fi:
        run("arch-chroot", "-N", ROOTFS, "/bin/sh", "-c",
            "cat > /etc/pacman.d/mirrorlist", stdin=fi)
    # the fixups need a uid the plain user cannot chown to (chowning to
    # root fails with EINVAL outside a namespace), and arch-chroot's own
    # namespace binds proc/sys/run/tmp plus six individual device nodes
    # into the tree — chown/chmod on those fail from inside as well. So
    # run the fixups on the bare tree (arch-chroot's mounts are gone with
    # its namespace) inside our own user namespace.
    run("unshare", "-U", "-r", "--", "sh", "-c",
        f"chown -Rh root:root {shlex.quote(str(ROOTFS))} && "
        f"chmod -R u+r {shlex.quote(str(ROOTFS))}")

    # configure must have created the gamer home; fail fast rather than
    # producing a tree without it (mkimage.py checks again)
    if not (ROOTFS / "home/gamer").is_dir():
        die("configure did not create the gamer home")

    # SSH public key for the gamer user; password logins are disabled, so
    # without a key the image has no SSH access at all
    sshpubkey = os.environ.get("BUILD_SSHPUBKEY")
    if sshpubkey:
        sshpubkey = Path(sshpubkey)
        if not sshpubkey.is_file():
            die(f"BUILD_SSHPUBKEY is not a file: {sshpubkey}")
        # install inside the chroot: the home may be root-owned by now
        with open(sshpubkey, "rb") as fi:
            run("arch-chroot", "-N", ROOTFS, "/bin/sh", "-c",
                "install -dm700 /home/gamer/.ssh && "
                "cat > /home/gamer/.ssh/authorized_keys && "
                "chmod 600 /home/gamer/.ssh/authorized_keys", stdin=fi)
    else:
        print("warning: BUILD_SSHPUBKEY unset; the image will have no SSH login",
              file=sys.stderr)
finally:
    os.unlink(conf.name)

print(f"rootfs built at: {ROOTFS}")
