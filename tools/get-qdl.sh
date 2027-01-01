#!/bin/bash
# Install qdl (Qualcomm EDL/Firehose downloader) at the version this SDK was
# validated against. It is not in any distro package layout we can rely on, so it
# is built from upstream at a pinned commit instead of being vendored here.
#
# Pinned: a00d81b = `git describe` v2.7-44-ga00d81b, the build that flashed the
# Quectel Pi H1 on 2026-12-14. Override with QDL_COMMIT=... or QDL_PREFIX=...
#
# Usage: ./tools/get-qdl.sh            report + install if missing/stale
#        FORCE=1 ./tools/get-qdl.sh    rebuild and reinstall even if present
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$TOOLS/.." && pwd)"
SRC="$SDK/out/qdl"
QDL_COMMIT="${QDL_COMMIT:-a00d81bc639908875862582f0d3cb0775d92e269}"
QDL_SHORT="${QDL_COMMIT:0:7}"
PREFIX="${QDL_PREFIX:-/usr/local}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }

# Already good? The installed version string is upstream's `git describe`, so the
# pinned short hash must appear in it.
if command -v qdl >/dev/null && [ -z "$FORCE" ]; then
  have="$(qdl --version 2>&1 | head -1)"
  if printf '%s' "$have" | grep -q "g$QDL_SHORT"; then
    say "already installed: $have ($(command -v qdl))"
    exit 0
  fi
  warn "qdl present but not the pinned build: $have"
  warn "installing $QDL_SHORT over it (FORCE not needed)"
fi

# Dependencies. Reported all at once so one apt run fixes everything.
missing=""
command -v meson >/dev/null    || missing="$missing meson"
command -v ninja >/dev/null    || missing="$missing ninja-build"
command -v pkg-config >/dev/null || missing="$missing pkg-config"
command -v git >/dev/null      || missing="$missing git"
for p in libusb-1.0 libxml-2.0 libzip; do
  pkg-config --exists "$p" 2>/dev/null || missing="$missing ${p}-dev"
done
if [ -n "$missing" ]; then
  die "missing build deps:$missing
  sudo apt install libxml2-dev libusb-1.0-0-dev libzip-dev meson ninja-build pkg-config git
  (meson >= 1.1.0 required; distro meson may be older -> pip install --user meson)"
fi
vdeps="$(pkg-config --modversion libusb-1.0 libxml-2.0 libzip | tr '\n' ' ')"
say "deps ok: libusb/libxml2/libzip = $vdeps | meson $(meson --version) | ninja $(ninja --version)"

# Source. Always fetch the pinned commit explicitly: a plain `git clone` would
# give master, whose version string differs and whose API we have not tested.
if [ ! -d "$SRC/.git" ]; then
  say "cloning linux-msm/qdl -> $SRC"
  rm -rf "$SRC"
  mkdir -p "$(dirname "$SRC")"
  git clone -q https://github.com/linux-msm/qdl "$SRC"
fi
git -C "$SRC" cat-file -e "$QDL_COMMIT^{commit}" 2>/dev/null \
  || git -C "$SRC" fetch -q origin
git -C "$SRC" cat-file -e "$QDL_COMMIT^{commit}" 2>/dev/null \
  || die "commit $QDL_COMMIT not found in $SRC (upstream history rewritten?)"
git -C "$SRC" checkout -q "$QDL_COMMIT"
desc="$(git -C "$SRC" describe --tags --always 2>/dev/null || echo "$QDL_SHORT")"
say "source: $SRC @ $desc"

# Build. -Dbuildtype=release matters: the default is a debug build with the same
# reported version, so a "successful" install can be 3x slower on 10 GiB images.
say "building (meson setup + compile)"
meson setup --wipe "$SRC/build" "$SRC" --prefix="$PREFIX" -Dbuildtype=release >/dev/null
meson compile -C "$SRC/build"

# Install. meson install honours the configured prefix; only the last step needs
# root, so keep the sudo window as small as possible.
if [ -w "$PREFIX/bin" ] 2>/dev/null || [ -w "$(dirname "$PREFIX")" ] 2>/dev/null; then
  meson install -C "$SRC/build" >/dev/null
else
  say "installing to $PREFIX (sudo)"
  sudo meson install -C "$SRC/build" >/dev/null
fi

got="$(qdl --version 2>&1 | head -1)"
printf '%s' "$got" | grep -q "g$QDL_SHORT" \
  || die "installed qdl does not report $QDL_SHORT: $got
  another qdl may shadow it in PATH: $(type -a qdl 2>&1 | tr '\n' ' ')"
say "installed: $got"

# EDL is a raw USB device, so qdl needs either root or a udev rule granting
# access to 05c6:9008; without one every flash fails with "no device found".
if command -v qdl >/dev/null; then
  case "$(command -v qdl)" in
    /usr/bin/*|/usr/local/bin/*) ;;
    *) warn "qdl resolves to $(command -v qdl); add it to PATH or set QDL_PREFIX" ;;
  esac
fi
say "smoke test needs a board in EDL: sudo qdl -s <storage> -i out/<board>/flash prog_firehose_*_ddr.elf rawprogram0.xml"
