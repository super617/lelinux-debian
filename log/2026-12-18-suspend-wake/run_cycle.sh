#!/bin/bash
# One systemctl suspend cycle on ebaf82c6 with RTC fallback and wake evidence.
# usage: run_cycle.sh <tag> <fallback_seconds> [s2idle|deep]
set -u
TAG=${1:?tag}; SECS=${2:-15}; STATE=${3:-s2idle}
D=/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK/log/2026-12-18-suspend-wake
DEV=ebaf82c6
ash() { timeout 10 adb shell "$@"; }

if ! timeout 3 adb devices | grep -q "$DEV[[:space:]]*device"; then
  echo "adb device $DEV not ready"; exit 1
fi

# Discover the dynamic IRQ numbers for this boot.
IRQF=$(timeout 8 adb shell "awk '/dp_hs_phy_irq|dm_hs_phy_irq|xhci-hcd:usb1|pmic_pwrkey|pm8xxx_rtc_alarm/ {id=\$1; sub(/:.*/,\"\",id); printf \"%sirq == %s\", sep, id; sep=\" || \"}' /proc/interrupts")
echo "irq filter: $IRQF"

ash "echo 8 > /proc/sys/kernel/printk" >/dev/null
ash "echo $STATE > /sys/power/mem_sleep" >/dev/null
ash "TR=/sys/kernel/debug/tracing; echo 0 > \$TR/tracing_on; echo > \$TR/trace; echo 8192 > \$TR/buffer_size_kb; echo \"$IRQF\" > \$TR/events/irq/irq_handler_entry/filter; for e in power/suspend_resume power/wakeup_source_activate power/wakeup_source_deactivate irq/irq_handler_entry; do echo 1 > \$TR/events/\$e/enable; done; echo 1 > \$TR/tracing_on" >/dev/null
ash "TAG=$TAG; { echo MEM=\$(cat /sys/power/mem_sleep); echo WAKEUP_ATTRS; for p in /sys/bus/usb/devices/1-1.1/power/wakeup /sys/bus/usb/devices/1-1.2/power/wakeup /sys/bus/usb/devices/1-1/power/wakeup /sys/bus/usb/devices/usb1/power/wakeup /sys/devices/platform/soc@0/8c00000.usb/xhci-hcd.*.auto/power/wakeup /sys/devices/platform/soc@0/8c00000.usb/power/wakeup /sys/class/input/input1/device/power/wakeup; do for q in \$p; do printf '%s=' \"\$q\"; cat \"\$q\" 2>&1; done; done; echo ===WAKEUP_SRC===; cat /sys/kernel/debug/wakeup_sources; echo ===STATS===; for f in /sys/power/suspend_stats/*; do echo \"\$(basename \$f)=\$(cat \$f)\"; done; echo ===WAKEUP_COUNT===; cat /sys/power/wakeup_count; echo ===INTERRUPTS===; cat /proc/interrupts; echo ===DISPLAY===; for d in /sys/class/drm/card*-*; do [ -f \$d/status ] && echo \$d status=\$(cat \$d/status) enabled=\$(cat \$d/enabled 2>/dev/null) dpms=\$(cat \$d/dpms 2>/dev/null); done; echo ===DPUERR===; dmesg | grep -i -E 'dpu error|invalid DSPP|reserve hw' | tail -20; } > /tmp/cycle-before-$TAG.txt" >/dev/null
ash "rtcwake -m no -s $SECS >/tmp/rtcwake-setup-$TAG.txt 2>&1; echo alarm=\$(cat /sys/class/rtc/rtc0/wakealarm); date +%T" > "$D/cycle-$TAG-setup.txt"

timeout 8 adb shell 'systemctl suspend' > "$D/cycle-$TAG-suspend-cmd.txt" 2>&1 &
SPID=$!
GONE=0
for i in $(seq 1 8); do
  st=$(timeout 2 adb devices 2>/dev/null | awk -v d="$DEV" '$1==d{print $2}')
  if [ "$st" != "device" ]; then GONE=1; echo "adb disconnected at poll $i ($(date -u +%T))"; break; fi
  sleep 1
done
[ "$GONE" = 1 ] || echo "NOTE: adb never disconnected (suspend may have failed)"
BACK=0
for i in $(seq 1 $((SECS + 25))); do
  st=$(timeout 2 adb devices 2>/dev/null | awk -v d="$DEV" '$1==d{print $2}')
  if [ "$st" = "device" ]; then BACK=1; echo "adb back at poll $i ($(date -u +%T))"; break; fi
  sleep 1
done
wait $SPID 2>/dev/null
if [ "$BACK" != 1 ]; then echo "adb did NOT return"; fi

