#!/bin/bash
# E13 single deep keyboard-only cycle: ftrace + serial + 60s RTC fallback.
set -u
D=/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK/log/2026-12-18-suspend-wake
SER=$D/E11-serial.log
DEV=ebaf82c6
TAG=E13-deep-kbd
adb() { timeout 10 adb shell "$@"; }
if ! timeout 3 adb devices | grep -q "$DEV[[:space:]]*device"; then echo "no adb"; exit 1; fi
OFF=$(stat -c%s "$SER")

# 1) setup trace: function tracer on resume paths + power/irq events + printk 8
adb 'echo 8 > /proc/sys/kernel/printk' >/dev/null
adb "TR=/sys/kernel/debug/tracing; echo 0 > \$TR/tracing_on; echo > \$TR/trace; echo 8192 > \$TR/buffer_size_kb; echo > \$TR/set_ftrace_filter; echo 'qcom_dwc3_resume_irq usb_port_resume xhci_resume hub_resume' > \$TR/set_ftrace_filter; echo function > \$TR/current_tracer; IRQF=\$(awk '/PDC +12 +|PDC +13 +|xhci-hcd:usb1|pmic_pwrkey|pm8xxx_rtc_alarm/ {id=\$1; sub(/:.*/,\"\",id); printf \"%sirq == %s\", sep, id; sep=\" || \"}' /proc/interrupts); echo \"IRQF=\$IRQF\"; echo \"\$IRQF\" > \$TR/events/irq/irq_handler_entry/filter; for e in power/suspend_resume power/wakeup_source_activate power/wakeup_source_deactivate irq/irq_handler_entry; do echo 1 > \$TR/events/\$e/enable; done; echo 1 > \$TR/tracing_on; echo tracer=\$(cat \$TR/current_tracer); echo filter=\$(cat \$TR/events/irq/irq_handler_entry/filter)" > "$D/$TAG-setup.txt" 2>&1
cat "$D/$TAG-setup.txt"

# snapshot pre
adb "{ echo ===DATE===; date '+%F %T %z'; echo ===UPTIME===; uptime; echo ===MEM===; cat /sys/power/mem_sleep; echo ===DISPLAY===; for d in /sys/class/drm/card*-*; do [ -f \$d/status ] && echo \$d status=\$(cat \$d/status) enabled=\$(cat \$d/enabled 2>/dev/null) dpms=\$(cat \$d/dpms 2>/dev/null); done; echo ===WAKE_ATTRS===; for p in /sys/devices/platform/soc@0/8c00000.usb/power/wakeup /sys/devices/platform/soc@0/8c00000.usb/xhci-hcd.*.auto/power/wakeup /sys/bus/usb/devices/usb1/power/wakeup /sys/bus/usb/devices/1-1/power/wakeup /sys/bus/usb/devices/1-1.1/power/wakeup /sys/bus/usb/devices/1-1.2/power/wakeup; do for q in \$p; do printf '%s=' \"\$q\"; cat \"\$q\" 2>&1; done; done; echo ===INTERRUPTS===; cat /proc/interrupts; echo ===WAKEUP_SRC===; cat /sys/kernel/debug/wakeup_sources; echo ===UDC===; ls -l /sys/class/udc/; for r in /sys/class/usb_role/*/role; do echo \$r=\$(cat \$r 2>&1); done; echo ===ADBD===; systemctl is-active adbd; pgrep -a adbd | head -3; }" > "$D/$TAG-before.txt" 2>&1

# arm 60s RTC fallback
adb "rtcwake -m no -s 60; echo alarm=\$(cat /sys/class/rtc/rtc0/wakealarm); date +%T" > "$D/$TAG-rtc.txt" 2>&1
cat "$D/$TAG-rtc.txt"

# watcher: notify lead once serial shows PM entry AND adb dropped
( while :; do
    entry=0
    if tail -c +$((OFF+1)) "$SER" 2>/dev/null | grep -a -q "PM: suspend entry"; then entry=1; fi
    st=$(timeout 2 adb devices 2>/dev/null | awk -v d="$DEV" '$1==d{print $2}')
    if [ "$entry" = 1 ] && [ "$st" != "device" ]; then
      TS=$(date -u +%T)
      python3 - "$TS" <<'PY' >/dev/null 2>&1
import json, datetime, os, sys
p='/home/igni/.pi/agent/teams/01a281d4-f6d0-73b5-b507-68b6d541f1c8/mailboxes/team/inboxes/team-lead.json'
d=json.load(open(p)); ts=datetime.datetime.now(datetime.timezone.utc).isoformat().replace('+00:00','Z')
d.append({"from":"susp","text":"SUSPENDED NOW (E13 deep keyboard-only test): serial confirms PM: suspend entry and adb dropped at "+sys.argv[1]+" UTC. 60s RTC fallback armed; user press USB KEYBOARD key only.","timestamp":ts,"read":False})
tmp=p+'.tmp'; json.dump(d,open(tmp,'w')); os.replace(tmp,p)
PY
      echo "notify_sent at $(date -u +%T)" > "$D/$TAG-notify.txt"
      break
    fi
    sleep 0.1
  done ) >/dev/null 2>&1 &

