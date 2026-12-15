#!/bin/sh
# SPDX-License-Identifier: MIT
# Adapt the official SteamOS ARM tree in $R to the OnePlus 11 (CPH2451) running
# the mainline salami kernel. Runs as root on the phone from the RAM shell.
# Structure follows Aston Linux tools/steamos-provision.sh (3eaf1068); the
# device layer differs: mainline msm DRM means Valve's own Mesa is used as-is.
# Safe to run again.
set -eu
R=${R:-/part/steamos}
FW=${FW:-/lib/firmware/qcom/sm8550/oneplus/salami}
[ -x "$R/usr/lib/systemd/systemd" ] || { echo "$R is not a system tree"; exit 1; }
E=$R/etc
U=$E/systemd/system
mkdir -p "$U" "$E/systemd/user" "$R/usr/local/sbin" "$E/salami"

mask() { for u in "$@"; do ln -sfn /dev/null "$U/$u"; done; }
umask_user() { for u in "$@"; do ln -sfn /dev/null "$E/systemd/user/$u"; done; }
enable() { mkdir -p "$U/$2.wants"; ln -sfn "/etc/systemd/system/$1" "$U/$2.wants/$1"; }

echo "== identity"
# Steam refuses its console UI on the "vr" variant (Aston finding).
for f in "$R/etc/os-release" "$R/usr/lib/os-release"; do
    [ -f "$f" ] && [ ! -L "$f" ] && sed -i 's/^VARIANT_ID=.*/VARIANT_ID="steamdeck"/' "$f"
done
echo salami > "$E/hostname"
# The Steam Frame image is a factory OOBE image. With this marker present
# SteamClient.System.IsDeckFactoryImage() is true, so the first-run setup
# never counts as complete and loops after the Wi-Fi step.
if [ -e "$E/steamos-oobe-image" ]; then
    mkdir -p "$R/var/lib/salami"
    mv "$E/steamos-oobe-image" "$R/var/lib/salami/steamos-oobe-image.bak"
fi

echo "== storage: one ext4 partition, no SteamOS partition sets"
printf '# salami: single ext4 partition (userdata)\n' > "$E/fstab"
mask etc.mount home.mount efi.mount esp.mount persist.mount var.mount steamos-offload.target \
     systemd-growfs-root.service 'systemd-growfs@.service' systemd-repart.service \
     systemd-remount-fs.service
rm -rf "$U/steamos-offload.target.wants"
mkdir -p "$R/home/steamos"
chown 1000:1000 "$R/home/steamos" 2>/dev/null || true

echo "== Valve-hardware services off"
for u in $(ls "$R/usr/lib/systemd/system" | grep -E '^(deckard-|steamvr-|valve-|frame-)' || true); do mask "$u"; done
mask set-wifi-mac-address.service set-bluetooth-mac-address.service \
     usb-gadget.target usb-gadget.service usb-gadget-init.service adbd.service adbd-pre.service adbd-post.service \
     atomupd.service rauc.service steamos-boot.service setubootenv.service \
     dsp_service.service softapmanager.service iris-driver-rebind.service gpu-trace.service \
     steam-video-codec-setup.service firewalld.service
for u in $(ls "$R/usr/lib/systemd/user" 2>/dev/null | grep -E '^steamvr' || true); do umask_user "$u"; done

echo "== firmware from this phone"
mkdir -p "$R/usr/lib/firmware/qcom/sm8550/oneplus/salami"
cp -a "$FW"/. "$R/usr/lib/firmware/qcom/sm8550/oneplus/salami/"
# SteamOS ships no SM8550 GPU microcode; use linux-firmware copies from the initramfs.
cp -a /lib/firmware/qcom/a740_sqe.fw /lib/firmware/qcom/gmu_gen70200.bin "$R/usr/lib/firmware/qcom/"
cat > "$R/usr/local/sbin/salami-dsp" <<'EOF'
#!/bin/sh
# Start the ADSP (battery, charger, audio, USB-C) and CDSP once the root
# filesystem with their firmware is mounted.
for r in /sys/class/remoteproc/remoteproc*; do
    case "$(cat "$r/name")" in adsp|cdsp)
        [ "$(cat "$r/state")" = running ] || echo start > "$r/state" ;;
    esac
done
EOF
chmod 755 "$R/usr/local/sbin/salami-dsp"
cat > "$U/salami-dsp.service" <<'EOF'
[Unit]
Description=Start OnePlus 11 ADSP/CDSP
DefaultDependencies=no
After=local-fs.target
Before=sysinit.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/salami-dsp
[Install]
WantedBy=sysinit.target
EOF
enable salami-dsp.service sysinit.target

echo "== USB debug link (NCM 192.168.77.2, root telnet on the cable only)"
cp /bin/busybox "$R/usr/local/sbin/busybox"
cp /bin/salami-usb-gadget "$R/usr/local/sbin/salami-usb-gadget"
cat > "$R/usr/local/sbin/salami-usb-debug" <<'EOF'
#!/bin/sh
b=/usr/local/sbin/busybox
mountpoint -q /sys/kernel/config || mount -t configfs configfs /sys/kernel/config
/usr/local/sbin/salami-usb-gadget || true
for i in 1 2 3 4 5; do ip link show usb0 >/dev/null 2>&1 && break; sleep 1; done
ip addr add 192.168.77.2/24 dev usb0 2>/dev/null || true
ip link set usb0 up
mkdir -p /run/salami
printf 'start 192.168.77.10\nend 192.168.77.10\ninterface usb0\noption subnet 255.255.255.0\nlease_file /run/salami/leases\npidfile /run/salami/udhcpd.pid\n' > /run/salami/udhcpd.conf
touch /run/salami/leases
$b udhcpd /run/salami/udhcpd.conf
exec $b telnetd -F -b 192.168.77.2:2323 -l /bin/bash
EOF
chmod 755 "$R/usr/local/sbin/salami-usb-debug"
cat > "$U/salami-usb-debug.service" <<'EOF'
[Unit]
Description=USB debug link (salami)
After=sys-kernel-config.mount
[Service]
ExecStart=/usr/local/sbin/salami-usb-debug
Restart=on-failure
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF
enable salami-usb-debug.service multi-user.target
mkdir -p "$E/NetworkManager/conf.d"
printf '[keyfile]\nunmanaged-devices=interface-name:usb0\n' > "$E/NetworkManager/conf.d/10-salami-usb0.conf"
# Mainline ath12k works with Valve's default iwd backend (Aston pinned wpa_supplicant
# only because of the Android qca_cld3 driver), so leave Valve's backend choice alone.

