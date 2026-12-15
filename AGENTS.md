# AGENTS.md — Native SteamOS on OnePlus 11 (salami)

## Mission
Act as the lead systems engineer and implement a working, reproducible native ARM64 SteamOS gaming port for the OnePlus 11 5G (SM8550, Adreno 740). Prioritize maximum **sustained real gaming performance**, direct hardware access, compatibility, and recoverability. Do not merely write a proposal: inspect sources, implement patches, build artifacts, run available tests, and maintain evidence. No Android host, VM, chroot-on-Android, or remote streaming qualifies as the final solution. A downstream Android-derived Linux kernel is acceptable and preferred initially; Android userspace is not required.

The owner wants the fastest practical route to a working gaming system, not kernel purity. Working title: SalamiOS. This is an unofficial project; do not imply Valve endorsement.

## Non-negotiable operating rules
- Work autonomously on reversible host-side tasks. Inspect existing workspace and preserve user changes. Do not reset, clean, overwrite, commit, push, publish, or open PRs without authorization. Never expose credentials or personal device identifiers in logs.
- Before requesting user help, exhaust local evidence and upstream documentation. Batch genuinely necessary physical-device actions into concise instructions. Never pretend hardware tests occurred when only compilation or emulation was possible.
- Do not flash, erase, repartition, unlock/relock, change active slot, disable verified boot, or modify persistent phone storage without explicit approval for that specific operation. Never flash another model's bootloader, firmware, DTBO, vendor_boot, or partition images. Preserve stock boot chain and critical modem/calibration/security partitions. Never bypass anti-rollback or thermal/battery protection.
- Read all relevant recovery documentation before preparing device boot instructions. Establish an exact model/firmware-specific restoration path and user data backup; EDL access or an unlocked bootloader is not proof of recoverability. Prefer temporary boot only if verified supported on this specific device and firmware. Otherwise stop at a tested host artifact and propose a reviewed reversible procedure. Do not guess partition names, offsets, fastboot flags or AVB handling.
- Keep external code and firmware licenses intact. Obtain proprietary components through authorized sources; do not redistribute SteamOS images or vendor blobs without permission. Never embed Steam credentials or disable certificate checks.

## Primary references and source priority
Verified repository landing pages (2026-12-08); actual commits, branch compatibility, build recipes and reported results must be checked locally before use.

| Priority | Source | Use |
|---|---|---|
| P0 | https://github.com/Pixelgamer4k/aston-linux | OnePlus 12R native SteamOS experiment; inspect boot, patches, graphics, hardware bring-up, recovery and limitations first |
| P0 | https://github.com/LineageOS/android_device_oneplus_salami | Device configuration, firmware expectations and boot layout |
| P0 | https://github.com/LineageOS/android_kernel_oneplus_sm8550 | Downstream kernel foundation |
| P0 | https://github.com/LineageOS/android_device_oneplus_sm8550-common | Shared configuration; verify branch and dependencies |
| P1 | https://github.com/OnePlusOSS | Matching vendor sources and firmware interfaces |
| P1 | https://github.com/hashtagbasit/Zaviya | ARM handheld userspace integration and optimizations; not a flashable salami image |
| P2 | https://github.com/ROCKNIX/distribution | Alternative mainline-based hardware support; study Odin 2 family |
| P1 | https://gitlab.freedesktop.org/mesa/mesa | Turnip (Vulkan), Freedreno (OpenGL), Zink (OpenGL over Vulkan) |
| P1 | https://github.com/FEX-Emu/FEX | x86/x86-64 userspace translation |
| P1 | https://github.com/ValveSoftware/Proton | Windows compatibility |
| P1 | https://github.com/ValveSoftware/gamescope | Gaming compositor |
| P1 | https://github.com/doitsujin/dxvk | Direct3D translation |
| P1 | https://github.com/HansKristian-Work/vkd3d-proton | Direct3D 12 translation |
| P2 | https://github.com/utkarshdalal/GameNative | Android baseline; confirm current upstream |

