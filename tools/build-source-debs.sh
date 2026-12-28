#!/bin/bash
# Build every board-owned source package under boards/<board>/sources/*/build.sh
# into out/<board>/local-repo and publish it with repo_put.
#
# Usage: tools/build-source-debs.sh <board>
#
# Contract: each build.sh receives a fresh output directory as $1 and writes
# its .deb files there. The script is board-agnostic; board facts stay in
# boards/<board>/.
set -e
TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$TOOLS/lib.sh"

[ $# -ge 1 ] || die "usage: $0 <board>"
sdk_init "$1"
cd "$SDK"

shopt -s nullglob
builds=("$BOARD_DIR"/sources/*/build.sh)
if [ "${#builds[@]}" -eq 0 ]; then
    say "no source packages in $BOARD_DIR/sources"
    exit 0
fi

for build in "${builds[@]}"; do
    name="$(basename "$(dirname "$build")")"
    [ -x "$build" ] || die "source build script is not executable: $build"
    stage="$OUT/source-debs/$name"
    rm -rf "$stage"
    mkdir -p "$stage"
    say "building source package: $name"
    # Unset the SDK kernel version so packages default to their own version;
    # PKG_VERSION still wins when the caller exports it.
    (
        unset KDEBVER KVER KERNEL_SRCREV KERNEL_TAG LINUX_VERSION KERNEL_LOCALVERSION
        export BOARD BOARD_DIR OUT REPO
        "$build" "$stage"
    )
    shopt -s nullglob
    debs=("$stage"/*.deb)
    shopt -u nullglob
    [ "${#debs[@]}" -gt 0 ] || die "source build $build produced no .deb in $stage"
    for deb in "${debs[@]}"; do
        repo_put "$deb"
        say "artifact: $REPO/$(basename "$deb")"
    done
done

repo_index