echo "== Gaming Mode on the phone panel (DRM backend instead of Valve's OpenVR headset backend)"
# Steam's headset-only arguments (Aston finding: they keep the VR UI). Keep -gamepadui -steamdeck.
sed -i '/^[[:space:]]*-deckard[[:space:]]*\\\?$/d; /^[[:space:]]*-vrgamepadui[[:space:]]*\\\?$/d' "$R/usr/share/deckard/RUNSTEAM.sh"
mkdir -p "$R/usr/local/lib/salami" "$E/systemd/user/gamescope-session.service.d" \
         "$E/systemd/user/gamescope-session.target.d" "$E/systemd/user/steam.service.d"
# Valve's preamble (stats pipe, ready notification, cleanup, env) up to the argument list.
awk '/^GAMESCOPE_ARGS=\(/{exit} {print}' "$R/usr/lib/steamos/gamescope-session" > "$R/usr/local/lib/salami/gamescope-session"
cat >> "$R/usr/local/lib/salami/gamescope-session" <<'EOF'
# OnePlus 11 port: Steam Deck session environment (as Aston Linux tools/aston-gamescope-session).
mkdir -p "$HOME/.config/gamescope"
export GAMESCOPE_MODE_SAVE_FILE="$HOME/.config/gamescope/modes.cfg"
export GAMESCOPE_PATCHED_EDID_FILE="$HOME/.config/gamescope/edid.bin"
touch "$GAMESCOPE_MODE_SAVE_FILE" "$GAMESCOPE_PATCHED_EDID_FILE"
export GAMESCOPE_LIMITER_FILE="$XDG_RUNTIME_DIR/gamescope-limiter"
: > "$GAMESCOPE_LIMITER_FILE"
export GAMESCOPE_NV12_COLORSPACE=k_EStreamColorspace_BT601
export STEAM_MULTIPLE_XWAYLANDS=1 STEAM_GAMESCOPE_NIS_SUPPORTED=1 STEAM_GAMESCOPE_FANCY_SCALING_SUPPORT=1
export STEAM_GAMESCOPE_COLOR_MANAGED=1 STEAM_GAMESCOPE_VIRTUAL_WHITE=1 STEAM_GAMESCOPE_DYNAMIC_FPSLIMITER=1
export STEAM_GAMESCOPE_HAS_TEARING_SUPPORT=1 STEAM_GAMESCOPE_TEARING_SUPPORTED=1
export STEAM_ENABLE_VOLUME_HANDLER=1 STEAM_ALLOW_DRIVE_UNMOUNT=1 STEAM_DISABLE_AUDIO_DEVICE_SWITCHING=1
export SRT_URLOPEN_PREFER_STEAM=1 SDL_VIDEO_MINIMIZE_ON_FOCUS_LOSS=0 vk_xwayland_wait_ready=false
# OnePlus 11 portrait 1440x3216 DSI panel, landscape UI at half resolution.
GAMESCOPE_ARGS=(
  --backend drm
  --prefer-output DSI-1
  --force-orientation "${SALAMI_ORIENTATION:-left}" --force-composition-rotation
  -w "${SALAMI_NESTED_WIDTH:-1608}" -h "${SALAMI_NESTED_HEIGHT:-720}"
  -T "$stats"
  --cursor-hotspot 5,3 --cursor /usr/share/steamos/steamos-cursor.png
  --cursor-scale-height 720
  --default-touch-mode 4
  --fade-out-duration 200
  --hide-cursor-delay 3000
  --max-scale 2
  --xwayland-count 2
  --steam
)
[ -r /etc/salami/gamescope.env ] && . /etc/salami/gamescope.env
exec gamescope "${GAMESCOPE_ARGS[@]}" -- /usr/local/lib/salami/gamescope-onready
EOF
chmod 755 "$R/usr/local/lib/salami/gamescope-session"
cat > "$R/usr/local/lib/salami/gamescope-onready" <<'EOF'
#!/bin/bash
# Hand the Deck session variables (and gamescope's DISPLAY) to the user manager so
# steam.service sees them, then run Valve's ready notification.
systemctl --user import-environment DISPLAY GAMESCOPE_WAYLAND_DISPLAY STEAM_GAME_DISPLAY_0 \
    $(compgen -e | grep -E '^(STEAM_|GAMESCOPE_|SRT_|SDL_VIDEO_MINIMIZE|vk_xwayland)')
exec /usr/lib/steamos/gamescope-onready "$@"
EOF
chmod 755 "$R/usr/local/lib/salami/gamescope-onready"
printf '[Service]\nExecStart=\nExecStart=/usr/local/lib/salami/gamescope-session\nTimeoutStartSec=60\n' \
    > "$E/systemd/user/gamescope-session.service.d/salami.conf"
printf '[Unit]\nDescription=Gamescope Session (OnePlus 11 port)\n' > "$E/systemd/user/gamescope-session.target.d/salami.conf"
# Steam's health check re-extracts ~/.local/share/Steam (with Valve's VR flags) and the
# stock unit only copies RUNSTEAM.sh when newer; force our copy after those steps.
# Valve's disable_bootstrapper.conf passes -skipinitialbootstrap, which leaves the
# downloaded Steam Deck client uninstalled ("installed version 0"); clear it.
printf '[Service]\nEnvironment=STEAM_EXTRA_ARGS=\nExecStartPre=/bin/cp -f /usr/share/deckard/RUNSTEAM.sh %%h/.local/share/Steam/RUNSTEAM.sh\n' \
    > "$E/systemd/user/steam.service.d/salami.conf"