Aston is a documented experiment, not necessarily a maintained or complete distribution. Shared SM8550 silicon and kernel ancestry do not imply binary compatibility. Verify all author-reported capabilities against actual commits and artifacts. Search for newer salami-specific native Linux/SteamOS work before reinventing anything. Do not assume every earlier project claim is true.

## Target and architecture
- OnePlus 11 `salami`, SM8550/Kalama, ARM64, Adreno 740, 8 or 16 GB RAM, UFS 3.1/4.0 depending on variant, 3216×1440 LTPO AMOLED up to 120 Hz, 5000 mAh, USB 2.0, passive cooling. Confirm actual unit and firmware.
- Initial stack: stock bootloader → salami-specific downstream kernel + matching modules/DT/firmware → initramfs → ARM64 Linux/SteamOS userspace → native display and KGSL-backed Turnip → Gamescope/Steam Gaming Mode → FEX/Proton/DXVK/VKD3D as applicable.
- KGSL is a GPU interface, not a complete display stack. Independently verify DRM/KMS or other supported compositor output, buffer sharing, synchronization and panel modes. Determine how Aston solves these before writing new code.
- Native ARM64 apps do not require x86 translation. Validate FEX kernel features, page size, memory mapping and rootfs/runtime requirements; do not assume arbitrary Proton builds work on ARM. Use the compatible upstream Steam runtime and translation stack together.
- Mainline MSM DRM is a later alternative only if downstream blocks key functionality or benchmarks favor it. No custom bootloader, custom compositor, custom GPU driver, custom launcher, dual boot installer, or broad kernel rewrite for the first milestone.

## Execution strategy
1. Find the closest working implementation, extract the smallest necessary patch set, compare `aston` vs `salami`, and reproduce the upstream build on the host where possible.
2. Pin exact SHAs, toolchain versions, firmware expectations, artifact checksums and build inputs. Do not mix arbitrary kernel branches, vendor modules, device trees or userspace versions. Inspect upstream manifests for split GKI/vendor module and device-tree repositories rather than assuming the main kernel repo is sufficient.
3. Work in narrow vertical slices. Use incremental builds, compiler caching when supported, logs, and minimal reproductions. Parallelize independent host research/build tasks only if resources permit. Avoid downloading a full Android source tree unless required by the verified build recipe.
4. Prefer existing patches and package binaries from trusted authorized sources over rewriting code. Keep device-specific changes small and reviewable. Avoid speculative tuning until baseline functionality is measured.
5. On a blocker, record the exact error, command, evidence, attempted fixes and next hypothesis. After two unsuccessful attempts with the same hypothesis, change approach or isolate the failing subsystem. Do not repeatedly rebuild or reflash unchanged artifacts.
6. At every milestone, update `STATUS.md`, `docs/decision-log.md`, and reproducible scripts. Treat these as persistent agent memory across sessions. Resume from the first unmet gate, not from scratch.

## Stage 0 — inventory and feasibility (first session)
- Inspect workspace, git status, disk/RAM, host OS/architecture, available tools and connected devices. Prefer Linux build host, including a Linux VM for host-side builds if necessary; USB passthrough must be tested separately.
- If the phone is attached and authorized for debugging, gather only read-only information. Example commands (run selectively; redact serials/fingerprint details from public logs):

```sh
adb devices
adb shell getprop ro.product.device
adb shell getprop ro.product.model
adb shell getprop ro.build.fingerprint
adb shell getprop ro.boot.slot_suffix
adb shell getprop ro.boot.flash.locked
adb shell uname -a
adb shell getconf PAGE_SIZE
adb shell cat /proc/meminfo
adb shell ls -l /dev/block/by-name
```

