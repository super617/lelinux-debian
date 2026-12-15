#!/bin/bash
# 把 rootfs.tar 做成 qdl 可烧的 ext4 + FAT 镜像，并生成 rawprogram0.xml。
#
# 【关键坑】必须全程在 fakeroot 里跑：
#   rootfs 里大量文件属主是 root:root、/usr/bin/sudo 是 4755 setuid。
#   以普通用户直接 `tar --numeric-owner -xpf` 解包，chown 会静默失败，
#   所有文件变成 uid=1000；这样打包出的系统 systemd 各种 mount/remount 失败，
#   直接掉进 emergency mode（实测踩过）。fakeroot 让 stat/chown 返回假属主，
#   tar 和 mke2fs -d 都按假属主写入镜像，才是对的。
#   注意：解包、改文件、mke2fs 必须在**同一个 fakeroot 会话**内完成。
#
# 用法: ./make-flash-image.sh
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
HERE="$(cd "$TOOLS/.." && pwd)"     # SDK 根目录
cd "$HERE"

ROOTFS_TAR="${ROOTFS_TAR:-$HERE/out/rootfs.tar}"
UKI="${UKI:-$HERE/out/linux-quectel-pi-h1.efi}"
DTB_REL="${DTB_REL:-qcom/qcs6490-quectel-pi-h1.dtb}"   # UKI 里内嵌的 DTB（make-uki.sh 已打进去）
WORK="${WORK:-$HERE/out/flash}"
# Firehose programmer + vendor partition XML. Not shipped (vendor binary, and
# board-specific). Point FW_SRC at a vendor recovery/partition directory, or
# drop the programmer into this directory yourself.
FW_SRC="${FW_SRC:-}"
SYSTEM_GIB="${SYSTEM_GIB:-8}"     # system 分区 115G，先用 8G 省烧录时间；扩到整分区由服务做

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ -f "$ROOTFS_TAR" ] || die "缺 $ROOTFS_TAR"
[ -f "$UKI" ]        || die "缺 $UKI"
command -v fakeroot >/dev/null || die "缺 fakeroot（apt install fakeroot）"

mkdir -p "$WORK"
export SDK="$HERE"

# ---- 全部在同一个 fakeroot 会话里做 ----
fakeroot -- bash -s "$ROOTFS_TAR" "$WORK" "$SYSTEM_GIB" <<'FAKE'
set -e
TAR="$1"; WORK="$2"; GIB="$3"
R="$WORK/rootfs"

echo "[*] 解包 rootfs（fakeroot 内，保住 root:root 与 setuid）"
rm -rf "$R"; mkdir -p "$R"
tar --numeric-owner -xpf "$TAR" -C "$R"

echo "[*] 写 /etc/fstab（debos 产物是 UNCONFIGURED）"
cat > "$R/etc/fstab" <<'EOF'
# <file>                                    <dir>     <type>  <options>                                                            <dump> <pass>
/dev/disk/by-partlabel/system               /         ext4    rw,errors=remount-ro                                                 0      1
# ESP 用 nofail：移远板 UEFI 已把 UKI 读进内存，系统起来不依赖它；
# 缺了 nofail 一旦 vfat 挂不上就会让 systemd-remount-fs 失败、直接进 emergency。
PARTLABEL=efi                               /boot/efi vfat    umask=0077,fmask=0177,dmask=0077,shortname=mixed,nofail,noauto      0      0
# yt6801 驱动 probe 时要求 /var/persist 存在（放出厂 MAC），否则返回 -EPROBE_DEFER
# 无限重试、永远不出 eth0。原厂 persist 分区里有 mac_addr，必须挂上。
PARTLABEL=persist                           /var/persist  ext4  defaults,nofail      0      2
EOF

# 目录必须在镜像里就存在（驱动用 dir_exists 判断，挂载失败也不能缺）
mkdir -p "$R/var/persist"
chown root:root "$R/var/persist"; chmod 755 "$R/var/persist"
chown root:root "$R/etc/fstab"; chmod 644 "$R/etc/fstab"

