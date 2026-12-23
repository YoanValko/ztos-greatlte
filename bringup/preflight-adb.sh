#!/bin/sh
# Read-only collection for the Exynos Galaxy Note8 (greatlte). This script
# never calls adb root/reboot/push/pull, accesses EFS, mounts anything, or
# writes a phone partition.
set -eu

ADB=adb
SERIAL=
OUT=

usage() {
	cat >&2 <<'EOF'
usage: preflight-adb.sh [--adb PATH] [--serial SERIAL] --out DIRECTORY

Collect a read-only hardware report from a connected Galaxy Note8 Exynos.
The output directory must not already exist.
EOF
}

while [ "$#" -gt 0 ]; do
	case "$1" in
	--adb) ADB=$2; shift 2 ;;
	--serial) SERIAL=$2; shift 2 ;;
	--out) OUT=$2; shift 2 ;;
	-h|--help) usage; exit 0 ;;
	*) usage; exit 2 ;;
	esac
done

[ -n "$OUT" ] || { usage; exit 2; }
[ ! -e "$OUT" ] || { echo "preflight: output already exists: $OUT" >&2; exit 2; }
command -v "$ADB" >/dev/null 2>&1 || { echo "preflight: adb not found: $ADB" >&2; exit 2; }

set -- "$ADB"
[ -n "$SERIAL" ] && set -- "$@" -s "$SERIAL"
"$@" get-state >/dev/null 2>&1 || { echo "preflight: no authorised ADB device" >&2; exit 1; }

device=$("$@" shell getprop ro.product.device | tr -d '\r\n')
model=$("$@" shell getprop ro.product.model | tr -d '\r\n')
case "$device" in
greatlte*) ;;
*)
	echo "preflight: connected device is '$device' ($model), not a greatlte Note8; stopped." >&2
	exit 1
	;;
esac

mkdir -p "$OUT"
printf '%s\n' "This report was collected with read-only ADB shell commands." > "$OUT/README.txt"
printf '%s\n' "Device: $device" "Model: $model" >> "$OUT/README.txt"

# Keep the command list explicit and harmless: the right-hand side of every
# entry is executed by Android's shell and only reads procfs/sysfs/properties.
run() {
	name=$1
	command=$2
	{
		printf '%s\n' "# adb shell $command"
		if [ -n "$SERIAL" ]; then
			"$ADB" -s "$SERIAL" shell "$command"
		else
			"$ADB" shell "$command"
		fi
	} > "$OUT/$name.txt" 2>&1 || true
}

run properties 'getprop'
run kernel 'uname -a; cat /proc/cmdline; cat /proc/version'
run partitions 'ls -l /dev/block/by-name /dev/block/platform/*/by-name 2>/dev/null; cat /proc/partitions'
run mounts 'cat /proc/mounts'
run memory 'cat /proc/meminfo'
run cpu 'cat /proc/cpuinfo; find /sys/devices/system/cpu -maxdepth 3 -type f \( -name related_cpus -o -name scaling_available_frequencies -o -name cpuinfo_max_freq \) -exec sh -c "echo ===\$1; cat \$1" sh {} \; 2>/dev/null'
run drm 'find /sys/class/drm /sys/class/backlight -maxdepth 3 -type f \( -name modes -o -name brightness -o -name max_brightness \) -exec sh -c "echo ===\$1; cat \$1" sh {} \; 2>/dev/null'
run power 'find /sys/class/power_supply -maxdepth 2 -type f \( -name type -o -name status -o -name capacity -o -name present \) -exec sh -c "echo ===\$1; cat \$1" sh {} \; 2>/dev/null'
run input 'getevent -pl 2>/dev/null; cat /proc/bus/input/devices'
run usb 'find /sys/class/udc /config -maxdepth 2 -type f 2>/dev/null | head -200'
run firmware 'find /vendor /odm -maxdepth 3 -type f \( -iname "*bcm*" -o -iname "*wifi*" -o -iname "*abox*" \) 2>/dev/null | head -400'
run logcat 'logcat -b kernel -d -t 1000 2>/dev/null || dmesg 2>/dev/null || true'

printf '%s\n' "preflight: collected $device ($model) in $OUT" >&2
