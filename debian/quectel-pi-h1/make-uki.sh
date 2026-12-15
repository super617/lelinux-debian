#!/bin/bash
# 打 UKI，并把 7.2 内核自带的 DTB 塞进 .dtb 段。
#
# 为什么要内嵌 DTB：
#   板上 dtb_a 分区里是移远 6.6 的 DTB，和 QLI 2.1 的 7.2 内核寄存器布局不匹配，
#   实测 7.9s 在 lpassaudiocc（音频时钟控制器）写寄存器时 synchronous external abort，
#   12.7s CoreSight funnel 再触发 SError 直接 panic。
#   内嵌 DTB 后内核优先用 UKI 里的，dtb_a 就不再影响启动；改 DTB 只需重烧 512M 的 efi。
#
# 用法: ./make-uki.sh <rootfs目录> <输出目录> [dtb相对路径]
#   dtb 默认 qcom/qcs6490-rb3gen2.dtb（LE2.1 内核自带，能干净启动的基线）
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOTFS="${1:?用法: make-uki.sh <rootfs目录> <输出目录> [dtb路径]}"
OUT="${2:?缺输出目录}"
DTB_ARG="${3:-qcs6490-quectel-pi-h1}"
PIDNAME=quectel-pi-h1

kver=$(ls "$ROOTFS"/boot/vmlinuz-* | sed 's|.*vmlinuz-||' | sort -V | tail -1)
vmlinuz="$ROOTFS/boot/vmlinuz-$kver"
initrd="$ROOTFS/boot/initrd.img-$kver"
# 这个 SDK 不提交 .dtb 等二进制产物，所以板级 DTB 在这里按需从内核源码编出。
# 编 dtb 只需要 host 的 dtc（内核自带），不需要交叉编译器，因此宿主机 gcc 版本不敏感。
KSRC="$HERE/../../le2.1/kernel"
DSRC="$KSRC/arch/arm64/boot/dts/qcom/$DTB_ARG.dts"
case "$DTB_ARG" in
  /*) DTB="$DTB_ARG" ;;                                   # 绝对路径
  */*) DTB="$ROOTFS/usr/lib/linux-image-$kver/$DTB_ARG" ;;  # 内核自带的相对路径
  *.dtb) DTB="$HERE/../../firmware/$DTB_ARG"              # 已编好的板级 DTB
      [ -f "$DTB" ] || DTB="$KSRC/arch/arm64/boot/dts/qcom/$DTB_ARG"
      [ -f "$DTB" ] || { echo "缺 $DTB_ARG（firmware/ 与内核树都没有）"; exit 1; } ;;
  *)  DTB="$KSRC/arch/arm64/boot/dts/qcom/$DTB_ARG.dtb"   # 板级 DTS，按需编译
      if [ ! -f "$DTB" ]; then
        [ -f "$DSRC" ] || { echo "缺板级 DTS: $DSRC"; exit 1; }
        echo "[*] 编译板级 DTB: $DTB_ARG"
        if [ ! -f "$KSRC/.config" ]; then
          CFG="$ROOTFS/boot/config-$kver"
          [ -f "$CFG" ] || { echo "缺 $CFG，无法初始化内核"; exit 1; }
          cp "$CFG" "$KSRC/.config"
          make -C "$KSRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null
        fi
        make -C "$KSRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
             "qcom/$DTB_ARG.dtb" >/dev/null 2>&1 \
          || { echo "编译 $DTB_ARG.dtb 失败，手工排查: make -C $KSRC ARCH=arm64 qcom/$DTB_ARG.dtb"; exit 1; }
      fi ;;
esac
[ -f "$vmlinuz" ] || { echo "缺 $vmlinuz"; exit 1; }
[ -f "$initrd" ]  || { echo "缺 $initrd"; exit 1; }
[ -f "$DTB" ]     || { echo "缺 DTB: $DTB"; exit 1; }
echo "[*] kernel = $kver"
echo "[*] dtb    = $DTB ($(du -h "$DTB"|cut -f1))"

mkdir -p "$OUT"
# 串口 console 必须放最后：Linux 以“最后一个 console=”作为 /dev/console（primary）。
# 原来写成 ttyMSM0 在前、tty0 在后，导致 systemd 把 console 放到 HDMI，
# 串口只能看到内核日志，getty/sulogin 全在 tty0 上，串口敲字没反应（实测）。
CMDLINE="root=/dev/disk/by-partlabel/system rw rootwait \
console=tty0 console=ttyMSM0,115200n8 earlycon \
qcom_geni_serial.con_enabled=1 pcie_pme=nomsi \
rcupdate.rcu_expedited=1 rcu_nocbs=0-7 kpti=off \
kasan=off kasan.stacktrace=off no-steal-acc nokaslr swiotlb=128 \
mitigations=auto net.ifnames=0"

# arm64 PE stub：容器是 amd64，ukify 默认会用 linuxx64.efi.stub 打出 x86 的 UKI，
# 板子加载即复位。这里强制用 arm64 stub；仓库不提交二进制，首次运行时从
# Debian 的 systemd-boot-efi arm64 包取一份缓存到 hw/ 下。
STUB="$HERE/hw/linuxaa64.efi.stub"
if [ ! -s "$STUB" ]; then
  STUB_PKG="${STUB_PKG:-systemd-boot-efi_257.13-1~deb13u1_arm64.deb}"
  command -v curl   >/dev/null || { echo "缺 curl（用于获取 arm64 stub）"; exit 1; }
  command -v dpkg-deb >/dev/null || { echo "缺 dpkg-deb（用于解 arm64 stub）"; exit 1; }
  echo "[*] 获取 arm64 PE stub: $STUB_PKG"
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/s.deb" \
    "https://deb.debian.org/debian/pool/main/s/systemd/$STUB_PKG" \
    || { echo "下载 stub 失败，可手工放置 $STUB"; exit 1; }
  dpkg-deb -x "$tmp/s.deb" "$tmp/x"
  mkdir -p "$HERE/hw"
  cp -f "$tmp/x/usr/lib/systemd/boot/efi/linuxaa64.efi.stub" "$STUB"
  rm -rf "$tmp"
fi
[ -s "$STUB" ] || { echo "缺 arm64 stub: $STUB"; exit 1; }

# USE_NATIVE=1: 直接用宿主机的 ukify（Debian 13 / systemd>=252）
if [ "${USE_NATIVE:-0}" = "1" ]; then
  command -v ukify >/dev/null || { echo "USE_NATIVE=1 但宿主机没有 ukify（装 systemd-ukify）"; exit 1; }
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
[ "$machine" = "aa64" ] || { echo "[x] 不是 AArch64，刷上去会无限重启" >&2; exit 1; }

# 确认 .dtb 段真的进去了
python3 -c "
import struct,sys
d=open('$OUT/linux-$PIDNAME.efi','rb').read()
pe=struct.unpack('<I',d[0x3c:0x40])[0]
n=struct.unpack('<H',d[pe+6:pe+8])[0]; o=struct.unpack('<H',d[pe+20:pe+22])[0]
secs=[d[pe+24+o+40*i:pe+24+o+40*i+8].rstrip(b'\x00').decode() for i in range(n)]
print('[*] sections:', ','.join(secs))
sys.exit(0 if '.dtb' in secs else 1)
" || { echo "[x] UKI 里没有 .dtb 段" >&2; exit 1; }

ls -lh "$OUT/linux-$PIDNAME.efi"
