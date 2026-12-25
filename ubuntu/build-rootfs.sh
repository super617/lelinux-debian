#!/bin/bash
# Build the independent Ubuntu 26.04 (resolute) arm64 rootfs for one board.
# Outputs stay under out/<board>-ubuntu26.04/; out/<board>/ is never touched.
set -e
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../tools/lib.sh
. "$HERE/../tools/lib.sh"

BOARD_ARG="${1:-}"
[ -n "$BOARD_ARG" ] || die "usage: $0 <board>"
sdk_init "$BOARD_ARG"

UBUNTU_OUT="$SDK/out/${BOARD}-ubuntu26.04"
OUT="$UBUNTU_OUT"
export OUT UBUNTU_OUT
export UBUNTU_DEB_REPO="${UBUNTU_DEB_REPO:-$SDK/out/$BOARD/local-repo}"

shopt -s nullglob
CAMX_UBUNTU_DEBS=( "$SDK"/ubuntu/debs/camx-camera_*+ubuntu26.04_arm64.deb )
shopt -u nullglob
[ "${#CAMX_UBUNTU_DEBS[@]}" -eq 1 ] \
    || die "expected exactly one $SDK/ubuntu/debs/camx-camera_*+ubuntu26.04_arm64.deb, found ${#CAMX_UBUNTU_DEBS[@]}"
CAMX_UBUNTU_DEB="${CAMX_UBUNTU_DEBS[0]}"
CAMX_UBUNTU_VERSION="$(dpkg-deb -f "$CAMX_UBUNTU_DEB" Version)"
[ -n "$CAMX_UBUNTU_VERSION" ] || die "cannot read Version from $CAMX_UBUNTU_DEB"
export CAMX_UBUNTU_VERSION

KR_VER=2023.11.28.1build1
KR_SHA256=c377ccf26964f4c206c05c0bc7adb708e031beb919bb9a0ff63af983d064cd66
KR_URL="http://ports.ubuntu.com/ubuntu-ports/pool/main/u/ubuntu-keyring/ubuntu-keyring_${KR_VER}_all.deb"
KR_CACHE="$UBUNTU_OUT/cache"
KR_DEB="$KR_CACHE/ubuntu-keyring_${KR_VER}_all.deb"
KR_DIR="$KR_CACHE/ubuntu-keyring_${KR_VER}"
KR_FILE="$KR_DIR/usr/share/keyrings/ubuntu-archive-keyring.gpg"

mkdir -p "$KR_CACHE" "$UBUNTU_OUT"
if [ ! -s "$KR_DEB" ] || ! printf '%s  %s\n' "$KR_SHA256" "$KR_DEB" | sha256sum -c - >/dev/null 2>&1; then
    command -v curl >/dev/null || die "missing curl (needed to fetch the Ubuntu keyring)"
    say "fetching pinned Ubuntu keyring $KR_VER"
    curl -fsSL -o "$KR_DEB.tmp" "$KR_URL"
    printf '%s  %s\n' "$KR_SHA256" "$KR_DEB.tmp" | sha256sum -c - >/dev/null \
        || die "ubuntu-keyring deb sha256 mismatch"
    mv -f "$KR_DEB.tmp" "$KR_DEB"
fi
if [ ! -s "$KR_FILE" ]; then
    rm -rf "$KR_DIR"
    mkdir -p "$KR_DIR"
    dpkg-deb -x "$KR_DEB" "$KR_DIR"
fi
[ -s "$KR_FILE" ] || die "missing extracted Ubuntu keyring $KR_FILE"

IMG_DEB="$UBUNTU_DEB_REPO/linux-image-${KVER}_${KDEBVER}_arm64.deb"
HDR_DEB="$UBUNTU_DEB_REPO/linux-headers-${KVER}_${KDEBVER}_arm64.deb"
[ -f "$IMG_DEB" ] || die "UBUNTU_DEB_REPO=$UBUNTU_DEB_REPO has no $(basename "$IMG_DEB")
    build the SDK debs into out/$BOARD/local-repo first, or set UBUNTU_DEB_REPO to a repo that has them"
[ -f "$HDR_DEB" ] || die "UBUNTU_DEB_REPO=$UBUNTU_DEB_REPO has no $(basename "$HDR_DEB")"
compgen -G "$UBUNTU_DEB_REPO/${VENDOR_PKG}_*_arm64.deb" >/dev/null \
    || die "UBUNTU_DEB_REPO=$UBUNTU_DEB_REPO has no ${VENDOR_PKG} deb"
compgen -G "$UBUNTU_DEB_REPO/${BOARD}-kmod-*_arm64.deb" >/dev/null \
    || warn "UBUNTU_DEB_REPO=$UBUNTU_DEB_REPO has no ${BOARD}-kmod-* deb"

command -v dpkg-scanpackages >/dev/null || die "missing dpkg-scanpackages"
APT_REPO="$UBUNTU_OUT/apt-repo"
say "staging isolated Ubuntu apt repo $APT_REPO"
rm -rf "$APT_REPO"
mkdir -p "$APT_REPO"
for deb in "$UBUNTU_DEB_REPO"/*.deb; do
    [ -e "$deb" ] || continue
    case "$(basename "$deb")" in
        camx-camera_*) continue ;;
    esac
    cp -f "$deb" "$APT_REPO/$(basename "$deb")"
done
cp -f "$CAMX_UBUNTU_DEB" "$APT_REPO/$(basename "$CAMX_UBUNTU_DEB")"
( cd "$APT_REPO" \
    && dpkg-scanpackages --multiversion . > Packages.tmp \
    && mv Packages.tmp Packages \
    && gzip -9c Packages > Packages.gz )
[ -s "$APT_REPO/Packages" ] || die "dpkg-scanpackages produced no $APT_REPO/Packages"

command -v docker >/dev/null || die "missing docker"

say "building Ubuntu 26.04 rootfs for $BOARD in $UBUNTU_OUT"
docker run --rm --privileged \
    -v "$SDK:$SDK:ro" \
    -v "$UBUNTU_OUT:$UBUNTU_OUT:rw" \
    -v "$UBUNTU_DEB_REPO:$UBUNTU_DEB_REPO:ro" \
    -v "$APT_REPO:/repo:ro" \
    -e SDK="$SDK" -e BOARD="$BOARD" -e OUT="$UBUNTU_OUT" -e UBUNTU_OUT="$UBUNTU_OUT" \
    -e UBUNTU_DEB_REPO="$UBUNTU_DEB_REPO" -e CAMX_UBUNTU_VERSION="$CAMX_UBUNTU_VERSION" \
    -e KVER="$KVER" -e KDEBVER="$KDEBVER" \
    -e KR_FILE="$KR_FILE" -e http_proxy -e https_proxy \
    "$DEBOS_IMAGE" bash "$HERE/build-rootfs-inner.sh"

[ -f "$UBUNTU_OUT/rootfs.tar" ] || die "rootfs build produced no $UBUNTU_OUT/rootfs.tar"
say "Ubuntu rootfs ready: $UBUNTU_OUT/rootfs.tar"
