#!/bin/bash
# Build Debian firmware for one board, in this order (see log/2026-12-16-board-refactor):
#   1. kernel deb    tools/build-kernel-deb.sh   (meta-qcom pin, never the QLI deb)
#   2. driver debs   tools/build-kmods.sh        (out-of-tree, boards/<board>/kmods)
#   3. vendor deb    tools/build-vendor-debs.sh  (chip firmware + boards/<board>/rootfs)
#   4. source debs   tools/build-source-debs.sh  (boards/<board>/sources/*/build.sh)
#   5. local apt repo index, 6. rootfs, 7. UKI + flash images
#
# Every stage is stamp-driven: it runs only when the hash of its inputs changed,
# so touching a driver no longer costs a kernel build.
#
# Usage: ./build-firmware.sh [board]     (default: the only board in boards/)
# Env:   STAMPS_ONLY=1                   print every component's input hash and stamp
#                                        state, then exit before stage 1
#        FORCE_ALL=1                     ignore every stamp; stage 5 still refreshes
#                                        rootfs.tar incrementally (FORCE_ROOTFS for full)
#        FORCE_KERNEL=1                  rebuild the kernel deb even when inputs match
#        FORCE_ROOTFS=1                  run the full debos recipe instead of the
#                                        incremental local-repo update (stage 5)
#        VARIANT=gnome|console|...       rootfs variant (default gnome)
#        USE_NATIVE=1                    host debos/ukify instead of the containers
#
# Artifacts land in out/<board>/: rootfs.tar, the UKI and flash/ (efi.img,
# system-small.img, rawprogram0.xml). Board facts come from boards/<board>/board.env.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

# shellcheck source=tools/lib.sh
. "$HERE/tools/lib.sh"

