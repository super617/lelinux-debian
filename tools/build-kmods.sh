#!/bin/bash
# Build the out-of-tree drivers described by boards/<board>/kmods/*.conf and ship
# each one as a deb in the local apt repo, so the rootfs build installs it with
# apt instead of copying .ko files into the image afterwards.
#
# Usage: tools/build-kmods.sh <board> [name...]      (default: every enabled conf)
# Env:   KMOD_IMAGE (default qcs6490-kmod:4)
#
# The drivers are built against the kernel this image ships ($OUT/kernel/obj),
# inside the gcc 14.2 container: the kernel is Debian trixie gcc and vermagic
# must match byte for byte or the module never loads.
set -e
TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/lib.sh
. "$TOOLS/lib.sh"

[ $# -ge 1 ] || die "usage: $0 <board> [kmod...]   (see boards/*/kmods/*.conf)"
BOARD_ARG="$1"
shift
sdk_init "$BOARD_ARG"
cd "$SDK"

KMODS_DIR="$BOARD_DIR/kmods"
SRC_TREE="$OUT/kernel/src"       # kernel source, needed to build modules
OBJ_TREE="$OUT/kernel/obj"       # kernel objects + Module.symvers, the KDIR
BUILD_ROOT="$OUT/kmod-build"     # per-driver copies, so tracked sources stay clean

# conf_var <file> <name>: read one variable out of a descriptor without polluting
# the current shell (the descriptors are sourced shell, so plain `source` leaks)
conf_var() {
    # shellcheck disable=SC1090
    ( set +u; . "$1" 2>/dev/null; eval "printf '%s' \"\$$2\"" )
}

# ---- which drivers -------------------------------------------------------
names=()
if [ $# -gt 0 ]; then
    for name in "$@"; do
        [ -f "$KMODS_DIR/$name.conf" ] || die "no such kmod: $KMODS_DIR/$name.conf"
    done
    names=("$@")
else
    for conf in "$KMODS_DIR"/*.conf; do
        [ -e "$conf" ] || die "no descriptors in $KMODS_DIR (nothing to build)"
        [ "$(conf_var "$conf" KMOD_ENABLED)" = "no" ] && continue
        names+=("$(basename "$conf" .conf)")
    done
    [ ${#names[@]} -gt 0 ] || die "every descriptor in $KMODS_DIR is KMOD_ENABLED=no"
fi

# ---- kernel prerequisite (checked once, before anything expensive) --------
# The kernel must have been built already: an out-of-tree module needs the
# tree's Module.symvers and the exact kernelrelease it was built with.
[ -s "$OBJ_TREE/Module.symvers" ] || die "no kernel build tree at $OBJ_TREE
    Out-of-tree drivers must be compiled against the kernel this image ships,
    never against a distribution kernel or a defconfig build (vermagic differs
    and the board refuses to load the module). Build the kernel first:
        tools/build-kernel-deb.sh $BOARD
    Then re-run: tools/build-kmods.sh $BOARD"
[ -s "$SRC_TREE/Makefile" ] || die "missing kernel source at $SRC_TREE (run tools/build-kernel-deb.sh $BOARD)"

krelease=$(cat "$OBJ_TREE/include/config/kernel.release" 2>/dev/null || true)
[ "$krelease" = "$KVER" ] || die "$OBJ_TREE was built for '$krelease', expected '$KVER'
    Rebuild it with tools/build-kernel-deb.sh $BOARD"

kmod_image
mkdir -p "$BUILD_ROOT" "$REPO"
# $KBUILD in a descriptor is this object tree; export it so the conf text can
# be expanded into real make arguments below.
export KBUILD="$OBJ_TREE"

# ---- build + package one deb per driver ----------------------------------
for name in "${names[@]}"; do
    conf="$KMODS_DIR/$name.conf"
    [ -f "$conf" ] || die "no such kmod: $conf"

    # per-driver defaults, then the descriptor overrides them
    KMOD_SRC=""
    KMOD_MAKE_ARGS=""
    KMOD_AUTOLOAD=no
    KMOD_ENABLED=yes
    # shellcheck disable=SC1090
    . "$conf"
    if [ "$KMOD_ENABLED" = "no" ]; then
        warn "$name: KMOD_ENABLED=no, not built (kept for other carriers)"
        continue
    fi
    [ -n "$KMOD_SRC" ] || die "$conf: KMOD_SRC is empty"
    src="$SDK/$KMOD_SRC"
    [ -d "$src" ] || die "$conf: no driver source at $KMOD_SRC"

    # Build out of a copy: make writes .o/.ko next to the sources, which are
    # tracked files under boards/<board>/kmods/src/.
    bdir="$BUILD_ROOT/$name"
    rm -rf "$bdir"
    mkdir -p "$bdir"
    cp -a "$src/." "$bdir/"

    # $KBUILD inside the descriptor is the kernel object tree, expanded here so
    # the make arguments reach make as plain words.
    make_args=()
    eval "make_args=($KMOD_MAKE_ARGS)"

    say "building $name in $KMOD_IMAGE (LOCALVERSION=$KERNEL_LOCALVERSION)"
    docker run --rm \
        -u "$(id -u):$(id -g)" \
        -e HOME=/tmp \
        -e LV="$KERNEL_LOCALVERSION" \
        -e KV="$KVER" \
        -e KBUILD="$OBJ_TREE" \
        -v "$SRC_TREE:$SRC_TREE:ro" \
        -v "$OBJ_TREE:$OBJ_TREE" \
        -v "$bdir:$bdir" \
        -w "$bdir" \
        "$KMOD_IMAGE" bash -c '
set -e
make -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION="$LV" \
     modules "$@"
for ko in ./*.ko; do
    [ -f "$ko" ] || continue
    vm=$(modinfo -F vermagic "$ko")
    echo "    $(basename "$ko"): $vm"
    case "$vm" in
        "$KV "*) ;;
        *) echo "    [x] vermagic \"$vm\" does not match \"$KV\""; exit 1 ;;
    esac
done
' build "${make_args[@]}"

    kos=$(ls "$bdir"/*.ko 2>/dev/null || true)
    [ -n "$kos" ] || die "$name: build produced no .ko in $bdir"

    for ko in $kos; do
        mod=$(modinfo -F name "$ko" 2>/dev/null || basename "$ko" .ko)
        # A kernel module name may contain '_', a Debian package name may not.
        pkgmod=$(printf '%s' "$mod" | tr '_' '-')
        pkg="$BOARD-kmod-$pkgmod"
        stage="$OUT/kmod-deb/$pkg"
        rm -rf "$stage"
        mkdir -p "$stage/DEBIAN" "$stage/lib/modules/$KVER/updates"
        # No stripping: the module was built against this very kernel, so BTF
        # and the layout already match and the kernel validates them fine.
        install -m 644 "$ko" "$stage/lib/modules/$KVER/updates/$mod.ko"
        echo "    + $mod.ko -> lib/modules/$KVER/updates/"
        if [ "$KMOD_AUTOLOAD" = "yes" ]; then
            mkdir -p "$stage/etc/modules-load.d"
            printf '%s\n' "$mod" > "$stage/etc/modules-load.d/$mod.conf"
            echo "    + modules-load.d/$mod.conf"
        fi

        cat > "$stage/DEBIAN/control" <<EOF
Package: $pkg
Version: $KDEBVER
Architecture: arm64
Maintainer: $BOARD_NAME SDK <devnull@example.invalid>
Depends: linux-image-$KVER (= $KDEBVER)
Section: kernel
Priority: optional
Description: $name out-of-tree driver for $BOARD_NAME
 Vendor driver that is not in the Qualcomm Linux kernel tree, built against
 $KVER and installed into lib/modules/$KVER/updates/.
EOF

        cat > "$stage/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
# The module dir may not be populated yet when this is installed during a rootfs
# build, so a failure here is not fatal; the next depmod run picks it up.
depmod -a $KVER 2>/dev/null || true
exit 0
EOF
        chmod 755 "$stage/DEBIAN/postinst"
        # The build umask must not leak into the image: 0644 files, 0755 dirs
        chmod -R go-w "$stage"

        deb="$REPO/${pkg}_${KDEBVER}_arm64.deb"
        mkdir -p "$REPO"
        dpkg-deb --build --root-owner-group "$stage" "$deb" >/dev/null
        repo_put "$deb"
        say "artifact: $deb"
    done
done

echo
say "local repo: $REPO"
ls -l "$REPO"/*.deb 2>/dev/null | sed 's/^/    /' || true
echo "Next: tools/build-vendor-debs.sh $BOARD, then the image build."
