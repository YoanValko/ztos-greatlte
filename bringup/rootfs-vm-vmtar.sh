#!/bin/bash
export PATH=/usr/bin:/usr/sbin:/bin:/sbin
exec >/dev/ttyAMA0 2>&1
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mkdir -p /run; mount -t tmpfs tmpfs /run 2>/dev/null
chown -R 0:0 /etc /usr /bin /sbin /lib /lib64 /var /root 2>/dev/null
for m in virtio_mmio virtio_blk virtio_net 9p 9pnet 9pnet_virtio; do modprobe $m 2>/dev/null; done
sleep 2
ip link set lo up; ip link set eth0 up
ip addr add 10.0.2.15/24 dev eth0; ip route add default via 10.0.2.2
rm -f /etc/resolv.conf; echo nameserver 10.0.2.3 > /etc/resolv.conf
sleep 2
echo "=== installing build tools ==="
pacman -S --noconfirm --needed mtools dosfstools libarchive sudo 2>&1 | tail -5
echo "=== cleaning package cache ==="
pacman -Scc --noconfirm 2>&1 | tail -2
rm -rf /var/cache/pacman/pkg/* /var/lib/pacman/sync/*.db 2>/dev/null
echo "=== mounting host share ==="
mkdir -p /host
mount -t 9p -o trans=virtio,version=9p2000.L,msize=262144 hostshare /host || { echo "9P FAIL"; sleep 6000; }
echo "=== packing upgraded base tarball ==="
cp /etc/resolv.conf /tmp/resolv.keep 2>/dev/null
tar --zstd -cf /host/ztOS/build/alarm.tar.new -C / \
  --exclude=./proc --exclude=./sys --exclude=./dev --exclude=./run --exclude=./tmp \
  --exclude=./host --exclude=./work --exclude=./vmbuild.sh --exclude=./vmtest.sh --exclude=./vmtar.sh \
  --exclude=./var/cache/pacman/pkg --exclude=./var/lib/pacman/sync --exclude=./etc/resolv.conf . 2>&1 | tail -3
ls -la /host/ztOS/build/alarm.tar.new
sha256sum /host/ztOS/build/alarm.tar.new | tee /host/ztOS/build/alarm.tar.new.sha256
sync
echo "=== DONE, powering off ==="
echo o > /proc/sysrq-trigger
sleep 30
while :; do sleep 3600; done