echo "[*] 解锁 root 与 debian（密码 debian），便于串口/adb 调试"
HASH='$6$wLz4L.f1Y4mekuJv$cX93fBfg47F1ZWKUkB38ri1pe2h8zB60jvoHO/L7urYbKKB8u3O.k82yTmVlOOC1GFmAJwAQzY570dHLtLqX//'
python3 - "$R" "$HASH" <<'PY'
import sys, pathlib
r, h = sys.argv[1], sys.argv[2]
p = pathlib.Path(r) / 'etc/shadow'
lines = p.read_text().splitlines()
out = []
for l in lines:
    f = l.split(':')
    if f[0] in ('root', 'debian'):
        f[1] = h
        l = ':'.join(f)
    out.append(l)
p.write_text('\n'.join(out) + '\n')
PY
chown root:shadow "$R/etc/shadow"; chmod 640 "$R/etc/shadow"

echo "[*] 固化第三方内核模块（out-of-tree，见 skills/kmod-integrate-SKILL.md）"
KV=$(ls "$R/lib/modules/" | head -1)
# 跟 WORK 走：WORK 默认 <out>/flash，所以 kmod 在 <out>/kmod（build-kmods.sh 的产物）
KMOD_SRC="${KMOD_SRC:-$(cd "$WORK/.." && pwd)/kmod}"
if [ -d "$KMOD_SRC" ]; then
  for d in "$KMOD_SRC"/*/; do
    [ -d "$d" ] || continue
    for ko in "$d"*.ko; do
      [ -f "$ko" ] || continue
      install -D -m 644 -o root -g root "$ko" "$R/lib/modules/$KV/updates/$(basename "$ko")"
      echo "    + $(basename "$ko") -> lib/modules/$KV/updates/"
    done
  done
  # 自动加载：有 MODULE_DEVICE_TABLE 的靠 depmod 生成 alias，这行兜底
  mkdir -p "$R/etc/modules-load.d"
  for d in "$KMOD_SRC"/*/; do
    n=$(basename "$d")
    [ -f "$d$n.ko" ] && printf '%s\n' "$n" > "$R/etc/modules-load.d/$n.conf" \
      && chown root:root "$R/etc/modules-load.d/$n.conf" && chmod 644 "$R/etc/modules-load.d/$n.conf"
  done
  depmod -b "$R" "$KV" && echo "    depmod OK"
  grep -q yt6801 "$R/lib/modules/$KV/modules.alias" && echo "    [ok] modules.alias 已含 yt6801"
else
  echo "    (skip) 没有 $KMOD_SRC，先跑 tools/build-kmods.sh"
fi

echo "[*] 恢复出厂 MAC（yt6801 probe 早于 persist 挂载，会拿到随机 MAC）"
cat > "$R/etc/systemd/system/quectel-pi-h1-restore-mac.service" <<'EOF'
[Unit]
Description=Restore factory MAC from persist partition
After=var-persist.mount
Wants=var-persist.mount
Before=network-pre.target
DefaultDependencies=no

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'M=$(cat /var/persist/mac_addr 2>/dev/null | tr -d "[:space:]"); if [ -n "$M" ] && [ -e /sys/class/net/eth0 ]; then ip link set dev eth0 address "$M"; fi'

[Install]
WantedBy=multi-user.target
EOF
chown root:root "$R/etc/systemd/system/quectel-pi-h1-restore-mac.service"
ln -sf ../quectel-pi-h1-restore-mac.service \
  "$R/etc/systemd/system/multi-user.target.wants/quectel-pi-h1-restore-mac.service"

echo "[*] 装 grow-rootfs（把文件系统扩到整个 system 分区）"
mkdir -p "$R/etc/systemd/system/multi-user.target.wants"
cat > "$R/etc/systemd/system/quectel-pi-h1-grow-rootfs.service" <<'EOF'
[Unit]
Description=Grow root filesystem to fill the system partition (quectel-pi-h1)
After=local-fs.target
ConditionPathExists=!/var/lib/.rootfs-grown

[Service]
Type=oneshot
ExecStart=-/usr/sbin/resize2fs /dev/disk/by-partlabel/system
ExecStartPost=/usr/bin/touch /var/lib/.rootfs-grown
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
chown root:root "$R/etc/systemd/system/quectel-pi-h1-grow-rootfs.service"
ln -sf ../quectel-pi-h1-grow-rootfs.service \
  "$R/etc/systemd/system/multi-user.target.wants/quectel-pi-h1-grow-rootfs.service"

