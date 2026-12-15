#!/usr/bin/env bash
set -euo pipefail
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=$(realpath -e "${1:?kernel checkout required}")
build=$(realpath -m "${2:?build directory required}")
mkdir -p "$build"
"${CROSS_COMPILE:-aarch64-linux-gnu-}gcc" -static -Os -s -Wall -Wextra -Werror -o "$build/init" "$project/boot/initramfs/init.c"
touch -d @0 "$build/init"
cc -O2 -o "$build/gen_init_cpio" "$kernel/usr/gen_init_cpio.c"
cat > "$build/initramfs.list" <<EOF
dir /dev 0755 0 0
dir /proc 0555 0 0
dir /sys 0555 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/kmsg 0600 0 0 c 1 11
file /init $build/init 0755 0 0
EOF
"$build/gen_init_cpio" -t 0 "$build/initramfs.list" > "$build/diagnostic.cpio"
