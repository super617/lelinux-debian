# tools/lib.sh -- shared helpers, sourced by build-firmware.sh and tools/*.sh.
#
#   . "$SDK/tools/lib.sh"; sdk_init "$BOARD"
#
# After sdk_init the following are set (environment always wins):
#   SDK BOARD BOARD_DIR OUT REPO          paths (OUT=out/<board>, REPO=$OUT/local-repo)
#   ROOTFS_FS                             ext4|btrfs (config.env > built-in default btrfs)
#   board.env variables                   see boards/<board>/board.env
#   KERNEL_TAG KERNEL_SRCREV KERNEL_LOCALVERSION LINUX_VERSION KVER KDEBVER
#                                         derived from meta-qcom by kernel_pins

say()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

SDK="${SDK:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
KMOD_IMAGE="${KMOD_IMAGE:-qcs6490-kmod:4}"
DEBOS_IMAGE="${DEBOS_IMAGE:-debos-trixie:3}"

# kernel_pins: read the kernel that meta-qcom @ META_QCOM_TAG builds.
# Source of truth is recipes-kernel/linux/linux-qcom-next_git.bb, so a QLI bump
# is "change META_QCOM_TAG" and nothing else.
kernel_pins() {
    local bb="$SDK/le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb"
    [ -f "$bb" ] || die "missing $bb (run ./fetch-upstream.sh)"
    : "${KERNEL_SRCREV:=$(sed -n 's/^SRCREV ?= "\([0-9a-f]\{40\}\)"/\1/p' "$bb")}"
    : "${KERNEL_TAG:=$(sed -n 's/^# tag: *\(qcom-next-[^ ]*\)/\1/p' "$bb")}"
    : "${LINUX_VERSION:=$(sed -n 's/^LINUX_VERSION ?= "\([^"]*\)"/\1/p' "$bb")}"
    [ -n "$KERNEL_SRCREV" ] || die "no SRCREV in $bb"
    [ -n "$KERNEL_TAG" ]    || die "no '# tag:' line in $bb"
    [ -n "$LINUX_VERSION" ] || die "no LINUX_VERSION in $bb"
    # tag qcom-next-7.2-20260826 -> localversion -qcom-next-20260826, the
    # kernelrelease the QLI Debian packages use
    : "${KERNEL_LOCALVERSION:=-qcom-next-${KERNEL_TAG##*-}}"
    case "$LINUX_VERSION" in
        *.*.*) : "${KVER:=${LINUX_VERSION}${KERNEL_LOCALVERSION}}" ;;
        *)     : "${KVER:=${LINUX_VERSION}.0${KERNEL_LOCALVERSION}}" ;;
    esac
    : "${KDEBVER:=${KVER}-${BOARD_KERNEL_REV:?BOARD_KERNEL_REV unset in board.env}}"
    export KERNEL_SRCREV KERNEL_TAG LINUX_VERSION KERNEL_LOCALVERSION KVER KDEBVER
}