if [ -z "${1:-}" ]; then
  boards=()
  for d in "$HERE"/boards/*/; do
    [ -f "$d/board.env" ] && boards+=("$(basename "$d")")
  done
  [ "${#boards[@]}" -eq 1 ] || die "give a board name (found: ${boards[*]:-none})"
  set -- "${boards[0]}"
fi
sdk_init "$1"

VARIANT="${VARIANT:-gnome}"
export USE_NATIVE="${USE_NATIVE:-0}"
KVER_PKGS="linux-image-$KVER,linux-headers-$KVER"
mkdir -p "$OUT"

say "$BOARD_NAME ($BOARD)"
echo "    kernel   = $KVER (deb version $KDEBVER)"
echo "    mode     = $DEBIAN_MODE"
[ "$DEBIAN_MODE" = "pinned" ] && echo "    snapshot = $SNAPSHOT"
echo "    variant  = $VARIANT"
echo "    rootfs fs= $ROOTFS_FS"
echo "    out      = $OUT"

# ---- component hashes ---------------------------------------------------
# One stamp per component in $OUT/stamps holds the hash of every input that can
# change its artifact; the stamp is written only after the build succeeded.
# A kernel rebuild reaches the drivers because the kernel stamp is their input.

# conf_var <conf> <name>: read one variable out of a kmod descriptor (no shell leak)
conf_var() {
  # shellcheck disable=SC1090
  ( set +u; . "$1" 2>/dev/null; eval "printf '%s' \"\$$2\"" )
}

# kmod_names: every enabled descriptor in boards/<board>/kmods, in build-kmods.sh order
kmod_names() {
  local conf
  for conf in "$BOARD_DIR"/kmods/*.conf; do
    [ -e "$conf" ] || continue
    if [ "$(conf_var "$conf" KMOD_ENABLED)" = "no" ]; then
      continue
    fi
    basename "$conf" .conf
  done
}

# kernel_hash: the pins, patches, dropped sources, DTS, fragments and the recipe
kernel_hash() {
  local -a dirs=() srcs=() dts=() frags=() in=()
  local e
  read -r -a dirs  <<<"$KERNEL_PATCH_DIRS"
  read -r -a dts   <<<"$KERNEL_DTS"
  read -r -a frags <<<"$KERNEL_CONFIG_FRAGMENTS"
  for e in $KERNEL_FILES; do srcs+=("${e%%:*}"); done   # "<src>:<dst-in-tree>"
  in=(versions.env
      "KERNEL_SRCREV=$KERNEL_SRCREV" "KERNEL_TAG=$KERNEL_TAG"
      "KVER=$KVER" "KDEBVER=$KDEBVER" "BOARD_KERNEL_REV=$BOARD_KERNEL_REV"
      "${dirs[@]}" "${srcs[@]}" "${dts[@]}" "${frags[@]}"
      tools/build-kernel-deb.sh tools/lib.sh)
  inputs_hash "${in[@]}"
}

# kmod_hash <name>: descriptor, its source tree, the kernel stamp, the build recipe
kmod_hash() {
  inputs_hash "$BOARD_DIR/kmods/$1.conf" "$(conf_var "$BOARD_DIR/kmods/$1.conf" KMOD_SRC)" \
    "kernel=$(stamp_get kernel)" tools/build-kmods.sh tools/Dockerfile.kmod
}

# vendor_hash: blobs, rootfs/, btrfs overlay, prebuilt debs, package identity;
# the deb Depends on the exact kernel version, so KDEBVER is an input too
vendor_hash() {
  local -a fw=() extra=()
  read -r -a fw <<<"$FIRMWARE_FILES"
  local prebuilt_dir="${PREBUILT_DEBS_DIR:-}"
  local btrfs_dir="${BTRFS_ROOTFS_DIR:-}"
  [ -n "$prebuilt_dir" ] && extra+=("$prebuilt_dir")
  [ -n "$btrfs_dir" ] && extra+=("$btrfs_dir")
  # shellcheck disable=SC2153  # VENDOR_VER comes from boards/<board>/board.env
  inputs_hash "${fw[@]}" "$BOARD_DIR/rootfs" "${extra[@]}" \
    "rootfs_fs=$ROOTFS_FS" \
    "VENDOR_PKG=$VENDOR_PKG" "VENDOR_VER=$VENDOR_VER" "KDEBVER=$KDEBVER" \
    "PREBUILT_DEBS_DIR=$prebuilt_dir" \
    "BTRFS_ROOTFS_DIR=$btrfs_dir" \
    "BTRFS_PKG=${BTRFS_PKG:-}" "BTRFS_VER=${BTRFS_VER:-}" \
    "PREBUILT_DEBS_REQUIRE_KERNEL=${PREBUILT_DEBS_REQUIRE_KERNEL:-}" \
    tools/build-vendor-debs.sh
}

# source_hash: every board-owned source package tree and its build runner
source_hash() {
  inputs_hash "$BOARD_DIR/sources" tools/build-source-debs.sh
}

# rootfs_stamp_hash: recipe files + variant + apt mode, i.e. what a full debos run bakes in
rootfs_stamp_hash() {
  {
    printf 'variant=%s\n' "$VARIANT"
    printf 'debian_mode=%s\n' "$DEBIAN_MODE"
    printf 'rootfs_fs=%s\n' "$ROOTFS_FS"
    [ "$DEBIAN_MODE" = "pinned" ] && printf 'snapshot=%s\n' "$SNAPSHOT"
    sha256sum debian/recipes/*.yaml
  } | sha256sum | cut -d' ' -f1
}

# rootfs_full_reason: empty when stage 5 may reuse rootfs.tar, else why it may not
rootfs_full_reason() {
  if [ "${FORCE_ROOTFS:-0}" = "1" ]; then
    echo "FORCE_ROOTFS=1"
  elif [ ! -f "$OUT/rootfs.tar" ]; then
    echo "no $OUT/rootfs.tar yet"
  elif [ ! -f "$OUT/rootfs.stamp" ]; then
    echo "no rootfs.stamp (first build after this change)"
  elif [ "$(cat "$OUT/rootfs.stamp")" != "$(rootfs_stamp_hash)" ]; then
    echo "recipe/variant/apt mode/rootfs fs changed since the last full build"
  fi
}

# rootfs_pkgs_hash: the local repo index, the recipe stamp a full run would produce
# and the kernel stamp (a patch-only rebuild keeps KDEBVER, so Packages alone looks unchanged)
rootfs_pkgs_hash() {
  inputs_hash "$REPO/Packages" "kernel=$(stamp_get kernel)" \
    "rootfs_stamp=$(rootfs_stamp_hash)"
}

# rootfs_id: both tar producers write $OUT/rootfs.tar.id (hashing 5 GiB is pointless).
# A tar built before that file existed falls back to size+mtime.
rootfs_id() {
  if [ -s "$OUT/rootfs.tar.id" ]; then
    cat "$OUT/rootfs.tar.id"
  else
    stat -c '%s %Y' "$OUT/rootfs.tar" 2>/dev/null || true
  fi
}

# images_hash: the rootfs.tar identity (rootfs_id), UKI/flash inputs
images_hash() {
  inputs_hash "rootfs_tar=$(rootfs_id)" \
    tools/make-uki.sh tools/make-flash-image.sh "$BOARD_DIR/flash" "$BOARD_DIR/board.env" \
    "rootfs_fs=$ROOTFS_FS"
}

# vendor_deb: the deb repo_index publishes for $VENDOR_PKG, so the version scheme
# stays in build-vendor-debs.sh instead of being rebuilt here
vendor_deb() {
  local f
  [ -f "$REPO/Packages" ] || return 1
  f=$(awk -v p="$VENDOR_PKG" '
    /^Package:/ { cur = $2 }
    cur == p && /^Filename:/ { print $2 }
  ' "$REPO/Packages" | sort -V | tail -1)
  [ -n "$f" ] || return 1
  printf '%s\n' "$REPO/${f##*/}"
}