ash "TAG=$TAG; { echo ===WAKEUP_ATTRS===; for p in /sys/bus/usb/devices/1-1.1/power/wakeup /sys/bus/usb/devices/1-1.2/power/wakeup /sys/bus/usb/devices/1-1/power/wakeup /sys/bus/usb/devices/usb1/power/wakeup /sys/devices/platform/soc@0/8c00000.usb/xhci-hcd.*.auto/power/wakeup /sys/devices/platform/soc@0/8c00000.usb/power/wakeup; do for q in \$p; do printf '%s=' \"\$q\"; cat \"\$q\" 2>&1; done; done; echo ===WAKEUP_SRC===; cat /sys/kernel/debug/wakeup_sources; echo ===STATS===; for f in /sys/power/suspend_stats/*; do echo \"\$(basename \$f)=\$(cat \$f)\"; done; echo ===WAKEUP_COUNT===; cat /sys/power/wakeup_count; echo ===INTERRUPTS===; cat /proc/interrupts; echo ===DISPLAY===; for d in /sys/class/drm/card*-*; do [ -f \$d/status ] && echo \$d status=\$(cat \$d/status) enabled=\$(cat \$d/enabled 2>/dev/null) dpms=\$(cat \$d/dpms 2>/dev/null); done; echo ===DPUERR===; dmesg | grep -i -E 'dpu error|invalid DSPP|reserve hw' | tail -40; echo ===DMESG===; dmesg | grep -E 'PM: suspend|PM: resume|Restarting tasks' | tail -10; echo ===JOURNAL===; journalctl -b -o short-monotonic --no-pager | tail -140 | grep -E 'suspend|sleep|adbd|Suspend|resume|wake'; echo ===TRACE===; cat /sys/kernel/debug/tracing/trace; } > /tmp/cycle-after-$TAG.txt; cat /tmp/cycle-after-$TAG.txt" > "$D/cycle-$TAG-after.txt" 2>&1
ash "cat /tmp/cycle-before-$TAG.txt" > "$D/cycle-$TAG-before.txt" 2>&1
ash 'echo 0 > /sys/kernel/debug/tracing/tracing_on' >/dev/null 2>&1

python3 - "$TAG" "$D" <<'PY'
import re, sys
tag, D = sys.argv[1], sys.argv[2]
def parse(p):
    d={}
    try: lines=open(p,errors='ignore').read().splitlines()
    except: return d
    for ln in lines:
        m=re.match(r'\s*(\d+):\s+((?:\d+\s+)+)(.*)$', ln)
        if m:
            nums=[int(x) for x in m.group(2).split()]
            d[int(m.group(1))]=(sum(nums), m.group(3).strip())
    return d
b=parse(f'{D}/cycle-{tag}-before.txt'); a=parse(f'{D}/cycle-{tag}-after.txt')
print(f'== {tag} IRQ deltas (wake-relevant names) ==')
for k in sorted(set(a)&set(b)):
    if a[k][0]!=b[k][0] and any(x in a[k][1] for x in ('dp_hs_phy','dm_hs_phy','xhci-hcd','dwc3','pwrkey','rtc_alarm','arch_timer')):
        print(f'  irq {k}: +{a[k][0]-b[k][0]} {a[k][1]}')
print(f'== {tag} display/DPU after ==')
try:
    txt=open(f'{D}/cycle-{tag}-after.txt',errors='ignore').read()
    part=txt.split('===DISPLAY===')[1].split('===DPUERR===')[0]
    for ln in part.strip().splitlines(): print('  '+ln)
    dpu=txt.split('===DPUERR===')[1].split('===DMESG===')[0].strip().splitlines()
    btxt=open(f'{D}/cycle-{tag}-before.txt',errors='ignore').read()
    bdpu=btxt.split('===DPUERR===')[1].strip().splitlines() if '===DPUERR===' in btxt else []
    new=[ln for ln in dpu if ln not in bdpu]
    print(f'  new DPU errors: {len(new)}')
    for ln in new[-8:]: print('    '+ln)
except Exception as e: print('  display parse err',e)
print(f'== {tag} wakeup_source deltas ==')
def srcs(p):
    out={}
    try: txt=open(p,errors='ignore').read()
    except: return out
    part=txt.split('===WAKEUP_SRC===')[1].split('===STATS===')[0] if '===WAKEUP_SRC===' in txt else txt
    for ln in part.splitlines()[1:]:
        f=ln.split()
        if len(f)>=4: out[f[0]]=tuple(f[1:4])
    return out
bs=srcs(f'{D}/cycle-{tag}-before.txt'); as_=srcs(f'{D}/cycle-{tag}-after.txt')
for k in sorted(set(as_)&set(bs)):
    if as_[k][:2]!=bs[k][:2]: print(f'  {k}: active {bs[k][0]}->{as_[k][0]} event {bs[k][1]}->{as_[k][1]}')
print(f'== {tag} trace skeleton ==')
try:
    tr=open(f'{D}/cycle-{tag}-after.txt',errors='ignore').read().split('===TRACE===')[1]
    inres=False
    for ln in tr.splitlines():
        if 'suspend_resume: machine_suspend' in ln or 'suspend_resume: dpm_resume_noirq' in ln:
            print('  '+ln[:160])
        if 'suspend_resume: dpm_resume_noirq' in ln and 'begin' in ln: inres=True
        if 'suspend_resume: dpm_resume[' in ln and 'end' in ln: inres=False
        if inres and ('wakeup_source_activate' in ln or 'wakeup_source_deactivate' in ln or 'irq_handler_entry' in ln):
            print('  '+ln[:160])
except Exception as e: print('  trace err',e)
PY