# sdk_init <board>: load versions.env + boards/<board>/board.env, derive pins
sdk_init() {
    BOARD="${1:-${BOARD:-}}"
    [ -n "$BOARD" ] || die "no board given; available: $(ls "$SDK/boards" | grep -v '^README' | tr '\n' ' ')"
    BOARD_DIR="$SDK/boards/$BOARD"
    [ -f "$BOARD_DIR/board.env" ] || die "unknown board '$BOARD' (no $BOARD_DIR/board.env)"
    [ -f "$SDK/versions.env" ] || die "missing $SDK/versions.env"
    # shellcheck source=../versions.env
    . "$SDK/versions.env"
    # Optional repo-wide defaults; missing file is ignored, environment wins.
    if [ -f "$SDK/config.env" ]; then
        # shellcheck disable=SC1091
        . "$SDK/config.env"
    fi
    # shellcheck disable=SC1090
    . "$BOARD_DIR/board.env"
    ROOTFS_FS="${ROOTFS_FS:-btrfs}"
    case "$ROOTFS_FS" in
        ext4|btrfs) ;;
        *) die "ROOTFS_FS must be ext4 or btrfs (got '$ROOTFS_FS')" ;;
    esac
    OUT="${OUT:-$SDK/out/$BOARD}"
    case "$OUT" in /*) ;; *) OUT="$SDK/$OUT" ;; esac
    REPO="${REPO:-$OUT/local-repo}"
    export SDK BOARD BOARD_DIR OUT REPO KMOD_IMAGE DEBOS_IMAGE ROOTFS_FS
    kernel_pins
}

# kmod_image: make sure the cross build container exists
kmod_image() {
    docker image inspect "$KMOD_IMAGE" >/dev/null 2>&1 && return 0
    say "building $KMOD_IMAGE (tools/Dockerfile.kmod)"
    docker build -q -f "$SDK/tools/Dockerfile.kmod" -t "$KMOD_IMAGE" "$SDK/tools" >/dev/null
}

# repo_put <deb>...: drop debs into $REPO, replacing older builds of the same package
repo_put() {
    mkdir -p "$REPO"
    local deb pkg
    for deb in "$@"; do
        pkg=$(dpkg-deb -f "$deb" Package)
        find "$REPO" -maxdepth 1 -name "${pkg}_*.deb" ! -samefile "$deb" -delete
        [ "$(dirname "$(realpath "$deb")")" = "$(realpath "$REPO")" ] || cp -f "$deb" "$REPO/"
    done
    repo_index
}

# repo_index: regenerate the flat-repo index; apt silently ignores a source without it
repo_index() {
    mkdir -p "$REPO"
    ( cd "$REPO" && dpkg-scanpackages --multiversion . /dev/null 2>/dev/null > Packages \
        && gzip -9kf Packages )
}

# repo_packages: comma list of every package name in $REPO (for debos kernelpackages)
repo_packages() {
    [ -f "$REPO/Packages" ] || return 0
    sed -n 's/^Package: //p' "$REPO/Packages" | sort -u | paste -sd, -
}

# inputs_hash <arg>...: one sha256 over files, directories (recursive) and literal strings.
# Paths are hashed relative to $SDK so the hash survives a moved checkout.
inputs_hash() {
    local a f
    for a in "$@"; do
        if [ -d "$a" ]; then
            # Editor junk (*.swp *~ *.orig *.rej .#*) is not a build input.
            find "$a" -type f ! -path '*/.git/*' ! -name '*.swp' ! -name '*~' \
                ! -name '*.orig' ! -name '*.rej' ! -name '.#*' -print0 | LC_ALL=C sort -z \
                | while IFS= read -r -d '' f; do
                    printf 'F %s %s\n' "${f#"$SDK"/}" "$(sha256sum <"$f" | cut -d' ' -f1)"
                done
        elif [ -f "$a" ]; then
            printf 'F %s %s\n' "${a#"$SDK"/}" "$(sha256sum <"$a" | cut -d' ' -f1)"
        else
            printf 'L %s\n' "$a"
        fi
    done | sha256sum | cut -d' ' -f1
}

# stamp_fresh <name> <hash>: true when out/<board>/stamps/<name> holds <hash> and
# FORCE_ALL!=1. stamp_write <name> <hash>: record it, only after a successful build.
stamp_fresh() {
    [ "${FORCE_ALL:-0}" != "1" ] || return 1
    [ -f "$OUT/stamps/$1" ] && [ "$(cat "$OUT/stamps/$1")" = "$2" ]
}
stamp_write() {
    mkdir -p "$OUT/stamps"
    printf '%s\n' "$2" >"$OUT/stamps/$1"
}
# stamp_get <name>: the recorded hash, empty if none (for chaining kernel -> kmods)
stamp_get() {
    cat "$OUT/stamps/$1" 2>/dev/null || true
}