echo "[*] 造 system.img（${GIB}GiB, ext4, mke2fs -d 直接灌目录，需 root 权限语义）"
IMG="$WORK/system-small.img"
rm -f "$IMG"
truncate -s "${GIB}G" "$IMG"
mke2fs -q -F -t ext4 -b 4096 -L system -d "$R" \
       -E lazy_itable_init=1,lazy_journal_init=1 "$IMG"

echo "[*] 校对镜像内属主（应为 root:root，不是 1000）"
debugfs -R "stat /etc/passwd" "$IMG" 2>/dev/null | grep -i "user:" | head -1
debugfs -R "stat /usr/bin/sudo" "$IMG" 2>/dev/null | grep -iE "user:|mode:" | head -2
FAKE

say "rootfs 部分完成"

# ---- efi.img（不需要 root 语义）----
EFI_IMG="$WORK/efi.img"
say "造 efi.img（512MiB FAT32，内嵌 DTB 的 UKI）"
rm -f "$EFI_IMG"
truncate -s 524288K "$EFI_IMG"
mkfs.vfat -F 32 -n efi "$EFI_IMG" >/dev/null 2>&1
TMPD=$(mktemp -d)
mkdir -p "$TMPD/EFI/Linux" "$TMPD/EFI/BOOT" "$TMPD/boot/loader/entries"
cp "$UKI" "$TMPD/EFI/Linux/linux-qcm6490-idp.efi"
[ -f "$HERE/debian/quectel-pi-h1/hw/bootaa64.efi" ] && cp "$HERE/debian/quectel-pi-h1/hw/bootaa64.efi" "$TMPD/EFI/BOOT/"
printf 'default boot.conf\ntimeout 10\n' > "$TMPD/boot/loader/loader.conf"
printf 'title Quectel Pi H1 - Debian 13 (LE/QLI 2.1)\nlinux /EFI/Linux/linux-qcm6490-idp.efi\n' \
  > "$TMPD/boot/loader/entries/boot.conf"
mcopy -s -i "$EFI_IMG" "$TMPD"/* ::/ 2>/dev/null
rm -rf "$TMPD"

# ---- rawprogram0.xml：只换 efi + system，不动 GPT / boot 链 ----
say "生成 rawprogram0.xml（不生成 patch*.xml，避免改写原厂 GPT）"
cat > "$WORK/rawprogram0.xml" <<'EOF'
<?xml version="1.0" ?>
<data>
  <program start_sector="6" size_in_KB="524288.0" physical_partition_number="0" partofsingleimage="false" file_sector_offset="0" num_partition_sectors="131072" readbackverify="false" filename="efi.img" sparse="false" start_byte_hex="0x6000" SECTOR_SIZE_IN_BYTES="4096" label="efi"/>
  <program start_sector="138758" size_in_KB="0" physical_partition_number="0" partofsingleimage="false" file_sector_offset="0" num_partition_sectors="0" readbackverify="false" filename="system-small.img" sparse="false" start_byte_hex="0x21e06000" SECTOR_SIZE_IN_BYTES="4096" label="system"/>
</data>
EOF
if [ -n "$FW_SRC" ] && [ -f "$FW_SRC/prog_firehose_Qcm6490_ddr.elf" ]; then
  cp "$FW_SRC/prog_firehose_Qcm6490_ddr.elf" "$WORK/"
elif [ -f "$WORK/prog_firehose_Qcm6490_ddr.elf" ]; then
  : # already placed by the user
else
  cat >&2 <<'WARN'
[!] prog_firehose_Qcm6490_ddr.elf not found.
    Images are built, but qdl needs the vendor Firehose programmer to flash.
    Provide it by either:
      FW_SRC=/path/to/vendor/recovery ./tools/make-flash-image.sh
    or copying prog_firehose_<soc>_ddr.elf into out/flash/ yourself.
WARN
fi

say "完成"
ls -lh "$WORK/efi.img" "$WORK/system-small.img" "$WORK/rawprogram0.xml"
echo
echo "烧录（板子进 9008 后）:"
echo "  cd $WORK && sudo qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml"
