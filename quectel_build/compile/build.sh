#!/bin/bash
# Quectel-style build wrapper over this SDK. It only orchestrates the existing
# Debian pipeline (build-firmware.sh / tools/*), it never runs bitbake.
#
#   . quectel_build/compile/build.sh        # from the SDK root
#   buildconfig QSM565DWF v1.0 DEBIAN STD
#   buildall && buildpackage
#
# No `set -e`: this file is sourced, an error here must not kill the caller.

QSDK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
QSDK_CONFIG_DIR="$QSDK_ROOT/quectel_build/config"
QSDK_CONFIG_FILE="$QSDK_CONFIG_DIR/buildconfig.sh"
QSDK_CONFIG_HEADER="$QSDK_CONFIG_DIR/quectel-buildconfig-gen.h"

_q_info() { printf '\033[32;1m[INFO] %s\033[0m\n' "$*"; }
_q_warn() { printf '\033[33;1m[WARN] %s\033[0m\n' "$*"; }
_q_err()  { printf '\033[31;1m[ERROR] %s\033[0m\n' "$*" >&2; }

# _q_board_for_project <project>: the documented project -> board mapping.
# This is the only place in this wrapper that names a board.
_q_board_for_project() {
    case "$(printf '%s' "${1-}" | tr '[:upper:]' '[:lower:]')" in
        qsm565dwf|quectel-pi-h1) printf 'quectel-pi-h1' ;;
        *) return 1 ;;
    esac
}

# _q_cfg_get <KEY>: read one value out of the generated config, without
# polluting the caller's environment (sourced in a subshell).
_q_cfg_get() {
    local key="$1"
    [ -f "$QSDK_CONFIG_FILE" ] || return 1
    ( set +u; . "$QSDK_CONFIG_FILE" >/dev/null 2>&1; eval "printf '%s' \"\${$key:-}\"" )
}

_q_need_config() {
    if [ ! -f "$QSDK_CONFIG_FILE" ]; then
        _q_err "no build configuration ($QSDK_CONFIG_FILE)"
        _q_err "run 'buildconfig <ProjectName> <FirmwareVersion> [DEBIAN|LINUX|UBUNTU] [STD|DBG]' first"
        return 1
    fi
    return 0
}

_q_valid_version() {
    case "$1" in
        ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;;
    esac
    return 0
}

_q_cfg_line() { printf "%s='%s'\n" "$1" "$2"; }

# _q_rootfs_fs: resolve ROOTFS_FS (env > config.env > default) in a subshell.
_q_rootfs_fs() {
    (
        if [ -f "$QSDK_ROOT/config.env" ]; then
            . "$QSDK_ROOT/config.env"
        fi
        printf '%s' "${ROOTFS_FS:-btrfs}"
    )
}

# _q_out_dir <board>: artifact root for the configured OS dimension.
_q_out_dir() {
    local board="$1" os_dim
    os_dim=$(_q_cfg_get QUECTEL_OS_DIM)
    if [ "$os_dim" = "UBUNTU" ]; then
        printf '%s/out/%s-ubuntu26.04' "$QSDK_ROOT" "$board"
    else
        printf '%s/out/%s' "$QSDK_ROOT" "$board"
    fi
}

# _q_pkg_dir <version>: packaged output dir for the configured OS dimension.
_q_pkg_dir() {
    local version="$1" os_dim
    os_dim=$(_q_cfg_get QUECTEL_OS_DIM)
    if [ "$os_dim" = "UBUNTU" ]; then
        printf '%s/quectel_build/%s-ubuntu26.04' "$QSDK_ROOT" "$version"
    else
        printf '%s/quectel_build/%s' "$QSDK_ROOT" "$version"
    fi
}

