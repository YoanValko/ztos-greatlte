# ztOS device port: Samsung Galaxy Note8 Exynos (`greatlte`)

**Status: bring-up — mainline Linux boots on the SM-N950F** (2026-12-23):
Tux logo via the S-Boot shim, `--dev-recovery` verified (every reset lands in
TWRP), probe image collecting hardware reports. Not yet a daily-driver ztOS
install: hardware services are enabled one at a time as probe reports prove
their drivers.

This is not a variant of the S8+ (`dream2lte`) port, but it is built on the
same foundations: both phones use an Exynos 8895 and Mali-G71, and
[dream2lte-mainline](https://github.com/proshiv85-byte/dream2lte-mainline)
carries their shared enablement (UFS, DECON display, PMICs, Wi-Fi/BT BCM4361,
ABOX audio, USB-C) plus this port's own `exynos8895-greatlte.dts` (the Note
8's touchscreen S6SY661, 3300 mAh battery, 6 GB RAM, sensor hub calibration).
A `dream2lte` boot image or TWRP zip must still never be flashed to a Note8:
only images built with the **N950** board key and the greatlte DTB.

## What is here

| File | What it does |
|---|---|
| `kernel/build-boot.sh` | the Note8 boot pipeline: fetches mainline at dream2lte-mainline's BASE, applies its ~130 patches, merges `config/exynos8895.fragment` + `kernel/ztos.fragment` (the GSI kernel contract), builds the Image, modules and `exynos8895-greatlte.dtb`, wraps them in dream2lte-mainline's boot shim with the **N950** board key, and packs a Samsung boot image S-Boot accepts (DTBH with revision range 0-255) |
| `kernel/ztos.fragment` | ztOS's kernel config additions (cgroups, PSI, binderfs, Landlock, USB gadget NCM/ACM, pstore) |
| `kernel/upstream/` | the available upstream Note8 enablement patches (simple framebuffer, pstore, physical keys) |
| `bringup/probe-init` | `--probe` mode init: collects dmesg, power supplies, input devices, partitions, thermal, USB state; saves `ztos-bringup.log` on the CACHE partition (never touches USERDATA); reboots to TWRP |
| `bringup/preflight-adb.sh` | read-only ADB bring-up report from Android/TWRP |
| `layer.sh` | the installer's device layer: manifest, fstab, kernel modules, `kfw`; hardware units enabled as probes prove them |
| `vendor/ztos/manifest.toml` | ztOSIAL manifest: generic backends, unported interfaces marked unavailable |
| `packages.txt` | bluez (the Note8 shares the S8+'s BCM4361) |

## The boot path (what makes it go)

S-Boot on the Galaxy S8/S8+/Note8 only boots images in Samsung's own format:
a `DTBH` it can pick a board entry from, and a "kernel" it can jump to with
the MMU off. Plain mainline `Image`s and plain `mkbootimg` images are
rejected (that is the bootloop people usually hit). This port uses
dream2lte-mainline's **shim**: a small position-independent binary with an
arm64 Image header that S-Boot loads and runs; it keeps the bootloader
framebuffer scanning out (so the Tux logo is visible), copies the
LZ4-compressed mainline Image to 0x80200000, selects the greatlte DTB by
S-Boot's `androidboot.bootloader=N950...` prefix, fills the RAM banks and
boot mode in from S-Boot's own DTB, and jumps to the kernel. See
`shim/` in dream2lte-mainline.

`--dev-recovery` presets the Samsung reset reason to RECOVERY: any reset or
panic of the new kernel boots TWRP, never a bootloop. Keep it on until the
phone boots ztOS reliably.

## Building

```sh
git clone https://github.com/proshiv85-byte/dream2lte-mainline
git -C dream2lte-mainline checkout a2a0d2f14ff5d6bf1bb6b4265501b7859516c589

# a boot image of any Exynos8895 Samsung kernel (stock or TWRP) for the DTBH;
# this phone's own BOOT backup is best, an S8+'s works (same chip/platform/subtype)
export D2L_SRC=$PWD/dream2lte-mainline
export STOCK_BOOT=/path/to/BOOT.img

# an aarch64 busybox for the initramfs (Alpine's musl-dynamic one is fine)
export BUSYBOX=/path/to/busybox
export BUSYBOX_LOADER=/path/to/ld-musl-aarch64.so.1   # if the busybox is dynamic

devices/samsung-greatlte/kernel/build-boot.sh --dev-recovery --probe
# -> out/ztos-greatlte-probe.img  (hardware report to CACHE, then back to TWRP)
devices/samsung-greatlte/kernel/build-boot.sh --dev-recovery
# -> out/ztos-greatlte-boot.img   (boots the ztOS root on USERDATA)
```

Needs an `aarch64-linux-gnu-` toolchain, `git`, `make`, `python3`, `fdtput`
(dtc), `bc`, `flex`, `bison`, and `lz4` when the Image is over 38 MiB.
The first run fetches mainline (shallow) into `build/greatlte/linux`.

## Building the root filesystem

```sh
installer/ztos build --target greatlte
# -> build/ztos/greatlte/root.img  (the system, 10 GB ext4, for USERDATA)
```

The installer needs the `uic` of Qt 6 (`pyside6-uic` on PATH, or
`/usr/lib/qt6/uic`), `bsdtar`, `mke2fs`, `mtools`, `dosfstools`, a fresh
`build/alarm.tar.gz` base and — on an x86_64 host — `qemu-user-static`
plus working `unshare`/`chroot`. If the host cannot create user namespaces
(Ubuntu 24.04+/26.04's AppArmor restriction) or lacks root, run the build
inside an aarch64 Arch Linux ARM QEMU VM where root is real:
`bringup/rootfs-vm-vmbuild.sh` is that VM's init (9p share -> snapshot ->
native build -> lz4 `root.img` back to the share). `installer/ztos-installer-qemu.patch`
carries the local installer changes for greatlte and qemu-user.

## Flashing (from TWRP)

The boot image is flashed to **BOOT** and nothing else; RECOVERY (TWRP) is
left alone, and EFS is never touched. Keep a BOOT backup first.

```
TWRP -> Install -> Install Image -> ztos-greatlte-probe.img -> Boot partition
```

or by hand (`P` = `/dev/block/platform/11120000.ufs/by-name`):

```sh
adb push out/ztos-greatlte-probe.img /tmp/boot.img
adb shell "dd if=/tmp/boot.img of=$P/BOOT bs=1M"
adb reboot
```

After the probe run, back in TWRP:

```sh
adb pull /cache/ztos-bringup.log
```

## Installing the root filesystem

This **replaces Android on USERDATA**; EFS is never written and BOOT/RECOVERY
backups must be kept. The Note8 GPT names (from the probe) are
`BOOT=sda7`, `RECOVERY=sda8`, `USERDATA=sda25`; always go by name (`P` below),
never by number.

```sh
# in TWRP, with the phone on USB. Never push a 10 GB image to TWRP's /tmp:
# stream it straight into the USERDATA block device instead.
P=/dev/block/platform/11120000.ufs/by-name
adb shell "[ -e $P/USERDATA ]" || P=/dev/block/by-name
adb shell "ls -l $P/BOOT $P/RECOVERY $P/USERDATA"

# 1. the ext4 root image -> USERDATA (10 GB filesystem; first boot grows it
#    to the partition size less 1 MiB, keeping Samsung's crypto footer clear).
#    /data must be unmounted, and the image streamed from the host into TWRP:
#    TWRP's shell dd with stdin fails with EFAULT; cat works.
adb shell "umount /data 2>/dev/null || true"
dd if=build/greatlte-root.img bs=4M status=progress | \
    adb shell -T "cat > /dev/block/by-name/USERDATA; echo FLASH-DONE"

# 2. the ztOS boot image -> BOOT only
adb push out/ztos-greatlte-boot.img /tmp/boot.img
adb shell "dd if=/tmp/boot.img of=/dev/block/by-name/BOOT bs=1M; sync"
adb reboot
```

Do **not** use TWRP's GUI "wipe" or "format data" after writing the image.
Only BOOT and USERDATA are written; VENDOR/ODM/RECOVERY/MODEM are left alone
(the first boot copies Wi-Fi/BT firmware from VENDOR).

### Boot panic workaround (2026-12-24)

The first ztOS boot reached the ztOS init but panicked at ~3.73 s in
`device_links_driver_bound()` on the `exynos-generic-icc` child that
`exynos-bus` creates while probing bus_mif/bus_int. The fix in
`kernel/patches/0001-greatlte-disable-exynos-icc-until-bringup.patch` keeps
the bus devfreq devices but defers the `exynos-generic-icc` children and drops
the `interconnects` properties that would otherwise defer CPU/GPU probe.
Build the boot image with:

```sh
D2L_SRC=../dream2lte-mainline STOCK_BOOT=../BOOT.img \
BUSYBOX=/path/to/busybox BUSYBOX_LOADER=/path/to/ld-musl-aarch64.so.1 \
devices/samsung-greatlte/kernel/build-boot.sh --dev-recovery
```

`DEV_RECOVERY=1` stays in the boot image for now: if the root does not come
up, resetting the phone lands in TWRP. `zboot-firstboot` on first boot grows
the root filesystem into USERDATA, initializes pacman's keys and runs
`ztos-user-dropins`; the account `ztos` / `ztos` is already in the image.

## Bring-up gates

1. ~~A Note8-specific mainline boot path must boot repeatedly from RECOVERY,
   with a serial/ramoops log and a verified way back to TWRP.~~ **done**
   (2026-12-23, Tux logo on an SM-N950F, dev-recovery)
2. Validate the DTB against the exact model and bootloader: the upstream
   `greatlte` device tree was tested on an SM-N950N; the Tux boot on an
   SM-N950F confirms the basics, the probe report completes this gate.
3. Prove UFS, display plus touch, battery/charging, USB gadget, Wi-Fi,
   Bluetooth and basic audio with the mainline kernel: **in progress**
   (`--probe` reports).
4. Enable ztOSIAL interfaces one at a time in `vendor/ztos/manifest.toml`
   as the reports prove them, then a recovery-only ztOS boot image.
5. TWRP installer last, with exact-model checks, verified BOOT/RECOVERY
   backups and an EFS read-only policy.

## Credits

- **ztOS** and the Galaxy S8+ device layer this port follows:
  [Zerone Laboratories](https://github.com/Zerone-Laboratories/ztOS),
  [homecharlygit](https://github.com/homecharlygit).
- **dream2lte-mainline**: the shared Exynos8895 patches, the greatlte device
  tree, the S-Boot boot shim and the initramfs this port builds on, by
  [proshiv85-byte](https://github.com/proshiv85-byte/dream2lte-mainline).
- **The Note8 port**: this device layer, by [YoanValko](https://github.com/YoanValko).