If unavailable, record unknowns and proceed with host-side research. Do not request root or unlock simply to collect information.
- Read Aston documentation and patches completely for boot/kernel/graphics/recovery. Inspect Zaviya device support and build scripts, not just README. Compare salami and aston device configs, DT/DTBO, kernel config, modules, firmware, boot header, ramdisk, storage, display, touchscreen, WLAN/BT, power/thermal and audio.
- Produce `docs/port-matrix.md`: component, reference implementation, target evidence, delta, dependency, proposed adaptation, test, status. Mark claims as source-reported, host-verified, target-verified, or unknown.
- Create `sources.lock` with repository URL, commit SHA, branch/tag, role and license. Record firmware build identifiers separately. Check available authorized SteamOS ARM image and update compatibility; do not invent download URLs.
- Gate: a plausible boot recipe with exact source dependencies and documented recovery risks. No device changes yet.

## Stage 1 — build and boot minimal Linux
- Reproduce Aston's relevant kernel/boot recipe, then substitute salami-specific configuration and matching firmware/modules. Use original OnePlus signed boot chain; do not transplant board binaries.
- Implement a minimal ARM64 initramfs with console/log collection and a nonpersistent rootfs initially. Validate kernel config, boot image header, architecture, DT compatibility, modules, image size and checksums on host.
- Test userspace in QEMU only where meaningful; QEMU cannot validate actual Qualcomm display/GPU or phone boot chain.
- Prepare a device-specific temporary boot test only after confirming support, recovery and user approval. If device unavailable, produce the artifact, test plan and known limitations instead of claiming success.
- Gate: target boots native Linux, produces diagnostic output, and can return to stock Android/recovery. Record boot logs, exact artifact hash and verified rollback. Do not proceed to persistent installation merely because the kernel compiles.

## Stage 2 — minimum safe hardware bring-up
- Verify CPU topology, RAM, storage enumeration (read-only first), USB diagnostics, display output, panel modes, touch mapping, Wi-Fi and Bluetooth/controller access. Bring up firmware and modules in dependency order. Use vendor kernel references rather than guessed hardware register values.
- Verify thermal zones, sensor plausibility, battery readings, charging behavior, low-battery shutdown and safe throttling. Vendor thermal drivers alone do not guarantee Android thermal policies are present; identify missing userspace dependencies and implement equivalent safe behavior before prolonged load.
- Implement basic audio using supported ALSA/PipeWire route; Bluetooth or USB audio is an acceptable interim solution. No camera, modem, NFC or fingerprint work required for gaming MVP.
- Gate: reliable diagnostic access, display/touch or external input, networking, safe power/thermal behavior and recoverable reboot. No sustained stress testing until safety validated.

## Stage 3 — accelerated graphics
- Reuse Aston's matching Mesa patches/config and validate KGSL device access, firmware, permissions and compositor display integration. Check buffer modifiers, DMA-BUF/synchronization, EGL/GBM or required alternatives.
- Build Mesa only if prebuilt compatible packages are unavailable. Test `vulkaninfo --summary`, a native Vulkan demo and OpenGL/EGL where appropriate. Confirm physical GPU is Adreno 740, not llvmpipe/lavapipe; capture renderer strings, versions and logs. Test display modes conservatively.
- Gate: hardware-accelerated rendering on the actual phone, stable presentation and no immediate thermal or display faults. Capture frame timing and kernel logs.

## Stage 4 — SteamOS and first game (MVP)
- Integrate an authorized compatible ARM SteamOS rootfs/userspace using the documented Aston approach. Verify systemd, mounts, permissions, graphics libraries, network, time, certificates, audio and user session. Keep rootfs experimentation isolated from Android data.
- Start with desktop/session diagnostics, then Gamescope and Steam Gaming Mode; avoid debugging all layers simultaneously. Validate ARM native app execution, then FEX with a tiny x86 program, then matching Proton runtime, then game launch. Use owner-entered Steam credentials, never log them.
- Test Steam login, install/launch a legitimately owned lightweight game, controller input, audio via available output, game exit and return to UI. Suggested progression: simple Vulkan demo → x86 test → lightweight PC title (e.g. Undertale) → Portal/Half-Life 2 → more demanding games. Game availability and compatibility are not guaranteed.
- Default to 1280×720 or another verified low-resolution mode and 30/60 FPS. Retain correct aspect ratio. 720p renders about 80% fewer pixels than the native panel; lower rendering workload is not a guaranteed FPS multiplier.
- Gate: target boots independently of Android userspace, runs Steam Gaming Mode and at least one actual local PC game with hardware acceleration, safe thermal behavior and recoverable shutdown. If official SteamOS integration is blocked, use a minimal ARM Linux userspace as a diagnostic fallback and label it explicitly—not completed SteamOS.

