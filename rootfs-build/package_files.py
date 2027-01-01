from pathlib import Path

B = Path(__file__).resolve().parent
WS = B.parent

KERNEL_PKGVER = "7.3.11"
KERNEL_PKGREL = "1"
KVER = f"{KERNEL_PKGVER}-arch1-{KERNEL_PKGREL}-rg35xxsp"


def package_path(directory, name, pkgver, pkgrel):
    return WS / directory / f"{name}-{pkgver}-{pkgrel}-aarch64.pkg.tar.zst"


KERNEL_PKG = package_path(
    "linux-rg35xxsp", "linux-rg35xxsp", KERNEL_PKGVER, KERNEL_PKGREL
)
DTB_PKG = package_path(
    "linux-rg35xxsp", "linux-rg35xxsp-dtbs", KERNEL_PKGVER, KERNEL_PKGREL
)
JOYPAD_PKG = package_path("rocknix-joypad", "rocknix-joypad", "ac1be0f", "2")
UBOOT_PKG = package_path("u-boot-rg35xxsp", "u-boot-rg35xxsp", "2026.01", "2")
QUIRKS_PKG = package_path("rg35xxsp-quirks", "rg35xxsp-quirks", "1", "11")
KEYMAP_PKG = package_path("rg35xxsp-keymap", "rg35xxsp-keymap", "1", "3")

LOCAL_PKGS = [KERNEL_PKG, DTB_PKG, JOYPAD_PKG, UBOOT_PKG, QUIRKS_PKG, KEYMAP_PKG]


def local_pkgs():
    packages = list(LOCAL_PKGS)
    gameshell_packages = list(
        (WS / "gameshell-git").glob("gameshell-git-*-aarch64.pkg.tar.zst")
    )
    if not gameshell_packages:
        raise FileNotFoundError(
            "missing local package: gameshell-git (build it first)"
        )
    packages.append(max(gameshell_packages, key=lambda path: path.stat().st_mtime))
    return packages