buildconfig()
{
    local project="${1-}" version="${2-}" os_dim="${3-}" build_type="${4-}" fifth="${5-}"
    local board commit now

    if [ -z "$project" ] || [ -z "$version" ]; then
        _q_err "buildconfig: missing arguments"
        echo "usage: buildconfig <ProjectName> <FirmwareVersion> [DEBIAN|LINUX|UBUNTU] [STD|DBG]" >&2
        echo "   eg: buildconfig QSM565DWF v1.0.0 DEBIAN STD" >&2
        return 1
    fi
    if [ -n "$fifth" ]; then
        _q_err "buildconfig: '[SEC]' is not supported by this SDK"
        _q_err "this wrapper builds Debian and Ubuntu rootfs images and never rebuilds the signed boot chain"
        echo "usage: buildconfig <ProjectName> <FirmwareVersion> [DEBIAN|LINUX|UBUNTU] [STD|DBG]" >&2
        return 1
    fi

    if ! board=$(_q_board_for_project "$project"); then
        _q_err "buildconfig: unknown project '$project'"
        _q_err "known projects: QSM565DWF (board quectel-pi-h1), quectel-pi-h1"
        return 1
    fi
    if [ ! -f "$QSDK_ROOT/boards/$board/board.env" ]; then
        _q_err "buildconfig: boards/$board/board.env is missing"
        return 1
    fi
    if ! _q_valid_version "$version"; then
        _q_err "buildconfig: firmware version '$version' must match [A-Za-z0-9._-]"
        return 1
    fi

    # OS dimension: DEBIAN is default, UBUNTU is the independent 26.04 rootfs path,
    # LINUX stays a legacy alias for DEBIAN.
    os_dim="$(printf '%s' "${os_dim:-DEBIAN}" | tr '[:lower:]' '[:upper:]')"
    case "$os_dim" in
        DEBIAN)
            ;;
        LINUX)
            _q_warn "LINUX is a legacy alias: this SDK builds Debian images only, recording DEBIAN"
            os_dim="DEBIAN"
            ;;
        UBUNTU)
            ;;
        SEC)
            _q_err "buildconfig: SEC/SECBOOT is not supported by this SDK"
            _q_err "the signed boot chain (xbl/uefi/tz/devcfg) is never rebuilt or reflashed here"
            return 1
            ;;
        *)
            _q_err "buildconfig: unknown OS dimension '$os_dim' (use DEBIAN, UBUNTU, or LINUX as legacy alias)"
            return 1
            ;;
    esac

    build_type="$(printf '%s' "${build_type:-STD}" | tr '[:lower:]' '[:upper:]')"
    case "$build_type" in
        STD|DBG)
            ;;
        DEBUG)
            _q_warn "DEBUG is an alias of DBG"
            build_type="DBG"
            ;;
        *)
            _q_err "buildconfig: unknown build type '$build_type' (use STD or DBG)"
            return 1
            ;;
    esac

    commit=$(git -C "$QSDK_ROOT" rev-parse --short HEAD 2>/dev/null) || commit="unknown"
    now=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

    mkdir -p "$QSDK_CONFIG_DIR"
    {
        printf '# Generated by buildconfig (quectel_build/compile/build.sh).\n'
        printf '# Runtime state: do not commit.\n'
        _q_cfg_line QUECTEL_PROJECT_NAME "$project"
        _q_cfg_line QUECTEL_PROJECT_REV  "$version"
        _q_cfg_line QUECTEL_BOARD        "$board"
        _q_cfg_line QUECTEL_OS_DIM       "$os_dim"
        _q_cfg_line QUECTEL_BUILD_TYPE   "$build_type"
        _q_cfg_line QUECTEL_GIT_COMMIT   "$commit"
        _q_cfg_line QUECTEL_BUILD_TIME   "$now"
    } > "$QSDK_CONFIG_FILE"

    {
        printf '/* Generated by buildconfig (quectel_build/compile/build.sh).\n'
        printf ' * Runtime state: do not commit. */\n'
        printf '#ifndef QUECTEL_BUILDCONFIG_GEN_H\n'
        printf '#define QUECTEL_BUILDCONFIG_GEN_H\n\n'
        printf '#define QUECTEL_PROJECT_NAME "%s"\n' "$project"
        printf '#define QUECTEL_PROJECT_REV  "%s"\n' "$version"
        printf '#define QUECTEL_BOARD        "%s"\n' "$board"
        printf '#define QUECTEL_OS_DIM       "%s"\n' "$os_dim"
        printf '#define QUECTEL_BUILD_TYPE   "%s"\n' "$build_type"
        printf '#define QUECTEL_GIT_COMMIT   "%s"\n' "$commit"
        printf '#define QUECTEL_BUILD_TIME   "%s"\n' "$now"
        printf '\n#endif /* QUECTEL_BUILDCONFIG_GEN_H */\n'
    } > "$QSDK_CONFIG_HEADER"

    buildenv
    _q_info "buildconfig written: $QSDK_CONFIG_FILE"
    return 0
}

