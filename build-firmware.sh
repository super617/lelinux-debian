#!/bin/bash
# 构建 QCS6490（移远 Quectel Pi H1）Debian 13 固件，内核用 LE/QLI 2.1 (= 7.2 qcom-next)。
#
# 产物（默认 out/）:
#   rootfs.tar                  Debian 13 rootfs
#   linux-quectel-pi-h1.efi      UKI（arm64，AArch64 校验通过才会留下）
#   dtbs.tar.gz                 内核 DTB 包（本板不用，UEFI 从 dtb_a 加载移远 DTB）
#
# 关键事实（2026-12-14 实测，别再踩）：
#   1. QLI 2.1 内核是 7.2，但 apt 元包 linux-image-qcom-next 会滚到 7.3/7.4。
#      必须显式 pin 实包名，否则装到的不是 2.1 的 kernel。
#   2. UKI 的 PE 骨架必须是 arm64 的 linuxaa64.efi.stub。容器是 amd64，
#      ukify 默认给 x64 stub，打出来的 UKI 板子加载即复位。
#   3. 本板不用内核 DTS：UEFI 从 dtb_a 分区加载移远 DTB，UKI 无 .dtb 段。
#      所以 DTS 移植（tools/port-dts.sh）不影响本脚本能否跑通。
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

# LE/QLI 2.1 对齐参数
SNAP="${SNAPSHOT:-20261001T000000Z}"       # QLI 2.1 发布期快照
KVER_PKG="${KVER_PKG:-linux-image-7.2.0-qcom-next-20260826,linux-headers-7.2.0-qcom-next-20260826}"
VARIANT="${VARIANT:-gnome}"
OUT="${OUT:-$HERE/out}"
export IMAGE="${IMAGE:-debos-trixie:3}"
# USE_NATIVE=1 时全程用宿主机工具（debos/ukify/交叉软链），不启容器。
# 需要 Debian 13 这类版本齐全的宿主，详见 README "Docker or native?"。
export USE_NATIVE="${USE_NATIVE:-0}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

mkdir -p "$OUT"

# recipe 必须放在 debos-recipes/ 下（overlay 路径相对 recipe 目录解析），而那份是
# fetch-upstream.sh 拉下来的副本。这里每次构建前重新 stage 一次，否则改了本仓库里的
# recipe 却仍然用旧副本构建 —— 实测踩过（日志里还是旧 description）。
if [ -d debian/qcom-deb-images/debos-recipes ]; then
  cp -f debian/quectel-pi-h1/rootfs-quectel-pi-h1.yaml \
        debian/qcom-deb-images/debos-recipes/rootfs-quectel-pi-h1.yaml
  cp -f debian/quectel-pi-h1/qualcomm-linux-debian-rootfs-variant.yaml \
        debian/qcom-deb-images/debos-recipes/qualcomm-linux-debian-rootfs-variant.yaml
else
  die "缺 debian/qcom-deb-images/debos-recipes（先跑 ./fetch-upstream.sh）"
fi

say "LE/QLI 2.1 对齐参数"
echo "    snapshot = $SNAP"
echo "    kernel   = $KVER_PKG"
echo "    variant  = $VARIANT"
echo "    image    = $IMAGE$([ "$USE_NATIVE" = "1" ] && echo '  (native, no container)')"
echo "    out      = $OUT"

# ---- 1/3 rootfs ----
say "1/4 构建 Debian rootfs（pin QLI 2.1 的 7.2 内核）"
# recipe 必须放在 debos-recipes/ 下：debos 的 overlay 路径相对 recipe 目录解析，
# 而 overlays/dtb-loader 在上游仓库里。放错位置会在 overlay 阶段报 lstat no such file。
# 板级 vendor 资源（in-tree 驱动 + 芯片固件）打成 deb，走 recipe 的本地 apt repo。
# 清单：boards/<board>/kmods.conf（驱动）与 firmware/*.bin（固件）。
# deb 在 debos 的 rootfs 阶段安装，文件属主、depmod、modules-load 都由包管理。
KVER="${KVER_PKG%%,*}"; KVER="${KVER#linux-image-}"
KVER="$KVER" ./tools/build-vendor-debs.sh
if [ "${USE_NATIVE:-0}" = "1" ]; then
  APTLOCALREPO="$(cd "$OUT/local-repo" && pwd)"
else
  APTLOCALREPO="/recipes/$(realpath --relative-to="$HERE" "$OUT/local-repo")"
fi

ART="$OUT" ./tools/run-debos.sh \
  -t "snapshot:$SNAP" -t "suite:trixie" -t "variant:$VARIANT" \
  -t "kernelpackages:$KVER_PKG" \
  -t "aptlocalrepo:$APTLOCALREPO" \
  debian/qcom-deb-images/debos-recipes/rootfs-quectel-pi-h1.yaml

# ---- 2/3 抽 boot ----
say "2/4 抽出 boot/ 供打 UKI"
rm -rf "$OUT/rootfs-x"
mkdir -p "$OUT/rootfs-x"
tar -xf "$OUT/rootfs.tar" -C "$OUT/rootfs-x" ./boot ./usr/lib/os-release

# ---- 3/3 UKI（带 arm64 架构校验）----
say "3/4 打包 UKI（arm64 stub + 内嵌 DTB）"
./debian/quectel-pi-h1/make-uki.sh "$OUT/rootfs-x" "$OUT"

# ---- 4/4 打包成 qdl 可烧的固件 ----
say "4/4 打包刷机固件（efi.img + system.img + rawprogram0.xml）"
ROOTFS_TAR="$OUT/rootfs.tar" UKI="$OUT/linux-quectel-pi-h1.efi" WORK="$OUT/flash" \
  USE_NATIVE="$USE_NATIVE" ./tools/make-flash-image.sh

say "全部完成"
ls -lh "$OUT/rootfs.tar" "$OUT/linux-quectel-pi-h1.efi" "$OUT/flash/efi.img" "$OUT/flash/system-small.img"
echo
echo "烧录（板子按住 USB_BOOT 上电进 9008，lsusb | grep 05c6:9008）:"
echo "  cd $OUT/flash"
echo "  qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml"
echo
echo "  首次启动: HDMI 上跑 gnome-initial-setup 向导创建第一个账号（镜像不预置账号）"
echo "  串口: 没有账号之前串口只能看到启动日志，不能登录"
