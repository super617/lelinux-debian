#!/bin/bash
# Build out-of-tree third-party kernel drivers -> out/kmod/<drv>/<drv>.ko
#
# Pitfalls this script exists to avoid (see skills/kmod-integrate-SKILL.md):
#  1. The toolchain must be gcc 14.2 because that is what built the kernel.
#     Ubuntu's aarch64-linux-gnu-gcc 11 fails on -fmin-function-alignment=8.
#     Handled by the qcs6490-kmod container (tools/Dockerfile.kmod).
#  2. Build against the full kernel source tree, NOT the linux-headers package —
#     the headers package ships scripts/basic/fixdep as an aarch64 binary, which
#     gets picked up by qemu binfmt and then fails to find libc.
#  3. LOCALVERSION must be passed explicitly, otherwise vermagic is plain
#     "7.2.0" and the board's kernel ("7.2.0-qcom-next-20260826") refuses it.
#
# Usage: ./tools/build-kmods.sh [driver...]        default: yt6801
# Env:   OUT=<build output dir>  (default: out)
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$TOOLS/.." && pwd)"
cd "$SDK"

KMOD_IMAGE="${KMOD_IMAGE:-qcs6490-kmod:1}"
LV="${LOCALVERSION:--qcom-next-20260826}"
KV="7.2.0$LV"
DRIVERS="${*:-yt6801}"
OUT="${OUT:-out}"
# Sources live inside the layer (LE/QLI convention), see yt6801_1.0.bb
SRC_ROOT="le2.1/meta-quectel/recipes-quectel/eth-pcie-drv/files"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ -d le2.1/kernel ] || die "缺 le2.1/kernel —— 先跑 ./fetch-upstream.sh"

# ---------------------------------------------------------------------------
# Kernel .config and Module.symvers must come from the exact Debian kernel
# package that will run on the board, otherwise vermagic/ABI mismatch.
# Both live inside the rootfs, so a rootfs build must have happened first.
# ---------------------------------------------------------------------------
if [ ! -s le2.1/kernel/.config ]; then
  CFG="$OUT/flash/rootfs/boot/config-$KV"
  SYMV="$OUT/flash/rootfs/usr/src/linux-headers-$KV/Module.symvers"

  if [ -f "$CFG" ]; then
    say "初始化内核 .config（来自已解包的 rootfs）"
    cp "$CFG" le2.1/kernel/.config
    [ -f "$SYMV" ] && cp "$SYMV" le2.1/kernel/
  elif [ -f "$OUT/rootfs.tar" ]; then
    say "从 $OUT/rootfs.tar 提取内核 config 与 Module.symvers"
    tar -xOf "$OUT/rootfs.tar" "./boot/config-$KV" > le2.1/kernel/.config 2>/dev/null || true
    tar -xOf "$OUT/rootfs.tar" "./usr/src/linux-headers-$KV/Module.symvers" \
        > le2.1/kernel/Module.symvers 2>/dev/null || true
  fi

  if [ ! -s le2.1/kernel/.config ]; then
    die "找不到内核 config（$KV）
    config 与 Module.symvers 来自 Debian 内核包（在 rootfs 内）。请先跑一次：
        ./build-firmware.sh
    若输出不在默认 out/，请传 OUT=<你的输出目录>。
    不要用 defconfig 代替 —— vermagic 会不匹配，模块加载不上。"
  fi
  ( cd le2.1/kernel && make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null )
fi

# USE_NATIVE=1: 宿主机已有 aarch64 gcc 14 时直接编，不用容器
if [ "${USE_NATIVE:-0}" = "1" ]; then
  CC="${CROSS_COMPILE:-aarch64-linux-gnu-}"
  command -v "${CC}gcc" >/dev/null || { echo "USE_NATIVE=1 但缺 ${CC}gcc"; exit 1; }
  say "native 编译驱动: $DRIVERS  ($(${CC}gcc -dumpversion 2>/dev/null) / LOCALVERSION=$LV)"
  mkdir -p "$KMOD_OUT"
  for d in $DRIVERS; do
    [ -d "$SRC_ROOT/$d" ] || { echo "    [!] 没有源码 $SRC_ROOT/$d"; continue; }
    rm -rf "$OUT/build-$d"; mkdir -p "$OUT"
    cp -r "$SRC_ROOT/$d" "$OUT/build-$d"
    if [ "$d" = r8168 ]; then
      make -C "$OUT/build-$d" ARCH=arm64 CROSS_COMPILE="$CC" LOCALVERSION="$LV" \
           KERNELDIR="$PWD/le2.1/kernel" modules >/dev/null 2>&1 \
        || { echo "    [x] $d 编译失败"; continue; }
    else
      make -C "$OUT/build-$d" ARCH=arm64 CROSS_COMPILE="$CC" LOCALVERSION="$LV" \
           KDIR="$PWD/le2.1/kernel" >/dev/null 2>&1 \
        || { echo "    [x] $d 编译失败"; continue; }
    fi
    mkdir -p "$KMOD_OUT/$d" && cp "$OUT/build-$d"/*.ko "$KMOD_OUT/$d"/
    echo "    [ok] $d: $(modinfo -F vermagic "$KMOD_OUT/$d/$d.ko") ver=$(modinfo -F version "$KMOD_OUT/$d/$d.ko" 2>/dev/null)"
  done
  say "产物"
  ls -lh "$KMOD_OUT"/*/*.ko 2>/dev/null || die "没有产出 .ko"
  exit 0
fi

if ! docker image inspect "$KMOD_IMAGE" >/dev/null 2>&1; then
  say "构建编译镜像 $KMOD_IMAGE"
  docker build -q -f tools/Dockerfile.kmod -t "$KMOD_IMAGE" . >/dev/null
fi

# OUT 可能是相对的（out）也可能是绝对的（/tmp/x），挂载路径要分别处理
case "$OUT" in
  /*) KMOD_OUT="$OUT/kmod" ;;
  *)  KMOD_OUT="$SDK/$OUT/kmod" ;;
esac
mkdir -p "$KMOD_OUT"

say "编译驱动: $DRIVERS  (LOCALVERSION=$LV)"
docker run --rm \
  -e LV="$LV" \
  -e DRV="$DRIVERS" \
  -v "$SDK/le2.1/kernel:/k:ro" \
  -v "$SDK/$SRC_ROOT:/src:ro" \
  -v "$KMOD_OUT:/out" \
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
ls -lh "$OUT"/kmod/*/*.ko 2>/dev/null || die "没有产出 .ko"
echo
echo "下一步: ./tools/make-flash-image.sh   （会把 .ko 固化进 rootfs）"
