#!/bin/sh
# Thermal fan control for the pwmfan hwmon device. Loops every 5 s.
set -u

# Temperature thresholds (millidegrees Celsius)
LOW_TEMP=40000
MID_TEMP=60000
HIGH_TEMP=75000

PWM_OFF=0
PWM_LOW=85
PWM_MID=170
PWM_HIGH=255

HWMON_DIR=""
find_hwmon() {
    HWMON_DIR=""
    for d in /sys/class/hwmon/hwmon*; do
        [ -f "$d/name" ] || continue
        if [ "$(cat "$d/name" 2>/dev/null)" = "pwmfan" ]; then
            HWMON_DIR="$d"
            return 0
        fi
    done
    return 1
}

fan_stop() {
    if find_hwmon; then
        [ -w "$HWMON_DIR/pwm1_enable" ] && echo 0 > "$HWMON_DIR/pwm1_enable" || true
        [ -w "$HWMON_DIR/pwm1" ] && echo 0 > "$HWMON_DIR/pwm1" || true
    fi
    logger -t fan_ctrl 'Fan stopped' 2>/dev/null || true
}

cpu_temp() {
    # CPU thermal zones differ in index across kernels; use the hottest
    # zone whose type contains "cpu", falling back to any readable zone.
    best=""
    found=""
    for z in /sys/class/thermal/thermal_zone*; do
        [ -r "$z/temp" ] || continue
        t=$(cat "$z/temp" 2>/dev/null) || continue
        case "$t" in ''|*[!0-9-]*) continue ;; esac
        ztype=$(cat "$z/type" 2>/dev/null || echo "")
        case "$ztype" in
            *cpu*|*CPU*)
                found=1
                if [ -z "$best" ] || [ "$t" -gt "$best" ]; then
                    best="$t"
                fi
                ;;
        esac
        if [ -z "${fallback:-}" ] || [ "$t" -gt "$fallback" ]; then
            fallback="$t"
        fi
    done
    if [ -n "$best" ]; then
        echo "$best"
    elif [ -n "${fallback:-}" ]; then
        echo "$fallback"
    else
        return 1
    fi
}

fan_once() {
    [ -w "${HWMON_DIR:-/nonexistent}/pwm1" ] || find_hwmon || return 0
    pwm="$HWMON_DIR/pwm1"
    enable="$HWMON_DIR/pwm1_enable"
    [ -w "$pwm" ] || return 0

    t=$(cpu_temp) || return 0
    if [ "$t" -lt "$LOW_TEMP" ]; then
        target=$PWM_OFF; desc="OFF"
    elif [ "$t" -lt "$MID_TEMP" ]; then
        target=$PWM_LOW; desc="LOW"
    elif [ "$t" -lt "$HIGH_TEMP" ]; then
        target=$PWM_MID; desc="MID"
    else
        target=$PWM_HIGH; desc="HIGH"
    fi

    last=$(cat "$pwm" 2>/dev/null || echo "")
    if [ "$target" != "$last" ]; then
        if [ -w "$enable" ]; then
            if [ "$target" -eq 0 ]; then
                echo 0 > "$enable"
            else
                echo 1 > "$enable"
            fi
        fi
        if [ "$target" -gt 0 ] && [ "${last:-0}" -eq 0 ]; then
            echo 255 > "$pwm"
            sleep 1
        fi
        echo "$target" > "$pwm"
        logger -t fan_ctrl "temp=$((t / 1000))C pwm=$target ($desc)" 2>/dev/null || true
    fi
}

case "${1:-}" in
    stop|--stop)
        fan_stop
        exit 0
        ;;
esac

trap 'exit 0' TERM INT
while :; do
    fan_once
    sleep 5 &
    wait $! 2>/dev/null || true
done
