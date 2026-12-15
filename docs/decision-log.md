# Engineering decisions

## Start with the downstream split boot images

The connected phone reports CPH2451 and `oplusboot.prjname=22861`. Lineage's December 4 build manifest pins the kernel, vendor modules and DT repositories together. Each compiled salami overlay includes 22861. We kept the published kernel and vendor ramdisk as the downstream reference, replaced only the generic ramdisk on the host, and exercised the result in QEMU. The running handset uses a different crDroid kernel. Mixing these modules would invalidate the release pairing.

The mainline diagnostic had already been prototyped using PHB110 sources before the handset inventory. Its handoff selects project 22811. We retained it as a reproducible host comparison and did not generalize its board-selection predicate.

## Carry diagnostic output in RAM

Aston's init mounts storage, updates a vendor watchdog, configures a network gadget and starts a persistent userspace. Initial OnePlus 11 port bring-up only needs to prove PID 1 executed and can restart. Our diagnostic mounts proc and sysfs, attempts devtmpfs, and writes a bounded marker to the console and kernel log. A matching board gets a 90-second window for serial observation. It never opens a UFS block device. The archive supplies console and kmsg nodes because the released downstream kernel omits devtmpfs. That kernel also needs gadget configuration and modules before an external USB observer can receive a marker.

## Keep Steam runtime and KABI changes behind the boot gate

Aston reports that its exported symbol CRCs matched after reusing task_struct reserve fields for SYSVIPC. Its patch is a reconstruction against a different kernel commit. The current diagnostic uses the released kernel byte for byte. Any future rebuilt kernel must validate every module's required symbol versions and layouts. The Steam Frame download page currently points to a repair disk image; Aston documents an older casync-based extraction workflow. Userspace integration needs a pinned official input, license review and a target-safe update policy before use.

## Defer the physical test

The ADB shell is authorized at UID 2000. The owner confirms that the project 22861 handset is unlocked. crDroid exposes locked/green and verity enforcing through ADB. We removed bootloader lock as a blocker. The original crDroid ZIP is unavailable from its published location. Neither published RAM-boot experiment establishes rollback on this build. Host tests and the [target test plan](recovery.md) are the deliverables at this gate.

## Retarget the mainline handoff to 22861 and RAM-boot it (2026-12-08)

The owner stated the phone's data is expendable and asked for a boot. `fastboot boot` writes nothing, and a failed kernel falls back to the normal slot on reboot. salami-bootchain measured that a kernel with an embedded initramfs and appended DTB reaches userspace on CPH2449, and boot-image ramdisks are ignored. Lineage's salami overlay covers projects 22811 and 22861 with one board description. We therefore changed only the handoff predicate and kept the reference port's kernel configuration. The run reached our PID 1 over USB serial and returned to the untouched crDroid install. See STATUS.md.

## One RAM boot for shell, display, power and GPU (2026-12-08)

The owner asked for steps 1–4 together. With MODULES disabled, every tristate driver in the reference configuration became built-in. That covers DRM/DPU/DSI, the AMB670YF07 panel, UFS, remoteproc, battmgr and UCSI. One image could then test everything, with firmware supplied at runtime. Firmware that cannot be redistributed (ADSP/CDSP, a740 zap) came from the phone's own modem_b and vendor_b partitions, mounted read-only from the RAM shell, rather than from third-party mirrors. Vulkan was tested with distribution Mesa (Alpine 3.22, Mesa 25.1.9) pushed into tmpfs, instead of building Mesa. The owner chose userdata as the OnePlus 11 port root for Stage 4.

## Flash boot_b with the OnePlus 11 port kernel (2026-12-09)

The owner wanted the phone to boot into SteamOS without a PC and approved this specific operation: `fastboot flash boot_b`. Userdata already held the OnePlus 11 port rootfs, so crDroid on slot b could not have run usefully anyway. The image is built with INITRAMFS_FORCE and CMDLINE_FORCE, so vendor_boot and init_boot ramdisks and the bootloader cmdline do not matter, and a flashed boot behaves like `fastboot boot`. Before flashing, boot_b was read back from the running OnePlus 11 port and its sha256 compared with the on-device read (`private/backup/boot_b-crdroid.img`). Slot a, recovery, vendor_boot, init_boot, dtbo and the firmware partitions were not touched. Reboots no longer redirect to fastboot. Rollback is Vol-down+Power → fastboot → reflash the backup.

## Desktop Mode without SDDM (2026-12-09)

Steam's Switch to Desktop goes through steamos-manager, which writes SDDM's one-shot autologin file and expects SDDM to restart the session. The phone runs Steam from salami-steam.service with SDDM masked, so instead of re-enabling SDDM, a path unit consumes that file and restarts the service into Plasma Wayland. That keeps the boot path we have already proven. KWin uses logind directly, not seatd, so the service became a seat0/tty1 logind session (the cage@.service pattern).

## Mark the A/B slot successful from SteamOS (2026-12-10)

Persistent boot from boot_b reverted to slot a after 7 boots, because nothing performed Android's mark-boot-successful step. Options considered: running `fastboot set_active b` periodically (it only resets the counter), changing the slot layout or bootloader (out of scope and riskier), or doing what QCOM's boot_control HAL does, which is setting the GPT attribute bits. We chose the HAL equivalent. It edits only the boot_X attribute field, refuses to run if the backup GPT differs in anything other than slot attributes, and verifies both copies after writing. The owner approved both the slot switch and the persistent GPT attribute write.
