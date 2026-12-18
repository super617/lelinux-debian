#!/bin/bash
# Arm A RTC-only diagnostic cycle: systemctl suspend + 20 s RTC fallback, current hook.
# usage: armA_cycle.sh <tag>
set -u
TAG=${1:?tag}
D=/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK/log/2026-12-18-suspend-wake
SER=$D/E11-serial.log
DEV=ebaf82c6
adb() { timeout 10 adb shell "$@"; }
if ! timeout 3 adb devices | grep -q "$DEV[[:space:]]*device"; then echo "no adb before cycle"; exit 1; fi

# Baseline snapshot
adb "{ echo ===DATE===; date '+%F %T %z'; echo ===UPTIME===; uptime; echo ===UDC===; ls -l /sys/class/udc/; for r in /sys/class/usb_role/*/role; do echo \$r=\$(cat \$r 2>/dev/null); done; echo ===G1===; echo UDC=\$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>&1); ls -l /dev/usb-ffs/adb/ep0 2>&1; echo ===ADBD===; systemctl is-active adbd; pgrep -a adbd; echo ===WAKEALARM===; echo current=\$(cat /sys/class/rtc/rtc0/wakealarm); }" > "$D/E11-armA-$TAG-before.txt" 2>&1
OFF=$(stat -c%s "$SER")

# arm 20 s RTC fallback and start suspend
adb "rtcwake -m no -s 20 >/tmp/rtcwake-$TAG.txt 2>&1; echo alarm=\$(cat /sys/class/rtc/rtc0/wakealarm); date +%T" > "$D/E11-armA-$TAG-rtc.txt" 2>&1
( timeout 8 adb shell 'systemctl suspend' > "$D/E11-armA-$TAG-suspendcmd.txt" 2>&1 & )
ENTRY=0
for i in $(seq 1 80); do
  if tail -c +$((OFF+1)) "$SER" 2>/dev/null | grep -a -q "PM: suspend entry"; then ENTRY=1; echo "entry at $(date -u +%T) poll $i"; break; fi
  sleep 0.25
done
if [ "$ENTRY" != 1 ]; then echo "FAIL: no PM entry seen on serial within 20s"; exit 2; fi
EXITSEEN=0
for i in $(seq 1 160); do
  if tail -c +$((OFF+1)) "$SER" 2>/dev/null | grep -a -q "PM: suspend exit"; then EXITSEEN=1; echo "exit at $(date -u +%T) poll $i"; break; fi
  sleep 0.25
done
if [ "$EXITSEEN" != 1 ]; then
  echo "FAIL: no PM suspend exit within 40s after entry; no recovery attempted"
  exit 3
fi
# wait for adb to come back (hook restarts adbd)
BACK=0
for i in $(seq 1 60); do
  st=$(timeout 2 adb devices 2>/dev/null | awk -v d="$DEV" '$1==d{print $2}')
  if [ "$st" = "device" ]; then BACK=1; echo "adb back at $(date -u +%T) poll $i"; break; fi
  sleep 0.25
done
if [ "$BACK" = 1 ]; then
  adb "{ echo ===DATE===; date '+%F %T %z'; echo ===UPTIME===; uptime; echo ===UDC===; ls -l /sys/class/udc/; for r in /sys/class/usb_role/*/role; do echo \$r=\$(cat \$r 2>/dev/null); done; echo ===G1===; echo UDC=\$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>&1); ls -l /dev/usb-ffs/adb/ep0 2>&1; echo ===ADBD===; systemctl is-active adbd; pgrep -a adbd; echo ===DMESG===; dmesg | grep -E 'ADBD_ACT_RETRY|udc a600000|g1|FunctionFS|failed to start|a600000|ffs' | tail -120; echo ===TRACE===; tail -400 /sys/kernel/debug/tracing/trace; }" > "$D/E11-armA-$TAG-after.txt" 2>&1
  # also save trace separately and clear for next cycle
  adb 'cat /sys/kernel/debug/tracing/trace' > "$D/E11-armA-$TAG-trace.txt" 2>&1
  adb 'echo > /sys/kernel/debug/tracing/trace' >/dev/null 2>&1
  echo "CYCLE $TAG PASSED"
  exit 0
else
  echo "FAIL: adbd/adb did not return after PM suspend exit; capturing state via serial BEFORE recovery"
  OFF2=$(stat -c%s "$SER")
  python3 - <<'PY' >/dev/null
import os, time
fd=os.open('/dev/ttyUSB0', os.O_WRONLY|os.O_NOCTTY)
cmds = [
 b'\x03\n',
 b'echo ===ARM_A_FAIL_STATE===; date "+%F %T %z"; uptime\n',
 b'echo ===UDC===; ls -l /sys/class/udc/; for r in /sys/class/usb_role/*/role; do echo $r=$(cat $r 2>&1); done\n',
 b'echo ===G1===; echo UDC=$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>&1); ls -l /dev/usb-ffs/adb/ep0 2>&1\n',
 b'echo ===ADBD===; systemctl status adbd --no-pager -l | tail -40; pgrep -a adbd\n',
 b'echo ===DMESG===; dmesg | grep -E "udc a600000|g1|FunctionFS|failed to start|a600000|ffs" | tail -120\n',
 b'echo ===TRACE===; tail -500 /sys/kernel/debug/tracing/trace\n',
 b'echo ===ARM_A_FAIL_END===\n',
]
for c in cmds:
    os.write(fd, c)
    time.sleep(0.35)
os.close(fd)
PY
  sleep 2
  tail -c +$((OFF2+1)) "$SER" > "$D/E11-armA-$TAG-serial-fail-state.txt" 2>&1
  echo "serial fail state bytes=$(wc -c < "$D/E11-armA-$TAG-serial-fail-state.txt")"
  grep -a -E "ARM_A_FAIL_STATE|===UDC===|===G1===|===ADBD===|===DMESG===|===TRACE===|failed to start|ffs_bind|ffs_ep0w|gadget_bind|FunctionFS" "$D/E11-armA-$TAG-serial-fail-state.txt" | tail -120
  exit 4
fi
