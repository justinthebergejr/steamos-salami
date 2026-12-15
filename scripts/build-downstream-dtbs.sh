#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: bash scripts/build-downstream-dtbs.sh LINEAGE_KERNEL_CHECKOUT BUILD_DIRECTORY" >&2
    exit 2
fi

kernel=$(realpath -e -- "$1")
output=$(realpath -m -- "$2")
if [[ $(git -C "$kernel" rev-parse HEAD) != a3039b28d0a92e6842fa58f9a74ba8e9fe4132f9 ||
      $(git -C "$kernel/../sm8550-modules" rev-parse HEAD) != 9c16bd242fa00a4508c98908160602a314f20f0d ||
      $(git -C "$kernel/../sm8550-devicetrees" rev-parse HEAD) != 52c8ba59b1451707d0c9d666887d8ed7bea51a0a ]]; then
    echo 'Place the pinned LineageOS kernel, sm8550-modules and sm8550-devicetrees in the same parent directory.' >&2
    exit 1
fi

mkdir -p "$output"
kmake=(make -C "$kernel" O="$output" ARCH=arm64 LLVM=1 CONFIG_OPLUS_DEVICE_DTBS=y CONFIG_SALAMI_DTB=y)
"${kmake[@]}" gki_defconfig vendor/kalama_GKI.config vendor/oplus/kalama_GKI.config vendor/debugfs.config
"${kmake[@]}" -j"${JOBS:-8}" dtbs

overlays=$output/arch/arm64/boot/dts/vendor/oplus
for name in salami-22811-kalama-overlay{,-EVB,-T0}; do
    ids=$(fdtget -t u "$overlays/$name.dtbo" / oplus,project-id)
    if [[ " $ids " != *" 22861 "* ]]; then
        echo "CPH2451 project ID absent from $name" >&2
        exit 1
    fi
    fdtget -t x "$overlays/$name.dtbo" / qcom,board-id | sed "s/^/$name board-id: /"
done
