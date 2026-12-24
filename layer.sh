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
# --dev-recovery verified); probe reports prove UFS storage + partitions,
# battery/charging/Type-C PD, display, keys, thermal, USB, 8 CPUs + 6 GB RAM
# and the BCM4361 on PCIe. The first-boot firmware copier and the Bluetooth
# and audio setup are the S8+'s, adapted: the phones share that hardware.
D=$DEVSRC
K=$DEVROOT/build/greatlte

step "adding the Galaxy Note8 device layer"
if ! ls -d "$K"/modules/lib/modules/*/ > /dev/null 2>&1 || [ ! -x "$K/kfw" ]; then
	echo "no greatlte kernel build in $K:" \
		"run devices/samsung-greatlte/kernel/build-boot.sh first" >&2
	exit 1
fi

# ztOSIAL: the manifest; generic backends, interfaces not yet ported marked
# unavailable until the probe reports prove their drivers.
install -d "$R/vendor/ztos"
cp -a "$D/vendor/ztos/." "$R/vendor/ztos/"
install -m644 "$D/README.md" "$R/vendor/ztos/README-greatlte.md"
chown -R 0:0 "$R/vendor"

cp -a "$D/overlay/." "$R/"	# fstab, firmware copy, Bluetooth address, audio route
if [ -f "$R/etc/fstab" ]; then
	sed -i 's/\([[:space:]]\)default\([,[:space:]]\)/\1defaults\2/g' "$R/etc/fstab"
fi
chmod 755 "$R"/usr/local/sbin/ztos-greatlte-*

# kfw finds the CPU frequency plugin inside a Samsung kernel, which
# ztos-greatlte-firmware copies at first boot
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

# ztOSCOR-U: the MAX77865 PMIC driver (vibration motor and notification
# light, built with the kernel), no hotplug module (the kernel powers idle
# cores down), sound from the ABOX card through PipeWire, the app list.
# The modem is left out until it is ported (cbd must get a copy of EFS).
install -d "$R/etc/ztoscoru"
cat > "$R/etc/ztoscoru/components" <<'COMP'
# ztOSCOR-U on the Galaxy Note8 (greatlte). kind|id|argument|title
module|max77865_pmic|max77865-pmic|Vibration motor and notification light
session|ztapps||App list
COMP

# zboot-firstboot and zboot-usb-gadget are the GSI's own (grow the root into
# USERDATA, make the user; NCM + serial on 172.16.42.1). ztos-greatlte-*
# are this layer's: copy the Samsung firmware from this phone's own
# partitions, give the BCM4361 its Bluetooth address from EFS, set the ABOX
# audio route.
DEVICE_UNITS="zboot-firstboot zboot-usb-gadget ztos-greatlte-firmware ztos-greatlte-btaddr ztos-greatlte-audio bluetooth"