# start suspend
( timeout 8 adb shell 'systemctl suspend' > "$D/$TAG-suspendcmd.txt" 2>&1 & )
ENTRY=0
for i in $(seq 1 120); do
  if tail -c +$((OFF+1)) "$SER" 2>/dev/null | grep -a -q "PM: suspend entry"; then ENTRY=1; echo "serial PM entry at $(date -u +%T) poll $i"; break; fi
  sleep 0.25
done
[ "$ENTRY" = 1 ] || echo "NO PM ENTRY on serial"
EXITSEEN=0
for i in $(seq 1 340); do
  if tail -c +$((OFF+1)) "$SER" 2>/dev/null | grep -a -q "PM: suspend exit"; then EXITSEEN=1; echo "serial PM exit at $(date -u +%T) poll $i"; break; fi
  sleep 0.25
done
if [ "$EXITSEEN" != 1 ]; then
  echo "FAIL: no PM suspend exit within ~85s; no recovery attempted"
  echo "FAIL_NO_EXIT" > "$D/$TAG-status.txt"
  exit 3
fi

# wait for adb return (hook should restart adbd)
BACK=0
for i in $(seq 1 60); do
  st=$(timeout 2 adb devices 2>/dev/null | awk -v d="$DEV" '$1==d{print $2}')
  if [ "$st" = "device" ]; then BACK=1; echo "adb back at $(date -u +%T) poll $i"; break; fi
  sleep 0.25
done
if [ "$BACK" = 1 ]; then
  adb "{ echo ===DATE===; date '+%F %T %z'; echo ===UPTIME===; uptime; echo ===MEM===; cat /sys/power/mem_sleep; echo ===DISPLAY===; for d in /sys/class/drm/card*-*; do [ -f \$d/status ] && echo \$d status=\$(cat \$d/status) enabled=\$(cat \$d/enabled 2>/dev/null) dpms=\$(cat \$d/dpms 2>/dev/null); done; echo ===INTERRUPTS===; cat /proc/interrupts; echo ===WAKEUP_SRC===; cat /sys/kernel/debug/wakeup_sources; echo ===UDC===; ls -l /sys/class/udc/; for r in /sys/class/usb_role/*/role; do echo \$r=\$(cat \$r 2>&1); done; echo ===ADBD===; systemctl is-active adbd; pgrep -a adbd | head -3; echo ===DMESG===; dmesg | grep -E 'PM: suspend|Restarting tasks|dpu error|invalid DSPP|reserve hw|ADBD_ACT_RETRY|udc a600000|g1|FunctionFS' | tail -120; echo ===TRACE===; cat /sys/kernel/debug/tracing/trace; }" > "$D/$TAG-after.txt" 2>&1
  adb 'cat /sys/kernel/debug/tracing/trace' > "$D/$TAG-trace.txt" 2>&1
  echo "PASS_ADB_BACK" > "$D/$TAG-status.txt"
else
  echo "FAIL: PM exit seen but adb did not return; capturing via serial BEFORE recovery"
  OFF2=$(stat -c%s "$SER")
  python3 - <<'PY' >/dev/null
import os, time
fd=os.open('/dev/ttyUSB0', os.O_WRONLY|os.O_NOCTTY)
for c in [ b'\n', b'echo ===E13_FAIL_STATE===; date "+%F %T %z"; uptime\n', b'echo ===UDC===; ls -l /sys/class/udc/; for r in /sys/class/usb_role/*/role; do echo $r=$(cat $r 2>&1); done\n', b'echo ===G1===; echo UDC=$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>&1); ls -l /dev/usb-ffs/adb/ep0 2>&1\n', b'echo ===ADBD===; systemctl status adbd --no-pager -l | tail -40; pgrep -a adbd\n', b'echo ===DMESG===; dmesg | tail -120\n', b'echo ===TRACE===; tail -500 /sys/kernel/debug/tracing/trace\n', b'echo ===E13_FAIL_END===\n']:
    os.write(fd,c); time.sleep(0.35)
os.close(fd)
PY
  sleep 2
  tail -c +$((OFF2+1)) "$SER" > "$D/$TAG-serial-fail-state.txt" 2>&1
  echo "FAIL_ADBD" > "$D/$TAG-status.txt"
fi