# kmod_deb <name>: the deb build-kmods.sh ships for it ($BOARD-kmod-<module>, one per conf)
kmod_deb() {
  local d
  for d in "$REPO/$BOARD-kmod-$1"_*_arm64.deb; do
    if [ -f "$d" ]; then
      printf '%s\n' "$d"
      return 0
    fi
  done
  return 1
}

# ---- STAMPS_ONLY=1: report every component and stop ---------------------
# No docker, no debos, no artifact needed: this is the input-tracking check.
if [ "${STAMPS_ONLY:-0}" = "1" ]; then
  echo
  echo "    component          hash                                                             stamp"
  while IFS= read -r name; do
    case "$name" in
      kernel)      h=$(kernel_hash) ;;
      kmod-*)      h=$(kmod_hash "${name#kmod-}") ;;
      vendor)      h=$(vendor_hash) ;;
      source-debs) h=$(source_hash) ;;
      rootfs-pkgs) h=$(rootfs_pkgs_hash) ;;
      images)      h=$(images_hash) ;;
      *)           continue ;;
    esac
    if stamp_fresh "$name" "$h"; then state=fresh; else state=stale; fi
    printf '    %-18s %-64s %s\n' "$name" "$h" "$state"
  done < <(
    printf 'kernel\n'
    mapfile -t _k < <(kmod_names)
    for _n in "${_k[@]}"; do printf 'kmod-%s\n' "$_n"; done
    printf 'vendor\nsource-debs\nrootfs-pkgs\nimages\n'
  )
  # Stage 5 has its own decision (full debos vs incremental); report it, because
  # the rootfs-pkgs hash alone cannot say which path a real run takes.
  echo
  printf '    rootfs stamp: computed=%s recorded=%s\n' \
    "$(rootfs_stamp_hash)" "$(cat "$OUT/rootfs.stamp" 2>/dev/null || echo none)"
  FULL_REASON="$(rootfs_full_reason)"
  if [ -n "$FULL_REASON" ]; then
    printf '    stage 5: full debos run (%s)\n' "$FULL_REASON"
  elif stamp_fresh rootfs-pkgs "$(rootfs_pkgs_hash)"; then
    printf '    stage 5: rootfs packages unchanged, skipped\n'
  else
    printf '    stage 5: incremental local-repo update of rootfs.tar\n'
  fi
  exit 0
fi

# ---- 1/7 kernel deb -----------------------------------------------------
# Runs only when a kernel input changed (or a deb is missing): a kernel build is
# the long step. FORCE_KERNEL=1 rebuilds anyway.
say "1/7 kernel deb ($KDEBVER)"
IMG_DEB="$REPO/linux-image-${KVER}_${KDEBVER}_arm64.deb"
HDR_DEB="$REPO/linux-headers-${KVER}_${KDEBVER}_arm64.deb"
KERNEL_H=$(kernel_hash)
if [ "${FORCE_KERNEL:-0}" != "1" ] && stamp_fresh kernel "$KERNEL_H" \
   && [ -f "$IMG_DEB" ] && [ -f "$HDR_DEB" ] \
   && [ -s "$OUT/kernel/obj/Module.symvers" ]; then
  say "     kernel unchanged, skipped"