buildenv()
{
    local os_dim board os_label out_dir rootfs_fs
    if [ ! -f "$QSDK_CONFIG_FILE" ]; then
        _q_err "no build configuration ($QSDK_CONFIG_FILE)"
        _q_err "run 'buildconfig <ProjectName> <FirmwareVersion> [DEBIAN|LINUX|UBUNTU] [STD|DBG]'"
        return 1
    fi
    os_dim=$(_q_cfg_get QUECTEL_OS_DIM)
    board=$(_q_cfg_get QUECTEL_BOARD)
    rootfs_fs=$(_q_rootfs_fs)
    if [ "$os_dim" = "UBUNTU" ]; then
        os_label="Ubuntu 26.04 resolute arm64 rootfs"
        out_dir="$QSDK_ROOT/out/${board}-ubuntu26.04"
    else
        os_label="Debian rootfs; LINUX is a legacy alias"
        out_dir="$QSDK_ROOT/out/$board"
    fi
    _q_info "if you want to change these values, run 'buildconfig' again"
    printf '    config        = %s\n' "$QSDK_CONFIG_FILE"
    printf '    project       = %s\n' "$(_q_cfg_get QUECTEL_PROJECT_NAME)"
    printf '    version       = %s\n' "$(_q_cfg_get QUECTEL_PROJECT_REV)"
    printf '    board         = %s\n' "$board"
    printf '    os            = %s (%s)\n' "$os_dim" "$os_label"
    printf '    build type    = %s\n' "$(_q_cfg_get QUECTEL_BUILD_TYPE)"
    printf '    git commit    = %s\n' "$(_q_cfg_get QUECTEL_GIT_COMMIT)"
    printf '    build time    = %s (UTC)\n' "$(_q_cfg_get QUECTEL_BUILD_TIME)"
    printf '    rootfs fs     = %s\n' "$rootfs_fs"
    printf '    out dir       = %s\n' "$out_dir"
    return 0
}

buildall()
{
    local board variant rc os_dim rootfs_fs
    _q_need_config || return 1

    board=$(_q_cfg_get QUECTEL_BOARD)
    os_dim=$(_q_cfg_get QUECTEL_OS_DIM)
    if [ -z "$board" ] || [ ! -d "$QSDK_ROOT/boards/$board" ]; then
        _q_err "buildall: board '$board' has no boards/$board directory"
        return 1
    fi
    if [ ! -f "$QSDK_ROOT/boards/$board/board.env" ]; then
        _q_err "buildall: boards/$board/board.env is missing"
        return 1
    fi

    variant="${VARIANT:-gnome}"
    export VARIANT="$variant"
    rootfs_fs=$(_q_rootfs_fs)
    case "$rootfs_fs" in
        ext4|btrfs) ;;
        *) _q_err "buildall: ROOTFS_FS must be ext4 or btrfs (got '$rootfs_fs')"; return 1 ;;
    esac
    export ROOTFS_FS="$rootfs_fs"

    _q_info "buildall: project=$(_q_cfg_get QUECTEL_PROJECT_NAME) version=$(_q_cfg_get QUECTEL_PROJECT_REV)"
    _q_info "buildall: board=$board variant=$VARIANT rootfs_fs=$ROOTFS_FS stamps_only=${STAMPS_ONLY:-0}"
    if [ "$os_dim" = "UBUNTU" ]; then
        ( cd "$QSDK_ROOT" && ./build-firmware-ubuntu.sh "$board" )
        rc=$?
        if [ "$rc" -ne 0 ]; then
            _q_err "buildall: build-firmware-ubuntu.sh failed (rc=$rc)"
            return "$rc"
        fi
        _q_info "buildall: done, artifacts in $QSDK_ROOT/out/$board-ubuntu26.04/"
        return 0
    fi
    ( cd "$QSDK_ROOT" && ./build-firmware.sh "$board" )
    rc=$?
    if [ "$rc" -ne 0 ]; then
        _q_err "buildall: build-firmware.sh failed (rc=$rc)"
        return "$rc"
    fi
    _q_info "buildall: done, artifacts in $QSDK_ROOT/out/$board/"
    return 0
}

