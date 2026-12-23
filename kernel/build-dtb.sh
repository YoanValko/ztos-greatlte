#!/bin/sh
# Import the upstream Note8 (greatlte) DT patch into a disposable mainline
# kernel worktree and compile the DTB. This deliberately does not build or
# pack a boot image, and cannot communicate with a phone.
set -eu

LAYER=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(CDPATH= cd -- "$LAYER/../.." && pwd)
PATCHES=$LAYER/kernel/upstream
LINUX=${LINUX:-}
CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}

usage() {
	cat >&2 <<'EOF'
usage: LINUX=/path/to/disposable/linux-tree build-dtb.sh

Applies the imported, unmerged greatlte device-tree patches and builds only
arch/arm64/boot/dts/exynos/exynos8895-greatlte.dtb. No boot image is made.
EOF
}

[ -n "$LINUX" ] || { usage; exit 2; }
[ -f "$LINUX/Makefile" ] || { echo "greatlte-dtb: no kernel tree at $LINUX" >&2; exit 2; }
[ -f "$LINUX/arch/arm64/boot/dts/exynos/exynos8895.dtsi" ] || {
	echo "greatlte-dtb: $LINUX has no Exynos 8895 mainline device tree" >&2; exit 2;
}
command -v "${CROSS_COMPILE}gcc" >/dev/null 2>&1 || {
	echo "greatlte-dtb: missing ${CROSS_COMPILE}gcc" >&2; exit 2;
}

for patch in "$PATCHES"/*.patch; do
	git -C "$LINUX" apply --check "$patch" 2>/dev/null || {
		echo "greatlte-dtb: cannot apply $(basename "$patch") cleanly; use a clean tree at the submission's base" >&2
		exit 1
	}
	done
for patch in "$PATCHES"/*.patch; do git -C "$LINUX" apply "$patch"; done

make -C "$LINUX" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
	arch/arm64/boot/dts/exynos/exynos8895-greatlte.dtb

OUT=$ROOT/build/greatlte
mkdir -p "$OUT"
cp "$LINUX/arch/arm64/boot/dts/exynos/exynos8895-greatlte.dtb" "$OUT/"
echo "greatlte-dtb: wrote $OUT/exynos8895-greatlte.dtb (not a flashable image)"
