#!/bin/bash
# Update out/<board>/rootfs.tar in place instead of rebuilding it with debos.
#
# Installs/upgrades the local-repo packages ($KPKGS) into the existing tar and
# mirrors the apt steps of debian/recipes/rootfs.yaml, so the tar ends up in the
# state the full recipe leaves for those debs. build-firmware.sh stage 5 calls
# this when the recipe stamp matches; FORCE_ROOTFS=1 takes the debos path.
# The new tar is written as rootfs.tar.new and renamed, so a failure here never
# leaves a half-written rootfs.tar behind.
#
# Usage: tools/update-rootfs.sh <board>
# Env:   KPKGS=linux-image-…,<pkg>   packages to install/upgrade (required)
#        VARIANT=gnome|console|…     printed only
#        DEBIAN_MODE=rolling|pinned  pinned => apt-snapshot-toggle disable
#        USE_NATIVE=1                run on this host (needs root)
#        DEBOS_IMAGE=debos-trixie:3  container image (tools/lib.sh default)
#        UPDATE_ROOTFS_KEEP=1        keep out/<board>/rootfs-inc for debugging
set -eo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=tools/lib.sh
. "$HERE/lib.sh"

BOARD_ARG="${1:-}"
[ -n "$BOARD_ARG" ] || die "usage: tools/update-rootfs.sh <board>"

# The bind mounts and the arm64 chroot need root: run in the debos image, which
# already has the qemu/binfmt support a full build relies on.
if [ "${UPDATE_ROOTFS_IN_CONTAINER:-0}" != "1" ] && [ "${USE_NATIVE:-0}" != "1" ]; then
    SDK_ROOT="$(cd "$HERE/.." && pwd)"
    command -v docker >/dev/null || die "no docker; set USE_NATIVE=1 and run as root instead"
    exec docker run --rm --privileged --entrypoint /bin/bash \
        -v "$SDK_ROOT:$SDK_ROOT" -w "$SDK_ROOT" \
        -e KPKGS -e VARIANT -e DEBIAN_MODE -e ROOTFS_FS -e http_proxy -e https_proxy \
        -e UPDATE_ROOTFS_IN_CONTAINER=1 -e UPDATE_ROOTFS_KEEP -e DEBOS_IMAGE \
        "$DEBOS_IMAGE" \
        "$SDK_ROOT/tools/update-rootfs.sh" "$BOARD_ARG"
fi

sdk_init "$BOARD_ARG"
[ "$(id -u)" = "0" ] || die "must run as root: it bind-mounts /proc /sys /dev and chroots"

TAR="$OUT/rootfs.tar"
WORK="$OUT/rootfs-inc"
R="$WORK/rootdir"
[ -f "$TAR" ] || die "missing $TAR (run ./build-firmware.sh $BOARD for a full rootfs)"
[ -n "${KPKGS:-}" ] || die "KPKGS unset: give the comma-separated package list to install"
[ -f "$REPO/Packages" ] || die "missing $REPO/Packages (stage 4 runs repo_index)"

pkgs=()
IFS=',' read -r -a requested <<<"$KPKGS"
for p in "${requested[@]}"; do
    [ -n "$p" ] && pkgs+=("$p")
done

say "incremental rootfs: $TAR"
echo "    kernel   = $KVER (deb version $KDEBVER)"
echo "    variant  = ${VARIANT:-unset}"
echo "    packages = ${pkgs[*]}"

# Bind mount /proc /sys /dev so dpkg and initramfs-tools behave; make-rslave stops
# the umount from propagating. The image has no /etc/resolv.conf: add, then remove.
RESOLV_SAVED=0
RESOLV_CREATED=0
detach() {
    local m
    for m in "$R/media/apt-local-repo" "$R/dev" "$R/sys" "$R/proc"; do
        if mountpoint -q "$m" 2>/dev/null; then
            umount -l "$m" || true
        fi
    done
    rmdir "$R/media/apt-local-repo" 2>/dev/null || true
    if [ "$RESOLV_SAVED" = "1" ]; then
        mv -f "$WORK/resolv.conf.orig" "$R/etc/resolv.conf"
        RESOLV_SAVED=0
    elif [ "$RESOLV_CREATED" = "1" ]; then
        rm -f "$R/etc/resolv.conf"
        RESOLV_CREATED=0
    fi
}