buildkernel()
{
    local board rc
    _q_need_config || return 1
    board=$(_q_cfg_get QUECTEL_BOARD)
    if [ -z "$board" ] || [ ! -f "$QSDK_ROOT/boards/$board/board.env" ]; then
        _q_err "buildkernel: boards/$board/board.env is missing"
        return 1
    fi
    _q_info "buildkernel: $board (tools/build-kernel-deb.sh)"
    ( cd "$QSDK_ROOT" && ./tools/build-kernel-deb.sh "$board" )
    rc=$?
    [ "$rc" -ne 0 ] && _q_err "buildkernel: build-kernel-deb.sh failed (rc=$rc)"
    return "$rc"
}

# Kernel release of the last build, for build-info.txt. Never trusts a guess:
# falls back to "unknown (not built yet)" instead of inventing a version.
_q_kernel_release() {
    local board="$1" f out_dir
    out_dir=$(_q_out_dir "$board")
    if [ -s "$out_dir/kernel/kernelrelease.txt" ]; then
        head -1 "$out_dir/kernel/kernelrelease.txt"
        return 0
    fi
    for f in "$out_dir"/local-repo/linux-image-*_arm64.deb; do
        [ -e "$f" ] || continue
        f="$(basename "$f")"
        printf '%s\n' "${f#linux-image-}"
        return 0
    done
    printf 'unknown (kernel not built yet)\n'
}

