#!/bin/bash
# tools/build-kernel-deb.sh <board> -- build the meta-qcom pinned kernel for one
# board and publish linux-image + linux-headers debs into $REPO.
#
# The QLI kernel deb is never installed: everything the board runs comes from
# here, so a patch reaches the board through msm.ko as well as through Image.
#
#   CLONE_ONLY=1   clone, install KERNEL_FILES, apply patches, add DTBs, stop.
#   CONFIG_ONLY=1  also merge the config and check the kernelrelease, stop.
#   JOBS=n         parallelism for the build (default: nproc).
#
# Source is cloned into $OUT/kernel/src and is never committed; objects stay in
# $OUT/kernel/obj so rebuilds are incremental. All compiling happens inside
# $KMOD_IMAGE: QLI built the board kernel with trixie gcc 14.2.
set -e

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=tools/lib.sh
. "$HERE/lib.sh"

case "${1:-}" in
    ""|-h|--help) die "usage: tools/build-kernel-deb.sh <board>" ;;
esac
sdk_init "$1"

KURL="https://github.com/qualcomm-linux/kernel.git"
SRC="$OUT/kernel/src"
OBJ="$OUT/kernel/obj"
KDIR="$OUT/kernel"
JOBS="${JOBS:-$(nproc)}"
CLONE_ONLY="${CLONE_ONLY:-0}"
CONFIG_ONLY="${CONFIG_ONLY:-0}"

# Both must exist before docker runs: a missing bind-mount source is created
# root-owned by the daemon and the build then cannot write into it.
mkdir -p "$KDIR" "$OBJ"

# krun: run a shell script (stdin) inside the cross build container as our uid.
# $SDK is mounted at its own path so board-relative paths work unchanged.
krun() {
    command -v docker >/dev/null || die "docker is required for $KMOD_IMAGE"
    docker run --rm -i \
        -u "$(id -u):$(id -g)" \
        -e HOME=/tmp \
        -e SDK="$SDK" -e OUT="$OUT" \
        -e KVER="$KVER" -e KDEB_PKGVERSION="$KDEBVER" -e JOBS="$JOBS" \
        -e LOCALVERSION="$KERNEL_LOCALVERSION" \
        -e KERNEL_CONFIG_FRAGMENTS="$KERNEL_CONFIG_FRAGMENTS" \
        -e KBUILD_BUILD_USER=build -e KBUILD_BUILD_HOST=sdk \
        -e DEBFULLNAME="$BOARD_NAME SDK" -e DEBEMAIL="devnull@example.invalid" \
        -e SRC="$SRC" -e OBJ="$OBJ" \
        -v "$SDK:$SDK:ro" -v "$KDIR:$KDIR" \
        "$KMOD_IMAGE" bash -s
}

# ---- 1. source at the tag meta-qcom pins ----
say "1/6 kernel source $KERNEL_TAG -> $SRC"
if [ -d "$SRC/.git" ]; then
    git -C "$SRC" fetch -q --depth 1 origin "tags/$KERNEL_TAG" || die "fetch failed for $KERNEL_TAG"
    git -C "$SRC" -c advice.detachedHead=false checkout -q FETCH_HEAD \
        || die "checkout failed for $KERNEL_TAG"
else
    mkdir -p "$(dirname "$SRC")"
    git clone -q --branch "$KERNEL_TAG" --depth 1 "$KURL" "$SRC" || die "clone failed for $KURL"
fi
git -C "$SRC" reset -q --hard
git -C "$SRC" clean -fdxq
head="$(git -C "$SRC" rev-parse HEAD)"
[ "$head" = "$KERNEL_SRCREV" ] \
    || die "$KERNEL_TAG is at $head but meta-qcom wants $KERNEL_SRCREV (META_QCOM_TAG mismatch)"
say "  HEAD $head == KERNEL_SRCREV"

# ---- 2. board files then patches, every run starts from a clean tree ----
say "2/6 installing KERNEL_FILES and patches"
for f in $KERNEL_FILES; do
    from="$SDK/${f%%:*}"
    to="$SRC/${f#*:}"
    [ -f "$from" ] || die "missing KERNEL_FILES source ${f%%:*}"
    mkdir -p "$(dirname "$to")"
    cp -f "$from" "$to"
    say "  file ${f#*:}"
