#!/bin/bash
# Rebuild the Qualcomm Linux kernel from source with local patches and package
# the whole thing as a deb: vmlinuz, every .ko, DTB and headers.
#
# Why this exists: the QLI kernel arrives as a prebuilt apt package, so nothing
# in it can be changed. Anything that matters here lives in modules, not in the
# image -- dsi_bind is in msm.ko (CONFIG_DRM_MSM=m), so "rebuild Image only" was
# useless: the patched code never reached the board. Everything is compiled and
# everything is replaced.
#
# Source is never committed: it is cloned at build time and the patches are
# applied on top. The config comes from the QLI package, which is what Yocto's
# defconfig + prune.config + qcom.config merge produces, so the ABI matches the
# one the board already runs.
#
# Output: out/local-repo/linux-image-<ver>_<ver>+quectel1_arm64.deb
#
# Prerequisite: one ./build-firmware.sh run, so out/flash/rootfs holds the QLI
# .config used as the configuration baseline.
# CLONE_ONLY=1 clones and applies patches, then stops -- the cheap way to test
# whether the patches still apply against a newer tag.
set -e
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"

# every version pin lives in versions.env
[ -f "$HERE/versions.env" ] || { echo "missing $HERE/versions.env" >&2; exit 1; }
# shellcheck source=versions.env
. "$HERE/versions.env"

KV="${KV:-$KVER}"
TAG="${KVER_TAG:-$KERNEL_TAG}"
SRC="${KERNEL_SRC:-$HERE/out/kernel-build}"
PATCH_DIR="${PATCH_DIR:-le2.1/meta-quectel/recipes-kernel/linux/files}"
ROOTFS="${ROOTFS:-$HERE/out/flash/rootfs}"
REPO="${REPO:-$HERE/out/local-repo}"
DEBVER="${DEBVER:-${KV}+quectel1}"
OUTPKG="$HERE/out/kernel-deb"
CROSS="${CROSS_COMPILE:-aarch64-linux-gnu-}"
JOBS="${JOBS:-$(nproc)}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ -f "$ROOTFS/boot/config-$KV" ] || die "missing $ROOTFS/boot/config-$KV (run ./build-firmware.sh first)"

# ---- 1. clone source (never committed; fetched into out/) ----
say "1/6 fetching kernel source $TAG -> $SRC"
if [ -d "$SRC/.git" ]; then
    git -C "$SRC" fetch --depth 1 origin "tags/$TAG" 2>/dev/null || true
    git -C "$SRC" checkout -q FETCH_HEAD 2>/dev/null || git -C "$SRC" checkout -q "$TAG"
else
    mkdir -p "$(dirname "$SRC")"
    git clone --branch "$TAG" --depth 1 https://github.com/qualcomm-linux/kernel.git "$SRC"
fi
say "  HEAD $(git -C "$SRC" rev-parse --short HEAD)"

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

# ---- 3. config baseline (what Yocto's defconfig+fragments produced) ----
say "3/6 initialising .config from the QLI package"
cp -f "$ROOTFS/boot/config-$KV" "$SRC/.config"
make -C "$SRC" ARCH=arm64 CROSS_COMPILE="$CROSS" olddefconfig >/dev/null

# Yocto passes this via KERNEL_LOCALVERSION. With a git worktree the value has to
# reach make as an environment variable: 7.2's scripts/setlocalversion no longer
# reads .scmversion, it only looks at git. Without it the version comes out as
# 7.2.0+ and no module built here can load on the board.
export LOCALVERSION="-${KV#7.2.0-}"
say "  LOCALVERSION=$LOCALVERSION (target $KV)"
CROSSREL=$(make -C "$SRC" -s ARCH=arm64 CROSS_COMPILE="$CROSS" kernelrelease)
[ "$CROSSREL" = "$KV" ] || die "kernelrelease is '$CROSSREL', expected '$KV'"

