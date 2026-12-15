# Reproduce the diagnostic builds

Use a Linux filesystem for kernel checkouts and outputs. The tested host was x86-64 Ubuntu 24.04.4 under WSL2, with 15 GiB guest RAM. The host used GCC 13.3.0 for ARM64 and native programs, GNU binutils 2.42, Clang/LLVM 18.1.3 for downstream DT compilation, GNU make, flex, bison, m4, bc, DTC 1.7.0, GNU cpio, kmod, LZ4 1.9.4, Python 3.12.3 and QEMU 8.2.2. The downstream kernel binary itself was built by LineageOS using Android Clang 22.0.2 (r596125). Kernel symlinks require the adjacent module and devicetree checkout names below. Keep vendor binaries and local outputs private.

## Downstream reference for CPH2451

Run from the project root. The fetcher uses [sources.lock](../sources.lock), verifies the release checksums, and refuses an existing checkout at a different revision.

```sh
work="$HOME/salami-build"
python3 scripts/fetch-inputs.py downstream "$work"
bash scripts/build-downstream-dtbs.sh "$work/sm8550" "$work/downstream-config"
bash scripts/build-downstream-init.sh "$work/sm8550"
(cd artifacts/downstream && sha256sum -c SHA256SUMS)
```

The December 4 nightly consists of a v4 boot image with a 50,833,920-byte ARM64 kernel and zero ramdisk, a v4 init_boot with a 2,848,301-byte ramdisk, and a v4 vendor_boot with a 17,629,924-byte vendor ramdisk and 2,122,773-byte DTB section. The host SHA-256 matched the release for all four inputs, including dtbo. The release build manifest SHA-256 matched `6f43700d8c063f1c73997f8a4c78c02c1e51cc951d7f4958f536733317f01e3b`. [Published build metadata](https://download.lineageos.org/api/v2/devices/salami/builds)

The script builds a static AArch64 PID 1, writes a deterministic cpio with console and kmsg nodes, compresses it in Android's legacy LZ4 format, and packs the downstream init_boot component. It verifies the original header metadata, ramdisk length, contents, alignment and size limit, then unpacks the candidate and runs that payload with the released kernel in QEMU. The serial marker, successful proc/sysfs mounts and reboot confirm execution. The kernel lacks devtmpfs, so PID 1 uses the archive's device nodes for console and kernel logging. This component requires a compatible kernel, DT and vendor ramdisk. The module check verifies release identity and the listed USB dependency files; it does not perform a hardware probe.

The overlay build uses the four board config fragments and both Kbuild flags from the published device sources. It checks the compiled production, EVB and T0 overlays for project 22861. These individual objects precede the Qualcomm merge and packaging steps. The released dtbo.img is used for release identity checks.

## Mainline host comparison

```sh
work="$HOME/salami-build"
python3 scripts/fetch-inputs.py mainline "$work"
bash scripts/build-diagnostic.sh "$work/mainline" "$work/diagnostic"
bash scripts/test-diagnostic.sh
```

This track applies eight pinned upstream patches, uses the reference salami tree and a USB peripheral-mode override, and embeds a static initramfs and DTB in the kernel. The validator checks the ARM64 Image header, embedded data, DT compatibility, appended DTB, v4 container metadata and padding. QEMU exercises PID 1 on its generic ARM virt machine. The reference device-tree handoff requires project **22811**; the connected CPH2451 supplies **22861**. Changing that predicate alone would say nothing about the underlying memory map, panel, power rails or firmware compatibility. Keep this track on the host.

## Build evidence and handling failures

Local build products, input images and logs live under ignored directories. Artifact identities and the tested gate are recorded in [STATUS.md](../STATUS.md). Separate runs produced identical downstream image bytes and identical mainline checksums on this toolchain. The mainline kernel.config includes its absolute initramfs input path, so its text checksum can vary with the build directory. If a nightly disappears upstream, use a cached copy that passes the pinned checksums. The host build does not require the owner's original crDroid ZIP.