buildpackage()
{
    local board version src dst out_dir file firehose pkgtime kernel
    _q_need_config || return 1
    board=$(_q_cfg_get QUECTEL_BOARD)
    version=$(_q_cfg_get QUECTEL_PROJECT_REV)
    out_dir=$(_q_out_dir "$board")
    src="$out_dir/flash"

    if [ -z "$version" ]; then
        _q_err "buildpackage: firmware version missing from $QSDK_CONFIG_FILE"
        return 1
    fi
    if [ ! -d "$src" ]; then
        _q_err "buildpackage: no flash assets in $src"
        _q_err "run 'buildall' first (it ends with tools/make-flash-image.sh)"
        return 1
    fi
    for file in efi.img system-small.img rawprogram0.xml patch0.xml; do
        if [ ! -f "$src/$file" ]; then
            _q_err "buildpackage: $src/$file is missing, the flash set is incomplete"
            _q_err "re-run 'buildall' (or tools/make-flash-image.sh $board)"
            return 1
        fi
    done

    dst=$(_q_pkg_dir "$version")
    mkdir -p "$dst" || return 1

    for file in efi.img system-small.img rawprogram0.xml patch0.xml; do
        cp -f "$src/$file" "$dst/$file" || return 1
    done
    for file in "$src"/rawprogram*.xml; do
        [ -f "$file" ] || continue
        cp -f "$file" "$dst/$(basename "$file")" || return 1
    done

    firehose=""
    for file in "$src"/prog_firehose*.elf; do
        [ -f "$file" ] || continue
        cp -f "$file" "$dst/$(basename "$file")" || return 1
        [ -n "$firehose" ] || firehose="$(basename "$file")"
    done
    if [ -z "$firehose" ]; then
        _q_warn "no prog_firehose*.elf in $src: the package is incomplete for flashing"
        _q_warn "place the vendor programmer there (see skills/flash/SKILL.md) and re-run"
    fi

    # The 5G rootfs.tar is not part of the flash set; opt in explicitly.
    if [ "${WITH_ROOTFS:-0}" = "1" ] && [ -f "$out_dir/rootfs.tar" ]; then
        _q_info "buildpackage: WITH_ROOTFS=1, copying rootfs.tar"
        cp -f "$out_dir/rootfs.tar" "$dst/rootfs.tar" || return 1
    fi

    pkgtime=$(_q_cfg_get QUECTEL_BUILD_TIME)
    kernel=$(_q_kernel_release "$board")
    {
        printf 'project      = %s\n' "$(_q_cfg_get QUECTEL_PROJECT_NAME)"
        printf 'version      = %s\n' "$version"
        printf 'board        = %s\n' "$board"
        printf 'kernel       = %s\n' "$kernel"
        printf 'os           = %s\n' "$(_q_cfg_get QUECTEL_OS_DIM)"
        printf 'build type   = %s\n' "$(_q_cfg_get QUECTEL_BUILD_TYPE)"
        printf 'git commit   = %s\n' "$(_q_cfg_get QUECTEL_GIT_COMMIT)"
        printf 'build time   = %s\n' "$pkgtime"
        printf 'packaged at  = %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        printf 'firehose     = %s\n' "${firehose:-missing}"
        printf '\nversion is a packaging label only; the kernel and vendor revisions\n'
        printf 'come from versions.env and boards/%s/board.env.\n' "$board"
    } > "$dst/build-info.txt" || return 1

    _q_info "buildpackage: $dst"
    ls -lh "$dst"
    echo
    echo "flash (board in EDL, serial is the one you intend to write):"
    echo "  cd $dst"
    echo "  sudo qdl -s ufs -i . -S <serial> ${firehose:-prog_firehose_*.elf} rawprogram0.xml"
    echo "or use the guarded wrapper:"
    echo "  flash <serial> $dst"
    echo
    echo "rootfs.tar was not copied (only efi/system are flashed); WITH_ROOTFS=1 to include it."
    return 0
}

# flash <serial> [packaged-dir]: guarded qdl wrapper.
# An explicit serial is mandatory: two boards can be attached at once, and
# flashing the wrong one is not recoverable in this SDK.
flash()
{
    local serial="${1-}" dir="${2-}" firehose qdl_cmd=(qdl)
    if [ -z "$serial" ]; then
        _q_err "flash: an explicit serial number is required, no auto-detection"
        echo "usage: flash <serial> [packaged-dir]" >&2
        echo "   eg: flash 0AA94EFD" >&2
        echo "   list attached EDL boards with: qdl list" >&2
        return 1
    fi
    case "$(printf '%s' "$serial" | tr '[:upper:]' '[:lower:]')" in
        *ebaf82c6*)
            _q_err "flash: refusing serial $serial (known-bad unit, bricked by an earlier flash)"
            return 1
            ;;
    esac
    if ! command -v qdl >/dev/null 2>&1; then
        _q_err "flash: qdl not found in PATH"
        _q_err "build and install it once with: ./tools/get-qdl.sh"
        return 1
    fi
    if [ -z "$dir" ]; then
        _q_need_config || return 1
        dir=$(_q_pkg_dir "$(_q_cfg_get QUECTEL_PROJECT_REV)")
    fi
    if [ ! -d "$dir" ]; then
        _q_err "flash: no packaged directory $dir"
        _q_err "run 'buildpackage' first, or pass the directory explicitly"
        return 1
    fi
    if [ ! -f "$dir/rawprogram0.xml" ]; then
        _q_err "flash: $dir/rawprogram0.xml is missing"
        return 1
    fi
    firehose=""
    for f in "$dir"/prog_firehose*.elf; do
        [ -f "$f" ] || continue
        firehose="$(basename "$f")"
        break
    done
    if [ -z "$firehose" ]; then
        _q_err "flash: no prog_firehose*.elf in $dir (qdl needs the vendor programmer)"
        return 1
    fi
    if [ ! -f "$dir/efi.img" ] || [ ! -f "$dir/system-small.img" ]; then
        _q_err "flash: efi.img / system-small.img missing in $dir"
        return 1
    fi
    if [ "$(id -u)" -ne 0 ]; then
        if command -v sudo >/dev/null 2>&1; then
            qdl_cmd=(sudo qdl)
        else
            _q_err "flash: qdl needs root for raw USB access, and sudo is not installed"
            return 1
        fi
    fi

    _q_info "flash: dir=$dir serial=$serial storage=${QDL_STORAGE:-ufs}"
    echo "  ${qdl_cmd[*]} -s ${QDL_STORAGE:-ufs} -i . -S $serial $firehose rawprogram0.xml"
    ( cd "$dir" && "${qdl_cmd[@]}" -s "${QDL_STORAGE:-ufs}" -i . -S "$serial" \
        "$firehose" rawprogram0.xml )
    local rc=$?
    if [ "$rc" -ne 0 ]; then
        _q_err "flash: qdl failed (rc=$rc)"
        return "$rc"
    fi
    _q_info "flash: done, only efi and system were written"
    return 0
}

