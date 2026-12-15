#!/usr/bin/env bash
# Build and exercise a RAM-only userspace with the released salami Android kernel.
set -euo pipefail
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=$(realpath -e "${1:?Lineage kernel checkout required}")
reference=$project/references/lineage-release
mkboot=$project/references/aosp-mkbootimg
test "$(git -C "$kernel" rev-parse HEAD)" = a3039b28d0a92e6842fa58f9a74ba8e9fe4132f9
test "$(git -C "$mkboot" rev-parse HEAD)" = 954bc3ead5e679005fddf3484d247f2557b3c2c9
(cd "$reference" && sha256sum -c "$project/configs/lineage-20261204.sha256")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
bash "$project/scripts/build-initramfs.sh" "$kernel" "$work"
lz4 -l -q "$work/diagnostic.cpio" "$work/ramdisk.lz4"
python3 "$mkboot/unpack_bootimg.py" --boot_img "$reference/boot.img" --out "$work/boot" > "$work/boot-info"
python3 "$mkboot/unpack_bootimg.py" --boot_img "$reference/vendor_boot.img" --out "$work/vendor" > "$work/vendor-info"
(cd "$work/vendor" && lz4 -qdc vendor_ramdisk00 | cpio --quiet -id --no-absolute-filenames 'lib/modules/*')
python3 "$project/scripts/check-release-modules.py" "$work/vendor/lib/modules"
image=$work/salami-lineage-diagnostic-init_boot.img
python3 "$mkboot/mkbootimg.py" --header_version 4 --os_version 17.0.0 --os_patch_level 2026-11-01 \
    --ramdisk "$work/ramdisk.lz4" --output "$image"
python3 - "$reference/init_boot.img" "$image" "$work/ramdisk.lz4" <<'PY'
from pathlib import Path
import struct
import sys
original, image, ramdisk = (Path(name).read_bytes() for name in sys.argv[1:])
if original[:12] != b"ANDROID!" + bytes(4) or original[:12] != image[:12]:
    raise SystemExit("Expected a kernel-free Android init_boot header")
if image[16:4096] != original[16:4096] or struct.unpack_from("<I", image, 40)[0] != 4:
    raise SystemExit("Header metadata differs from the released v4 image")
if struct.unpack_from("<I", image, 12)[0] != len(ramdisk) or image[4096:4096+len(ramdisk)] != ramdisk:
    raise SystemExit("Ramdisk content or declared size mismatch")
if len(image) != 4096 + ((len(ramdisk)+4095)//4096)*4096 or len(image) > len(original):
    raise SystemExit("Invalid container length")
PY
python3 "$mkboot/unpack_bootimg.py" --boot_img "$image" --out "$work/repacked" > "$work/init-info"
lz4 -qdc "$work/repacked/ramdisk" | cmp "$work/diagnostic.cpio" -
mkdir -p "$project/logs" "$project/artifacts/downstream"
log=$project/logs/downstream-qemu.log
timeout 45s "${QEMU_AARCH64:-qemu-system-aarch64}" -M virt,gic-version=3 -cpu max -m 1024 \
    -nodefaults -display none -serial stdio -no-reboot -kernel "$work/boot/kernel" \
    -initrd "$work/repacked/ramdisk" -append 'console=ttyAMA0 rdinit=/init' > "$log" 2>&1
grep -F 'SalamiOS diagnostic PID 1: board=other arch=aarch64 proc=ok sysfs=ok devtmpfs=failed' "$log"
grep -F 'reboot: Restarting system' "$log"
cp "$image" "$project/artifacts/downstream/"
(cd "$project/artifacts/downstream" && sha256sum salami-lineage-diagnostic-init_boot.img > SHA256SUMS)
