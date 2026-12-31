# rg35xxsp

Arch Linux ARM (aarch64) for the Anbernic RG35XX SP handheld
(Allwinner H700 / H616 family), built on the Arch Linux ARM repositories.

## Layout

| path                        | contents                                              |
| --------------------------- | ----------------------------------------------------- |
| `linux-rg35xxsp/`           | kernel (device firmware embedded), device trees,     |
|                            | headers (see its `README.md`)                        |
| `u-boot-rg35xxsp/`          | U-Boot 2026.01 with SPL, DDR4 defconfig               |
| `rocknix-joypad/`           | ROCKNIX ADC joypad driver (out-of-tree kernel module) |
| `rg35xxsp-quirks/`          | device quirks and tuning (WiFi probe retry, perf)    |
| `rootfs-build/`             | rootfs and SD card image build                        |

## Build

Build the device packages first (aarch64 host), in `linux-rg35xxsp/`,
`u-boot-rg35xxsp/`, `rocknix-joypad/`, `rg35xxsp-quirks/`:

    makepkg -s     # the kernel additionally needs -C (cleanbuild), see
                   # linux-rg35xxsp/README.md

Then build the rootfs and image:

    rootfs-build/build-rootfs.py    # -> target/rootfs
    sudo rootfs-build/mkimage.py    # -> target/rg35xxsp-sdcard.img (+ .sha256)

`build-rootfs.py` injects an SSH public key for the `gamer` user from the
file named by `BUILD_SSHPUBKEY`; password logins are disabled, so without
a key the image has no SSH access at all:

    BUILD_SSHPUBKEY=~/.ssh/id_ed25519.pub rootfs-build/build-rootfs.py

`build-rootfs.py` follows the Arch Wiki installation flow: `pacstrap`
installs the base system plus the device packages built above,
`arch-chroot` configures the system (`configure-rootfs.sh`). Both run in
their `-N` unshare modes, so the rootfs installation needs no privileges.
The build pacman config (ALARM mirrors in
`rootfs-build/mirrorlist`, shared package cache) is generated at run time.

`build-rootfs.py` can run as a regular user. `mkimage.py` must run as root
(for example with `sudo`), because the rootfs can contain execute-only files
that an unprivileged user cannot read.

## SD card image

`mkimage.py` assembles the ROCKNIX H700 layout. The ext4 rootfs is populated
through a loop-mounted partition; the FAT boot partition is built as a bare
file and merged with `dd`:

- `u-boot-sunxi-with-spl.bin` at 8 KiB on the raw disk
- FAT32 boot partition from sector 32768: `Image`, `dtb.img`,
  `extlinux/extlinux.conf` (`root=LABEL=rootfs`)
- ext4 rootfs after it

Flash with `dd` (or balenaEtcher) and boot.

## System defaults

- default user `gamer` (uid 1000), no password — the tty accepts it
  (the default pam stack carries nullok); `gamer` may run sudo;
  root login disabled
- niri autostarts: tty1 logs `gamer` in and the login shell runs
  `niri-session -l`; exiting niri drops back to the shell
- SSH: `dropbear`, public-key logins only; the `gamer` authorized key
  comes from `BUILD_SSHPUBKEY` at build time, the host key is baked in
  at build time
- network: `dhcpcd` + `iwd`; WiFi power save is switched off by a udev
  rule (`iw`)
- GPU acceleration: kernel `panfrost` with `mesa`
- battery state: `upower`, started on demand over D-Bus (the dbus broker
  is enabled with its package)
- device quirks (`rg35xxsp-quirks`): RTL8821CS WiFi probe retry and
  power-save-off rule, panfrost copy-image workaround, cpufreq `schedutil`,
  GPU devfreq cap 648 MHz, THP and glibc low-memory tuning
- system suspend: PSCI `SYSTEM_SUSPEND` runs an SRAM stub embedded in
  the bootloader's BL31 (DRAM keeps its contents across suspend)
- `LANG=en_US.UTF-8`, machine-id generated on first boot
