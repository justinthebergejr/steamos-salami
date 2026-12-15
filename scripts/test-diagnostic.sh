#!/usr/bin/env bash
set -euo pipefail

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
artifacts=$project/artifacts/diagnostic
mkdir -p "$project/logs"
log=$project/logs/qemu-diagnostic.log
(
    cd "$artifacts"
    sha256sum -c SHA256SUMS
)
timeout 30s "${QEMU_AARCH64:-qemu-system-aarch64}" -M virt -cpu cortex-a57 -m 512 \
    -nodefaults -display none -serial stdio -no-reboot -kernel "$artifacts/Image" > "$log" 2>&1
grep -F 'SalamiOS diagnostic PID 1: board=other arch=aarch64 proc=ok sysfs=ok devtmpfs=ok' "$log"
grep -F 'reboot: Restarting system' "$log"