# ---- 4. build everything ----
# modules matter as much as the image: dsi_bind lives in msm.ko
say "4/6 building Image + modules + dtbs ($JOBS jobs, expect 2-2.5 hours)"
make -C "$SRC" ARCH=arm64 CROSS_COMPILE="$CROSS" -j"$JOBS" Image modules dtbs
[ -s "$SRC/arch/arm64/boot/Image" ] || die "Image was not produced"
[ -s "$SRC/vmlinux" ] || die "vmlinux was not produced"
# Module.symvers is only complete after "make modules" and is required for any
# out-of-tree module built against this kernel later
[ -s "$SRC/Module.symvers" ] || die "Module.symvers was not produced"
ls -lh "$SRC/arch/arm64/boot/Image"
say "  modules: $(find "$SRC" -name '*.ko' | wc -l) objects"

# ---- 5. stage the package ----
say "5/6 staging the package"
rm -rf "$OUTPKG"
mkdir -p "$OUTPKG/DEBIAN" "$OUTPKG/boot" \
         "$OUTPKG/usr/lib/linux-image-$KV" \
         "$OUTPKG/usr/src/linux-headers-$KV"

# image and config
install -m 644 "$SRC/arch/arm64/boot/Image" "$OUTPKG/boot/vmlinuz-$KV"
install -m 644 "$SRC/.config"               "$OUTPKG/boot/config-$KV"

# all modules, installed the normal way (builds modules.dep later via depmod)
make -C "$SRC" ARCH=arm64 CROSS_COMPILE="$CROSS" \
     INSTALL_MOD_PATH="$OUTPKG" INSTALL_MOD_STRIP=1 modules_install >/dev/null
# strip the build/ symlink modules_install leaves pointing into the source tree
rm -f "$OUTPKG/lib/modules/$KV/build" "$OUTPKG/lib/modules/$KV/source"

# DTBs, including the board ones we care about
make -C "$SRC" ARCH=arm64 CROSS_COMPILE="$CROSS" \
     INSTALL_DTBS_PATH="$OUTPKG/usr/lib/linux-image-$KV" dtbs_install >/dev/null

# headers: the same layout the QLI linux-headers package ships, which is what
# out-of-tree module builds expect (include/, arch/<arch>/include/, scripts/)
H="$OUTPKG/usr/src/linux-headers-$KV"
install -m 644 "$SRC/.config"        "$H/.config"
install -m 644 "$SRC/Makefile"       "$H/Makefile"
install -m 644 "$SRC/Module.symvers" "$H/Module.symvers"
cp -a "$SRC/include" "$H/include"
mkdir -p "$H/arch/arm64"
cp -a "$SRC/arch/arm64/include" "$H/arch/arm64/include"
cp -a "$SRC/scripts" "$H/scripts"

cat > "$OUTPKG/DEBIAN/control" <<EOF
Package: linux-image-$KV
Version: $DEBVER
Architecture: arm64
Maintainer: Quectel Pi H1 SDK <devnull@example.invalid>
Section: kernel
Priority: optional
Description: Qualcomm Linux 7.2 qcom-next kernel with Quectel patches
 Rebuilt from qualcomm-linux/kernel @ $TAG with local patches applied.
 Contains the image, every module, DTBs and headers, so nothing is left
 depending on the matching QLI package.
EOF

# ---- 6. build the deb ----
say "6/6 packaging the deb"
mkdir -p "$REPO"
dpkg-deb --build --root-owner-group "$OUTPKG" \
    "$REPO/linux-image-${KV}_${DEBVER}_arm64.deb"
say "done: $REPO/linux-image-${KV}_${DEBVER}_arm64.deb"
ls -lh "$REPO/linux-image-${KV}_${DEBVER}_arm64.deb"
echo
echo "sanity check -- the patched symbol must be in the module, not the image:"
MOD=$(find "$OUTPKG" -name "msm.ko" | head -1)
if [ -n "$MOD" ]; then
    printf "  msm.ko dsi_bind      : "; aarch64-linux-gnu-nm "$MOD" 2>/dev/null | grep -c "dsi_bind" || echo 0
    printf "  vmlinux dsi_bind     : "; aarch64-linux-gnu-nm "$SRC/vmlinux" 2>/dev/null | grep -cw "dsi_bind" || echo 0
fi
echo
echo "Next: KVER_PKG=\"linux-image-$KV,linux-headers-$KV\" ./build-firmware.sh"
