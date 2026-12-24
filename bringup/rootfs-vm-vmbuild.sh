#!/bin/bash
# vmbuild.sh: the ztOS greatlte build VM's init. Runs as PID 1 inside a
# headless qemu "virt" machine (started rootlessly with init=/vmbuild.sh):
# a real-root aarch64 Arch Linux ARM, because the build host cannot grant
# user-namespace capabilities (Ubuntu 26.04's AppArmor restriction).
#
# It mounts the host's ztOS repository over 9p (tag "hostshare"), copies
# it onto the VM disk (9p cannot hold the build: guest chown would fail),
# runs the installer's greatlte build natively, writes root.img back to the
# share and powers off. Every message goes to the serial console.
export PATH=/usr/bin:/usr/sbin:/bin:/sbin
exec >/dev/ttyAMA0 2>&1
say() { echo; echo "=== vmbuild: $* ==="; }

say "mounting"
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mkdir -p /dev/pts /dev/shm
mount -t devpts devpts /dev/pts 2>/dev/null
mount -t tmpfs tmpfs /dev/shm 2>/dev/null
mkdir -p /run
mount -t tmpfs tmpfs /run 2>/dev/null

say "fixing ownership (the disk was unpacked rootless)"
chown -R 0:0 /etc /usr /bin /sbin /lib /lib64 /boot /opt /root /srv /var 2>/dev/null

say "network (qemu user-mode: slirp)"
for m in virtio_mmio virtio_blk virtio_net 9p 9pnet 9pnet_virtio; do
	modprobe $m 2>/dev/null || true
done
NIC=
i=0
while [ $i -lt 20 ]; do
	for n in /sys/class/net/*; do
		b=$(basename "$n")
		[ "$b" = lo ] && continue
		NIC=$b
	done
	[ -n "$NIC" ] && break
	sleep 1; i=$((i + 1))
done
if [ -z "$NIC" ]; then
	say "NO NETWORK DEVICE - diagnostics:"
	dmesg | grep -iE "virtio|net" | tail -15
	ip link
else
	say "network device: $NIC"
	ip link set lo up
	ip link set "$NIC" up
	ip addr add 10.0.2.15/24 dev "$NIC" 2>/dev/null
	ip route add default via 10.0.2.2
	rm -f /etc/resolv.conf
	echo nameserver 10.0.2.3 > /etc/resolv.conf
	i=0
	while [ $i -lt 30 ]; do
		if ping -c1 -W2 10.0.2.2 > /dev/null 2>&1; then break; fi
		sleep 1; i=$((i + 1))
	done
	say "gateway reachable: $([ $i -lt 30 ] && echo yes || echo NO)"
	if ! ping -c1 -W3 os.archlinuxarm.org > /dev/null 2>&1; then
		say "DNS test failed, trying dhcp"
		dhcpcd "$NIC" 2>/dev/null || true
	fi
	ping -c1 -W3 os.archlinuxarm.org > /dev/null 2>&1 && say "network up" || say "WARNING: network questionable"
fi

say "mounting the host share (9p)"
mkdir -p /host
mount -t 9p -o trans=virtio,version=9p2000.L,msize=262144 hostshare /host || { say "CANNOT MOUNT 9P SHARE - ABORTING"; sleep 6000; }
ls /host | head

say "copying the ztOS repository onto the VM disk (except the kernel tree)"
REPO=/host/ztOS
mkdir -p /work/ztOS/build/greatlte
for d in "$REPO"/*; do
	b=$(basename "$d")
	case $b in
	.git|build) continue ;;
	esac
	cp -a "$d" /work/ztOS/
done
for d in "$REPO"/build/greatlte/*; do
	b=$(basename "$d")
	case $b in
	linux|out) continue ;;
	esac
	cp -a "$d" /work/ztOS/build/greatlte/
done
mkdir -p /work/ztOS/build/ztos
cp -a "$REPO/build/alarm.tar.gz" /work/ztOS/build/ 2>/dev/null
# keep the previous VM build log if there is one
cp -a "$REPO/build/ztos/greatlte-vm-build.log" /work/prev-build.log 2>/dev/null

say "updating keys and tools (pacman)"
pacman-key --init || true
pacman-key --populate archlinuxarm || true
# one target per call: an unknown name must not abort the whole transaction
# (ALARM has no uidmap package: newuidmap comes with util-linux, on the disk)
pacman -Sy --noconfirm python 2>&1 | tail -2
pacman -Sy --noconfirm mtools 2>&1 | tail -1
pacman -Sy --noconfirm dosfstools 2>&1 | tail -1
pacman -Sy --noconfirm libarchive 2>&1 | tail -1
command -v python3 > /dev/null && say "python3 available" || { say "FATAL: no python3 - cannot build"; NOBUILD=1; }

if [ -z "${NOBUILD:-}" ]; then
	say "building ztOS for greatlte (native aarch64, real root)"
	cd /work/ztOS
	export HOME=/root
	unset ZTOS_DEVICE ZTOS_QEMU
	python3 installer/ztos build --target greatlte
	rc=$?
	say "installer finished with $rc"
fi

if [ -e /work/ztOS/build/ztos/greatlte/root.img ]; then
	say "copying root.img back to the host"
	cp --sparse=always /work/ztOS/build/ztos/greatlte/root.img /host/ztOS/build/ztos/greatlte-root.img
	sha256sum /work/ztOS/build/ztos/greatlte/root.img | tee /host/ztOS/build/ztos/greatlte-root.img.sha256
	say "root.img delivered to the host share"
else
	say "NO root.img produced - see the log above"
fi

say "copying the build log to the host"
cp /work/ztOS/build/ztos/greatlte/build.log /host/ztOS/build/ztos/greatlte-vm-build.log 2>/dev/null
sync
say "powering off"
echo o > /proc/sysrq-trigger
sleep 30
echo o > /proc/sysrq-trigger
# never let init just exit (that panics the kernel)
while :; do sleep 3600; done
