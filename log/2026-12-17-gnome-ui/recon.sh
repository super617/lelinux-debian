#!/bin/bash
# One-shot recon for the GNOME "Activities/Settings gone" issue. Read-only.
echo "=== uptime / sessions"
uptime; loginctl list-sessions
echo "=== settings desktop files"
ls /usr/share/applications/ | grep -iE "control|settings"
echo "--- contents of the Settings entry"
for f in /usr/share/applications/org.gnome.Settings.desktop /usr/share/applications/gnome-control-center.desktop; do
  [ -f "$f" ] && { echo "[$f]"; grep -E "^(Name|Exec|Icon|NoDisplay|Hidden|OnlyShowIn|NotShowIn|DBusActivatable|X-GNOME)" "$f"; }
done
echo "=== dpkg main desktop file"
dpkg -L gnome-control-center | grep -E "/applications/" | grep -viE "\-panel\.desktop"
echo "=== dconf dump (shell / interface / mutter)"
sudo -u p HOME=/home/p dconf dump /org/gnome/shell/ 2>&1 | head -40
sudo -u p HOME=/home/p dconf dump /org/gnome/desktop/interface/ 2>&1 | head -25
sudo -u p HOME=/home/p dconf dump /org/gnome/mutter/ 2>&1 | head -10
echo "=== gnome-shell journal errors"
journalctl -b _COMM=gnome-shell --no-pager | grep -iE "JS ERROR|exception|critical|theme|css|icon" | tail -15
echo "=== safe-mode marker"
ls -l /run/user/1000/gnome-shell-disable-extensions 2>&1
echo "=== drm state (plane/crtc)"
grep -E "^plane\[48\]|fb=|crtc-pos|src-pos|rotation" /sys/kernel/debug/dri/0/state | head -8
