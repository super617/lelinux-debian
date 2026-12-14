#!/bin/bash
# 编译 out-of-tree 第三方内核驱动 -> out/kmod/<drv>/<drv>.ko
#
# 关键点（踩过的坑，详见 skills/kmod-integrate-SKILL.md）：
#  1. 编译器必须 gcc 14.2（内核就是它编的），Ubuntu 自带 gcc 11 会因
#     -fmin-function-alignment=8 直接失败。用 tools/Dockerfile.kmod。
#  2. 必须用完整内核源码树，不能用 linux-headers 包 —— 包里 scripts/basic/fixdep
#     是 aarch64 二进制，会被 qemu 拉起且找不到 libc。
#  3. 必须显式传 LOCALVERSION=-qcom-next-20260826，否则 vermagic 是裸 7.2.0，
#     板上内核（7.2.0-qcom-next-20260826）拒绝加载。
#
# 用法: ./tools/build-kmods.sh [驱动名...]   默认 yt6801
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$TOOLS/.." && pwd)"
cd "$SDK"

KMOD_IMAGE="${KMOD_IMAGE:-qcs6490-kmod:1}"
LV="${LOCALVERSION:--qcom-next-20260826}"
KV="7.2.0$LV"
DRIVERS="${*:-yt6801}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ -d le2.1/kernel ] || die "缺 le2.1/kernel 内核源码树"

if [ ! -f le2.1/kernel/.config ]; then
  say "初始化内核 .config（用 Debian 内核包的配置，保证 ABI 一致）"
  cp "out/flash/rootfs/boot/config-$KV" le2.1/kernel/.config
  cp "out/flash/rootfs/usr/src/linux-headers-$KV/Module.symvers" le2.1/kernel/
  ( cd le2.1/kernel && make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null )
fi

if ! docker image inspect "$KMOD_IMAGE" >/dev/null 2>&1; then
  say "构建编译镜像 $KMOD_IMAGE"
  docker build -q -f tools/Dockerfile.kmod -t "$KMOD_IMAGE" . >/dev/null
fi

say "编译驱动: $DRIVERS  (LOCALVERSION=$LV)"
docker run --rm \
  -e LV="$LV" \
  -e DRV="$DRIVERS" \
  -v "$SDK/le2.1/kernel:/k:ro" \
  -v "$SDK/le2.1/sources/quectel-src/ethernet-drivers:/src:ro" \
  -v "$SDK/out/kmod:/out" \
  "$KMOD_IMAGE" bash -c '
set -e
mkdir -p /kbuild && cp -a /k/. /kbuild/ && cd /kbuild
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=gcc LOCALVERSION="$LV" -j4 modules_prepare >/dev/null 2>&1
echo "    kernel.release = $(cat include/config/kernel.release)"
for d in $DRV; do
  if [ ! -d "/src/$d" ]; then echo "    [!] 没有源码 /src/$d"; continue; fi
  rm -rf /build/$d && cp -r /src/$d /build/$d && cd /build/$d
  if [ "$d" = r8168 ]; then
    make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=gcc LOCALVERSION="$LV" KERNELDIR=/kbuild >/dev/null 2>&1 || { echo "    [x] $d 编译失败"; continue; }
  else
    make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=gcc LOCALVERSION="$LV" KDIR=/kbuild >/dev/null 2>&1 || { echo "    [x] $d 编译失败"; continue; }
  fi
  mkdir -p /out/$d && cp *.ko /out/$d/
  echo "    [ok] $d: $(modinfo -F vermagic *.ko) ver=$(modinfo -F version *.ko 2>/dev/null)"
done
'

say "产物"
ls -lh out/kmod/*/*.ko 2>/dev/null || die "没有产出 .ko"
echo
echo "下一步: ./tools/make-flash-image.sh   （会把 .ko 固化进 rootfs）"
