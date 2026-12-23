# The Galaxy Note 8 (SM-N950F, greatlte) device layer, run by the installer
# inside the build namespace after the GSI part, with $R (the root), $DEVSRC
# (this folder: vendor/, overlay/, kernel/, packages.txt), $DEVROOT (the
# device repository), step and ch (run in the root).
#
# The kernel is mainline with the dream2lte-mainline patches (which carry
# the shared Exynos8895 enablement and the Note 8's exynos8895-greatlte.dts),
# built by kernel/build-boot.sh into $DEVROOT/build/greatlte. The boot image
# is flashed on its own; this layer installs its modules.
#
# Bring-up status (2026-12-23): the kernel boots on an SM-N950F (Tux logo,
# --dev-recovery verified). Hardware services are enabled one at a time as
# the probe reports (kernel/build-boot.sh --probe) prove them: only the
# generic GSI units and Bluetooth's stack packages are claimed so far, and
# only as staging. No Samsung firmware goes into the image yet.
D=$DEVSRC
K=$DEVROOT/build/greatlte

step "adding the Galaxy Note8 device layer (bring-up)"
if ! ls -d "$K"/modules/lib/modules/*/ > /dev/null 2>&1 || [ ! -x "$K/kfw" ]; then
	echo "no greatlte kernel build in $K:" \
		"run devices/samsung-greatlte/kernel/build-boot.sh first" >&2
	exit 1
fi

# ztOSIAL: the manifest; generic backends only until the Note 8's own
# drivers are proven, interfaces not yet ported marked unavailable.
install -d "$R/vendor/ztos"
cp -a "$D/vendor/ztos/." "$R/vendor/ztos/"
install -m644 "$D/README.md" "$R/vendor/ztos/README-greatlte.md"
chown -R 0:0 "$R/vendor"

cp -a "$D/overlay/." "$R/"                   # fstab (root by label ztos-root)
if [ -f "$R/etc/fstab" ]; then
	sed -i 's/\([[:space:]]\)default\([,[:space:]]\)/\1defaults\2/g' "$R/etc/fstab"
fi

# kfw finds the CPU frequency plugin inside a Samsung kernel (for the
# first-boot firmware copier, once the Note 8's layout is mapped)
install -Dm755 "$K/kfw" "$R/usr/local/libexec/ztos-greatlte/kfw"

# the kernel's modules, for the version(s) build-boot.sh made
for moddir in "$K"/modules/lib/modules/*/; do
	kver=$(basename "$moddir")
	rm -rf "$R/usr/lib/modules/$kver"
	install -d "$R/usr/lib/modules"
	cp -a "$moddir" "$R/usr/lib/modules/$kver"
	rm -f "$R/usr/lib/modules/$kver/build" "$R/usr/lib/modules/$kver/source"
	ch depmod -a "$kver" > /dev/null 2>&1 || true
done
chown -R 0:0 "$R/usr/lib/modules"

# ztOSCOR-U: only what is proven. zboot-firstboot (grows the root into
# USERDATA, makes the user) and zboot-usb-gadget (NCM + serial on
# 172.16.42.1) are the GSI's own. Hardware services are added here as the
# probe reports prove their drivers; until then ztOSCOR-U stays minimal.
install -d "$R/etc/ztoscoru"
cat > "$R/etc/ztoscoru/components" <<'COMP'
# ztOSCOR-U on the Galaxy Note8 (greatlte): bring-up. kind|id|argument|title
session|ztapps||App list
COMP

DEVICE_UNITS="zboot-firstboot zboot-usb-gadget"