echo "== seat access"
# Gamescope tries seatd first; without it libseat falls back to logind, where
# gamescope aborted in sd-bus (bus_slot_disconnect) on this system.
grep -q '^seat:.*steamos' "$E/group" || sed -i 's/^\(seat:[^:]*:[^:]*:\)\(.*\)$/\1\2,steamos/; s/^\(seat:[^:]*:[^:]*:\),steamos$/\1steamos/' "$E/group"

echo "== reboots"
# boot_b holds the OnePlus 11 port kernel (flashed 2026-12-09 with owner approval), so a
# plain reboot returns here. Before that flash, reboots had to land in fastboot so
# Android never saw this userdata. If boot_b is restored to Android, restore
# /etc/tmpfiles.d/salami-reboot-bootloader.conf ("f /run/systemd/reboot-param 0644 root root - bootloader").
rm -f "$E/tmpfiles.d/salami-reboot-bootloader.conf"
# ABL A/B: mark the booted slot successful every boot (Android boot_control does
# this); otherwise ABL burns 7 retries and falls back to the Android slot.
cat > "$R/usr/local/sbin/salami-mark-boot-successful" <<'SALAMI_EOF'
#!/usr/bin/python3
"""Mark the active boot slot as successfully booted (what Android's boot_control
HAL does after every boot).

Qualcomm ABL keeps A/B state in the GPT attribute bits of boot_a/boot_b
(bit 48-49 priority, 50 active, 51-53 retries left, 54 successful,
55 unbootable). If a slot is never marked successful, ABL counts its retries
down to 0, marks it unbootable and falls back to the other slot.

Only the 8-byte attribute field of the active boot_X entry changes. ABL itself
updates slot attributes in the primary GPT and leaves the backup's entry CRC
stale, so the backup is accepted only if it is byte-identical to the primary
apart from boot_X attributes; both copies are then written identical with
recomputed CRCs. Default is a dry run; pass --write to apply.
"""
import os
import struct
import sys
import zlib

DEV = os.environ.get("SALAMI_BOOT_LUN", "/dev/sde")
SUCC, UNBOOT, ACTIVE = 1 << 54, 1 << 55, 1 << 50
RETRY_MASK, RETRY_MAX = 0x7 << 51, 0x7 << 51


def crc(b):
    return zlib.crc32(b) & 0xFFFFFFFF


def read_gpt(f, lba, bs, check_entries=True):
    f.seek(lba * bs)
    hdr = bytearray(f.read(bs))
    assert hdr[:8] == b"EFI PART", f"no GPT header at LBA {lba}"
    hsize = struct.unpack_from("<I", hdr, 12)[0]
    h = bytearray(hdr[:hsize]); struct.pack_into("<I", h, 16, 0)
    assert crc(bytes(h)) == struct.unpack_from("<I", hdr, 16)[0], f"bad header CRC at LBA {lba}"
    alt, ent_lba, n, esz, ecrc = struct.unpack_from("<Q", hdr, 32)[0], *struct.unpack_from("<QIII", hdr, 72)
    f.seek(ent_lba * bs)
    ents = bytearray(f.read(n * esz))
    if check_entries:
        assert crc(bytes(ents)) == ecrc, f"bad entries CRC at LBA {lba}"
    return hdr, hsize, alt, ent_lba, n, esz, ents


def find(ents, n, esz, name):
    for i in range(n):
        e = ents[i * esz:(i + 1) * esz]
        if e[:16] != bytes(16) and e[56:128].decode("utf-16le").rstrip("\0") == name:
            return i
    return None


def main():
    write = "--write" in sys.argv
    bs = int(open(f"/sys/block/{os.path.basename(DEV)}/queue/logical_block_size").read())
    with open(DEV, "r+b" if write else "rb") as f:
        prim = read_gpt(f, 1, bs)
        back = read_gpt(f, prim[2], bs, check_entries=False)
        _, _, _, _, n, esz, ents = prim
        slot = None
        for s in ("a", "b"):
            i = find(ents, n, esz, f"boot_{s}")
            a = struct.unpack_from("<Q", ents, i * esz + 48)[0]
            print(f"boot_{s}: attr={a:#018x} active={(a >> 50) & 1} tries={(a >> 51) & 7} "
                  f"successful={(a >> 54) & 1} unbootable={(a >> 55) & 1}")
            if a & ACTIVE:
                slot = (s, i, a)
        if not slot:
            print("no active boot slot; nothing to do"); return 0
        s, i, a = slot
        new = (a | SUCC) & ~UNBOOT
        new = (new & ~RETRY_MASK) | RETRY_MAX
        if new == a:
            print(f"boot_{s} already marked successful"); return 0
        print(f"boot_{s}: {a:#018x} -> {new:#018x}" + ("" if write else " (dry run; --write to apply)"))
        if not write:
            return 0
        struct.pack_into("<Q", ents, i * esz + 48, new)
        be = back[6]
        assert back[4:6] == prim[4:6] and len(be) == len(ents), "backup GPT layout differs"
        for k in (f"boot_a", f"boot_b"):
            j = find(be, n, esz, k)
            assert j == find(ents, n, esz, k), "backup GPT order differs"
        cmp_p, cmp_b = bytearray(ents), bytearray(be)
        for k in ("boot_a", "boot_b"):
            j = find(ents, n, esz, k)
            cmp_p[j * esz + 48:j * esz + 56] = cmp_b[j * esz + 48:j * esz + 56] = bytes(8)
        assert cmp_p == cmp_b, "backup GPT differs beyond boot slot attributes; not touching it"
        be[:] = ents
        for hdr, hsize, _, ent_lba, n2, esz2, e2 in (prim, back):
            struct.pack_into("<I", hdr, 88, crc(bytes(e2)))
            h = bytearray(hdr[:hsize]); struct.pack_into("<I", h, 16, 0)
            struct.pack_into("<I", hdr, 16, crc(bytes(h)))
            hdr_lba = struct.unpack_from("<Q", hdr, 24)[0]
            f.seek(ent_lba * bs); f.write(e2)
            f.seek(hdr_lba * bs); f.write(hdr)
        f.flush(); os.fsync(f.fileno())
    with open(DEV, "rb") as f:  # verify both copies
        p = read_gpt(f, 1, bs); b = read_gpt(f, p[2], bs)
        for g in (p, b):
            j = find(g[6], g[4], g[5], f"boot_{s}")
            assert struct.unpack_from("<Q", g[6], j * g[5] + 48)[0] == new
    print(f"boot_{s} marked successful (primary and backup GPT verified)")
    return 0


