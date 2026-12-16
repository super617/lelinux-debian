#!/bin/bash
# Build the UKI and embed the 7.2 kernel DTB in its .dtb section.
#
# Why embed the DTB:
#   The dtb_a partition on the board holds Quectel's 6.6 DTB, which does not
#   match the register layout of the QLI 2.1 (7.2) kernel. Measured: at 7.9s a
#   synchronous external abort while writing lpassaudiocc (audio clock
#   controller) registers, then at 12.7s a CoreSight funnel SError and panic.
#   With the DTB embedded the kernel prefers the UKI copy, so dtb_a stops
#   mattering and changing the DTB only needs a 512M efi reflash.
#
# Usage: ./make-uki.sh <rootfs-dir> <output-dir> [dtb-name]
#   dtb defaults to qcs6490-quectel-pi-h1
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOTFS="${1:?usage: make-uki.sh <rootfs-dir> <output-dir> [dtb-name]}"
OUT="${2:?missing output directory}"
DTB_ARG="${3:-qcs6490-quectel-pi-h1}"
PIDNAME=quectel-pi-h1

kver=$(ls "$ROOTFS"/boot/vmlinuz-* | sed 's|.*vmlinuz-||' | sort -V | tail -1)
vmlinuz="$ROOTFS/boot/vmlinuz-$kver"
initrd="$ROOTFS/boot/initrd.img-$kver"
# This SDK does not commit .dtb binaries, so the board DTB is built here on
# demand from the kernel source. Building a dtb only needs the host dtc (shipped
# with the kernel), no cross compiler, so the host gcc version does not matter.
KSRC="$HERE/../../le2.1/kernel"
DSRC="$KSRC/arch/arm64/boot/dts/qcom/$DTB_ARG.dts"
case "$DTB_ARG" in
  /*) DTB="$DTB_ARG" ;;                                   # absolute path
  */*) DTB="$ROOTFS/usr/lib/linux-image-$kver/$DTB_ARG" ;;  # path shipped in the kernel package
  *.dtb) DTB="$HERE/../../boards/quectel-pi-h1/$DTB_ARG"   # prebuilt board DTB
      [ -f "$DTB" ] || DTB="$KSRC/arch/arm64/boot/dts/qcom/$DTB_ARG"
      [ -f "$DTB" ] || { echo "missing $DTB_ARG (neither in boards/quectel-pi-h1/ nor in the kernel tree)"; exit 1; } ;;
  *)  DTB="$KSRC/arch/arm64/boot/dts/qcom/$DTB_ARG.dtb"   # board DTS, build on demand
      if [ ! -f "$DTB" ]; then
        [ -f "$DSRC" ] || { echo "missing board DTS: $DSRC"; exit 1; }
        echo "[*] building board DTB: $DTB_ARG"
        if [ ! -f "$KSRC/.config" ]; then
          CFG="$ROOTFS/boot/config-$kver"
          [ -f "$CFG" ] || { echo "missing $CFG, cannot initialise the kernel"; exit 1; }
          cp "$CFG" "$KSRC/.config"
          make -C "$KSRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null
        fi
        make -C "$KSRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
             "qcom/$DTB_ARG.dtb" >/dev/null 2>&1 \
          || { echo "building $DTB_ARG.dtb failed, debug with: make -C $KSRC ARCH=arm64 qcom/$DTB_ARG.dtb"; exit 1; }
      fi ;;
esac
[ -f "$vmlinuz" ] || { echo "missing $vmlinuz"; exit 1; }
[ -f "$initrd" ]  || { echo "missing $initrd"; exit 1; }
[ -f "$DTB" ]     || { echo "missing DTB: $DTB"; exit 1; }
echo "[*] kernel = $kver"
echo "[*] dtb    = $DTB ($(du -h "$DTB"|cut -f1))"

mkdir -p "$OUT"
# The serial console must come last: Linux takes the last console= as
# /dev/console (primary). It used to be ttyMSM0 first and tty0 last, so systemd
# put the console on HDMI; the serial port only showed kernel logs while
# getty/sulogin ran on tty0 and typing did nothing (measured).
CMDLINE="root=/dev/disk/by-partlabel/system rw rootwait \
console=tty0 console=ttyMSM0,115200n8 earlycon \
qcom_geni_serial.con_enabled=1 pcie_pme=nomsi \
rcupdate.rcu_expedited=1 rcu_nocbs=0-7 kpti=off \
kasan=off kasan.stacktrace=off no-steal-acc nokaslr swiotlb=128 \
mitigations=auto net.ifnames=0"

