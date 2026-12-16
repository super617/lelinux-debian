#!/bin/bash
# Rebuild the Qualcomm Linux kernel from source with local patches, and package
# it as a deb.
#
# Why this exists: the QLI kernel arrives as a prebuilt apt package
# (linux-image-7.2.0-qcom-next-20260826). Anything that lives in the kernel core
# — the msm DSI bridge lookup is the usual example — cannot be changed by
# building modules. Source is never committed here: it is cloned at build time
# and the patches are applied on top.
#
# Output: out/local-repo/linux-image-<ver>_<ver>+quectel1_arm64.deb
#   - rebuilt vmlinuz and .config
#   - .ko / DTB / headers copied from the QLI package, because vermagic is
#     unchanged (same source tag, same config), so QLI's modules keep loading
#
# Prerequisite: one ./build-firmware.sh run, so that out/flash/rootfs holds the
# QLI .config and the files that get copied into the new package.
# CLONE_ONLY=1 clones and applies patches, then stops — the cheap way to test
# whether the patches still apply against a newer tag.
set -e
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"

KV="${KV:-7.2.0-qcom-next-20260826}"
TAG="${KVER_TAG:-qcom-next-7.2-20260826}"
SRC="${KERNEL_SRC:-$HERE/out/kernel-build}"
PATCH_DIR="${PATCH_DIR:-le2.1/meta-quectel/recipes-kernel/linux/files}"
ROOTFS="${ROOTFS:-$HERE/out/flash/rootfs}"
REPO="${REPO:-$HERE/out/local-repo}"
DEBVER="${DEBVER:-${KV}+quectel1}"
OUTPKG="$HERE/out/kernel-deb"
CROSS="${CROSS_COMPILE:-aarch64-linux-gnu-}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ -f "$ROOTFS/boot/config-$KV" ] || die "missing $ROOTFS/boot/config-$KV (run ./build-firmware.sh first)"
[ -d "$ROOTFS/lib/modules/$KV" ] || die "missing $ROOTFS/lib/modules/$KV (run ./build-firmware.sh first)"

# ---- 1. clone source (never committed; fetched into out/) ----
say "1/5 fetching kernel source $TAG -> $SRC"
if [ -d "$SRC/.git" ]; then
    git -C "$SRC" fetch --depth 1 origin "tags/$TAG" 2>/dev/null || true
    git -C "$SRC" checkout -q FETCH_HEAD 2>/dev/null || git -C "$SRC" checkout -q "$TAG"
else
    mkdir -p "$(dirname "$SRC")"
    git clone --branch "$TAG" --depth 1 https://github.com/qualcomm-linux/kernel.git "$SRC"
fi
git -C "$SRC" rev-parse --short HEAD

# ---- 2. apply local patches ----
if [ -d "$PATCH_DIR" ]; then
    for p in "$PATCH_DIR"/*.patch; do
        [ -e "$p" ] || continue
        # git -C changes directory, so the patch path must be absolute
        p="$(cd "$(dirname "$p")" && pwd)/$(basename "$p")"
        if git -C "$SRC" apply --check "$p" 2>/dev/null; then
            git -C "$SRC" apply "$p"
            say "  applied $(basename "$p")"
        elif git -C "$SRC" apply --reverse --check "$p" 2>/dev/null; then
            say "  $(basename "$p") already applied, skipping"
        else
            die "$(basename "$p") does not apply (context mismatch)"
        fi
    done
else
    say "  no patch directory $PATCH_DIR, building plain source"
fi

[ "${CLONE_ONLY:-0}" = "1" ] && { say "CLONE_ONLY=1, stopping after patches"; exit 0; }

# ---- 3. config (taken from the QLI package so vermagic stays identical) ----
say "3/5 initialising .config (copied from the QLI package)"
cp -f "$ROOTFS/boot/config-$KV" "$SRC/.config"
make -C "$SRC" ARCH=arm64 CROSS_COMPILE="$CROSS" olddefconfig >/dev/null

# ---- 4. build Image ----
say "4/5 building Image ($(nproc) jobs, expect 40-60 minutes)"
make -C "$SRC" ARCH=arm64 CROSS_COMPILE="$CROSS" -j"$(nproc)" Image
[ -s "$SRC/arch/arm64/boot/Image" ] || die "Image was not produced"
ls -lh "$SRC/arch/arm64/boot/Image"

# ---- 5. build the deb ----
say "5/5 packaging deb (rebuilt vmlinuz + QLI .ko/config/DTB)"
rm -rf "$OUTPKG"
mkdir -p "$OUTPKG/DEBIAN" "$OUTPKG/boot" "$OUTPKG/lib/modules" \
         "$OUTPKG/usr/lib/linux-image-$KV" "$OUTPKG/usr/src/linux-headers-$KV"

install -m 644 "$SRC/arch/arm64/boot/Image" "$OUTPKG/boot/vmlinuz-$KV"
install -m 644 "$SRC/.config"               "$OUTPKG/boot/config-$KV"

# .ko / DTB / headers are reused from the QLI package (same vermagic)
cp -a "$ROOTFS/lib/modules/$KV/." "$OUTPKG/lib/modules/$KV/"
[ -d "$ROOTFS/usr/lib/linux-image-$KV" ] && \
    cp -a "$ROOTFS/usr/lib/linux-image-$KV/." "$OUTPKG/usr/lib/linux-image-$KV/"
if [ -d "$ROOTFS/usr/src/linux-headers-$KV" ]; then
    cp -a "$ROOTFS/usr/src/linux-headers-$KV/." "$OUTPKG/usr/src/linux-headers-$KV/"
fi

cat > "$OUTPKG/DEBIAN/control" <<EOF
Package: linux-image-$KV
Version: $DEBVER
Architecture: arm64
Maintainer: Quectel Pi H1 SDK <devnull@example.invalid>
Section: kernel
Priority: optional
Description: Qualcomm Linux 7.2 qcom-next kernel with Quectel patches
 Rebuilt from qualcomm-linux/kernel @ $TAG with local patches applied.
 Modules, DTB and headers are taken from the matching QLI package so that
 vermagic stays identical; only vmlinuz is rebuilt.
EOF

mkdir -p "$REPO"
dpkg-deb --build --root-owner-group "$OUTPKG" \
    "$REPO/linux-image-${KV}_${DEBVER}_arm64.deb"

say "done: $REPO/linux-image-${KV}_${DEBVER}_arm64.deb"
ls -lh "$REPO/linux-image-${KV}_${DEBVER}_arm64.deb"
cat <<EOF

Next: let the rootfs use this package instead of the QLI prebuilt one
  KVER_PKG="linux-image-$KV,linux-headers-$KV" ./build-firmware.sh
(apt picks the higher ${DEBVER} coming from out/local-repo)
EOF