done
for d in $KERNEL_PATCH_DIRS; do
    for p in "$SDK/$d"/*.patch; do
        [ -f "$p" ] || continue
        git -C "$SRC" apply "$p" || die "patch does not apply: $d/$(basename "$p")"
        say "  patch $d/$(basename "$p")"
    done
done

# ---- 3. board DTBs, so the image deb ships the tree the UKI loads ----
say "3/6 adding board DTBs"
for d in $KERNEL_DTS; do
    f="$SDK/$d"
    [ -f "$f" ] || die "missing KERNEL_DTS file $d"
    name="$(basename "$f")"
    dst="$SRC/arch/arm64/boot/dts/qcom"
    cp -f "$f" "$dst/$name"
    if ! grep -q "${name%.dts}.dtb" "$dst/Makefile"; then
        # shellcheck disable=SC2016 # $(CONFIG_ARCH_QCOM) must stay literal
        printf 'dtb-$(CONFIG_ARCH_QCOM)\t+= %s.dtb\n' "${name%.dts}" >> "$dst/Makefile"
    fi
    say "  dtb ${name%.dts}.dtb"
done

if [ "$CLONE_ONLY" = "1" ]; then
    say "CLONE_ONLY=1: source ready in $SRC"
    exit 0
fi

# ---- 4. config: defconfig + the fragments build-linux-deb.py merges ----
kmod_image
say "4/6 merging kernel config in $KMOD_IMAGE"
krun <<'SH'
set -eu
cd "$SRC"
export LOCALVERSION
FR=()
for f in "$SRC"/arch/arm64/configs/prune.config "$SRC"/arch/arm64/configs/qcom.config; do
    if [ -f "$f" ]; then FR+=("$f"); fi
done
for f in "$SDK"/debian/qcom-deb-images/kernel-configs/*.config \
         "$SDK"/le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next/configs/*.cfg; do
    if [ -f "$f" ]; then FR+=("$f"); fi
done
for f in $KERNEL_CONFIG_FRAGMENTS; do
    [ -f "$SDK/$f" ] || { echo "missing config fragment $f" >&2; exit 1; }
    FR+=("$SDK/$f")
done
# arm64 defconfig leaves LOCALVERSION_AUTO=y, which turns the release into
# 7.2.0-g<sha>-dirty; QLI shipped it off and $KVER is what the board runs.
printf '# CONFIG_LOCALVERSION_AUTO is not set\n' > /tmp/localversion.config
FR+=(/tmp/localversion.config)
echo "  fragments: ${#FR[@]}"

make O="$OBJ" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig >/dev/null
./scripts/kconfig/merge_config.sh -m -r -O "$OBJ" "$OBJ/.config" "${FR[@]}"
make O="$OBJ" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null
# olddefconfig rewrites .config without resyncing, so auto.conf (what
# kernelrelease reads) is still the pre-merge one until this runs.
make O="$OBJ" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- syncconfig >/dev/null

# Fragment options must survive: anything =y/=m that did not is reported here.
: > "$OUT/kernel/dropped-fragments.txt"
for f in "${FR[@]}"; do
    while IFS= read -r line; do
        case "$line" in
            CONFIG_*=y|CONFIG_*=m) ;;
            *) continue ;;
        esac
        grep -qxF -- "$line" "$OBJ/.config" \
            || echo "$(basename "$f"): $line" >> "$OUT/kernel/dropped-fragments.txt"
    done < "$f"
done

rel="$(make O="$OBJ" -s ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- kernelrelease)"
echo "$rel" > "$OUT/kernel/kernelrelease.txt"
echo "  kernelrelease: $rel"
[ "$rel" = "$KVER" ] || { echo "kernelrelease '$rel' != KVER '$KVER'" >&2; exit 1; }

# config-diff.txt: optional QLI config baseline (left) vs ours (right)
qli="${QLI_CONFIG:-}"
if [ -n "$qli" ] && [ -f "$qli" ]; then
    {
        echo "# left  (-): QLI config-$KVER ($qli)"
        echo "# right (+): ours, defconfig + prune/qcom + kernel-configs + meta-qcom + board"
    } > "$OUT/kernel/config-diff.txt"
    ./scripts/diffconfig "$qli" "$OBJ/.config" >> "$OUT/kernel/config-diff.txt" || true
else
    echo "  no QLI config baseline (set QLI_CONFIG=/path/to/config-$KVER); config-diff.txt not written" >&2
fi
SH

if [ "$CONFIG_ONLY" = "1" ]; then
    say "CONFIG_ONLY=1: config ready, kernelrelease $(cat "$KDIR/kernelrelease.txt")"
    exit 0
fi

# ---- 5. build image, modules, dtbs and the debs in one compiler ----
say "5/6 building in $KMOD_IMAGE ($JOBS jobs, expect hours)"
krun <<'SH'
set -eu
cd "$SRC"
export LOCALVERSION
# bindeb-pkg writes the debs to $OBJ/.., i.e. $KDIR, which is bind-mounted
make O="$OBJ" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$JOBS" \
    KDEB_PKGVERSION="$KDEB_PKGVERSION" DEB_HOST_ARCH=arm64 bindeb-pkg
SH

# ---- 6. publish linux-image and linux-headers; linux-libc-dev stays out ----
say "6/6 publishing to $REPO"
mapfile -t found < <(find "$KDIR" -maxdepth 2 -name "linux-*_${KDEBVER}_arm64.deb" | sort)
[ "${#found[@]}" -gt 0 ] || die "bindeb-pkg produced no debs in $KDIR"
image=()
headers=()
for deb in "${found[@]}"; do
    case "$(dpkg-deb -f "$deb" Package)" in
        "linux-image-$KVER")   image=("$deb") ;;
        "linux-headers-$KVER") headers=("$deb") ;;
    esac
done
[ "${#image[@]}" -gt 0 ] || die "no linux-image-$KVER deb in $KDIR"
[ "${#headers[@]}" -gt 0 ] || die "no linux-headers-$KVER deb in $KDIR"
repo_put "${image[@]}" "${headers[@]}"

img="$REPO/linux-image-${KVER}_${KDEBVER}_arm64.deb"
say "done: $img"
ls -lh "${image[@]}" "${headers[@]}"

echo
echo "sanity check:"
printf "  board DTB %-45s %s\n" "$DTB" \
    "$(dpkg-deb -c "$img" | grep -c -- "$DTB" || true) hit(s)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
if dpkg-deb --fsys-tarfile "$img" | tar -x -C "$tmp" --wildcards '*drm/msm/msm.ko*' 2>/dev/null; then
    mod="$(find "$tmp" -name 'msm.ko' | head -1)"
    printf "  msm.ko vermagic                              %s\n" \
        "$(strings "$mod" | sed -n 's/^vermagic=//p' | head -1)"
    printf "  msm.ko dsi_bind symbols                      %s\n" \
        "$(strings "$mod" | grep -c dsi_bind || true)"
fi
echo
echo "Next: tools/build-kmods.sh $BOARD"
