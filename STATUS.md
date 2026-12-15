# SteamOS on OnePlus 11: bring-up status

**2026-12-09 01:45 EST — Owner-verified: the Steam UI is on the OnePlus 11 panel.** It works through the fallback launcher `device/salami/salami-steam-desktop`, which runs Gamescope (DRM, DSI-1) and then `/usr/bin/steam -steamos3`, started with `systemd-run --uid=1000 -p PAMName=login`. In Valve's Deck session, Steam installs the Deck client (668 MB; needs `STEAM_EXTRA_ARGS=` and the stuck `-child-update-ui` killed) but keeps Big Picture unmapped. Root cause not yet found.

**02:00 EST open blocker: Steam Deck first-run setup (OOBE) loops.** At boot the phone starts `salami-steam.service`, which runs Gamescope plus Steam; SDDM is masked. The owner reaches the OOBE language, time zone and Wi-Fi screens on the panel. After Wi-Fi, Steam runs `steamos-update --enable-duplicate-detection` (the stub exits 7) and logs `SetOOBEComplete` then `Restarting PC`. `IClientSystemManager::RestartSystem` returns without rebooting and the screen goes black. A manual `systemctl reboot` does not advance the OOBE, even with `CompletedOOBEStage1=1` in registry.vdf. Fixes applied: the update stub answers `--supports-duplicate-detection` with 0, `/usr/bin/jupiter-initial-firmware-update` stub exits 0 (mandatory-update check passes), reboot-param is `bootloader` (tmpfiles), and the Wi-Fi profile is no longer bound to the random MAC. Next: trace the RestartSystem implementation (steamos-manager or logind over D-Bus) and why it does not reboot, or find the stage-2 OOBE marker.

**Stage 4 in progress: official SteamOS ARM boots natively on the CPH2451.** Valve's Steam Frame image (SteamOS 0.3.0, build 20260922) is installed on the reformatted `userdata` partition (ext4, owner-approved wipe) and boots via RAM-only `fastboot boot` of `salami-cph2451-steamos.img`; no boot partition is flashed. systemd, SDDM autologin, Gamescope (DRM backend on DSI-1, 3216×1440@120, touch mapped), steamos-manager, Wi-Fi (ath12k, wpa_supplicant backend) and Steam (Deck mode) run. Owner-verified on the panel: Gamescope + vkcube (Turnip, Adreno 740) and touch. Steam's Big Picture window had not yet mapped while it self-updated over Wi-Fi; Steam login and a first game remain unverified.

## Stage 4 findings (2026-12-09)

| Problem | Root cause | Fix (file) |
|---|---|---|
| Panel black, `ABYP-ready stayed low` | OnePlus enables the Iris 7 only on project 22811 (downstream `dsi_iris_extended.c`, `dsi_iris_gpio.c`); 22861 drives the panel directly | `patches/kernel/0001-iris7-optional-for-non-22811.patch`, `configs/salami-22861.dtsi` |
| GPU `gpu hw init failed: -2`, GMU OOB timeouts | With one DRM device the GPU initialises at 0.8 s, before the rootfs holds `a740_zap` | Device firmware embedded in the private SteamOS image (`EXTRA_FIRMWARE`, `scripts/build-shell-initramfs.sh`); also starts ADSP/CDSP and Wi-Fi at boot |
| Gamescope VR backend | Frame image uses `--backend openvr` | `/usr/local/lib/salami/gamescope-session` (DRM backend, DSI-1, `--force-orientation left`, 1608×720 nested, Deck env) |
| Steam VR UI | `-deckard -vrgamepadui` in RUNSTEAM.sh, restored by Steam's health check | sed + `steam.service.d/salami.conf` forced copy |
| steamos-manager `EPERM` / exits | no tracefs; no `/dev/uinput` | kernel `FTRACE`, `INPUT_UINPUT` (+`UHID`, `HIDRAW`, `ZRAM`, `BINFMT_MISC`) |
| Gamescope abort in sd-bus | libseat fell back to logind; user not in `seat` | add `steamos` to `seat` |
| Wi-Fi `unavailable` | Steam selected iwd; kernel lacks AF_ALG/keyctl crypto | runtime: NM `wifi.backend=wpa_supplicant`; kernel crypto options added for next boot |