cleanup() {
    detach
    rm -f "$TAR.new"    # a failed pack must not leave 5 GiB behind
    if [ "${UPDATE_ROOTFS_KEEP:-0}" = "1" ]; then
        warn "kept $WORK (UPDATE_ROOTFS_KEEP=1)"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

rm -rf "$WORK"
mkdir -p "$R"
say "extracting $TAR ($(du -h "$TAR" | cut -f1))"
tar --xattrs --xattrs-include='*' --acls --numeric-owner -xf "$TAR" -C "$R"

chroot "$R" /bin/true || die "chroot failed: no arm64 binfmt/qemu-aarch64 on this host"
[ -x "$R/usr/sbin/update-initramfs" ] \
    || die "no /usr/sbin/update-initramfs in the tar (dracut rootfs?); use FORCE_ROOTFS=1"
if [ "$ROOTFS_FS" = "btrfs" ]; then
    btrfs_status=$(chroot "$R" dpkg-query -W -f='${Status}' btrfs-progs 2>/dev/null) \
        || btrfs_status=""
    [ "$btrfs_status" = "install ok installed" ] \
        || die "ROOTFS_FS=btrfs but btrfs-progs is not installed in $TAR; use FORCE_ROOTFS=1"
    grep -qx btrfs "$R/etc/initramfs-tools/modules" 2>/dev/null \
        || die "ROOTFS_FS=btrfs but /etc/initramfs-tools/modules lacks btrfs; use FORCE_ROOTFS=1"
fi

if [ -e "$R/etc/resolv.conf" ] || [ -L "$R/etc/resolv.conf" ]; then
    cp -a "$R/etc/resolv.conf" "$WORK/resolv.conf.orig"
    RESOLV_SAVED=1
fi
rm -f "$R/etc/resolv.conf"
cp -f /etc/resolv.conf "$R/etc/resolv.conf"
[ "$RESOLV_SAVED" = "1" ] || RESOLV_CREATED=1

for d in proc sys dev; do
    mount --rbind "/$d" "$R/$d"
    mount --make-rslave "$R/$d"
done

# rootfs.yaml 129-135: bind mount of the local APT repository
mkdir -p "$R/media/apt-local-repo"
mount --bind "$REPO" "$R/media/apt-local-repo"

# rootfs.yaml 137-147: the local repo as an apt source
cat >"$R/etc/apt/sources.list.d/apt-local-repo.sources" <<'EOF'
Types: deb
URIs: file:///media/apt-local-repo
Suites: /
Trusted: true
EOF

# rootfs.yaml 627-635: hold initramfs generation while packages are installed
chroot "$R" dpkg-divert --local --rename --add /usr/sbin/update-initramfs
chroot "$R" ln -sf /usr/bin/true /usr/sbin/update-initramfs

say "apt-get update (local repository only) + install"
# Only the local repo is refreshed: every package installed here comes from it, so a
# normal run needs no network. The lists the tar already holds stay (List-Cleanup=0).
LOCAL_APT=(-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/apt-local-repo.sources
           -o Dir::Etc::sourceparts=-
           -o APT::Get::List-Cleanup=0)
chroot "$R" apt-get update "${LOCAL_APT[@]}"
# Pin each package to the version the local repo holds: an older deb left in the
# tar can carry a higher version (e.g. VENDOR_VER lowered) and would win otherwise.
pinned=()
for p in "${pkgs[@]}"; do
    v=$(awk -v p="$p" '/^Package:/{c=$2} c==p && /^Version:/{print $2}' "$REPO/Packages" \
        | sort -V | tail -1)
    [ -n "$v" ] || die "$p is not in $REPO/Packages"
    pinned+=("$p=$v")
done
if ! chroot "$R" env DEBIAN_FRONTEND=noninteractive \
        apt-get install -y --reinstall --allow-downgrades "${pinned[@]}"; then
    # A dependency the local repo cannot satisfy needs fresh network metadata.
    warn "install failed with the local repo only; full apt-get update, one retry"
    chroot "$R" apt-get update
    chroot "$R" env DEBIAN_FRONTEND=noninteractive \
        apt-get install -y --reinstall --allow-downgrades "${pinned[@]}"
fi

# pipefail: dpkg-query fails when the package is absent; keep the die message below
installed=$(chroot "$R" dpkg-query -W "linux-image-$KVER" 2>/dev/null | awk '{print $2}') \
    || installed=""
[ -n "$installed" ] \
    || die "linux-image-$KVER is not installed in the tar after the apt run"
[ "$installed" = "$KDEBVER" ] \
    || die "linux-image-$KVER is '$installed' in the tar, expected $KDEBVER"

# Only the kernel this SDK builds belongs in the image; a stale one would also
# win the "latest dtbs" pick below. No --autoremove: dependencies stay explicit.
for d in "$R"/lib/modules/*; do
    [ -d "$d" ] || continue
    v=$(basename "$d")
    [ "$v" = "$KVER" ] && continue
    say "     purging stale kernel $v"
    if chroot "$R" dpkg -s "linux-image-$v" >/dev/null 2>&1; then
        chroot "$R" apt-get -y purge "linux-image-$v"
    fi
    if chroot "$R" dpkg -s "linux-headers-$v" >/dev/null 2>&1; then
        chroot "$R" apt-get -y purge "linux-headers-$v"
    fi
done

# rootfs.yaml 965-973: drop the hold, then generate the initramfs once
chroot "$R" rm -f /usr/sbin/update-initramfs
chroot "$R" dpkg-divert --rename --remove /usr/sbin/update-initramfs
chroot "$R" update-initramfs -c -k all
if [ -L "$R/usr/sbin/update-initramfs" ]; then
    die "initramfs diversion left behind (update-initramfs is a symlink)"
fi
[ -f "$R/boot/initrd.img-$KVER" ] || die "no /boot/initrd.img-$KVER after update-initramfs"

# rootfs.yaml 980-995: unmount the local repo, drop its source and its list files.
# No apt-get update here: the network lists must stay exactly as the recipe left them.
umount "$R/media/apt-local-repo"
rmdir "$R/media/apt-local-repo"
rm -f "$R/etc/apt/sources.list.d/apt-local-repo.sources"
rm -f "$R"/var/lib/apt/lists/*apt-local-repo* "$R"/var/lib/apt/lists/file:* \
    "$R"/var/lib/apt/lists/_media_* "$R"/var/lib/apt/lists/partial/*apt-local-repo*

# rootfs.yaml 998-1005: the image keeps live mirrors even in pinned mode
if [ "${DEBIAN_MODE:-rolling}" = "pinned" ] && [ -x "$R/usr/local/bin/apt-snapshot-toggle" ]; then
    chroot "$R" apt-snapshot-toggle disable
fi

detach
# apt/needrestart leave state in /run; the debos tar has only /run/lock.
find "$R/run" -mindepth 1 -maxdepth 1 ! -name lock -exec rm -rf {} +

# rootfs.yaml 1007-1026: dtbs tarball from the highest installed kernel
if [ -f "$OUT/dtbs.tar.gz" ]; then
    latest_kernel=$(find "$R"/usr/lib -maxdepth 1 -name 'linux-image-*' | sort -V | tail -1)
    tar -C "$latest_kernel" --transform='s|^\./||' -czf "$OUT/dtbs.tar.gz.new" .
    mv -f "$OUT/dtbs.tar.gz.new" "$OUT/dtbs.tar.gz"
    say "refreshed dtbs.tar.gz from $(basename "$latest_kernel")"
fi

# Match what debos's pack step produces (measured on an existing rootfs.tar:
# root/root owners and SCHILY.xattr pax headers), so image assembly is unchanged.
say "packing rootfs.tar.new"
tar --xattrs --xattrs-include='*' --acls --numeric-owner -cf "$TAR.new" -C "$R" .
mv -f "$TAR.new" "$TAR"
# Stage 6 fingerprints the tar through this file, so every tar producer writes it.
printf '%s\n' "$(date +%s.%N)-$$" | sha256sum | cut -d' ' -f1 >"$OUT/rootfs.tar.id"

listing=$(tar -tf "$TAR")
# Herestrings, not pipes: under pipefail grep -q's early exit SIGPIPEs printf and
# turns a present entry into "missing".
for f in "./boot/vmlinuz-$KVER" "./boot/initrd.img-$KVER"; do
    grep -qxF "$f" <<<"$listing" || die "$TAR is missing $f"
done
if grep -q 'apt-local-repo' <<<"$listing"; then
    grep 'apt-local-repo' <<<"$listing" >&2
    die "$TAR still references the local repo (source file, apt list or /media)"
fi

say "done: $TAR ($(du -h "$TAR" | cut -f1)), kernel $installed"