sys.exit(main())
SALAMI_EOF
cat > "$U/salami-boot-success.service" <<'SALAMI_EOF'
[Unit]
Description=OnePlus 11 port: mark the active A/B boot slot successful (Android boot_control equivalent)
# Without this ABL counts slot retries down to 0 and falls back to the other
# (Android) slot after ~7 boots.
After=local-fs.target salami-steam.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/salami-mark-boot-successful --write

[Install]
WantedBy=graphical.target
SALAMI_EOF
chmod 755 "$R/usr/local/sbin/salami-mark-boot-successful"
enable salami-boot-success.service graphical.target

echo "== updater stub (Valve's A/B updater would overwrite this adaptation)"
for f in "$R/usr/bin/steamos-update" "$R/usr/lib/steamos/steamos-update"; do
    [ -e "$f" ] || continue
    [ -e "$f.valve" ] || mv "$f" "$f.valve"
    printf '#!/bin/sh\n# OnePlus 11 port: system updates are applied manually; mirror steamos-update exit codes.\nfor a in "$@"; do [ "$a" = "--supports-duplicate-detection" ] && exit 0; done\necho "No update available" >&2\nexit 7\n' > "$f"
    chmod 755 "$f"
done

echo "== Bluetooth: WCN7850 needs a public address (normally from Android's HAL)"
cat > "$R/usr/local/sbin/salami-bt-addr" <<'SALAMI_EOF'
#!/bin/sh
# WCN7850 comes up "unconfigured" without a public BD address (Android's
# vendor HAL normally provides one). Derive a stable, locally administered
# address from /etc/machine-id so pairings survive reboots. Never logged.
# btmgmt only prints/acts reliably with a tty, so run it under script(1).
# The controller can report "unconfigured" while its firmware is still
# loading and then ignore the address, so retry until it is configured.
set -u
h=$(sha256sum /etc/machine-id | cut -c1-10)
addr="02:$(printf '%s' "$h" | sed -E 's/(..)(..)(..)(..)(..)/\1:\2:\3:\4:\5/')"
bm() { timeout 8 script -qec "btmgmt $*" /dev/null </dev/null 2>/dev/null; }
for i in $(seq 1 60); do
    if bm --index 0 config | grep -q 'missing options: public-address'; then
        bm --index 0 public-addr "$addr" >/dev/null
    elif bm info | grep -q 'hci0:.*Primary controller'; then
        exit 0
    fi
    sleep 1
done
echo "Bluetooth controller did not become configured" >&2
exit 1
SALAMI_EOF
chmod 755 "$R/usr/local/sbin/salami-bt-addr"
cat > "$U/salami-bt-addr.service" <<'SALAMI_EOF'
[Unit]
Description=salami: give the WCN7850 Bluetooth controller a public address
Before=bluetooth.service
After=sys-subsystem-bluetooth-devices-hci0.device
Wants=sys-subsystem-bluetooth-devices-hci0.device

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/salami-bt-addr
RemainAfterExit=yes

[Install]
WantedBy=bluetooth.target multi-user.target
SALAMI_EOF
enable salami-bt-addr.service multi-user.target

# Switch Pro / 8BitDo (Switch mode) controllers do not bond; BlueZ rejects
# their HID connection unless unbonded classic devices are allowed.
[ -f "$E/bluetooth/input.conf" ] && sed -i 's/^#\?ClassicBondedOnly=.*/ClassicBondedOnly=false/' "$E/bluetooth/input.conf"

echo "== audio: speakers (TFA9873 x2) + WCD9385 mics via AudioReach"
# UCM from native-salami f0dde104 (GPL-2.0). The topology is built from
# native-salami audio/salamisnd.m4 + linux-msm/audioreach-topology 592149f1:
#   m4 -I audio -I audioreach-topology audio/salamisnd.m4 > c && alsatplg -c c -o salamisnd-tplg.bin
mkdir -p "$R/usr/share/alsa/ucm2/conf.d/sm8550" "$R/usr/share/alsa/ucm2/OnePlus/salami" "$R/usr/lib/firmware/qcom/sm8550"
cat > "$R/usr/share/alsa/ucm2/conf.d/sm8550/salamisnd.conf" <<'SALAMI_EOF'
Syntax 4

SectionUseCase."HiFi" {
	File "/OnePlus/salami/HiFi.conf"
	Comment "HiFi quality Music."
}

BootSequence [
	cset "name='ADC1 Volume' 10"
	cset "name='ADC4 Volume' 10"
]

Include.card-init.File "/lib/card-init.conf"
Include.ctl-remap.File "/lib/ctl-remap.conf"
SALAMI_EOF
cat > "$R/usr/share/alsa/ucm2/OnePlus/salami/HiFi.conf" <<'SALAMI_EOF'
# OnePlus 11 (salami): two TFA9873 speakers on Secondary MI2S (MultiMedia1),
# two analog microphones on the WCD9385 (MultiMedia3).
# The capture PCM is fixed at two channels; both decimators take the selected
# microphone so neither channel is silent.

SectionVerb {
	EnableSequence [
		cset "name='SECONDARY_MI2S_RX Audio Mixer MultiMedia1' 1"
		cset "name='MultiMedia3 Mixer TX_CODEC_DMA_TX_3' 1"
	]

	Value {
		TQ "HiFi"
	}
}

SectionDevice."Speaker" {
	Comment "Speakers"

	Value {
		PlaybackChannels 2
		PlaybackPriority 100
		PlaybackPCM "hw:${CardId},0"
	}
}