Artifacts: `artifacts/target/salami-cph2451-steamos.img` contains proprietary phone firmware and must never be redistributed. Provisioning: `device/salami/steamos-provision.sh` (run from the RAM shell). Host helpers: `scripts/host/{phone-sh,stream-to-phone,lp-extents}.py`; reboot-to-fastboot helper `device/salami/tools/reboot-bootloader.c`.

Not yet verified: Steam UI/login, game launch through FEX/Proton, audio, sustained thermal behaviour, persistent boot without a PC (needs flashing a boot slot — separate approval).

## Stage 2–3 target run (2026-12-08 23:26–23:31 local)

| Item | Evidence (logs/stage2-shell/) |
|---|---|
| Artifact | `artifacts/target/salami-cph2451-shell.img`, SHA-256 `15ba8288575fd7aacc9c989a031fdd07884ee43ba8b775cbb794a83dd1eccbb6`. Kernel 7.3.5-salami-target-shell, modules off (all drivers built in) |
| USB | Composite `VID_1D6B&PID_0104`. Windows bound UsbNcm (host got 192.168.77.10 by DHCP) and ACM (COM5). telnetd on 192.168.77.2:2323. Host helper `scripts/host/phone-sh.py`. Push of 296 MB tar ran at ~40 MB/s |
| Display | card1 msm-kms, DSI-1 `connected`/`enabled`, mode 1440x3216, fb0 msm-kmsdrmfb |
| Power | ADSP started after copying `adsp*` from read-only `modem_b` (vfat). battmgr: 71 %, 27.6 °C, health Good, 8.23 V. USB online 4.88 V. UCSI source online |
| Thermal/CPU | 47 zones. CPU/GPU 31–33 °C, skin 28.8–29.0 °C at idle/kmscube. cpufreq 1.23/1.79/2.09 GHz clusters |
| GPU | Firmware: `a740_sqe.fw`, `gmu_gen70200.bin` (linux-firmware) in initramfs. `a740_zap.*` came from the vendor_b erofs (super slot-1 LP metadata: sector 12259328, 1053152 sectors), mounted via a read-only loop. debugfs: chip 43050a01, gpu-initialized 1, rbbm-status 0. devfreq 220–680 MHz |
| Vulkan | `vulkaninfo --summary` in an Alpine 3.22 aarch64 chroot in tmpfs: `Turnip Adreno (TM) 740`, driverID MESA_TURNIP, Mesa 25.1.9, apiVersion 1.4.311, PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU |
| GLES/display | `kmscube -D /dev/dri/card1`: GLES 3.2, renderer FD740. 600 frames in 10.1 s (vsync ~60 Hz). No kernel errors |
| Storage safety | All sd* set read-only by init for 60 s. Only modem_b, dsp_b and vendor_b were mounted, all read-only |
| Rollback | `reboot -f` from the shell. adb back after ~60 s. Slot `_b`, incremental 1792510123 |

Build: `PROFILE=shell STAGE2_INPUTS=$HOME/salami-build/stage2-inputs bash scripts/build-target-diagnostic.sh $HOME/salami-build/mainline $HOME/salami-build/target-shell`. Inputs: Ubuntu `busybox-static_1.36.1-6ubuntu3.1_arm64.deb` (deb SHA-256 d96535e0…eaafc) and linux-firmware a740_sqe/gmu_gen70200 (hashes pinned in `scripts/build-shell-initramfs.sh`). Firmware copied from the phone is kept in the ignored `private/firmware/` folder and must not be redistributed.

Not yet verified: touch input, audio, Wi-Fi/Bluetooth, a sustained thermal load, 120 Hz, suspend, and display after kmscube exits (fbcon restore).

## Stage 1 target run (2026-12-08 22:49 local)

| Step | Evidence |
|---|---|
| Pre-test | `fastboot getvar`: current-slot b, unlocked yes, product kalama. crDroid 13.0, incremental 1792510123 |
| Artifact | `artifacts/target/salami-cph2451-diagnostic.img`, 89,743,360 bytes, SHA-256 `e8d5c175057a195d4d8bb14d67e125ac062f513f7dbab5d6960fa061b9e02f36`. Built by `scripts/build-target-diagnostic.sh` |
| Boot | `fastboot boot` returned OKAY at 22:49:46. Within 4 s Windows enumerated `USB\VID_0525&PID_A4A7` (Linux g_serial) as COM3 |
| Native PID 1 | COM3 read `salami diagnostic PID 1: board=salami arch=aarch64 proc=ok sysfs=ok devtmpfs=ok` repeatedly at 1 Hz |
| Rollback | Gadget disconnected at 22:53:34, adb returned 22:53:50. `sys.boot_completed=1`, slot `_b`, incremental 1792510123, kernel `5.15.220-g7ec40be85325`. Original state confirmed |

