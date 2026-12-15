#!/usr/bin/env bash
# Build a RAM-only `fastboot boot` diagnostic image for the CPH2451 (project 22861).
# Host-side only: this script never talks to a phone or writes a partition.
#
# Kernel: pinned mainline + native-salami patch series, configured like the
# reference port (defconfig + qcom.config + kernel/kernel.config), with the
# fdt-handoff predicate retargeted from 22811 to the connected unit's 22861.
# Lineage's salami overlay lists both projects (22811 22861 22862 22863 22864)
# with one board description; memory and firmware reservations are imported
# from the bootloader's own tree by the handoff at runtime.
# A RAM boot cannot load modules from storage, so modules are disabled.
# Userspace: boot/initramfs/init.c. It repeats a marker on a USB CDC-ACM
# serial port (legacy g_serial) for 90 s, then reboots to the normal slot.
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: bash scripts/build-target-diagnostic.sh KERNEL_GIT_CHECKOUT BUILD_DIRECTORY" >&2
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
target_project=22861
# PROFILE=diagnostic: marker-only PID 1 on legacy g_serial.
# PROFILE=steamos: shell image that boots userdata/steamos when present.
# PROFILE=shell: BusyBox RAM shell over USB NCM+ACM (needs STAGE2_INPUTS, see build-shell-initramfs.sh).
profile=${PROFILE:-diagnostic}
case $profile in diagnostic|shell|steamos) ;; *) echo "Unknown PROFILE $profile" >&2; exit 2 ;; esac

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

mkdir -p "$build/out" "$project/artifacts/target"
source=$build/source
if [[ ! -e "$source" ]]; then
    git -C "$kernel" worktree add --detach "$source" "$kernel_commit"
    while IFS= read -r patch; do
        git -C "$port" show "$port_commit:$patch" | git -C "$source" apply -
    done < <(git -C "$port" ls-tree -r --name-only "$port_commit" -- patches/ | sed -n '/^patches\/kernel-.*\.patch$/p')
    touch "$build/reference-patches-applied"
fi
if [[ ! -f "$build/reference-patches-applied" ]]; then
    echo 'Reference source preparation is incomplete. Use a new build directory.' >&2
    exit 1
fi

dts=$source/arch/arm64/boot/dts/qcom
for name in sm8550-oneplus-salami.dts sm8550-oneplus-salami-{display-iris7,thermal,touch}.dtsi; do
    git -C "$port" show "$port_commit:kernel/$name" > "$dts/$name"
done
main_dts=$dts/sm8550-oneplus-salami.dts
if [[ $(grep -c 'stock-bootargs = "oplusboot.prjname=22811";' "$main_dts") != 1 ]]; then
    echo 'Expected exactly one 22811 handoff predicate in the reference tree.' >&2
    exit 1
fi
sed -i "s/stock-bootargs = \"oplusboot.prjname=22811\";/stock-bootargs = \"oplusboot.prjname=$target_project\";/" "$main_dts"
cat "$project/configs/salami-diagnostic.dtsi" >> "$main_dts"
# RAM-shell profiles pin USB to peripheral (NCM debug link). steamos keeps the
# board's dual-role dwc3 + UCSI role switch so USB controllers work (OTG).
if [[ $profile != steamos ]]; then
    cat "$project/configs/salami-usb-peripheral.dtsi" >> "$main_dts"