## Stage 5 — performance and polish
- Baseline first: compare stock OxygenOS + GameNative/Winlator (if available and legally obtained), native port, and optionally Steam Deck using same game/version/scene/resolution/settings, comparable cooling and measured power. Record RAM model, driver/FEX/Proton versions, room temperature and test conditions.
- Capture average FPS, 1% lows, frame times, CPU/GPU frequency/utilization, memory, battery draw, sensor temperatures and crashes over 5/15/30 minutes, repeat runs when practical. Distinguish measured data from estimates. Never claim to outperform Steam Deck without controlled measurements.
- Optimize one variable at a time: FEX settings, compatible Turnip revisions, shader caching, render resolution/upscaling, compositor frame pacing, CPU affinity/governor and GPU frequency ceilings within validated factory limits. Revert regressions. Evaluate external cooling separately. Do not overclock or disable thermal protections.
- Add Eco/Balanced/Docked profiles only after telemetry/control interfaces are verified. Support controller mapping, touch, Bluetooth audio, resolution and refresh rate controls where actually functional. Do not expose pretend TDP sliders, charge limits, VRR or frame generation controls.
- Assess suspend/resume, internal speakers, USB peripherals, power efficiency, updates and optional mainline kernel as independent follow-ups. USB-C DisplayPort output is not assumed available. Prioritize useful gaming features over UI branding.

## Stage 6 — packaging and release (after MVP)
- Build repeatable images/scripts with checksums, exact source revisions, licenses and documented prerequisites. Design installer dry-run, device/firmware checks and rollback before any persistent install. Require separate approval for repartitioning or dual boot. Do not modify critical firmware partitions.
- Add a compatibility matrix and recovery guide. Use controlled updates instead of assuming Valve's updater supports this device. Publish only authorized original code/patches and permitted artifacts. No automatic Git pushes or releases.

## Suggested workspace layout (adapt to existing repo)
```text
AGENTS.md
STATUS.md
sources.lock
docs/{port-matrix,decision-log,build,recovery,compatibility}.md
scripts/{fetch,build,validate,collect-logs}/
patches/{kernel,mesa,gamescope,userspace}/
device/salami/
boot/initramfs/
configs/
tests/
benchmarks/
artifacts/   # ignored; hashes recorded
logs/        # ignored; sanitize before sharing
references/  # ignored or pinned external dependencies
```
Keep scripts idempotent, explicit about host vs target, and fail-fast. No hard-coded personal paths, destructive defaults or embedded secrets. Use small tests and a manifest for each build. Do not scaffold unused directories merely to satisfy this example.

## Required status format
At the end of each work cycle, update STATUS.md with:
- Current stage and gate (not started / in progress / blocked / host-verified / target-verified).
- What changed, exact files, source revisions and build command.
- Evidence: test commands, result, artifact path/hash, concise relevant log excerpts.
- Risks, unknowns, regressions and rollback state.
- Next single highest-leverage task and any specific user action required.

Never equate a repository's existence, successful build, QEMU boot or another device's success with verified OnePlus 11 hardware support.

## Start now
Inspect current workspace and host, read Aston's actual documentation and patch files, search for existing salami work, identify matching LineageOS kernel/vendor/DT sources, and produce the port matrix and pinned build plan. Then execute the earliest feasible host-side implementation/build task in the same session. Do not stop at a plan if a reversible implementation step is available. If blocked on physical access, continue with all independent host tasks and give the owner only the minimal exact next action. The first meaningful deliverable is a validated salami-specific minimal native Linux boot artifact and a safe target test plan, not a themed interface.