help()
{
    cat <<'EOF'
Quectel-style wrapper over this Debian/Ubuntu SDK (no bitbake, no Yocto).

  . quectel_build/compile/build.sh          source from the SDK root

  buildconfig <ProjectName> <FirmwareVersion> [DEBIAN|LINUX|UBUNTU] [STD|DBG]
        Write quectel_build/config/buildconfig.sh + quectel-buildconfig-gen.h.
        Projects: QSM565DWF, quectel-pi-h1 -> boards/quectel-pi-h1.
        DEBIAN (default) builds the Debian rootfs; LINUX is a legacy alias.
        UBUNTU builds the independent Ubuntu 26.04 arm64 rootfs path.
        SEC is rejected; the signed boot chain is never touched.

  buildenv
        Print the current configuration (project, version, board, os, build
        type, git commit, build time, output directory).

  buildall
        Run ./build-firmware.sh <board> (DEBIAN) or ./build-firmware-ubuntu.sh
        <board> (UBUNTU): kernel -> driver debs -> vendor deb -> local apt repo
        -> rootfs -> UKI -> flash images.
        VARIANT=gnome by default; the usual switches pass through:
          STAMPS_ONLY=1  only report input hashes, build nothing
          FORCE_KERNEL=1 FORCE_ROOTFS=1 FORCE_ALL=1 USE_NATIVE=1

  buildkernel
        ./tools/build-kernel-deb.sh <board> only (kernel deb, no rootfs).

  buildpackage
        Copy the flashable set (efi.img, system-small.img, rawprogram*.xml,
        prog_firehose*.elf) from out/<board>/flash/ (UBUNTU: out/<board>-ubuntu26.04/flash/)
        into quectel_build/<FirmwareVersion>/ (UBUNTU: suffix -ubuntu26.04)
        plus build-info.txt. rootfs.tar is not copied; WITH_ROOTFS=1 to include it.

  flash <serial> [packaged-dir]
        Guarded qdl wrapper. Explicit serial required; refuses the known-bad
        unit. Defaults to quectel_build/<FirmwareVersion>/.

  help
        This text.

Output: out/<board>/{local-repo,kernel,rootfs.tar,linux-<board>.efi,flash/}
        UBUNTU: out/<board>-ubuntu26.04/{rootfs,rootfs.tar,linux-<board>.efi,flash/}
Version is a packaging label: the kernel and vendor revisions stay in
versions.env and boards/<board>/board.env.
EOF
}