# Loopback test: picks up the bottom speaker far more strongly than Mic2.
SectionDevice."Mic1" {
	Comment "Main Microphone"

	EnableSequence [
		cset "name='ADC1_MIXER Switch' 1"
		cset "name='ADC1 Switch' 1"
		cset "name='TX0 MODE' ADC_NORMAL"
		cset "name='TX DEC0 MUX' SWR_MIC"
		cset "name='TX SMIC MUX0' SWR_MIC0"
		cset "name='TX DEC1 MUX' SWR_MIC"
		cset "name='TX SMIC MUX1' SWR_MIC0"
		cset "name='TX_AIF1_CAP Mixer DEC0' 1"
		cset "name='TX_AIF1_CAP Mixer DEC1' 1"
		cset "name='TX_DEC0 Volume' 100"
		cset "name='TX_DEC1 Volume' 100"
	]

	DisableSequence [
		cset "name='TX_AIF1_CAP Mixer DEC0' 0"
		cset "name='TX_AIF1_CAP Mixer DEC1' 0"
		cset "name='TX SMIC MUX0' ZERO"
		cset "name='TX SMIC MUX1' ZERO"
		cset "name='ADC1 Switch' 0"
		cset "name='ADC1_MIXER Switch' 0"
	]

	Value {
		CaptureChannels 2
		CapturePriority 200
		CapturePCM "hw:${CardId},2"
		CaptureMixerElem "ADC1"
	}
}

SectionDevice."Mic2" {
	Comment "Second Microphone"

	EnableSequence [
		cset "name='ADC4_MIXER Switch' 1"
		cset "name='HDR34 MUX' NO_HDR34"
		cset "name='ADC4 MUX' INP5"
		cset "name='ADC4 Switch' 1"
		cset "name='TX3 MODE' ADC_NORMAL"
		cset "name='TX DEC0 MUX' SWR_MIC"
		cset "name='TX SMIC MUX0' SWR_MIC1"
		cset "name='TX DEC1 MUX' SWR_MIC"
		cset "name='TX SMIC MUX1' SWR_MIC1"
		cset "name='TX_AIF1_CAP Mixer DEC0' 1"
		cset "name='TX_AIF1_CAP Mixer DEC1' 1"
		cset "name='TX_DEC0 Volume' 100"
		cset "name='TX_DEC1 Volume' 100"
	]

	DisableSequence [
		cset "name='TX_AIF1_CAP Mixer DEC0' 0"
		cset "name='TX_AIF1_CAP Mixer DEC1' 0"
		cset "name='TX SMIC MUX0' ZERO"
		cset "name='TX SMIC MUX1' ZERO"
		cset "name='ADC4 Switch' 0"
		cset "name='ADC4_MIXER Switch' 0"
	]

	Value {
		CaptureChannels 2
		CapturePriority 100
		CapturePCM "hw:${CardId},2"
		CaptureMixerElem "ADC4"
	}
}
SALAMI_EOF
[ -f "${TPLG:-/tmp/tp/salamisnd-tplg.bin}" ] && install -m644 "${TPLG:-/tmp/tp/salamisnd-tplg.bin}" "$R/usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin"
# Steam Frame routes every stream through a VR spatializer LADSPA plugin that is
# not shipped here; streams then never link (silent pw-play hangs).
mkdir -p "$E/wireplumber/wireplumber.conf.d"
printf 'wireplumber.settings = {\n  node.stream.enable-spatial-audio = false\n}\n' > "$E/wireplumber/wireplumber.conf.d/99-salami-no-spatial.conf"

echo "== no suspend (resume unverified; a hung suspend would need a forced restart into Android)"
mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
mkdir -p "$E/systemd/logind.conf.d"
printf '[Login]\nHandlePowerKey=ignore\nHandleSuspendKey=ignore\nHandleLidSwitch=ignore\nIdleAction=ignore\n' > "$E/systemd/logind.conf.d/99-salami.conf"

echo "== session: Gamescope DRM + Steam (-gamepadui -steamos3) on the panel"
mkdir -p "$R/usr/local/bin" "$R/usr/local/lib/salami"
cat > "$R/usr/local/bin/salami-steam-desktop" <<'SALAMI_EOF'
#!/bin/bash
# Launcher: Gamescope (DRM, DSI-1) + Steam in Gaming Mode.
# --steam makes gamescope treat Steam's windows as the overlay layer; without it
# opening the overlay steals focus and games shrink/minimise (seen with
# BattleBlock Theater). Two Xwaylands (Steam on :0, games on :1) keep the
# overlay from taking X focus away from the game, as in Valve's gamescope-session.
export XDG_RUNTIME_DIR=/run/user/1000
export XDG_SESSION_TYPE=x11
export SDL_VIDEO_MINIMIZE_ON_FOCUS_LOSS=0 STEAM_MULTIPLE_XWAYLANDS=1
export STEAM_GAMESCOPE_NIS_SUPPORTED=1 STEAM_GAMESCOPE_FANCY_SCALING_SUPPORT=1
export STEAM_GAMESCOPE_DYNAMIC_FPSLIMITER=1 STEAM_GAMESCOPE_HAS_TEARING_SUPPORT=1
export STEAM_GAMESCOPE_TEARING_SUPPORTED=1 STEAM_DISABLE_AUDIO_DEVICE_SWITCHING=1
# Steam changes the volume itself on KEY_VOLUMEUP/DOWN (the Frame image leaves
# this to the headset; without it Steam only shows the OSD).
export STEAM_ENABLE_VOLUME_HANDLER=1
export SRT_URLOPEN_PREFER_STEAM=1 vk_xwayland_wait_ready=false XCURSOR_THEME=steam
# Performance overlay: Steam drives mangoapp through gamescope (as in Valve's session).
export GAMESCOPE_MANGOAPP_SOCKET_DISABLE=0 STEAM_USE_MANGOAPP=1
export STEAM_MANGOAPP_PRESETS_SUPPORTED=1 STEAM_MANGOAPP_HORIZONTAL_SUPPORTED=1
export MANGOHUD_CONFIGFILE=$(mktemp /tmp/mangohud.XXXXXXXX)
# Steam picks a 16:9 UI mode on this 20:9 panel; keep :0 at 1608x720.
/usr/local/lib/salami/salami-steam-ui-mode &
exec gamescope --backend drm --prefer-output DSI-1 --force-orientation left \
    --force-composition-rotation -w 1608 -h 720 --default-touch-mode 4 \
    --max-scale 2 --xwayland-count 2 --mangoapp --steam \
    -- /usr/bin/steam -gamepadui -steamos3 > /tmp/salami-steam-desktop.log 2>&1
