#!/bin/bash
# Build ztOS's boot image for the Galaxy Note 8 (SM-N950F, greatlte): mainline
# Linux at dream2lte-mainline's base commit with its ~130 patches (which
# carry the shared Exynos8895 enablement: UFS, DECON display, touch, WiFi/
# Bluetooth BCM4361, MAX77865 charger, ABOX audio, USB-C and the Note 8's
# own exynos8895-greatlte.dts), ztOS's config additions
# (kernel/ztos.fragment), dream2lte-mainline's initramfs (mounts USERDATA
# by GPT name and switches to /sbin/init), wrapped in its boot shim (N950
# board key) and packed as a Samsung boot image.
#
#   devices/samsung-greatlte/kernel/build-boot.sh [--dev-recovery] [--lz4]
#                                                [--probe]
#     --dev-recovery   every reset or panic of the new kernel lands in TWRP
#                      (RECOVERY) instead of boot-looping: use for bring-up
#     --lz4            carry the Image LZ4-compressed (needs lz4; ~15 s
#                      slower to boot); chosen by itself when the Image
#                      would not fit
#     --probe          bring-up mode: instead of booting into ztOS, the
#                      initramfs collects a hardware report (dmesg, power
#                      supplies, input devices, partitions...) and saves it
#                      as ztos-bringup.log on the CACHE partition, then
#                      reboots to TWRP. Nothing on USERDATA is touched.
#
# Environment:
#   BUSYBOX        an aarch64 busybox for the initramfs (required; may be
#                  musl-dynamic, see BUSYBOX_LOADER)
#   BUSYBOX_LOADER the dynamic busybox's ELF interpreter (e.g. Alpine's
#                  lib/ld-musl-aarch64.so.1), added to the initramfs
#   D2L_SRC        dream2lte-mainline checkout
#                  (default: third_party/dream2lte-mainline)
#   STOCK_BOOT     a boot image of a Samsung Exynos8895 kernel (stock or
#                  TWRP), for the DTBH S-Boot insists on; this phone's own
#                  BOOT backup is best, an S8+'s works too (the DTBH entries
#                  share chip/platform/subtype) (default:
#                  stock/greatlte/BOOT.img). Without it, everything but the
#                  boot image is built.
#   CROSS_COMPILE  aarch64 cross toolchain prefix (default aarch64-linux-gnu-)
#
# Output: build/greatlte/{modules,kfw} for the device layer (layer.sh), and
# out/ztos-greatlte-boot.img (or out/ztos-greatlte-probe.img with --probe),
# each + .sha256. Nothing is flashed.
set -euo pipefail
LAYER=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOT=$(cd "$LAYER/../.." && pwd)
B=$ROOT/build/greatlte
D2L=${D2L_SRC:-$ROOT/third_party/dream2lte-mainline}
# the dream2lte-mainline commit this layer was written against: the first
# with the greatlte DTS (0089) and the split Exynos8895 board common dtsi
D2L_COMMIT=a2a0d2f14ff5d6bf1bb6b4265501b7859516c589
STOCK_BOOT=${STOCK_BOOT:-$ROOT/stock/greatlte/BOOT.img}
CROSS=${CROSS_COMPILE:-aarch64-linux-gnu-}
GSI_JSON=$ROOT/ial/gsi.json

DEV_RECOVERY=0 LZ4= PROBE=0
while [ $# -gt 0 ]; do
	case "$1" in
	--dev-recovery) DEV_RECOVERY=1 ;;
	--lz4) LZ4=1 ;;
	--probe) PROBE=1 ;;
	*) echo "unknown option $1" >&2; exit 2 ;;
	esac
	shift
done

if [ "$PROBE" = 1 ]; then
	OUT=$ROOT/out/ztos-greatlte-probe.img
else
	OUT=$ROOT/out/ztos-greatlte-boot.img
fi

die() { echo "build-boot: $*" >&2; exit 1; }
say() { echo "build-boot: $*"; }

# ---- inputs -------------------------------------------------------------------
[ -d "$D2L/patches" ] || die "no dream2lte-mainline at $D2L:
  git clone https://github.com/proshiv85-byte/dream2lte-mainline $D2L
  git -C $D2L checkout $D2L_COMMIT"
have=$(git -C "$D2L" rev-parse HEAD 2>/dev/null || echo unknown)
if [ "$have" != "$D2L_COMMIT" ]; then
	[ "${D2L_ALLOW_UNPINNED:-0}" = 1 ] ||
		die "$D2L is at $have, this layer expects $D2L_COMMIT (D2L_ALLOW_UNPINNED=1 to try anyway)"
	say "WARNING: dream2lte-mainline at $have, not the tested $D2L_COMMIT"
fi
[ -n "${BUSYBOX:-}" ] && [ -f "$BUSYBOX" ] || die "set BUSYBOX to an aarch64 busybox"
if [ -n "${BUSYBOX_LOADER:-}" ]; then
	[ -f "$BUSYBOX_LOADER" ] || die "BUSYBOX_LOADER: no $BUSYBOX_LOADER"