The image is the pinned mainline kernel `f2941a66` with the native-salami patch series `f0dde104`, configured as that port's own build does: defconfig + qcom.config + `kernel/kernel.config`, modules off, legacy g_serial on. One change from the reference: the fdt-handoff predicate targets `oplusboot.prjname=22861` instead of 22811. Lineage's salami overlay lists 22811 and 22861 under one board description, and the handoff imports memory and reservations from the bootloader's tree. The ~4 min runtime exceeded the 90 s design because each per-second `close()` on ttyGS0 waits for the buffer to drain when no host is reading. The init should keep one fd open.

Build (WSL, local tools prefix `~/salami-build/tools/usr` supplying flex/bison/m4 and libssl headers via PATH, BISON_PKGDATADIR, HOSTCFLAGS, HOSTLDFLAGS):

```sh
bash scripts/build-target-diagnostic.sh "$HOME/salami-build/mainline" "$HOME/salami-build/target"
```

## Earlier host-only results

The sections below predate the target run.

## Connected unit

| Measurement | Read-only result |
|---|---|
| Product | OnePlus 11 CPH2451, OP594DL1, SM8550. Kernel command line contains `oplusboot.prjname=22861` |
| Android | crDroid v13.0-20261020, Android 17, incremental 1792510123, Android patch 2026-10-01, vendor patch 2026-09-01 |
| Kernel | `5.15.220-g7ec40be85325`, 4096-byte pages, 15,506,544 KiB MemTotal, CPUs 0–7 |
| Boot metadata | Owner confirms the bootloader is unlocked. Slot B. crDroid exposes flash.locked=1, vbmeta.device_state=locked, verifiedbootstate=green, verity enforcing. These are Android-reported values |
| ADB | Authorized shell UID 2000. `su -c 'id -u'` returned “su: inaccessible or not found”. The shell cannot read the active boot block device |
| Graphics and thermal | KGSL reports Adreno740v2. DRM lists DSI-1, two virtual connectors, card0 and renderD128. Android wm reports 1080×2412. Found 110 thermal zones |

## Build and test evidence

The downstream source set came from the signed nightly's published build manifest dated 2026-12-04. Kernel `a3039b28d0a9`, modules `9c16bd242fa0`, device trees `52c8ba59b145`. The running crDroid kernel suffix resolves to `7ec40be85325cd747f735c05478bf22df2241d82`. Complete references and licenses are in [sources.lock](sources.lock). The firmware list for the Lineage reference names CPH2449_16.0.5.1301(EX01), which is source provenance only.

| Artifact | Bytes | SHA-256 | Validation |
|---|---:|---|---|
| `artifacts/downstream/salami-lineage-diagnostic-init_boot.img` | 380928 | `f0f39a9b9ebcc435c1dd5ddedf2015f12653049a157e59b9de1c22c8bd2f383e` | Repeated build identical. Header fields and LZ4 contents verified. Unpacked ramdisk booted with the released 5.15.223 kernel in QEMU |
| `artifacts/diagnostic/salami-diagnostic-unsigned.img` | 7172096 | `ed4b8397b141eca9f709794a58a16079c521d02ab30fced205db310efb1651e2` | Repeated build identical. ARM64 kernel, embedded and appended DTB, embedded cpio, v4 header and size verified. Raw kernel booted in QEMU. Board handoff selects PHB110 project 22811 |

Host commands and normal checkout layout are in [docs/build.md](docs/build.md). The local downstream kernel checkout used the directory name `kernel` next to `sm8550-modules` and `sm8550-devicetrees`.

```sh
bash scripts/build-downstream-dtbs.sh "$HOME/salami-build/kernel" "$HOME/salami-build/downstream-config"
bash scripts/build-downstream-init.sh "$HOME/salami-build/kernel"
bash scripts/build-diagnostic.sh "$HOME/salami-build/mainline" "$HOME/salami-build/diagnostic"
bash scripts/test-diagnostic.sh
```