else
  say "     building (inputs changed or an artifact is missing)"
  "$HERE/tools/build-kernel-deb.sh" "$BOARD"
  stamp_write kernel "$KERNEL_H"
fi

# ---- 2/7 out-of-tree driver debs ---------------------------------------
say "2/7 out-of-tree driver debs"
mapfile -t KMODS < <(kmod_names)
if [ "${#KMODS[@]}" -eq 0 ]; then
  say "     no out-of-tree drivers in $BOARD_DIR/kmods"
fi
STALE=()
STALE_H=()
for name in "${KMODS[@]}"; do
  h=$(kmod_hash "$name")
  if stamp_fresh "kmod-$name" "$h" && kmod_deb "$name" >/dev/null; then
    say "     $name unchanged, skipped"
  else
    say "     $name needs a rebuild (inputs changed)"
    STALE+=("$name")
    STALE_H+=("$h")
  fi
done
if [ "${#STALE[@]}" -gt 0 ]; then
  "$HERE/tools/build-kmods.sh" "$BOARD" "${STALE[@]}"
  # Record the hash computed before the build, never one recomputed after it.
  for i in "${!STALE[@]}"; do
    stamp_write "kmod-${STALE[i]}" "${STALE_H[i]}"
  done
fi

# ---- 3/7 vendor deb ----------------------------------------------------
say "3/7 vendor deb ($VENDOR_PKG $VENDOR_VER)"
VENDOR_DEB="$(vendor_deb || true)"
VENDOR_H=$(vendor_hash)
if stamp_fresh vendor "$VENDOR_H" && [ -n "$VENDOR_DEB" ] && [ -f "$VENDOR_DEB" ]; then
  say "     vendor unchanged, skipped"
else
  say "     building (inputs changed or the deb is missing)"
  "$HERE/tools/build-vendor-debs.sh" "$BOARD"
  stamp_write vendor "$VENDOR_H"
fi

# ---- 4/7 board source debs ----------------------------------------------
say "4/7 board source debs"
SOURCE_H=$(source_hash)
if stamp_fresh source-debs "$SOURCE_H"; then
  say "     source packages unchanged, skipped"
else
  if compgen -G "$BOARD_DIR/sources/*/build.sh" >/dev/null; then
    say "     building (inputs changed or a package is missing)"
    "$HERE/tools/build-source-debs.sh" "$BOARD"
  else
    say "     no source packages in $BOARD_DIR/sources"
  fi
  stamp_write source-debs "$SOURCE_H"
fi

# ---- 5/7 local apt repo ------------------------------------------------
say "5/7 indexing $REPO"
repo_index
[ -f "$REPO/Packages" ] || die "no $REPO/Packages"
awk -v p="linux-image-$KVER" -v v="$KDEBVER" '
  /^Package:/ { cur = $2 }
  cur == p && /^Version:/ && $2 == v { found = 1 }
  END { exit !found }
' "$REPO/Packages" || die "$REPO/Packages has no linux-image-$KVER at $KDEBVER"

# Everything in the repo (kernel, drivers, vendor files) installs through the
# recipe's aptlocalrepo, so hand the whole list to debos as kernelpackages.
KPKGS="$KVER_PKGS"
for p in $(repo_packages | tr ',' ' '); do
  # The btrfs-only package installs only on btrfs rootfs builds.
  if [ "$ROOTFS_FS" != "btrfs" ] && [ -n "${BTRFS_PKG:-}" ] && [ "$p" = "$BTRFS_PKG" ]; then
    continue
  fi
  case ",$KPKGS," in *",$p,"*) ;; *) KPKGS="$KPKGS,$p" ;; esac
done
say "     packages = $KPKGS"

# ---- 6/7 rootfs --------------------------------------------------------
say "6/7 Debian rootfs ($VARIANT)"
# Full debos run unless rootfs.tar carries this recipe's stamp; then only the
# local-repo debs are installed into it. FORCE_ROOTFS=1 forces the full run.
ROOTFS_STAMP="$(rootfs_stamp_hash)"
ROOTFS_FULL="$(rootfs_full_reason)"

