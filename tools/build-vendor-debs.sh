#!/bin/bash
# 把板级 vendor 资源（in-tree 驱动 + 芯片固件）打成 deb，放进本地 apt repo，
# 供 debos 在 rootfs 构建阶段用 apt 安装（recipe 的 aptlocalrepo 机制）。
#
# 输入：
#   boards/<board>/kmods.conf   in-tree 驱动清单（路径相对 le2.1/kernel）
#   firmware/*.bin              芯片固件
# 输出：
#   out/local-repo/<pkg>_<ver>_arm64.deb
#
# .BTF 在打包前剥掉：QLI 内核拒绝 Yocto 树编出来的模块（failed to validate
# module BTF: -22）。
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$TOOLS/.." && pwd)"
cd "$SDK"

BOARD="${BOARD:-quectel-pi-h1}"
OUT="${OUT:-out}"
KVER="${KVER:-7.2.0-qcom-next-20260826}"
PKG="${PKG:-quectel-pi-h1-vendor}"
VER="${VER:-1.0}"
OBJCOPY="${OBJCOPY:-aarch64-linux-gnu-objcopy}"
REPO="$OUT/local-repo"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
chmod 755 "$STAGE"   # mktemp -d 是 0700，否则包里 / 目录权限异常
mkdir -p "$STAGE/DEBIAN" "$STAGE/lib/modules/$KVER/updates" \
         "$STAGE/etc/modules-load.d" "$STAGE/lib/firmware"

have_driver=0
have_firmware=0

CONF="boards/$BOARD/kmods.conf"
if [ -f "$CONF" ]; then
    say "打包 in-tree 驱动（$CONF）"
    while read -r rel _; do
        case "$rel" in ''|'#'*) continue ;; esac
        src="le2.1/kernel/$rel"
        [ -f "$src" ] || die "缺 $src（先在 le2.1/kernel 里编译）"
        name=$(modinfo -F name "$src" 2>/dev/null) || die "读不到 $src 的模块名"
        "$OBJCOPY" --remove-section .BTF --remove-section .BTF.ext \
            --remove-section .BTF_ids "$src" \
            "$STAGE/lib/modules/$KVER/updates/$name.ko"
        printf '%s\n' "$name" > "$STAGE/etc/modules-load.d/$name.conf"
        echo "    + $name -> lib/modules/$KVER/updates/"
        have_driver=1
    done < "$CONF"
fi

if ls firmware/*.bin >/dev/null 2>&1; then
    say "打包固件（firmware/*.bin）"
    for fw in firmware/*.bin; do
        install -m 644 "$fw" "$STAGE/lib/firmware/$(basename "$fw")"
        echo "    + $(basename "$fw") -> lib/firmware/"
        have_firmware=1
    done
fi

[ "$have_driver" = 1 ] || [ "$have_firmware" = 1 ] || die "没有任何 vendor 资源可打包"

cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG
Version: $VER
Architecture: arm64
Maintainer: Quectel Pi H1 SDK <noreply@example.com>
Depends: linux-image-$KVER
Section: misc
Priority: optional
Description: Quectel Pi H1 vendor drivers and chip firmware
 In-tree kernel modules that the QLI kernel package does not ship, plus the
 chip firmware they load. Installed through the local apt repo so the rootfs
 build owns the file layout, ownership and depmod run.
EOF

cat > "$STAGE/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
# 内核模块装好后重建依赖；模块目录可能尚未被内核包填充，失败不致命
depmod -a $KVER 2>/dev/null || true
exit 0
EOF
chmod 755 "$STAGE/DEBIAN/postinst"

mkdir -p "$REPO"
rm -f "$REPO"/*.deb "$REPO"/Packages "$REPO"/Packages.gz
fakeroot dpkg-deb --build --root-owner-group "$STAGE" \
    "$REPO/${PKG}_${VER}_arm64.deb" >/dev/null
# apt 需要一个包索引才能从 file:// 源装包；缺了 apt-get update 会静默少掉这个源
( cd "$REPO" && dpkg-scanpackages . /dev/null > Packages && gzip -kf Packages )
say "产物：$REPO/${PKG}_${VER}_arm64.deb（含 Packages 索引）"
dpkg-deb -c "$REPO/${PKG}_${VER}_arm64.deb" | sed 's/^/    /'
