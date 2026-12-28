#!/bin/sh
# Factory-mode sleep/screen-off prevention for Quectel Pi H1 AT/ATCI.
# Modes: default apply, --screen-only, --loop, --restore.
set -u

STATE=/var/lib/quectel-atci-pre
FLAG=/var/persist/fct_done_flag
WAIT=5

log() { echo "atci_pre: $*"; }

gs() {
    _uid="$1"; _user="$2"; shift 2
    _bus="/run/user/$_uid/bus"
    [ -S "$_bus" ] || return 1
    runuser -u "$_user" -- env \
        XDG_RUNTIME_DIR="/run/user/$_uid" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=$_bus" \
        gsettings "$@" 2>/dev/null
}

apply_consoleblank() {
    _cb=/sys/module/kernel/parameters/consoleblank
    [ -w "$_cb" ] || return 0
    if [ ! -s "$STATE/consoleblank.orig" ]; then
        read -r _cur < "$_cb" 2>/dev/null || _cur=
        [ -n "$_cur" ] && echo "$_cur" > "$STATE/consoleblank.orig" 2>/dev/null
    fi
    { echo 0 > "$_cb"; } 2>/dev/null || true
}

apply_screen() {
    mkdir -p "$STATE"
    apply_consoleblank
    : >> "$STATE/gs-values"

    loginctl list-sessions --no-legend 2>/dev/null | sort -u > "$STATE/sessions.tmp" || :
    while read -r _sid _uid _user _rest; do
        [ -n "${_uid:-}" ] && [ -n "${_user:-}" ] || continue
        _bus="/run/user/$_uid/bus"
        [ -S "$_bus" ] || continue
        for _sk in \
            "org.gnome.desktop.session|idle-delay|uint32 0" \
            "org.gnome.desktop.screensaver|lock-enabled|false" \
            "org.gnome.desktop.screensaver|idle-activation-enabled|false" \
            "org.gnome.settings-daemon.plugins.power|sleep-inactive-ac-timeout|0" \
            "org.gnome.settings-daemon.plugins.power|sleep-inactive-battery-timeout|0"; do
            _schema="${_sk%%|*}"
            _rest1="${_sk#*|}"
            _key="${_rest1%%|*}"
            _val="${_rest1#*|}"
            _orig=$(gs "$_uid" "$_user" get "$_schema" "$_key") || continue
            [ -n "$_orig" ] || continue
            grep -q "^$_user|$_schema|$_key|" "$STATE/gs-values" 2>/dev/null || \
                printf '%s|%s|%s|%s\n' "$_user" "$_schema" "$_key" "$_orig" >> "$STATE/gs-values"
            gs "$_uid" "$_user" set "$_schema" "$_key" "$_val" || true
        done
    done < "$STATE/sessions.tmp"
    rm -f "$STATE/sessions.tmp"
}

apply_all() {
    mkdir -p "$STATE"
    _masked="$STATE/masked"
    for _t in sleep.target suspend.target hibernate.target hybrid-sleep.target; do
        if systemctl mask --runtime "$_t" >/dev/null 2>&1; then
            grep -qxF "$_t" "$_masked" 2>/dev/null || echo "$_t" >> "$_masked"
        else
            log "mask $_t skipped"
        fi
    done
    apply_screen
}

restore_all() {
    if [ -e "$STATE/masked" ]; then
        while read -r _t; do
            [ -n "$_t" ] && { systemctl unmask --runtime "$_t" >/dev/null 2>&1 || true; }
        done < "$STATE/masked"
    fi

    _cb=/sys/module/kernel/parameters/consoleblank
    if [ -s "$STATE/consoleblank.orig" ] && [ -w "$_cb" ]; then
        read -r _orig < "$STATE/consoleblank.orig"
        [ -n "$_orig" ] && { { echo "$_orig" > "$_cb"; } 2>/dev/null || true; }
    fi

    _pending=0
    if [ -s "$STATE/gs-values" ]; then
        _waited=0
        while [ "$_waited" -lt 30 ]; do
            _ready=0
            while IFS='|' read -r _user _schema _key _orig; do
                [ -n "${_user:-}" ] || continue
                _uid=$(id -u "$_user" 2>/dev/null) || continue
                if [ -S "/run/user/$_uid/bus" ]; then _ready=1; break; fi
            done < "$STATE/gs-values"
            [ "$_ready" -eq 1 ] && break
            [ "$_waited" -eq 0 ] && log "waiting up to 30s for user session bus"
            sleep 2
            _waited=$((_waited + 2))
        done
        _tmp="$STATE/gs-values.pending"
        : > "$_tmp"
        while IFS='|' read -r _user _schema _key _orig; do
            [ -n "${_user:-}" ] && [ -n "${_schema:-}" ] && [ -n "${_key:-}" ] || continue
            _uid=$(id -u "$_user" 2>/dev/null) || _uid=
            if [ -z "$_uid" ] || [ ! -S "/run/user/$_uid/bus" ]; then
                printf '%s|%s|%s|%s\n' "$_user" "$_schema" "$_key" "${_orig:-}" >> "$_tmp"
                _pending=$((_pending + 1))
                continue
            fi
            if [ -z "${_orig:-}" ]; then
                gs "$_uid" "$_user" reset "$_schema" "$_key" || {
                    printf '%s|%s|%s|%s\n' "$_user" "$_schema" "$_key" "" >> "$_tmp"
                    _pending=$((_pending + 1))
                }
            else
                gs "$_uid" "$_user" set "$_schema" "$_key" "$_orig" || {
                    printf '%s|%s|%s|%s\n' "$_user" "$_schema" "$_key" "$_orig" >> "$_tmp"
                    _pending=$((_pending + 1))
                }
            fi
        done < "$STATE/gs-values"
        if [ "$_pending" -gt 0 ]; then
            mv "$_tmp" "$STATE/gs-values"
        else
            rm -f "$_tmp"
        fi
    fi

    if [ "$_pending" -gt 0 ]; then
        rm -f "$STATE/masked" "$STATE/consoleblank.orig" "$STATE/sessions.tmp"
        log "restored partial; $_pending gsettings entries pending"
    else
        rm -rf "$STATE"
        log "restored"
    fi
}

case "${1:-}" in
    --screen-only)
        apply_screen
        ;;
    --loop)
        trap 'exit 0' TERM INT
        while [ ! -e "$FLAG" ]; do
            apply_screen
            sleep "$WAIT" &
            wait "$!" 2>/dev/null || true
        done
        ;;
    --restore)
        restore_all
        ;;
    "")
        apply_all
        ;;
    *)
        echo "usage: $0 [--screen-only|--loop|--restore]" >&2
        exit 2
        ;;
esac
exit 0
