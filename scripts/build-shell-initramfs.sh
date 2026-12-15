#!/usr/bin/env bash
# Build the RAM shell initramfs (boot/initramfs/shell-init) as an uncompressed newc cpio.
# Usage: build-shell-initramfs.sh KERNEL_SOURCE BUILD_DIR INPUTS_DIR
# INPUTS_DIR holds busybox/usr/bin/busybox (Ubuntu busybox-static arm64) and
# fw/{a740_sqe.fw,gmu_gen70200.bin} (linux-firmware); hashes are pinned below.
set -euo pipefail
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=$(realpath -e "${1:?kernel source required}")
build=$(realpath -m "${2:?build directory required}")
inputs=$(realpath -e "${3:?inputs directory required}")
mkdir -p "$build"
(cd "$inputs" && sha256sum -c --quiet <<'EOF'
52151e7f322f926b64049cdaa1410dc3ea6485525e0624b05813791c219ae933  busybox/usr/bin/busybox
96fee336424b139100fc60b5b45a907360e4b3936d7e1d00406b9bd80ca48473  fw/a740_sqe.fw
1a2a419c39046d3141fc5fed5aa7f971de2db40cc7a1d89693c3e26fad64dd98  fw/gmu_gen70200.bin
EOF
)
cc -O2 -o "$build/gen_init_cpio" "$kernel/usr/gen_init_cpio.c"
for f in shell-init usb-gadget; do tr -d '\r' < "$project/boot/initramfs/$f" > "$build/$f"; done
echo "shell-$(date -u +%Y%m%d)" > "$build/build-id"
cat > "$build/shell.list" <<EOF
dir /bin 0755 0 0
dir /dev 0755 0 0
dir /etc 0755 0 0
dir /proc 0555 0 0
dir /sys 0555 0 0
dir /run 0755 0 0
dir /lib 0755 0 0
dir /lib/firmware 0755 0 0
dir /lib/firmware/qcom 0755 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/null 0666 0 0 c 1 3
nod /dev/kmsg 0600 0 0 c 1 11
file /init $build/shell-init 0755 0 0
file /bin/busybox $inputs/busybox/usr/bin/busybox 0755 0 0
slink /bin/sh busybox 0777 0 0
file /bin/salami-usb-gadget $build/usb-gadget 0755 0 0
file /etc/build-id $build/build-id 0644 0 0
file /lib/firmware/qcom/a740_sqe.fw $inputs/fw/a740_sqe.fw 0644 0 0
file /lib/firmware/qcom/gmu_gen70200.bin $inputs/fw/gmu_gen70200.bin 0644 0 0
EOF
# EXTRA_FIRMWARE=<dir>: device firmware copied from the owner's phone (GPU zap, DSPs,
# Wi-Fi) added under /lib/firmware so drivers that probe before the root filesystem
# mounts find it. Images built with it contain proprietary files: never redistribute.
if [[ -n "${EXTRA_FIRMWARE:-}" ]]; then
    extra=$(realpath -e "$EXTRA_FIRMWARE")
    (cd "$extra" && find . -mindepth 1 | sort) | while read -r p; do
        p=${p#.}
        if [[ -d "$extra$p" ]]; then
            echo "dir /lib/firmware$p 0755 0 0"
        else
            echo "file /lib/firmware$p $extra$p 0644 0 0"
        fi
    done | grep -v -x -e 'dir /lib/firmware/qcom 0755 0 0' >> "$build/shell.list"
fi
# SALAMI_ROOT=<partition name> makes PID 1 boot <partition>/steamos (see shell-init).
if [[ -n "${SALAMI_ROOT:-}" ]]; then
    printf '%s\n' "$SALAMI_ROOT" > "$build/salami-root"
    echo "file /etc/salami-root $build/salami-root 0644 0 0" >> "$build/shell.list"
fi
"$build/gen_init_cpio" -t 0 "$build/shell.list" > "$build/shell.cpio"
sha256sum "$build/shell.cpio"