- All four published Lineage image hashes matched. All 307 vendor ramdisk modules returned the expected release vermagic. All 21 files in the declared dependency closure for the selected USB controller/PHY/repeater modules were present. Device-tree supplier ordering and real module probing remain untested.
- All three compiled salami overlays contain project 22861 and board-id words `10008 0` in hex. Their project lists also include other variants. An individual overlay's presence does not identify the unit's precise hardware revision.
- Downstream QEMU emitted `board=other arch=aarch64 proc=ok sysfs=ok devtmpfs=failed` and rebooted. A second emulated run supplied the observed project argument, emitted `board=salami`, and restarted at 95.27 s of guest uptime. This exercised the 90-second diagnostic window. Static console and kmsg nodes worked with devtmpfs disabled.
- Mainline QEMU emitted `board=other arch=aarch64 proc=ok sysfs=ok devtmpfs=ok` and rebooted. Logs are in `logs/downstream-qemu.log`, `logs/downstream-project-qemu.log`, `logs/lineage-dt.log` and `logs/qemu-diagnostic.log`.

## Files and decisions

The implementation is in `boot/initramfs/init.c`, `configs/diagnostic-arm64.config`, `configs/salami-diagnostic.dtsi`, `configs/lineage-20261204.sha256`, and `scripts/{build-initramfs,build-downstream-init,build-downstream-dtbs,build-diagnostic,test-diagnostic}.sh`. Host inspection and source acquisition use `scripts/{fetch-inputs,check-release-modules,validate-diagnostic}.py`. The [port matrix](docs/port-matrix.md), [decision log](docs/decision-log.md) and [recovery/test plan](docs/recovery.md) record the reference comparisons and remaining gates.

## Next gate