fi
cat "$project/configs/salami-22861.dtsi" >> "$main_dts"
# Local kernel patches (idempotent: skip any already applied to this worktree).
for patch in "$project"/patches/kernel/*.patch; do
    [[ -e $patch ]] || continue
    if patch -d "$source" -p1 --dry-run -R -s -f < "$patch" >/dev/null 2>&1; then
        continue
    fi
    patch -d "$source" -p1 -s -f < "$patch"
done

cross=${CROSS_COMPILE:-aarch64-linux-gnu-}
if [[ $profile == shell || $profile == steamos ]]; then
    if [[ $profile == steamos ]]; then export SALAMI_ROOT=userdata; else unset SALAMI_ROOT EXTRA_FIRMWARE; fi
    bash "$project/scripts/build-shell-initramfs.sh" "$source" "$build" "${STAGE2_INPUTS:?set STAGE2_INPUTS}"
    cpio=$build/shell.cpio
    image_name=salami-cph2451-$profile.img
    # Legacy gadgets would claim the UDC before the configfs composite.
    gadget_args=()
    for g in USB_ZERO USB_AUDIO USB_ETH USB_G_NCM USB_GADGETFS USB_FUNCTIONFS USB_MASS_STORAGE \
        USB_GADGET_TARGET USB_G_SERIAL USB_MIDI_GADGET USB_G_PRINTER USB_CDC_COMPOSITE USB_G_ACM_MS \
        USB_G_MULTI USB_G_HID USB_G_DBGP USB_G_WEBCAM USB_RAW_GADGET; do gadget_args+=(-d "$g"); done
    gadget_args+=(-e USB_CONFIGFS_NCM -e USB_CONFIGFS_ACM -e EROFS_FS)
    required_gadget=USB_CONFIGFS_NCM
else
    bash "$project/scripts/build-initramfs.sh" "$source" "$build"
    cpio=$build/diagnostic.cpio
    image_name=salami-cph2451-diagnostic.img
    gadget_args=(-e USB_G_SERIAL)
    required_gadget=USB_G_SERIAL
fi

export KBUILD_BUILD_USER=salami KBUILD_BUILD_HOST=build KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP='Thu Jan 1 00:00:00 UTC 1970'
kmake=(make -C "$source" O="$build/out" ARCH=arm64 CROSS_COMPILE="$cross")
config=$build/out/.config
rm -f "$config"
"${kmake[@]}" defconfig qcom.config
KCONFIG_CONFIG="$config" "$source/scripts/kconfig/merge_config.sh" -m -O "$build/out" \
    "$config" <(git -C "$port" show "$port_commit:kernel/kernel.config")
"$source/scripts/config" --file "$config" \
    --set-str LOCALVERSION "-salami-target-$profile" -d LOCALVERSION_AUTO \
    --set-str INITRAMFS_SOURCE "$cpio" \
    "${gadget_args[@]}" -e INITRAMFS_COMPRESSION_NONE -d MODULES
if [[ $profile == steamos ]]; then
    # Gamescope matches its Vulkan device to the KMS device: keep GPU and display
    # on one DRM device (mainline default) instead of the reference port's split.
    "$source/scripts/config" --file "$config" \
        --set-str CMDLINE "rdinit=/init loglevel=4 panic=10 oops=panic" \
        -e BINFMT_MISC -e FTRACE -e ENABLE_DEFAULT_TRACERS \
        -e INPUT_UINPUT -e UHID -e HIDRAW -e USB_HIDDEV -e ZRAM -e ZSMALLOC -e CRYPTO_ZSTD \
        -e CRYPTO_USER_API_HASH -e CRYPTO_USER_API_SKCIPHER -e KEY_DH_OPERATIONS -e CRYPTO_ECB \
        -e CRYPTO_MD5 -e CRYPTO_CBC -e CRYPTO_SHA256 -e CRYPTO_AES -e CRYPTO_DES -e CRYPTO_CMAC \
        -e CRYPTO_HMAC -e CRYPTO_SHA512 -e CRYPTO_SHA1 \
        -e INPUT_JOYDEV -e INPUT_JOYSTICK -e JOYSTICK_XPAD -e JOYSTICK_XPAD_FF \
        -e HID_MICROSOFT -e HID_SONY -e SONY_FF -e HID_NINTENDO -e NINTENDO_FF \
        -e HID_STEAM -e HID_LOGITECH -e HID_8BITDO -e HID_BATTERY_STRENGTH \
        -e BT_HIDP -e BT_LE -e BT_LEDS \
        -e SND_SOC_TFA987X -e TCP_CONG_BBR -e NET_SCH_FQ -e NET_SCH_FQ_CODEL
    # AF_ALG/keyctl crypto: iwd (Valve's default NetworkManager Wi-Fi backend).
    # binfmt_misc: FEX x86 translation. tracefs: steamos-manager and log submitter.
    # uinput/uhid/hidraw: Steam Input, controllers, steamos-manager. zram: SteamOS swap.
fi
"${kmake[@]}" olddefconfig
for option in ARM64_FDT_HANDOFF INITRAMFS_FORCE CMDLINE_FORCE BLK_DEV_INITRD DEVTMPFS PROC_FS SYSFS \
    QCOM_SMEM QCOM_RPMH QCOM_RPMHPD REGULATOR_QCOM_RPMH INTERCONNECT_QCOM_SM8550 PINCTRL_SM8550 \
    SM_GCC_8550 PHY_SNPS_EUSB2 PHY_QCOM_EUSB2_REPEATER USB_DWC3_QCOM USB_DWC3_DUAL_ROLE \
    $required_gadget NVMEM_REBOOT_MODE; do
    if ! grep -qx "CONFIG_$option=y" "$config"; then
        echo "Missing required config CONFIG_$option=y" >&2
        exit 1
    fi
done
"${kmake[@]}" -j"${JOBS:-$(nproc)}" Image qcom/sm8550-oneplus-salami.dtb

boot=$build/out/arch/arm64/boot
dtb=$boot/dts/qcom/sm8550-oneplus-salami.dtb
if ! grep -aq "oplusboot.prjname=$target_project" "$dtb"; then
    echo "Compiled DTB lacks the $target_project handoff predicate." >&2
    exit 1
fi
cat "$boot/Image" "$dtb" > "$build/Image-dtb"
image=$build/$image_name
python3 "$mkbootimg/mkbootimg.py" --header_version 4 --kernel "$build/Image-dtb" \
    --os_version 13.0.0 --os_patch_level 2026-04 --output "$image"
SALAMI_ALLOW_OS_VERSION=1 python3 "$project/scripts/validate-diagnostic.py" "$boot/Image" "$dtb" "$image" "$cpio"
cp "$image" "$project/artifacts/target/"
cp "$config" "$project/artifacts/target/$profile.config"
(cd "$project/artifacts/target" && sha256sum *.img *.config > SHA256SUMS && cat SHA256SUMS)
