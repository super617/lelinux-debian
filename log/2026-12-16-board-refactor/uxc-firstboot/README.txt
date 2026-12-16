UXC board (ebaf82c6) intermittent black screen -> boards/quectel-pi-h1/kernel/patches/0003

Symptom: "wait for EDID timeout", gnome-shell "Page flip failed ... Invalid argument",
card0-HDMI-A-1/enabled = disabled. drm.debug (fix2/bad-drmdebug.txt, fix2/dbg2-disabled.log):
dpu_rm_reserve "unable to find appropriate mixers", then "requesting event but off".

Directories (journalctl -b of each sysrq reboot, one module .ko pushed per round):
  boot*.log   first boots after flashing the 5quecpih1 image (no fix)
  diag/       diagnostic prints only: first IRQ b022=0x02 (HPD, no EDID) on failing boots
  level-low/  IRQF_TRIGGER_LOW                         -> no effect, reverted
  fix/        poll IRQ handler from wait_for_edid      -> 4/10 black, reverted
  fix2/       reset MCU in get_edid after timeout      -> EDID ok, 2/10 still black, reverted
  fix3/       detect() uses cached HPD                 -> 5/12 black, reverted
  fix4/       settle EDID in probe (IRQ-driven only)   -> 6/12 black: probe b023=0x19, edge lost
  fix5/       fix4 + service latched status first      -> 15/15 lit, 5 needed reset  == patch 0003

Per-boot check used:
  cat /sys/class/drm/card0-HDMI-A-1/enabled
  journalctl -b | grep -c "Page flip failed"     (1 is normal on good boots)
  journalctl -k -b | grep -c "EDID timeout"      (must be 0)
Reproduce: replace the .ko under /usr/lib/modules/$(uname -r)/kernel/drivers/gpu/drm/bridge/,
depmod -a, then echo b > /proc/sysrq-trigger. Hot modprobe -r/modprobe fails (-28).