echo "    stamp    = ${ROOTFS_STAMP:0:12}"
# Hash the inputs once, before either path builds; the stamp records that value.
RP_H="$(rootfs_pkgs_hash)"
if [ -n "$ROOTFS_FULL" ]; then
  echo "    full run = $ROOTFS_FULL"
  [ -d debian/qcom-deb-images/debos-recipes ] \
    || die "missing debian/qcom-deb-images/debos-recipes (run ./fetch-upstream.sh first)"
  # debos resolves overlay and recipe paths relative to the recipe directory, so
  # our recipes must sit next to the upstream overlays; re-stage on every run.
  for f in debian/recipes/*.yaml; do
    cp -f "$f" debian/qcom-deb-images/debos-recipes/
  done
  if [ "$USE_NATIVE" = "1" ]; then
    APTLOCALREPO="$REPO"
  else
    APTLOCALREPO="/recipes/$(realpath --relative-to="$HERE" "$REPO")"
  fi
  DEBOS_ARGS=(
    -t "suite:trixie"
    -t "variant:$VARIANT"
    -t "kernelpackages:$KPKGS"
    -t "aptlocalrepo:$APTLOCALREPO"
    -t "rootfsfs:$ROOTFS_FS"
  )
  # The recipe defaults to no snapshot (rolling); pinned mode rewrites the sources.
  if [ "$DEBIAN_MODE" = "pinned" ]; then
    DEBOS_ARGS+=(-t "snapshot:$SNAPSHOT")
  fi
  ART="$OUT" ./tools/run-debos.sh "${DEBOS_ARGS[@]}" \
    debian/qcom-deb-images/debos-recipes/rootfs.yaml
  # Stage 6 fingerprints the tar through this file, so every tar producer writes it.
  printf '%s\n' "$(date +%s.%N)-$$" | sha256sum | cut -d' ' -f1 >"$OUT/rootfs.tar.id"
  # Only a successful full run earns the stamp; a stale one would keep the
  # incremental path pointed at a tar the recipe never produced.
  printf '%s\n' "$ROOTFS_STAMP" >"$OUT/rootfs.stamp"
  # The tar now holds every local-repo package, so the incremental stamp matches.
  stamp_write rootfs-pkgs "$RP_H"
else
  if stamp_fresh rootfs-pkgs "$RP_H"; then
    say "     rootfs packages unchanged, skipped (reusing $OUT/rootfs.tar)"
  else
    say "     incremental = reusing $OUT/rootfs.tar, installing the changed debs"
    KPKGS="$KPKGS" VARIANT="$VARIANT" DEBIAN_MODE="$DEBIAN_MODE" \
      ./tools/update-rootfs.sh "$BOARD"
    stamp_write rootfs-pkgs "$RP_H"
  fi
fi

# ---- 7/7 UKI + flash assets --------------------------------------------
say "7/7 UKI and flash images"
IMAGES_H=$(images_hash)
if stamp_fresh images "$IMAGES_H" \
   && [ -f "$OUT/$UKI_NAME" ] && [ -f "$OUT/flash/efi.img" ] \
   && [ -f "$OUT/flash/system-small.img" ] && [ -f "$OUT/flash/rawprogram0.xml" ]; then
  say "     images unchanged, skipped"
else
  say "     building (rootfs or image inputs changed)"
  # The UKI needs vmlinuz, initrd, os-release and the board DTB from the kernel package.
  rm -rf "$OUT/rootfs-x"
  mkdir -p "$OUT/rootfs-x"
  tar -xf "$OUT/rootfs.tar" -C "$OUT/rootfs-x" \
      ./boot ./usr/lib/os-release "./usr/lib/linux-image-$KVER"
  ROOTFS="$OUT/rootfs-x" ./tools/make-uki.sh "$BOARD"
  ROOTFS_TAR="$OUT/rootfs.tar" UKI="$OUT/$UKI_NAME" WORK="$OUT/flash" \
    ./tools/make-flash-image.sh "$BOARD"
  stamp_write images "$IMAGES_H"
fi

say "all done"
ls -lh "$OUT/rootfs.tar" "$OUT/$UKI_NAME" "$OUT/flash/efi.img" "$OUT/flash/system-small.img"
echo
echo "flash (hold USB_BOOT while powering on to enter 9008, lsusb | grep 05c6:9008):"
echo "  cd $OUT/flash"
echo "  qdl -s $STORAGE_TYPE -i . $FIREHOSE rawprogram0.xml"
echo
echo "  first boot: the desktop wizard creates the first account (the image ships none)"
echo "  serial: before an account exists the serial port only shows boot logs"