SALAMI_EOF
cat > "$R/usr/local/lib/salami/salami-steam-ui-mode" <<'SALAMI_EOF'
#!/bin/bash
# Keep Steam's own Xwayland (:0) at the panel's aspect ratio.
# With -steamos3 Steam treats the 3216x1440 internal panel as too large for its
# UI and picks a 16:9 mode (1920x1080) from a generic list, which pillarboxes the
# UI and makes "Native" game resolution 16:9. Gamescope lets the session set the
# :0 size through GAMESCOPE_XWAYLAND_MODE_CONTROL (server, width, height,
# superres); re-assert half panel resolution (20:9) whenever it drifts.
W=${SALAMI_UI_WIDTH:-1608} H=${SALAMI_UI_HEIGHT:-720}
export DISPLAY=:0
# Started just before the launcher execs gamescope: wait for it and for :0.
until pgrep -u "$(id -u)" -x gamescope-wl >/dev/null; do sleep 1; done
until xrandr >/dev/null 2>&1; do sleep 1; done
while pgrep -u "$(id -u)" -x gamescope-wl >/dev/null; do
    cur=$(xrandr 2>/dev/null | sed -n 's/.* current \([0-9]*\) x \([0-9]*\),.*/\1x\2/p')
    if [ -n "$cur" ] && [ "$cur" != "${W}x${H}" ]; then
        xprop -root -f GAMESCOPE_XWAYLAND_MODE_CONTROL 32c \
            -set GAMESCOPE_XWAYLAND_MODE_CONTROL "0,$W,$H,0"
    fi
    sleep 2
done
SALAMI_EOF
chmod 755 "$R/usr/local/bin/salami-steam-desktop" "$R/usr/local/lib/salami/salami-steam-ui-mode"
cat > "$U/salami-steam.service" <<'SALAMI_EOF'
[Unit]
Description=Steam Gaming Mode on the phone panel (Gamescope DRM + Steam)
# Not after network-online: that held Steam back ~11 s at boot; Steam copes with
# Wi-Fi arriving later.
After=systemd-user-sessions.service systemd-logind.service seatd.service salami-splash.service
Wants=seatd.service
Conflicts=sddm.service

[Service]
User=steamos
PAMName=login
# A seat0/VT session (like cage@.service) so logind activates it: KWin needs
# that for DRM, and polkit then treats the panel user as the active local user.
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
TTYVTDisallocate=yes
StandardInput=tty-fail
StandardOutput=journal
StandardError=journal
UtmpIdentifier=tty1
UtmpMode=user
Environment=XDG_SESSION_TYPE=wayland XDG_SESSION_CLASS=user
WorkingDirectory=/home/steamos
Environment=HOME=/home/steamos
# First Gamescope start after boot left the panel dark (DRM state live, image
# composited, panel black); a later restart power-cycles the panel and works.
# Power-cycle it through fbdev before every start, then redraw the boot logo
# (unblank repaints the console) so the panel is not black until Steam draws.
ExecStartPre=+-/bin/sh -c "echo 4 > /sys/class/graphics/fb0/blank; sleep 0.3; echo 0 > /sys/class/graphics/fb0/blank; /usr/local/lib/salami/salami-splash"
ExecStart=/usr/local/bin/salami-session
Restart=always
RestartSec=2
# gamescope keeps polling after SIGTERM once Steam is gone; do not wait 90 s.
TimeoutStopSec=6

[Install]
WantedBy=graphical.target
SALAMI_EOF
# Boot logo: SteamOS logo from the image itself, rendered for the portrait panel.
mkdir -p "$R/var/lib/salami"
cat > "$R/usr/local/lib/salami/salami-splash-render" <<'SALAMI_EOF'
#!/usr/bin/python3
# Render the SteamOS boot logo (the image's own /usr/share/steamos/steamos.png)
# into a raw XRGB8888 framebuffer image for the portrait 1440x3216 panel, shown
# landscape like Gaming Mode. Stdlib only (no PIL in the image). One-time cost.
import struct, sys, zlib

SRC = sys.argv[1] if len(sys.argv) > 1 else "/usr/share/steamos/steamos.png"
DST = sys.argv[2] if len(sys.argv) > 2 else "/var/lib/salami/splash.xrgb"
ROT = sys.argv[3] if len(sys.argv) > 3 else "ccw"     # landscape -> panel rotation
FW, FH = 1440, 3216            # panel framebuffer (portrait)
LW, LH = FH, FW                # landscape canvas
SCALE = 2

def png_rgba(path):
    d = open(path, "rb").read()
    assert d[:8] == b"\x89PNG\r\n\x1a\n"
    pos, idat = 8, b""
    while pos < len(d):
        n, t = struct.unpack(">I4s", d[pos:pos + 8])
        c = d[pos + 8:pos + 8 + n]
        if t == b"IHDR":
            w, h, bd, ct, _, _, il = struct.unpack(">IIBBBBB", c)
            assert bd == 8 and ct in (2, 6) and il == 0, "unsupported PNG"
        elif t == b"IDAT":
            idat += c
        pos += 12 + n
    bpp = 4 if ct == 6 else 3
    raw, stride = zlib.decompress(idat), w * bpp
    rows, prev, i = [], bytearray(stride), 0
    for _ in range(h):
        f, line = raw[i], bytearray(raw[i + 1:i + 1 + stride]); i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]; c = prev[x - bpp] if x >= bpp else 0
            if f == 1: line[x] = (line[x] + a) & 255
            elif f == 2: line[x] = (line[x] + b) & 255
            elif f == 3: line[x] = (line[x] + ((a + b) >> 1)) & 255
            elif f == 4:
                p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(line); prev = line
    return w, h, bpp, rows

