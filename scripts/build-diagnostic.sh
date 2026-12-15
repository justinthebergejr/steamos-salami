#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: bash scripts/build-diagnostic.sh KERNEL_GIT_CHECKOUT BUILD_DIRECTORY" >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=$(realpath -e -- "$1")
build=$(realpath -m -- "$2")
port=$project/references/native-salami
mkbootimg=$project/references/aosp-mkbootimg
kernel_commit=f2941a66b02ad4e71ca2b219368bac57c8bf8c50
port_commit=f0dde104e823232dd484c0087749482767492068
mkbootimg_commit=954bc3ead5e679005fddf3484d247f2557b3c2c9

if [[ $(git -C "$kernel" rev-parse HEAD) != "$kernel_commit" ||
      $(git -C "$port" rev-parse HEAD) != "$port_commit" ||
      $(git -C "$mkbootimg" rev-parse HEAD) != "$mkbootimg_commit" ]]; then
    echo 'Source revision mismatch. See sources.lock.' >&2
    exit 1
fi
if [[ "$build" == *[[:space:]]* || "$build/" == "$kernel/"* || "$build/" == "$project/"* ]]; then
    echo 'Choose a separate Linux build directory with no whitespace in its path.' >&2
    exit 1
fi

mkdir -p "$build/out" "$project/artifacts/diagnostic"
artifacts=$project/artifacts/diagnostic
source=$build/source
if [[ ! -e "$source" ]]; then
    git -C "$kernel" worktree add --detach "$source" "$kernel_commit"
    # The reference workflow lists this series in chronological order.
    while IFS= read -r patch; do
        git -C "$port" show "$port_commit:$patch" | git -C "$source" apply -
    done < <(git -C "$port" ls-tree -r --name-only "$port_commit" -- patches/ | sed -n '/^patches\/kernel-.*\.patch$/p')
    touch "$build/reference-patches-applied"
fi
if [[ ! -f "$build/reference-patches-applied" || $(git -C "$source" rev-parse HEAD) != "$kernel_commit" ]]; then
    echo 'Reference source preparation is incomplete. Use a new build directory.' >&2
    exit 1
fi

dts=$source/arch/arm64/boot/dts/qcom
for name in sm8550-oneplus-salami.dts sm8550-oneplus-salami-{display-iris7,thermal,touch}.dtsi; do
    git -C "$port" show "$port_commit:kernel/$name" > "$dts/$name"
done
cat "$project/configs/salami-diagnostic.dtsi" >> "$dts/sm8550-oneplus-salami.dts"

cross=${CROSS_COMPILE:-aarch64-linux-gnu-}
bash "$project/scripts/build-initramfs.sh" "$source" "$build"

export KBUILD_BUILD_USER=salami KBUILD_BUILD_HOST=build KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP='Thu Jan 1 00:00:00 UTC 1970'
kmake=(make -C "$source" O="$build/out" ARCH=arm64 CROSS_COMPILE="$cross")
config=$build/out/.config
"${kmake[@]}" KCONFIG_ALLCONFIG="$project/configs/diagnostic-arm64.config" allnoconfig
"$source/scripts/config" --file "$config" \
    -e ARM64_FDT_HANDOFF -e INITRAMFS_FORCE --set-str BUILTIN_DTB_NAME qcom/sm8550-oneplus-salami \
    --set-str INITRAMFS_SOURCE "$build/diagnostic.cpio" --set-str LOCALVERSION -salami-diag
"${kmake[@]}" olddefconfig
for option in ARM64_FDT_HANDOFF INITRAMFS_FORCE BLK_DEV_INITRD DEVTMPFS PROC_FS SYSFS \
    SERIAL_AMBA_PL011_CONSOLE QCOM_SMEM QCOM_RPMH QCOM_RPMHPD REGULATOR_QCOM_RPMH \
    INTERCONNECT_QCOM_SM8550 PINCTRL_SM8550 SM_GCC_8550 PHY_SNPS_EUSB2 PHY_QCOM_EUSB2_REPEATER \
    USB_DWC3_QCOM USB_DWC3_GADGET USB_G_SERIAL; do
    if ! grep -qx "CONFIG_$option=y" "$config"; then
        echo "Missing required config CONFIG_$option=y" >&2
        exit 1
    fi
done
"${kmake[@]}" -j"${JOBS:-8}" Image qcom/sm8550-oneplus-salami.dtb

boot=$build/out/arch/arm64/boot
dtb=$boot/dts/qcom/sm8550-oneplus-salami.dtb
cat "$boot/Image" "$dtb" > "$build/Image-dtb"
python3 "$mkbootimg/mkbootimg.py" --header_version 4 --kernel "$build/Image-dtb" \
    --output "$build/salami-diagnostic-unsigned.img"
python3 "$project/scripts/validate-diagnostic.py" "$boot/Image" "$dtb" \
    "$build/salami-diagnostic-unsigned.img" "$build/diagnostic.cpio"

cp "$boot/Image" "$dtb" "$build/salami-diagnostic-unsigned.img" "$build/diagnostic.cpio" "$artifacts/"
# The embedded initramfs path is a build input, so record its content hash as well.
cp "$config" "$artifacts/kernel.config"
(
    cd "$artifacts"
    sha256sum Image sm8550-oneplus-salami.dtb salami-diagnostic-unsigned.img diagnostic.cpio kernel.config > SHA256SUMS
)
