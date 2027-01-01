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
| `rg35xxsp-keymap/`          | uinput daemon: built-in gamepad buttons as keys      |
| `gameshell-git/`            | Slint application launcher (Git version)             |
| `rootfs-build/`             | rootfs and SD card image build                        |

## Build

Build the device packages first (aarch64 host), in `linux-rg35xxsp/`,
`u-boot-rg35xxsp/`, `rocknix-joypad/`, `rg35xxsp-quirks/`,
`rg35xxsp-keymap/`, `gameshell-git/`:

    makepkg -s     # the kernel additionally needs -C (cleanbuild), see
                   # linux-rg35xxsp/README.md

`gameshell-git` tracks the upstream Git repository. For an offline build from
the sibling checkout, set `GAMESHELL_GIT_URL` to its `file://` URL.

Then build the rootfs and image:

    sudo rootfs-build/mkrootfs      # -> target/rootfs + target/rootfs.tar.zst
    sudo rootfs-build/mkimg         # -> target/rg35xxsp-sdcard.img (+ .sha256)

`mkrootfs` injects an SSH public key for the `gamer` user from the
file named by `BUILD_SSHPUBKEY`; password logins are disabled, so without
a key the image has no SSH access at all:

    sudo env BUILD_SSHPUBKEY="$HOME/.ssh/id_ed25519.pub" rootfs-build/mkrootfs

`mkrootfs` follows the Arch Wiki installation flow: `pacstrap`
installs the base system plus the device packages built above,
`arch-chroot` configures the system (`configure-rootfs.sh`). Both run as
root so package ownership and install-script changes are preserved.
The build pacman config (ALARM mirrors in
`rootfs-build/mirrorlist`, shared package cache) is generated at run time.

`mkrootfs` creates a compressed rootfs archive with `bsdtar`; `mkimg` extracts
that archive into the image. Both scripts must run as root.
`mkrootfs` removes pacman's private keyring before building the archive, so
neither the archive nor the image contains private key material.

## SD card image

`mkimg` assembles a ROCKNIX H700-style layout. The ext4 rootfs is extracted from
the archive through a loop-mounted partition; the FAT boot partition is built
as a bare file and merged with `dd`:

- `u-boot-sunxi-with-spl.bin` at 8 KiB on the raw disk
- FAT32 boot partition from sector 32768: `Image`, `dtb.img`,
  `extlinux/extlinux.conf` (`root=PARTUUID=<disk-id>-02`)
- ext4 rootfs after it

The kernel's early root lookup does not support `root=LABEL=...`; the MSDOS
partition UUID avoids depending on the MMC device number.

Flash with `dd` (or balenaEtcher) and boot.

## System defaults

- default user `gamer` (uid 1000), no password — the tty accepts it
  (the default pam stack carries nullok); `gamer` may run sudo;
  root login disabled
- niri autostarts: tty1 logs `gamer` in and the login shell runs
  `niri-session -l`; exiting niri drops back to the shell
- SSH: `dropbear`, public-key logins only; the `gamer` authorized key
  comes from `BUILD_SSHPUBKEY` at build time, and `dropbear -R` generates
  a per-device host key on first boot
- network: `iwd` with built-in DHCP and `systemd-resolved`; WiFi power save is
  switched off by a udev rule (`iw`)
- GPU acceleration: kernel `panfrost` with `mesa`
- battery state: `upower`, started on demand over D-Bus (the dbus broker
  is enabled with its package)
- device quirks (`rg35xxsp-quirks`): RTL8821CS WiFi probe retry and
  power-save-off rule, panfrost copy-image workaround, cpufreq `schedutil`,
  GPU devfreq cap 600 MHz by default (`GPU_OVERCLOCK=1` selects 648 MHz),
  CPU boost off by default (`TURBO_MODE=1` enables it), THP, glibc and
  ROCKNIX-style VM/KSM low-memory tuning, second SD card slot
  (`mmcblk1p1`) auto-mounted at `/mnt` (mount point, owner and
  per-filesystem options configurable in `/etc/default/rg35xxsp-sdcard`)
- `rg35xxsp-keymap`: uinput daemon remapping the built-in gamepad's
  `BTN_*` buttons (which cannot travel the Wayland keyboard path) to
  plain `KEY_*` keys, so ordinary apps receive them as key presses
- system suspend: PSCI `SYSTEM_SUSPEND` runs an SRAM stub embedded in
  the bootloader's BL31 (DRAM keeps its contents across suspend)
- H700 suspend defaults to `mem`; the sleep hook mutes the DAC, turns off
  the LEDs, rfkills the Wi-Fi around suspend (ROCKNIX style), and
  restores the USB gadget (`alsa-utils` provides `amixer`).
  ROCKNIX's H700 `audiolatency=64` is a RetroArch setting; this image does
  not ship RetroArch, so no RetroArch configuration is generated
- `LANG=en_US.UTF-8`, machine-id generated on first boot

# Thanks

* Most of patches and optimisations come from [rocknix](https://github.com/ROCKNIX/distribution)