fi
for tool in "${CROSS}gcc" git make python3 fdtput bc flex bison; do
	command -v "$tool" > /dev/null || die "missing $tool"
done
BASE=$(cat "$D2L/patches/BASE")

# ---- the kernel tree: mainline at BASE plus the patches -------------------------
# ztOS's own fixes (kernel/patches) go on top of dream2lte-mainline's
ZPATCHES=$(ls "$LAYER"/kernel/patches/*.patch 2>/dev/null || true)
stamp=$( { echo "$BASE"; cat "$D2L"/patches/*.patch $ZPATCHES; } | sha256sum | cut -d' ' -f1)
SRC=$B/linux
if [ -d "$SRC/.git" ]; then
	[ "$(cat "$B/linux.stamp" 2>/dev/null)" = "$stamp" ] ||
		die "$SRC was made from other patches: remove it (rm -rf $SRC $B/linux.stamp) to start again"
else
	say "fetching mainline $BASE (shallow) and applying $(ls "$D2L"/patches/*.patch | wc -l) + $(echo $ZPATCHES | wc -w) (ztOS) patches"
	mkdir -p "$B"
	rm -rf "$SRC"
	git init -q "$SRC"
	git -C "$SRC" fetch -q --depth 1 https://github.com/torvalds/linux.git "$BASE"
	git -C "$SRC" checkout -q -b greatlte FETCH_HEAD
	git -C "$SRC" -c user.name=ztos-build -c user.email=ztos-build@localhost \
		am -q "$D2L"/patches/*.patch $ZPATCHES
	echo "$stamp" > "$B/linux.stamp"
fi

# ---- the initramfs: dream2lte-mainline's, with its helpers built here ----------
T=$B/initramfs
mkdir -p "$T"
${CROSS}gcc -Os -static -nostdlib -fno-stack-protector -o "$T/rbt" "$D2L/tools/rbt.c"
${CROSS}gcc -O2 -static -o "$T/devmem" "$D2L/tools/devmem.c"
${CROSS}gcc -O2 -static -Wall -o "$T/chgmode" "$D2L/tools/chgmode.c"
if [ "$PROBE" = 1 ]; then
	install -m755 "$LAYER/bringup/probe-init" "$T/init"
else
	install -m755 "$D2L/initramfs/boot/init" "$T/init"
fi
cat > "$T/list.txt" <<EOF
dir /bin 755 0 0
dir /dev 755 0 0
dir /proc 755 0 0
dir /sys 755 0 0
dir /tmp 755 0 0
dir /mnt 755 0 0
nod /dev/console 600 0 0 c 5 1
nod /dev/kmsg 644 0 0 c 1 11
file /bin/busybox $(realpath "$BUSYBOX") 755 0 0
file /bin/rbt $T/rbt 755 0 0
file /bin/devmem $T/devmem 755 0 0
file /bin/chgmode $T/chgmode 755 0 0
file /init $T/init 755 0 0
EOF
if [ -n "${BUSYBOX_LOADER:-}" ]; then
	# a musl-dynamic busybox (Alpine's) needs its loader next to it
	printf 'dir /lib 755 0 0\nfile /lib/ld-musl-aarch64.so.1 %s 755 0 0\n' \
		"$(realpath "$BUSYBOX_LOADER")" >> "$T/list.txt"
fi

# kfw: finds the CPU frequency plugin in a Samsung kernel (ztos-greatlte-firmware)
${CROSS}gcc -O2 -static -Wall -o "$B/kfw" "$D2L/tools/twrp/kfw.c"

# ---- configure: defconfig + exynos8895 + ztOS ---------------------------------
K=$B/out
M=(make -C "$SRC" O="$K" ARCH=arm64 CROSS_COMPILE="$CROSS" LOCALVERSION= -j"$(nproc)")
mkdir -p "$K"
echo "CONFIG_INITRAMFS_SOURCE=\"$T/list.txt\"" > "$B/local.fragment"
"${M[@]}" defconfig > /dev/null
"$SRC/scripts/kconfig/merge_config.sh" -m -O "$K" "$K/.config" \
	"$D2L/config/exynos8895.fragment" "$LAYER/kernel/ztos.fragment" "$B/local.fragment" > /dev/null
"${M[@]}" olddefconfig > /dev/null

# the GSI's kernel contract: hard options must be built in, soft ones are noted
python3 -I - "$GSI_JSON" "$K/.config" <<'PY'
import json, sys
contract = json.load(open(sys.argv[1]))['kernel_contract']
config = {}
for line in open(sys.argv[2]):
    if line.startswith('CONFIG_') and '=' in line:
        key, _, value = line.strip().partition('=')
        config[key[len('CONFIG_'):]] = value
hard = [o for o in contract['hard'] if config.get(o) != 'y']
soft = [o for o in contract['soft'] if config.get(o) not in ('y', 'm')]
for o in soft:
    print(f'build-boot: note: kernel contract (soft): CONFIG_{o} is off')
if hard:
    sys.exit('build-boot: kernel contract (hard) not met: ' + ', '.join('CONFIG_' + o for o in hard))
PY

# ---- build ----------------------------------------------------------------------
say "building the kernel, its modules and the device tree"
"${M[@]}" Image modules exynos/exynos8895-greatlte.dtb
rm -rf "$B/modules"
"${M[@]}" INSTALL_MOD_PATH="$B/modules" INSTALL_MOD_STRIP=1 modules_install > /dev/null
KVER=$(cat "$K/include/config/kernel.release")
say "kernel $KVER, modules in $B/modules/lib/modules/$KVER"

# ---- the boot image -----------------------------------------------------------
if [ ! -f "$STOCK_BOOT" ]; then
	say "no $STOCK_BOOT: modules and kfw are built (enough for the device layer)," \
		"but not the boot image. Back up BOOT from TWRP and set STOCK_BOOT."
	exit 0
fi
if [ "$(head -c 4 "$STOCK_BOOT")" = "DTBH" ]; then
	cp "$STOCK_BOOT" "$B/dt-4.4.img"		# already an extracted DTBH
else
	python3 -I "$D2L/tools/extract-dtbh.py" "$STOCK_BOOT" "$B/dt-4.4.img" > /dev/null
fi

IMAGE=$K/arch/arm64/boot/Image
DTB=$K/arch/arm64/boot/dts/exynos/exynos8895-greatlte.dtb
# BOOT is 40 MiB; leave room for the shim, the DTB and the DTBH
if [ -z "$LZ4" ] && [ "$(stat -c %s "$IMAGE")" -gt $((38 * 1024 * 1024)) ]; then
	say "the Image is over 38 MiB: carrying it LZ4-compressed"
	LZ4=1
fi
[ -z "$LZ4" ] || command -v lz4 > /dev/null || die "missing lz4"
# the shim is built in a copy, so nothing is written into the dream2lte-mainline checkout
rm -rf "$B/shim"
cp -a "$D2L/shim" "$B/shim"
# N950 is the Note 8's S-Boot bootloader key: the shim picks the greatlte DTB
# by the androidboot.bootloader prefix S-Boot sets
make -C "$B/shim" CROSS_COMPILE="$CROSS" IMAGE="$IMAGE" \
	BOARDS="N950:$DTB" DEV_RECOVERY="$DEV_RECOVERY" LZ4="${LZ4:-0}" > /dev/null
mkdir -p "$(dirname "$OUT")"
# --probe: an external initramfs carrying the modules worth testing
# (the boot image's built-in initramfs stays; this one's /init and the
# modules are unpacked over it)
RAMDISK=()
if [ "$PROBE" = 1 ]; then
	say "packing the probe initramfs with its modules"
	PL=$T/probe-list.txt
	{
		echo "dir /bin 755 0 0"
		echo "dir /dev 755 0 0"
		echo "dir /lib 755 0 0"
		echo "dir /modules 755 0 0"
		echo "dir /proc 755 0 0"
		echo "dir /sys 755 0 0"
		echo "dir /tmp 755 0 0"
		echo "dir /mnt 755 0 0"
		echo "nod /dev/console 600 0 0 c 5 1"
		echo "nod /dev/kmsg 644 0 0 c 1 11"
		echo "file /bin/busybox $(realpath "$BUSYBOX") 755 0 0"
		echo "file /bin/rbt $T/rbt 755 0 0"
		echo "file /bin/devmem $T/devmem 755 0 0"
		echo "file /bin/chgmode $T/chgmode 755 0 0"
		echo "file /init $T/init 755 0 0"
		[ -z "${BUSYBOX_LOADER:-}" ] ||
			echo "file /lib/ld-musl-aarch64.so.1 $(realpath "$BUSYBOX_LOADER") 755 0 0"
		for m in cfg80211.ko rfkill.ko brcmutil.ko brcmfmac.ko \
			 wwan.ko gnss.ko samsung-shannon.ko clk-acpm.ko \
			 acpm-protocol.ko sec-acpm.ko i2c-exynos-acpm-pmic.ko \
			 max77865-pmic.ko ff-memless.ko erofs.ko bcm4773-sensorhub.ko; do
			f=$(find "$B/modules/lib/modules/$KVER/kernel" -name "$m" | head -1)
			[ -n "$f" ] || die "probe module not built: $m"
			echo "file /modules/$m $f 644 0 0"
		done
	} > "$PL"
	"$K/usr/gen_init_cpio" "$PL" | gzip -9 > "$T/probe-initramfs.cpio.gz"
	RAMDISK=(--ramdisk "$T/probe-initramfs.cpio.gz")
fi
python3 -I "$D2L/tools/mkbootimg.py" --kernel "$B/shim/shim.bin" "${RAMDISK[@]}" --dt "$B/dt-4.4.img" -o "$OUT"
sha256sum "$OUT" | cut -d' ' -f1 > "$OUT.sha256"
say "$OUT ($KVER, dev-recovery=$DEV_RECOVERY, probe=$PROBE, lz4=${LZ4:-0}); not flashed"