w, h, bpp, rows = png_rgba(SRC)
fb = bytearray(FW * FH * 4)
ox, oy = (LW - w * SCALE) // 2, (LH - h * SCALE) // 2
for sy in range(h):
    r = rows[sy]
    for sx in range(w):
        R, G, B = r[sx * bpp], r[sx * bpp + 1], r[sx * bpp + 2]
        if bpp == 4:
            A = r[sx * bpp + 3]; R, G, B = R * A // 255, G * A // 255, B * A // 255
        if not (R or G or B):
            continue
        px = bytes((B, G, R, 0))
        for dy in range(SCALE):
            ly = oy + sy * SCALE + dy
            for dx in range(SCALE):
                lx = ox + sx * SCALE + dx
                if not (0 <= lx < LW and 0 <= ly < LH):
                    continue
                if ROT == "ccw":   # landscape top -> panel left edge
                    x, y = ly, LW - 1 - lx
                else:              # "cw": landscape top -> panel right edge
                    x, y = LH - 1 - ly, lx
                o = (y * FW + x) * 4
                fb[o:o + 4] = px
open(DST, "wb").write(fb)
SALAMI_EOF
cat > "$R/usr/local/lib/salami/salami-splash" <<'SALAMI_EOF'
#!/bin/sh
# Show the boot logo on the panel's fbdev console until Gamescope takes over.
IMG=/var/lib/salami/splash.xrgb
[ -s "$IMG" ] || /usr/local/lib/salami/salami-splash-render || exit 0
# Keep boot text (kernel warnings, systemd status) off the logo.
echo 3 > /proc/sys/kernel/printk 2>/dev/null
echo 0 > /sys/class/graphics/fbcon/cursor_blink 2>/dev/null
printf '\033[?25l\033[H\033[2J' > /dev/tty1 2>/dev/null
cat "$IMG" > /dev/fb0 2>/dev/null
exit 0
SALAMI_EOF
cat > "$U/salami-splash.service" <<'SALAMI_EOF'
[Unit]
Description=Boot logo on the panel
DefaultDependencies=no
After=local-fs.target systemd-vconsole-setup.service
Before=sysinit.target

[Service]
Type=oneshot
ExecStart=/usr/local/lib/salami/salami-splash

[Install]
WantedBy=sysinit.target
SALAMI_EOF
chmod 755 "$R/usr/local/lib/salami/salami-splash-render" "$R/usr/local/lib/salami/salami-splash"
enable salami-splash.service sysinit.target
mkdir -p "$E/systemd/system.conf.d" "$E/sysctl.d"
cat > "$E/systemd/system.conf.d/50-salami-quiet.conf" <<'SALAMI_EOF'
# OnePlus 11 port: no boot status text over the boot logo on the panel console.
[Manager]
ShowStatus=no
SALAMI_EOF
cat > "$E/sysctl.d/50-salami-quiet-console.conf" <<'SALAMI_EOF'
# OnePlus 11 port: only critical kernel messages on the panel console.
kernel.printk = 3 4 1 7
SALAMI_EOF
# Desktop Mode: Steam asks steamos-manager, which writes SDDM's one-shot file;
# SDDM is masked, so a path unit hands the request to the panel session.
cat > "$R/usr/local/bin/salami-session" <<'SALAMI_EOF'
#!/bin/bash
# Session dispatcher (ExecStart of salami-steam.service).
# salami-session-switch leaves /run/salami/desktop-once when Steam asked for
# Desktop Mode; it is one-shot like SDDM's, so the next start is Gaming Mode.
if [ -e /run/salami/desktop-once ]; then
    rm -f /run/salami/desktop-once
    exec /usr/local/bin/salami-plasma-desktop
fi
exec /usr/local/bin/salami-steam-desktop
SALAMI_EOF
cat > "$R/usr/local/bin/salami-plasma-desktop" <<'SALAMI_EOF'
#!/bin/bash
# KDE Plasma (Wayland) directly on the phone panel. Logging out returns to
# Gaming Mode because salami-steam.service restarts the session.
export XDG_RUNTIME_DIR=/run/user/1000
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
export XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=KDE XDG_SESSION_DESKTOP=KDE
export DESKTOP_SESSION=plasma LIBSEAT_BACKEND=seatd
unset DISPLAY XAUTHORITY WAYLAND_DISPLAY
# Undo what a previous Gaming Mode session put into the user manager.
systemctl --user unset-environment XDG_DESKTOP_PORTAL_DIR GAMESCOPE_SESSION_TARGET \
    DISPLAY XAUTHORITY WAYLAND_DISPLAY 2>/dev/null
systemctl --user stop graphical-session.target 2>/dev/null
systemctl --user reset-failed 2>/dev/null
# Landscape panel; the native mode is portrait 1440x3216.
/usr/local/lib/salami/salami-plasma-output &
exec startplasma-wayland > /tmp/salami-plasma.log 2>&1
SALAMI_EOF
cat > "$R/usr/local/lib/salami/salami-plasma-output" <<'SALAMI_EOF'
#!/bin/bash
# Rotate and scale the panel once KWin is up (kscreen keeps it afterwards).
for _ in $(seq 60); do
    if kscreen-doctor -o >/dev/null 2>&1; then
        kscreen-doctor output.DSI-1.rotation.left output.DSI-1.scale.2 >/dev/null 2>&1 && exit 0
    fi
    sleep 1
done
SALAMI_EOF
cat > "$R/usr/local/sbin/salami-session-switch" <<'SALAMI_EOF'
#!/bin/sh
# Runs as root when steamos-manager writes SDDM's one-shot autologin file
# (Steam > Switch to Desktop). Consume it and restart the panel session.
TEMP=/etc/sddm.conf.d/zzt-steamos-temp-login.conf
install -d -o steamos -g steamos -m 0755 /run/salami
if grep -qs '^Session=plasma' "$TEMP"; then
    install -o steamos -g steamos -m 0644 /dev/null /run/salami/desktop-once
