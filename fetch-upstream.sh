#!/bin/bash
# Fetch every upstream dependency this SDK needs, pinned to the versions that
# were validated on 2026-12-14.
#
# The repo deliberately does NOT vendor these (they are hundreds of MB to
# several GB). Run this once after cloning; afterwards ./build-firmware.sh
# works offline. Safe to re-run: it follows whatever versions.env now says.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

# shellcheck source=tools/lib.sh
. "$HERE/tools/lib.sh"

# ---- pinned versions: kept in versions.env so a QLI bump is one file ----
[ -f versions.env ] || die "missing versions.env"
# shellcheck source=versions.env
. ./versions.env

# ---- 1. Debian side: qcom-deb-images (full clone; overlays/ is required) ----
if [ ! -d debian/qcom-deb-images/.git ]; then
  say "cloning qcom-deb-images @ $QCOM_DEB_IMAGES_COMMIT"
  mkdir -p debian
  git clone https://github.com/qualcomm-linux/qcom-deb-images.git debian/qcom-deb-images
  git -C debian/qcom-deb-images checkout --quiet "$QCOM_DEB_IMAGES_COMMIT"
else
  say "qcom-deb-images already present"
fi
[ -d debian/qcom-deb-images/debos-recipes/overlays ] \
  || die "qcom-deb-images is missing debos-recipes/overlays (a trimmed snapshot will not do, needs a full clone)"

# Our recipes stay in debian/recipes/ (shared by every board); build-firmware.sh
# stages them next to the upstream overlays, because debos resolves relative paths.

# ---- 2. LE/QLI: meta-qcom at the release tag (this is the kernel pin) ----
if [ ! -d le2.1/meta-qcom/.git ]; then
  say "cloning meta-qcom @ $META_QCOM_TAG"
  mkdir -p le2.1
  git clone --branch "$META_QCOM_TAG" --depth 50 \
      https://github.com/qualcomm-linux/meta-qcom.git le2.1/meta-qcom
else
  # a re-run must follow versions.env, otherwise the checkout keeps the old tag
  cur=$(git -C le2.1/meta-qcom describe --tags --exact-match 2>/dev/null || git -C le2.1/meta-qcom rev-parse --short HEAD)
  if [ "$cur" = "$META_QCOM_TAG" ]; then
    say "meta-qcom already at $META_QCOM_TAG"
  else
    say "meta-qcom: $cur -> $META_QCOM_TAG"
    git -C le2.1/meta-qcom fetch --quiet --depth 50 origin \
        "refs/tags/$META_QCOM_TAG:refs/tags/$META_QCOM_TAG"
    git -C le2.1/meta-qcom checkout --quiet "$META_QCOM_TAG"
  fi
fi
BB=le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb
[ -f "$BB" ] || die "missing $BB (wrong META_QCOM_TAG?)"
grep -q '^LINUX_VERSION ?=' "$BB" || die "$BB has no LINUX_VERSION line"
say "kernel pin: $(sed -n 's/^# tag: *//p' "$BB") / LINUX_VERSION $(sed -n 's/^LINUX_VERSION ?= "\([^"]*\)"/\1/p' "$BB")"

# ---- 3. Kernel source, optional (legacy Yocto tools only) ----
# Debian builds clone their own copy under out/; this one is only for the
# le2.1/ Yocto tooling, so it is opt-in (about 2.1 GB).
if [ "${WITH_LE_KERNEL:-0}" = "1" ]; then
  KREV=$(sed -n 's/^SRCREV ?= "\([0-9a-f]\{40\}\)"/\1/p' "$BB")
  KTAG=$(sed -n 's/^# tag: *\(qcom-next-[^ ]*\)/\1/p' "$BB")
  if [ -z "$KREV" ] || [ -z "$KTAG" ]; then
    die "cannot read kernel SRCREV/tag from $BB"
  fi
  if [ ! -d le2.1/kernel/.git ]; then
    say "cloning qualcomm-linux/kernel @ $KTAG (about 2.1 GB)"
    git clone --branch "$KTAG" --depth 1 \
        https://github.com/qualcomm-linux/kernel.git le2.1/kernel
  else
    say "kernel already present"
  fi
  HAVE=$(git -C le2.1/kernel rev-parse HEAD)
  [ "$HAVE" = "$KREV" ] || warn "kernel HEAD $HAVE != expected $KREV"
fi

# ---- 4. Build containers ----
say "building debos container ($DEBOS_IMAGE)"
docker build -q -f tools/Dockerfile.debos -t "$DEBOS_IMAGE" . >/dev/null
say "cross-toolchain container ($KMOD_IMAGE)"
kmod_image
for d in "$HERE"/boards/*/; do
  [ -f "$d/board.env" ] || continue
  b="$(basename "$d")"
  say "obtaining ESP fallback loader for $b (bootaa64.efi)"
  ./tools/get-bootaa64.sh "$b" || say "WARNING: bootaa64.efi not obtained for $b - see tools/get-bootaa64.sh for options"
done

# ---- 5. Agent skills (user-level, not part of this repo) ----
# The Qualcomm skill catalog is a separate upstream project and the deb-images
# skills live in the fetched tree above, so they are not committed here. This
# links whatever is now available into every agent's skills directory, which is
# what makes a fresh clone give the same set on another machine. Safe to
# re-run; failure must not break the firmware setup.
say "installing Qualcomm agent skills (pi/claude/codex/cursor)"
./tools/qcom-skills.sh install || say "WARNING: skill install failed - run ./tools/qcom-skills.sh install manually"

cat <<EOF

$(printf '\033[1;32m[+]\033[0m') setup complete

Next:
  ./build-firmware.sh <board>                  # full build (gnome by default)
  VARIANT=console ./build-firmware.sh <board>  # smaller/faster
  ./tools/build-kmods.sh <board> [name..]      # out-of-tree vendor drivers
  ./tools/make-flash-image.sh <board>          # rootfs.tar -> flash images

Then follow skills/flash/SKILL.md to put it on the board.

Notes:
  * debian/qcom-deb-images and le2.1/ are NOT tracked by this repo
    (too large); this script recreates them at the pinned tag/commit.
  * The boot-chain fallback loader bootaa64.efi is intentionally not shipped;
    the board's own ESP copy is used (see skills/flash/SKILL.md).
  * Qualcomm agent skills were linked into ~/.agents/skills (and ~/.claude,
    ~/.codex, ~/.cursor). They are a separate upstream project, not files in
    this repo: ./tools/qcom-skills.sh update follows upstream, `status` shows
    state, `autoupdate on` does it daily.
EOF
