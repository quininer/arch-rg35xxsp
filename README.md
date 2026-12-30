# rg35xxsp

Arch Linux ARM (aarch64) for the Anbernic RG35XX SP handheld
(Allwinner H700 / H616 family), built on the Arch Linux ARM repositories.

## Layout

| path                        | contents                                              |
| --------------------------- | ----------------------------------------------------- |
| `linux-rg35xxsp/`           | kernel, device trees, headers (see its `README.md`)  |
| `u-boot-rg35xxsp/`          | U-Boot 2026.01 with SPL, DDR4 defconfig               |
| `rocknix-joypad/`           | ROCKNIX ADC joypad driver (out-of-tree kernel module) |
| `linux-firmware-rg35xxsp/`  | panel configurations, Wi-Fi/BT firmware               |
| `rootfs-build/`             | rootfs and SD card image build                        |

## Build

Build the device packages first (aarch64 host), in `linux-rg35xxsp/`,
`u-boot-rg35xxsp/`, `rocknix-joypad/`, `linux-firmware-rg35xxsp/`:

    makepkg -s     # the kernel additionally needs -C (cleanbuild), see
                   # linux-rg35xxsp/README.md

Then build the rootfs and image:

    rootfs-build/build-rootfs.sh    # -> target/rootfs
    rootfs-build/mkimage.sh         # -> target/rg35xxsp-sdcard.img (+ .sha256)

`build-rootfs.sh` follows the Arch Wiki installation flow: `pacstrap`
installs the base system plus the device packages built above,
`arch-chroot` configures the system (`configure-rootfs.sh`). As root it is
the plain wiki flow; as an unprivileged user both tools switch to their `-N`
unshare modes. The build pacman config (ALARM mirrors in
`rootfs-build/mirrorlist`, shared package cache) is generated at run time.

Optionally `rootfs-build/package-rootfs.sh` additionally produces a rootfs
tarball and a standalone ext4 image.

## SD card image

`mkimage.sh` assembles the ROCKNIX H700 layout without loop devices
(partitions are built as bare files and merged with `dd`):

- `u-boot-sunxi-with-spl.bin` at 8 KiB on the raw disk
- FAT32 boot partition from sector 32768: `Image`, `dtb.img`,
  `extlinux/extlinux.conf` (`root=LABEL=rootfs`)
- ext4 rootfs after it

Flash with `dd` (or balenaEtcher) and boot.

## System defaults

- default user `gamer` (uid 1000), no password; root login disabled
- network: `dhcpcd` + `iwd`, SSH: `dropbear` (host key baked in at build
  time), all enabled at boot
- `LANG=C.UTF-8`, machine-id generated on first boot