fi
rm -f "$TEMP"
systemctl reset-failed salami-steam.service 2>/dev/null
exec systemctl --no-block restart salami-steam.service
SALAMI_EOF
cat > "$U/salami-session-switch.path" <<'SALAMI_EOF'
[Unit]
Description=OnePlus 11 port: follow Steam's Switch to Desktop request

[Path]
PathExists=/etc/sddm.conf.d/zzt-steamos-temp-login.conf

[Install]
WantedBy=multi-user.target
SALAMI_EOF
cat > "$U/salami-session-switch.service" <<'SALAMI_EOF'
[Unit]
Description=OnePlus 11 port: restart the panel session into the requested mode

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/salami-session-switch
SALAMI_EOF
mkdir -p "$R/home/steamos/Desktop"
cat > "$R/home/steamos/Desktop/return-to-gaming-mode.desktop" <<'SALAMI_EOF'
[Desktop Entry]
Name=Return to Gaming Mode
Exec=qdbus6 org.kde.Shutdown /Shutdown org.kde.Shutdown.logout
Icon=steamdeck-gaming-return
Terminal=false
Type=Application
StartupNotify=false
SALAMI_EOF
chmod 755 "$R/usr/local/bin/salami-session" "$R/usr/local/bin/salami-plasma-desktop" \
    "$R/usr/local/lib/salami/salami-plasma-output" "$R/usr/local/sbin/salami-session-switch" \
    "$R/home/steamos/Desktop/return-to-gaming-mode.desktop"
chown -R 1000:1000 "$R/home/steamos/Desktop"
mask sddm.service
enable salami-steam.service graphical.target
enable salami-session-switch.path multi-user.target
# Steam Frame image is a factory image: the first-run firmware step has nothing to do here.
printf '#!/bin/sh\n# OnePlus 11 port: no Valve controller/HMD firmware on this device.\nexit 0\n' > "$R/usr/bin/jupiter-initial-firmware-update"
chmod 755 "$R/usr/bin/jupiter-initial-firmware-update"
# NetworkManager: the image selects iwd; this kernel/userspace pairing works with wpa_supplicant.
mkdir -p "$E/NetworkManager/conf.d"
printf '[device]\nwifi.backend=wpa_supplicant\n\n[connection]\n# No provisioned WCN7850 MAC (QCA default); stable per-network address from machine-id.\nwifi.cloned-mac-address=stable\n' > "$E/NetworkManager/conf.d/99-zz-salami-wifi.conf"
# Steam binds new Wi-Fi profiles to the current MAC, which breaks autoconnect after reboot.
cat > "$R/usr/local/sbin/salami-nm-unbind-mac" <<'SALAMI_EOF'
#!/bin/sh
# Steam binds new Wi-Fi profiles to wlan0's current MAC, which is not the
# permanent one here, so they never autoconnect after a reboot. Drop the binding.
changed=0
for f in /etc/NetworkManager/system-connections/*.nmconnection; do
    [ -f "$f" ] || continue
    if grep -q '^mac-address=' "$f"; then
        sed -i '/^mac-address=/d' "$f"
        changed=1
    fi
done
[ "$changed" = 1 ] && nmcli connection reload
exit 0
SALAMI_EOF
cat > "$U/salami-nm-unbind-mac.path" <<'SALAMI_EOF'
[Unit]
Description=OnePlus 11 port: keep Wi-Fi profiles independent of wlan0's MAC

[Path]
PathChanged=/etc/NetworkManager/system-connections

[Install]
WantedBy=multi-user.target
SALAMI_EOF
cat > "$U/salami-nm-unbind-mac.service" <<'SALAMI_EOF'
[Unit]
Description=OnePlus 11 port: drop MAC bindings from Wi-Fi profiles

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/salami-nm-unbind-mac
SALAMI_EOF
chmod 755 "$R/usr/local/sbin/salami-nm-unbind-mac"
enable salami-nm-unbind-mac.path multi-user.target
# Steam asks steamos-manager to switch the Wi-Fi backend on every start, which
# restarts NetworkManager (Wi-Fi drops; Plasma started meanwhile shows no Wi-Fi).
mkdir -p "$U/NetworkManager.service.d"
cat > "$U/NetworkManager.service.d/50-salami-no-manual-stop.conf" <<'SALAMI_EOF'
[Unit]
# OnePlus 11 port: Steam asks steamos-manager to switch the Wi-Fi backend on every
# start, which restarts NetworkManager (Wi-Fi drops; Plasma then shows no Wi-Fi).
# wpa_supplicant is pinned by 99-zz-salami-wifi.conf, so refuse manual stop/restart.
RefuseManualStop=yes
SALAMI_EOF
# Desktop Mode: the Frame image has no Plasma network applet. Needs network; the
# image's own pinned repos provide plasma-nm (6.0.4; Plasma is 6.2.5, works).
if [ -n "${SALAMI_PACMAN:-}" ]; then
    chroot "$R" pacman -Sy --noconfirm --needed plasma-nm
    ln -sfn /dev/null "$U/ModemManager.service"   # no modem in use
fi

echo "== let the Steam user manage networks (WPA-Enterprise profiles)"
mkdir -p "$E/polkit-1/rules.d"
cat > "$E/polkit-1/rules.d/50-salami-networkmanager.rules" <<'SALAMI_EOF'
// OnePlus 11 port: the Steam session user manages networks from Gaming Mode
// (e.g. adding WPA-Enterprise profiles). Its session is started by
// salami-steam.service rather than a display manager, so polkit does not
// treat it as an active local session and NetworkManager refuses changes.
polkit.addRule(function(action, subject) {
    if (action.id.indexOf("org.freedesktop.NetworkManager.") == 0 &&
        subject.user == "steamos") {
        return polkit.Result.YES;
    }
});
SALAMI_EOF

echo "== done"
du -sh "$R" | cut -f1
