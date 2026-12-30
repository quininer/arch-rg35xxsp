# linux-rg35xxsp

Linux kernel package for the Anbernic RG35XX SP (Allwinner H700), Arch Linux ARM aarch64.

## Sources

- Packaging: [archlinux/linux](https://gitlab.archlinux.org/bschnei/linux/-/tree/aarch64) PKGBUILD
  (kernel 7.3.11 from kernel.org + the arch1 patchset)
- Device support: [ROCKNIX H700](https://github.com/ROCKNIX/distribution/tree/next/projects/ROCKNIX/devices/H700)
  (patch series, kernel config, device trees, panel/wifi/bt firmware)

## Packages

- `linux-rg35xxsp` — vmlinuz (arm64 `Image.gz`), the raw `Image`, and
  modules in
  `/usr/lib/modules/7.3.11-arch1-1-rg35xxsp/`
- `linux-rg35xxsp-headers` — build tree for external modules
- `linux-rg35xxsp-dtbs` — all built device trees, including the Anbernic H700 variants

Device firmware (the Anbernic panel configurations, rtl8821cs Bluetooth
and rtw8821c Wi-Fi) is embedded into the kernel via
`CONFIG_EXTRA_FIRMWARE`, as in ROCKNIX — built-in drivers probe before
the rootfs is mounted and cannot load it from disk.
The cfg80211 regulatory database is embedded the same way (from Arch's
`wireless-regdb`; its signature verifies against the kernel-carried
`net/wireless/certs/wens.hex`).

## Config

`config` is ROCKNIX's H700 config, unmodified. `prepare()` trims platform
support unrelated to this device (KVM, virtio/9P, NFS/NFSD, IPVS, DSA,
BTRFS, PCIe, other-SoC pinctrl/ccu/phy/rtc/csi drivers, SCMI/SCPI, ...)
with `scripts/config`, and clears the ROCKNIX placeholders
(`CONFIG_INITRAMFS_SOURCE`, `CONFIG_DEFAULT_HOSTNAME`).

## Building

    makepkg -C

`-C` is required: the patch series creates new files, and re-running
`prepare()` on an already prepared tree fails (`patch` refuses to re-create
files and re-apply modifications).

## Notes

- The joypad device tree node (`rocknix-singleadc-joypad`, wired up by
  `h700-0140-*.patch`) is an out-of-tree module:
  <https://github.com/ROCKNIX/rocknix-joypad> — packaged separately.
- `CONFIG_DEBUG_INFO_NONE` (no BTF), inherited from the ROCKNIX config.
