#!/bin/sh
# Apply boot LED defaults; never fail when a LED node is absent or read-only.
LEDS="${LEDS_DIR:-/sys/class/leds}"

log() { logger -t quectel-led "$*" 2>/dev/null; echo "quectel-led: $*"; }

set_led() {
    color="$1"; trigger="$2"; bright="$3"
    dir="$LEDS/$color"
    if [ ! -d "$dir" ]; then
        log "skip $color: $dir missing"
        return 0
    fi
    if [ -w "$dir/trigger" ]; then
        printf '%s\n' "$trigger" > "$dir/trigger" 2>/dev/null || log "$color: trigger write failed"
    else
        log "skip $color trigger: not writable"
    fi
    if [ -w "$dir/brightness" ]; then
        printf '%s\n' "$bright" > "$dir/brightness" 2>/dev/null || log "$color: brightness write failed"
    else
        log "skip $color brightness: not writable"
    fi
}

set_led red   none      0
set_led green heartbeat 100
set_led blue  none      0
exit 0