Stage 4 (SteamOS/Steam MVP). The owner chose to reformat `userdata` (sda14, ~186 GiB) as OnePlus 11 port storage. That wipes crDroid data; the slots, firmware and bootloader stay untouched. Confirm with the owner immediately before running mkfs. The kernel stays RAM-booted with `fastboot boot`, and the root lives on userdata, so no boot partition needs flashing. Required work: an ARM64 rootfs with Mesa Turnip, Gamescope and FEX; an authorized Steam ARM64 client or SteamOS ARM userspace (check Valve's Steam Frame image and its license); phone firmware installed in the rootfs; and a thermal guard before any game load.

## 2026-12-09 14:28 UTC — OOBE loop fixed, Steam sign-in screen reached (target-verified via webcam)
- Root cause: the Steam Frame image ships `/etc/steamos-oobe-image`. Steam's `SteamClient.System.IsDeckFactoryImage()` returns true when it exists, and `GetOOBEStage1Complete()` = `oobe_completed && !IsDeckFactoryImage()`, so setup could never complete (the RestartPC was a red herring).
- Fix: moved the marker to `/var/lib/salami/steamos-oobe-image.bak` on the phone, restarted `salami-steam`; Gaming Mode now shows the Sign in screen (QR + account name). Ported to `device/salami/steamos-provision.sh` (identity section).
- Boot used: RAM `fastboot boot artifacts/target/salami-cph2451-steamos.img` (unchanged image). Nothing flashed.
- Next: owner signs in (QR or typed; credentials never logged), then first native/FEX/Proton title.

## 2026-12-09 14:45 UTC — controllers: Bluetooth up, gamepad drivers added
- Kernel (steamos profile) now also enables INPUT_JOYDEV/JOYSTICK_XPAD(+FF), HID_MICROSOFT/SONY/NINTENDO/STEAM/LOGITECH, BT_LE. Image `artifacts/target/salami-cph2451-steamos.img` sha256 d1ea6c72b400a6d1c75bbc52cc759bf221c7670d1d32cb5899fecd675a4c2434 (RAM-booted, target-verified booting + signed into Steam).
- Bluetooth: WCN7850 over UART loads qca/hmtbtfw20.tlv + hmtnv20.bin, but stays "Unconfigured controller" (missing public-address). New `salami-bt-addr` (+ .service, embedded in steamos-provision.sh) sets a locally administered address derived from /etc/machine-id; btmgmt needs a tty, so it runs under script(1). Manual run verified: hci0 Powered: yes. Boot-time run not yet verified.
- USB controller: single USB-C port is in gadget mode for the debug link; host mode via UCSI role switch untested.
- Seen once: panel went dark (CRTC active, backlight 1433) around the time of a BT restart / short power-key press; `systemctl restart salami-steam` re-initialised the panel. Suspend/power-key handling unverified — avoid pressing power.
- Wipe-safe: nothing flashed.
- 14:48: 8BitDo Ultimate 2C (Switch mode, "Pro Controller") paired via bluetoothctl; needed `ClassicBondedOnly=false` in /etc/bluetooth/input.conf (bluetoothd: "Rejected connection from !bonded device"). hid-nintendo binds (Pro Controller + IMU), Steam Input creates its virtual X-Box 360 pad. Steam's own Bluetooth page says "use your OS settings" in the current launch mode, so pairing is done via bluetoothctl for now.

## 2026-12-09 14:53 UTC — FIRST GAME RUNNING (Stage 4 MVP gate: target-verified, pending audio/thermal soak)
- BattleBlock Theater (AppID 238460, Windows x86) launched from Gaming Mode via Proton 11.0-3 (ARM64) + FEX on Steam Linux Runtime 4.0 arm64; reached the main menu (gamescope screenshot captured). Controller: 8BitDo Ultimate 2C over Bluetooth.
- Snapshot while at menu: GPU devfreq 615 MHz, hottest CPU zone 63.3 °C. Audio not yet brought up. No sustained-load thermal test yet.
- Monitoring tip: `gamescopectl screenshot /tmp/s.png` as steamos (XDG_RUNTIME_DIR=/run/user/1000) captures the panel without a camera.
- 15:05: Steam overlay / Quick Access made the game "shrink" to a ~128x24 box top-left = Wine's minimized window (focus loss). Launcher `device/salami/salami-steam-desktop` now runs gamescope with `--steam --xwayland-count 2` + STEAM_MULTIPLE_XWAYLANDS=1 and Valve's STEAM_GAMESCOPE_* env; Steam stays on :0, games run on :1 (verified DISPLAY=:1 for BattleBlockTheater.exe). Overlay re-test pending owner. Previous launcher kept on phone as /usr/local/bin/salami-steam-desktop.prev.
- 15:04: overlay re-test passed (owner: "runs great", game stays fullscreen with menus). Performance overlay was greyed out: launcher now passes `--mangoapp` and Valve's env (GAMESCOPE_MANGOAPP_SOCKET_DISABLE=0, STEAM_USE_MANGOAPP=1, STEAM_MANGOAPP_PRESETS_SUPPORTED=1, STEAM_MANGOAPP_HORIZONTAL_SUPPORTED=1, MANGOHUD_CONFIGFILE=mktemp). mangoapp process running after restart; toggle test pending owner.
- 15:12: Performance overlay: mangoapp now draws (tiny, top-left) but the Quick Access "Performance Overlay Level" slider/advanced view do not respond; MANGOHUD_CONFIGFILE stays empty. Candidate cause: Steam SystemPerfManager logs "OnSystemDisplayStateChanged: no primary display" every start (per-game perf profile has no display to bind). Also: with two Xwaylands Steam's "Native" game resolution became 3216x1440 (was 1608x720) — games now render at full panel res; set a lower per-game/max game resolution or fix the mode list. steamos-manager also logs SetWifiBackend failures (harmless: NM keeps wpa_supplicant). Open.

## 2026-12-09 15:25 UTC — speakers working (target-verified by owner ear)
- Kernel: `-e SND_SOC_TFA987X` (native-salami driver; was dropped because MODULES=n turned its =m into n). Image sha256 59a939784d71263a0dc2fc774b8fe653d53403a2620f70971f187ffc9f61b506. dmesg: both TFA9873 rev 0x0b73 probe; card 1 "salamisnd".
- Topology: built on the phone from native-salami audio/salamisnd.m4 + linux-msm/audioreach-topology 592149f12d1606ba905f4a70dfa4d436c3aac160 → /usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin (sha256 1c8e1e9f…). UCM from native-salami (conf.d/sm8550/salamisnd.conf, OnePlus/salami/HiFi.conf).
- Root cause of silence after card came up: Steam Frame WirePlumber spatializes every stream through vraudiocompositor LADSPA (absent) → streams never link. Fix: /etc/wireplumber/wireplumber.conf.d/99-salami-no-spatial.conf (node.stream.enable-spatial-audio=false).
- No speaker protection (native-salami warns): avoid long full-volume playback.
- BT address service hardened: retries until controller is configured (first-boot race with QCA firmware load). All ported to steamos-provision.sh.

## 2026-12-09 15:45 UTC — Steam session parity (target-verified: Fold camera + gamescope screenshots + owner)
- Launcher `device/salami/salami-steam-desktop`: gamescope `--steam --xwayland-count 2 --mangoapp` + Valve session env, Steam `-gamepadui -steamos3`. With -steamos3: Steam display manager uses the gamescope Wayland protocol (was X11 "no primary display"), performance overlay level works (MANGOHUD_CONFIGFILE gets preset=N), Steam Settings→Bluetooth works (owner), brightness slider appears. `-steamdeck` dropped (not needed).
- Steam picks a 16:9 UI mode (1920x1080) on the 3216x1440 panel → pillarbox + 16:9 "Native" game res. `device/salami/salami-steam-ui-mode` (started by the launcher) holds :0 at 1608x720 via GAMESCOPE_XWAYLAND_MODE_CONTROL "0,1608,720,0"; game Xwayland :1 follows (1608x720 verified). Note gamescope's process name is `gamescope-wl`.
- Power: suspend/hibernate targets masked, logind ignores power/suspend keys (`/etc/systemd/logind.conf.d/99-salami.conf`) — resume is unverified and a hung suspend would force a restart into Android.
- Provision script now also installs the session, UI-mode keeper, salami-steam.service (sddm masked), jupiter-initial-firmware-update stub, NM wpa_supplicant backend. Not yet re-run end-to-end from a fresh rootfs.
- Open: power button does nothing (no screen-off), FPS/perf under load not measured, thermal soak not done, MangoHud overlay sizing at 1608x720 to re-check, Bluetooth audio untested, kernel image only RAM-booted (persistent boot needs flash approval).

## 2026-12-09 17:35 (phone clock) — enterprise Wi-Fi, Desktop Mode, persistent-boot prep
- Enterprise Wi-Fi: NetworkManager refused the Steam user ("Insufficient privileges"); polkit rule `device/salami/50-salami-networkmanager.rules` → eduroam activated (target-verified, DHCP lease).
- Thermal logger `device/salami/salami-thermal-log` → /var/log/salami-thermal.log (5 s: hottest zone, GPU freq, CPU policy freqs, battery).
- Desktop Mode hung ("loading" forever): steamos-manager writes SDDM's one-shot `/etc/sddm.conf.d/zzt-steamos-temp-login.conf` and stops the user graphical-session.target; SDDM is masked and Steam runs in salami-steam.service, so nothing switched. Fix:
  - `salami-session-switch.path` (PathExists on that file) → `/usr/local/sbin/salami-session-switch` (root): consumes it, leaves `/run/salami/desktop-once`, restarts salami-steam.service.
  - `salami-steam.service` ExecStart → `/usr/local/bin/salami-session` (dispatcher: desktop-once → `salami-plasma-desktop` (startplasma-wayland), else `salami-steam-desktop`). Restart=always (Plasma logout returns to Gaming Mode), TimeoutStopSec=6 (gamescope ignores SIGTERM after Steam exits).
  - KWin needs a logind-active seat session: service now has TTYPath=/dev/tty1 + XDG_SESSION_CLASS=user (cage@.service pattern) → session on seat0/tty1, class user.
  - `salami-plasma-output` sets DSI-1 rotation left, scale 2 (kscreen: 1608x720 logical).
  - `~/Desktop/return-to-gaming-mode.desktop` (Plasma logout).
  - Target-verified: `steamos-session-select plasma` (Steam's path) → plasmashell up; Plasma logout → gamescope + Steam back. All folded into steamos-provision.sh (syntax-checked, not re-run end-to-end).
- Persistent boot prep: boot_b (sde45, 192 MiB, crDroid) backed up to `private/backup/boot_b-crdroid.img`, sha256 113d410da33ee7d13ff0e01b4e7de14acba2760a7168648cac52465020fec7a2 (matches on-device read). Image is INITRAMFS_FORCE + CMDLINE_FORCE, so vendor_boot/init_boot ramdisks and the bootloader cmdline are ignored; flashed boot should behave as `fastboot boot`. NOT flashed — awaiting owner approval for `fastboot flash boot_b`.
- Next: on approval, flash boot_b, drop `/etc/tmpfiles.d/salami-reboot-bootloader.conf` (reboots should then boot SteamOS), verify cold boot without PC. Rollback: Vol-down+Power → fastboot → `fastboot flash boot_b private/backup/boot_b-crdroid.img`.

## 2026-12-09 ~18:15 (phone clock) — persistent boot (target-verified)
- Owner approved `fastboot flash boot_b artifacts/target/salami-cph2451-steamos.img` (sha256 59a93978…). Flashed OK. Cold boots and `systemctl reboot` now come up in OnePlus 11 port Gaming Mode without the PC (verified three times). Reboot-to-fastboot tmpfile removed (`/etc/salami-reboot-bootloader.conf.disabled` on the phone). Rollback: Vol-down+Power → fastboot → `fastboot flash boot_b private/backup/boot_b-crdroid.img` (sha256 113d410d…).
- Black panel on the first Gamescope start after boot (image composited, CRTC active, backlight on; a service restart power-cycled the panel and fixed it). Fix: `ExecStartPre=+-` fbdev blank 4/0 power-cycle in salami-steam.service. Owner confirmed Steam visible after a cold boot.
- Wi-Fi did not autoconnect after reboot: Steam bound eduroam to a MAC that differs from wlan0's (WCN7850 has no provisioned MAC; QCA default). Fix: NM `wifi.cloned-mac-address=stable` plus `salami-nm-unbind-mac.path`, which strips `mac-address=` from profiles. eduroam autoconnected on the next boot.
- Desktop Mode verified via Steam's own path (see entry above). Provision script synced.
- Open: power button (screen off), Bluetooth audio, thermal soak, Teardown run, Plasma touch/rotation check by owner, sources.lock (audioreach-topology 592149f1).

## 2026-12-09 (phone clock 00:20) — boot logo, faster Steam start (target-verified by owner)
- Steam session no longer waits for network-online.target. That was ~11 s of black panel; `systemd-analyze` went from 16.2 s to 5.6 s, and salami-steam is active at 5.6 s. eduroam still autoconnects.
- Boot logo: `salami-splash.service` (sysinit, after vconsole-setup) writes `/var/lib/salami/splash.xrgb` to /dev/fb0. That file is rendered once on the phone by `salami-splash-render` (stdlib Python PNG decoder) from the image's own `/usr/share/steamos/steamos.png`, at 2x, rotated CCW for the portrait panel. The owner confirmed it is the right way up. salami-steam's ExecStartPre redraws it after the fbdev power-cycle.
- Console quiet: systemd `ShowStatus=no` (`/etc/systemd/system.conf.d/50-salami-quiet.conf`), `kernel.printk = 3 4 1 7` (`/etc/sysctl.d/50-salami-quiet-console.conf`). The splash sets printk too. Before this, systemd status and ADSP/codec warnings printed over the logo. Owner: "Logo, then Steam".
- All in steamos-provision.sh (syntax-checked).

## 2026-12-10 — slot fallback after ~7 boots: root cause and fix (target-verified)
- Symptom: after power-off → unplug → power-on the panel stayed black; host saw 05c6:900e (Qualcomm crash-dump mode), looping. The owner reached fastboot with Vol-down+Power.
- Root cause: `current-slot: a`. ABL A/B state lives in GPT attribute bits of boot_a/boot_b on LUN4 (/dev/sde): bits 48-49 priority, 50 active, 51-53 retries, 54 successful, 55 unbootable. Android's boot_control HAL marks each boot successful; OnePlus 11 port never did. ABL counted boot_b retries 7→0, marked it unbootable (attr 0x0082…) and fell back to crDroid on slot a, which crashed into ramdump because userdata now holds OnePlus 11 port. The power-off/unplug was incidental: it was simply the 7th boot.
- Fix (owner approved both): `fastboot set_active b`; `device/salami/salami-mark-boot-successful` + `salami-boot-success.service` (graphical.target, after salami-steam). These set successful=1, unbootable=0, retries=7 on the active boot_X entry. ABL updates only the primary GPT and leaves the backup's entries CRC stale, so the tool requires the backup entries to be byte-identical to the primary apart from the boot_a/boot_b attributes, then writes both copies identical with recomputed CRCs and re-verifies them. Result 0x0f7f000000000000, the same value boot_a had as the healthy active slot. Two further reboots: boot_b stays tries=7 successful=1.
- Backups: `private/backup/sde-gpt-head6-tail5.bin` (LUN4 GPT before set_active, sha256 d59e4105…); on-phone `/var/lib/salami/sde-gpt-{head,tail}-pre.bin` (after set_active, before the first mark).
- Host helper (unused, kept): `scripts/host/sahara-reset.py` sends a Sahara RESET to 05c6:900e. It needs a WinUSB driver.
- If it ever falls back again: Vol-down+Power → fastboot → `fastboot set_active b` → boot; the service re-marks the slot.

## 2026-12-10 — USB host (OTG) controllers, volume buttons (target-verified)
- The steamos profile no longer pins dwc3 to peripheral. `configs/salami-usb-peripheral.dtsi` (split from salami-diagnostic.dtsi) is now applied only to the diagnostic and shell profiles. The steamos image keeps the board's `dr_mode = "otg"` + `usb-role-switch` + pmic_glink connector, with UCSI driving the role.
- Image `artifacts/target/salami-cph2451-steamos.img` sha256 f4d7880c8d5471322c7210e722654cbf5f9f152e3ab73e3577536a0d97854d43. Previous kernel kept as `salami-cph2451-steamos-peripheral-59a93978.img`. RAM-booted first: the PC NCM link still works (role=device). Owner plugged in a GameSir X5 Lite: role switched to host, the controller enumerated (usb 1-1 plus input nodes), and Teardown and Minecraft Dungeons played well. Back on the PC the role returned to device and NCM came back. Owner approved the flash to boot_b; done. Boot OK, slot still tries=7/successful.
- Volume keys showed the OSD but did not change the volume. Steam log: `CSystemAudioController handle volume keys: 0`. Fix: `export STEAM_ENABLE_VOLUME_HANDLER=1` in salami-steam-desktop (the Frame image never sets it). Verified with an injected uinput KEY_VOLUMEDOWN x3: default sink 0.53→0.38, `handle volume keys: 1`. Keycodes were already right (resin 115 = up, gpio-keys 114 = down).
- Open: power button screen-off, Bluetooth audio, headphones/USB audio, thermal soak (Teardown runs), mic, Plasma touch/rotation check, suspend (masked).

## 2026-12-10 — Desktop Mode Wi-Fi, charging status, battery health (target-verified by owner)
- Plasma showed no Wi-Fi: the Frame image has no plasma-nm. Installed `plasma-nm` 6.0.4 (+ networkmanager-qt, modemmanager deps) from the image's own pinned repos with pacman; ModemManager masked. Systray `shownItems` now includes networkmanagement, battery and volume (`~/.config/plasma-org.kde.plasma.desktop-appletsrc`, backup `.bak-salami`). Owner: Wi-Fi applet works.
- Wi-Fi dropped on every Steam start: Steam → steamos-manager SetWifiBackend → NetworkManager restart (8× in one boot). Drop-in `NetworkManager.service.d/50-salami-no-manual-stop.conf` (RefuseManualStop=yes). Verified that `steamosctl set-wifi-backend iwd` is refused and NM stays up.
- Kernel patch `patches/kernel/0002-battmgr-oplus-sm8550-status-and-capacity.patch` (qcom_battmgr, OPLUS_BATTMGR_SM8550):
  - STATUS → Discharging when neither USB nor wireless input is online. The firmware keeps BATT_STATUS at "charging" after unplug.
  - Plug and Type-C notifications also signal bat_psy.
  - CHARGE_FULL exposed. The firmware's CHARGE_FULL_DESIGN (4.0 Ah) is on a different scale from CHARGE_FULL (~1.88 Ah, BATT_SOH 100), so design = full × 100 / SOH. Health then equals the firmware's own SOH estimate. Previously Steam showed 0% (ENODATA).
- Image sha256 fe7198d682d3ccb1eb9e98b28be39e9989e2440fa5b57d5195269e8b84fa2325. RAM-tested; owner reported "tested everything and it all works"; flashed to boot_b with approval. Slot still tries=7/successful.
- Build note: the steamos DTB step intermittently fails with a random "syntax error" line in sm8550.dtsi. Re-running after deleting `.sm8550-oneplus-salami.dtb.*` succeeds, probably a parallel make race on the .dts.tmp. Retry loop used.

## 2026-12-10 — sleep: assessed, deferred by owner
- The kernel offers `freeze mem disk`, with mem_sleep `s2idle [deep]` (PSCI). rtc-pm8xxx is available for timed wake tests. The suspend targets are still masked and logind ignores the power key. Now that boot_b is persistent, a hung suspend recovers with a forced restart (Power+VolUp) into OnePlus 11 port rather than Android.
- Proposed: a timed `rtcwake -m freeze -s 15` test, then `deep`. If unreliable, fall back to a power-button screen-off/idle mode. Owner chose to wait; nothing was tried.
