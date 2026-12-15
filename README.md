<img src="assets/icon.svg" width="64" height="64" alt="">

# SalamiOS — native SteamOS on the OnePlus 11

An unofficial port of Valve's ARM64 SteamOS to the OnePlus 11 5G (`salami`, SM8550, Adreno 740). It runs natively on the phone, with no Android userspace, VM or streaming. It boots directly into Steam Gaming Mode and runs x86 games through FEX and Proton.

> **Unofficial.** This project is not affiliated with or endorsed by Valve, OnePlus or Qualcomm. This repository contains only original scripts, configuration and patches. It does **not** include SteamOS images, Steam, phone firmware or vendor blobs. You must obtain those yourself from their authorized sources.

## What works (tested on a CPH2451)

- Boots without a PC: boot logo, then Steam Gaming Mode in about 6 s
- Desktop Mode (KDE Plasma) and return to Gaming Mode
- Turnip Vulkan on Adreno 740, Gamescope on the 3216×1440 panel, touch
- Games: Teardown and Minecraft Dungeons via FEX + Proton
- Wi-Fi, USB-C OTG game controllers, volume keys
- Battery percentage, charging status and health
- Kernel thermal throttling

Suspend, Bluetooth audio and long thermal soak tests are not done yet. See [STATUS.md](STATUS.md) for the full log and evidence.

## Layout

| Path | Contents |
|---|---|
| `scripts/` | Host-side build scripts (kernel, initramfs, boot image) and helpers in `scripts/host/` |
| `patches/kernel/` | Kernel patches (panel bring-up, battery manager) |
| `configs/` | Kernel config fragments and device-tree overrides |
| `boot/initramfs/` | Diagnostic and shell initramfs sources |
| `device/salami/` | Systemd units, session scripts and `steamos-provision.sh` for the installed system |
| `docs/` | Build, recovery, decision log and port matrix |
| `sources.lock` | Pinned upstream revisions |

## Warning

Using this requires an unlocked bootloader and flashing a boot slot. It wipes `userdata`. Read [docs/recovery.md](docs/recovery.md) first. You use this at your own risk.
