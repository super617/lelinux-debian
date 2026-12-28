#!/bin/sh
# Force the Type-C port into device role while the factory flag is absent.
set -u

FLAG=/var/persist/fct_done_flag
PARAM=/sys/module/typec_ucsi/parameters/fct_client
ROLE=/sys/class/usb_role/a600000.usb-role-switch/role

log() { echo "fct-usb-client: $*"; }

i=0
while ! grep -q " /var/persist " /proc/self/mounts; do
    i=$((i + 1))
    if [ "$i" -gt 30 ]; then
        log "/var/persist not mounted, keep default role"
        exit 0
    fi
    sleep 1
done

[ -e "$FLAG" ] && exit 0

if [ ! -e "$PARAM" ]; then
    log "kernel parameter $PARAM absent, skipping fct_client lock"
    exit 0
fi

if ! echo 1 > "$PARAM" 2>/dev/null; then
    log "WARN: failed to write $PARAM"
    exit 1
fi
log "fct_client=1"

if [ -e "$ROLE" ] && [ "$(cat "$ROLE" 2>/dev/null)" != "device" ]; then
    echo device > "$ROLE" 2>/dev/null || true
fi

while [ ! -e "$FLAG" ]; do
    sleep 2
done

if [ -e "$PARAM" ]; then
    echo 0 > "$PARAM" 2>/dev/null || true
fi
log "fct_done_flag appeared, released"
