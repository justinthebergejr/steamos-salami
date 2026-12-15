#!/usr/bin/env python3
"""Check the diagnostic boot container against its kernel, DTB and initramfs."""

import os
import struct
import subprocess
import sys
from pathlib import Path


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def main():
    if len(sys.argv) != 5:
        raise SystemExit(f"Usage: {sys.argv[0]} IMAGE DTB ANDROID_BOOT INITRAMFS_CPIO")

    kernel_path, dtb_path, boot_path, cpio_path = map(Path, sys.argv[1:])
    kernel, dtb, boot, cpio = (path.read_bytes() for path in (kernel_path, dtb_path, boot_path, cpio_path))
    require(kernel[56:60] == b"ARM\x64", "Invalid AArch64 Image header")
    require(cpio.startswith(b"070701") and cpio in kernel, "Expected embedded newc initramfs")
    require(dtb[:8] == struct.pack(">II", 0xD00DFEED, len(dtb)), "Invalid DTB length or magic")
    compatible = subprocess.check_output(["fdtget", str(dtb_path), "/", "compatible"], text=True).split()
    require(compatible == ["oneplus,salami", "qcom,sm8550"], "Unexpected device tree compatible strings")
    require(dtb in kernel, "The salami device tree is missing from the kernel's built-in handoff")

    page = 4096
    require(len(boot) >= page, "Incomplete Android boot header")
    magic, kernel_size, ramdisk_size, os_version, header_size, *rest = struct.unpack_from("<8s9I1536sI", boot)
    reserved = rest[:4]
    header_version, cmdline, signature_size = rest[4:]
    require(magic == b"ANDROID!" and header_version == 4 and header_size == 1584, "Expected Android boot v4")
    # The target image carries the stock-style OS version field (see build-target-diagnostic.sh).
    if os.environ.get("SALAMI_ALLOW_OS_VERSION") == "1":
        os_version = 0
    require(not (ramdisk_size or os_version or signature_size or any(reserved) or any(cmdline)),
            "Unexpected ramdisk, OS version, cmdline or signature in diagnostic image")
    require(kernel_size == len(kernel) + len(dtb), "Incorrect kernel payload size")
    end = page + kernel_size
    padded_size = (end + page - 1) // page * page
    require(len(boot) == padded_size and not any(boot[end:]), "Invalid boot image alignment or trailing data")
    require(boot[page:end] == kernel + dtb, "Boot payload differs from the validated Image and DTB")
    require(len(boot) < 201326592, "Boot container exceeds the LineageOS salami size limit")
    print(f"Verified ARM64 Image, embedded initramfs, OnePlus 11 DTB and unsigned v4 container ({len(boot)} bytes)")


if __name__ == "__main__":
    main()