# arm64 PE stub: the container is amd64 and ukify defaults to linuxx64.efi.stub,
# which produces an x86 UKI that resets the board on load. Force the arm64 stub;
# binaries are not committed, so on first run it is extracted from Debian's
# systemd-boot-efi arm64 package and cached under hw/.
STUB="$HERE/hw/linuxaa64.efi.stub"
if [ ! -s "$STUB" ]; then
  STUB_PKG="${STUB_PKG:-systemd-boot-efi_257.13-1~deb13u1_arm64.deb}"
  command -v curl   >/dev/null || { echo "missing curl (needed to fetch the arm64 stub)"; exit 1; }
  command -v dpkg-deb >/dev/null || { echo "missing dpkg-deb (needed to unpack the arm64 stub)"; exit 1; }
  echo "[*] fetching arm64 PE stub: $STUB_PKG"
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/s.deb" \
    "https://deb.debian.org/debian/pool/main/s/systemd/$STUB_PKG" \
    || { echo "stub download failed, place it manually at $STUB"; exit 1; }
  dpkg-deb -x "$tmp/s.deb" "$tmp/x"
  mkdir -p "$HERE/hw"
  cp -f "$tmp/x/usr/lib/systemd/boot/efi/linuxaa64.efi.stub" "$STUB"
  rm -rf "$tmp"
fi
[ -s "$STUB" ] || { echo "missing arm64 stub: $STUB"; exit 1; }

# USE_NATIVE=1: use the host ukify (Debian 13 / systemd >= 252)
if [ "${USE_NATIVE:-0}" = "1" ]; then
  command -v ukify >/dev/null || { echo "USE_NATIVE=1 but the host has no ukify (install systemd-ukify)"; exit 1; }
  echo "[*] native ukify $(ukify --version 2>/dev/null || echo '(version unknown)')"
  ukify build \
    --stub="$STUB" \
    --linux="$vmlinuz" \
    --initrd="$initrd" \
    --devicetree="$DTB" \
    --cmdline="$CMDLINE" \
    --os-release="@$ROOTFS/usr/lib/os-release" \
    --output="$OUT/linux-$PIDNAME.efi"
else
docker run --rm \
  -v "$(cd "$ROOTFS" && pwd):/rootfs:ro" \
  -v "$(cd "$OUT" && pwd):/out" \
  -v "$(cd "$(dirname "$STUB")" && pwd):/stub:ro" \
  -v "$(cd "$(dirname "$DTB")" && pwd):/dtb:ro" \
  debos-trixie:3 bash -c "
    set -e
    ukify build \
      --stub=/stub/$(basename "$STUB") \
      --linux=/rootfs/boot/vmlinuz-$kver \
      --initrd=/rootfs/boot/initrd.img-$kver \
      --devicetree=/dtb/$(basename "$DTB") \
      --cmdline='$CMDLINE' \
      --os-release='@/rootfs/usr/lib/os-release' \
      --output=/out/linux-$PIDNAME.efi
  "
fi

machine=$(python3 -c "
import struct
d=open('$OUT/linux-$PIDNAME.efi','rb').read()
pe=struct.unpack('<I',d[0x3c:0x40])[0]
print('%04x'%struct.unpack('<H',d[pe+4:pe+6])[0])")
echo "[*] PE machine = 0x$machine"
[ "$machine" = "aa64" ] || { echo "[x] not AArch64, the board will reboot endlessly" >&2; exit 1; }

# verify the .dtb section really made it in
python3 -c "
import struct,sys
d=open('$OUT/linux-$PIDNAME.efi','rb').read()
pe=struct.unpack('<I',d[0x3c:0x40])[0]
n=struct.unpack('<H',d[pe+6:pe+8])[0]; o=struct.unpack('<H',d[pe+20:pe+22])[0]
secs=[d[pe+24+o+40*i:pe+24+o+40*i+8].rstrip(b'\x00').decode() for i in range(n)]
print('[*] sections:', ','.join(secs))
sys.exit(0 if '.dtb' in secs else 1)
" || { echo "[x] the UKI has no .dtb section" >&2; exit 1; }

ls -lh "$OUT/linux-$PIDNAME.efi"
