# GIS first-boot handoff — design A (GDM native initial-setup)

## Decision

Use gdm3 48's built-in initial-setup mode (design A) and remove the custom
autologin GIS session + first-boot-finish polling service from
`debian/recipes/rootfs.yaml`.

Why not design B (keep the autologin session, replace only the gdm restart):
- `journal-b0.txt` line 19.154 shows gnome-initial-setup's GDM connection is
  rejected with `AccessDenied: Can only be called before user is logged in`.
  In the autologin path the display already has a running user session
  (`gdm-manager.c:895`), so GIS's native `gdm-password` handoff cannot work;
  design B would need another one-shot `AutomaticLogin=<user>` hack.
- GDM already computed `doing-initial-setup=true` on the current boot
  (journal 13.901 `chown_initial_setup_home_dir` warning about the missing
  `/run/gnome-initial-setup/gnome-initial-setup-uid`), so the native path is
  present and was only bypassed by the recipe's `AutomaticLogin` hack.

## Evidence (host + read-only board checks)

See `evidence-phase1.txt` in this directory for command outputs and the
upstream source references (gdm3 48.0-2, gnome-initial-setup 48.1-1,
accountsservice 23.13.9-7).

Key points:
- GDM schema `daemon/InitialSetupEnable` defaults to `true`; the session file
  `/usr/share/gnome-session/sessions/gnome-initial-setup.session` is shipped by
  gnome-initial-setup.
- Without autologin/AccountsService overrides, GDM launches GIS as user
  `gnome-initial-setup` (uid 107) with `GNOME_SHELL_SESSION_MODE=initial-setup`
  via PAM `gdm-launch-environment`.
- On "Start Using", GIS calls `begin_verification_for_user("gdm-password")`
  and `start_session_when_ready("gdm-password", TRUE)`. GDM then:
  - chowns `/run/gnome-initial-setup` to the new user before the session
    (`chown_initial_setup_home_dir`), so the copy-worker transfers
    `gnome-initial-setup-done`, dconf, monitors.xml and login keyring to the
    new home;
  - starts the new user's desktop session directly (no password prompt);
  - marks `/run/gdm3/gdm.ran-initial-setup` and closes the setup display.
  Autologin is never enabled in `daemon.conf`, so it stays off afterwards.
- No polkit allow rule is needed: upstream's existing
  `20-gnome-initial-setup.rules` applies to the native setup session. (This is
  unverified on the board until the test run.)
- Groups: accountsservice creates the first user by spawning
  `/usr/sbin/adduser --quiet --disabled-password --gecos <real> <name>`, which
  reads `/etc/adduser.conf`. Appending
  `EXTRA_GROUPS="adm audio kvm render sudo video fastrpc docker"` and
  `ADD_EXTRA_GROUPS=1` makes group membership event-driven at user creation.
  (Board measurement pending, including duplicate `sudo` add from
  accounts-daemon's admin-group path.)

## Recipe change (staged, not committed)

`debian/recipes/rootfs.yaml`:
- removed `gis-session.sh`, `wayland-sessions/gnome-initial-setup.desktop`,
  `gnome-initial-setup-first-login.service.d/override.conf`,
  `/var/lib/AccountsService/users/gnome-initial-setup`, `AutomaticLogin`
  edits, `49-qcom-first-user.rules`, `first-boot-finish.sh`, its unit and
  `multi-user.target.wants` symlink;
- kept the tmpfiles fragments (`/run/gnome-initial-setup`, `/tmp/.X11-unix`)
  and the lt9611 blacklist;
- appended `EXTRA_GROUPS` / `ADD_EXTRA_GROUPS=1` to `/etc/adduser.conf`;
- updated two comments that referenced `first-boot-finish`.

## Status

Board test not started: waiting for lead approval and board GO. Full build +
flash + panel GIS run is the final acceptance (PLAN.md).

## Board test plan (reset to first-boot state on existing board, then undo)

Status: waiting for lead's board GO. Do not run until btmac is done and the
lead says GO. All paths below are on the board (`adb -s 44afa12f`). Keep a host
copy of the backup so the board can be restored even if its /root is lost.

### 1. Backup (before any change)

Back up every file the old recipe created plus the first-boot state we delete:

```sh
adb -s 44afa12f shell 'mkdir -p /root/gis-pre-test && tar czf /root/gis-pre-test/backup.tar.gz --ignore-failed-read \
  /etc/gdm3/daemon.conf /etc/adduser.conf /etc/passwd /etc/group /etc/shadow /etc/gshadow \
  /var/lib/AccountsService/users /etc/polkit-1/rules.d \
  /etc/systemd/system/quectel-pi-h1-first-boot-finish.service \
  /etc/systemd/system/multi-user.target.wants/quectel-pi-h1-first-boot-finish.service \
  /etc/systemd/user/gnome-initial-setup-first-login.service.d \
  /usr/lib/quectel-pi-h1 /usr/share/wayland-sessions/gnome-initial-setup.desktop \
  /usr/lib/tmpfiles.d/gnome-initial-setup.conf /usr/lib/tmpfiles.d/x11-unix.conf \
  /etc/modprobe.d/lt9611-uxd-only.conf /home/p; \
  sha256sum /root/gis-pre-test/backup.tar.gz > /root/gis-pre-test/backup.sha256'
adb -s 44afa12f pull /root/gis-pre-test/backup.tar.gz log/2026-12-17-gis-login/backup-board-44afa12f.tar.gz
adb -s 44afa12f pull /root/gis-pre-test/backup.sha256 log/2026-12-17-gis-login/backup-board-44afa12f.sha256
```

Also record the pre-test state (for evidence / comparison):

```sh
adb -s 44afa12f shell 'getent passwd p; id p; cat /etc/gdm3/daemon.conf; ls -la /var/lib/AccountsService/users /etc/polkit-1/rules.d /usr/lib/quectel-pi-h1 /etc/systemd/user/gnome-initial-setup-first-login.service.d'
```

### 2. Apply the new recipe's state and remove the old hack

```sh
adb -s 44afa12f shell '
systemctl disable --now quectel-pi-h1-first-boot-finish.service 2>/dev/null || true
systemctl stop gdm3
rm -f /etc/systemd/system/quectel-pi-h1-first-boot-finish.service \
      /etc/systemd/system/multi-user.target.wants/quectel-pi-h1-first-boot-finish.service \
      /usr/lib/quectel-pi-h1/first-boot-finish.sh \
      /usr/lib/quectel-pi-h1/gis-session.sh \
      /usr/share/wayland-sessions/gnome-initial-setup.desktop \
      /etc/systemd/user/gnome-initial-setup-first-login.service.d/override.conf \
      /var/lib/AccountsService/users/gnome-initial-setup \
      /etc/polkit-1/rules.d/49-qcom-first-user.rules
rmdir /usr/lib/quectel-pi-h1 /etc/systemd/user/gnome-initial-setup-first-login.service.d 2>/dev/null || true
sed -i "/^AutomaticLogin/d" /etc/gdm3/daemon.conf
if ! grep -q "^EXTRA_GROUPS=" /etc/adduser.conf && ! grep -q "^ADD_EXTRA_GROUPS=" /etc/adduser.conf; then
  printf "\nEXTRA_GROUPS=\"adm audio kvm render sudo video fastrpc docker\"\nADD_EXTRA_GROUPS=1\n" >> /etc/adduser.conf
fi
systemctl daemon-reload'
```

Note: the tmpfiles fragments (`/usr/lib/tmpfiles.d/gnome-initial-setup.conf`,
`/usr/lib/tmpfiles.d/x11-unix.conf`) and the lt9611 blacklist stay, matching
the new recipe.

### 3. Remove the test user and first-boot state

`userdel -r p` removes `/home/p` and the passwd/shadow/group entries;
AccountsService cache and `/run` state are also cleared. `/run` is tmpfs, so
the reboot clears `/run/gdm3/gdm.ran-initial-setup` and
`/run/gnome-initial-setup` too (the latter is recreated at boot by the
tmpfiles fragment).

```sh
adb -s 44afa12f shell '
userdel -r p 2>/dev/null || true
rm -f /var/lib/AccountsService/users/p /var/lib/AccountsService/users/gnome-initial-setup
rm -rf /home/p /run/user/1000 /run/gnome-initial-setup /run/gdm3/gdm.ran-initial-setup
systemctl daemon-reload'
```

### 4. Verify first-boot preconditions

```sh
adb -s 44afa12f shell '
echo "normal users:"; getent passwd | awk -F: "\$3>=1000 && \$3<60000 {print}"
echo "AccountsService users:"; ls -la /var/lib/AccountsService/users/
echo "AutomaticLogin lines:"; grep -n AutomaticLogin /etc/gdm3/daemon.conf || true
echo "adduser:"; grep -n "^EXTRA_GROUPS\|^ADD_EXTRA_GROUPS" /etc/adduser.conf
echo "polkit 20 rule:"; ls -l /usr/share/polkit-1/rules.d/20-gnome-initial-setup.rules
echo "49 rule absent:"; test ! -e /etc/polkit-1/rules.d/49-qcom-first-user.rules && echo ok
echo "GIS system user:"; getent passwd gnome-initial-setup
echo "GIS session file:"; ls -l /usr/share/gnome-session/sessions/gnome-initial-setup.session
echo "old hack absent:"; for f in /usr/share/wayland-sessions/gnome-initial-setup.desktop \
  /etc/systemd/user/gnome-initial-setup-first-login.service.d/override.conf \
  /etc/systemd/system/quectel-pi-h1-first-boot-finish.service; do test ! -e "$f" && echo "ok $f"; done'
```

Expected: no normal users, AccountService users directory empty (or no `p` /
`gnome-initial-setup`), no `AutomaticLogin` lines, our two `EXTRA_GROUPS`
lines, no 49 rule, no old hack files.

### 5. Reboot and run the test

```sh
adb -s 44afa12f shell 'sync; reboot'
timeout 180 adb -s 44afa12f wait-for-device
adb -s 44afa12f shell 'journalctl -b -o short-precise' > log/2026-12-17-gis-login/journal-test-1.txt
```

Watch the panel for the GIS wizard and click "Start using" (lead/user). Then
capture everything needed for the extra checks:

```sh
adb -s 44afa12f shell '
journalctl -b -o short-precise > /tmp/journal-test.txt
echo "=== AutomaticLogin / daemon.conf ==="; cat /etc/gdm3/daemon.conf
echo "=== user/group state ==="; getent passwd | awk -F: "\$3>=1000 && \$3<60000 {print}"; id <newuser>
echo "=== done marker/keyring ==="; ls -la /home/<newuser>/.config/gnome-initial-setup-done /home/<newuser>/.local/share/keyrings/ 2>&1
echo "=== gdm marker ==="; ls -la /run/gdm3/gdm.ran-initial-setup
echo "=== duplicate sudo adduser ==="; /usr/sbin/adduser <newuser> sudo; echo rc=$?'
adb -s 44afa12f pull /tmp/journal-test.txt log/2026-12-17-gis-login/journal-test-board.txt
```

Acceptance evidence to check in the captured journal:
- (a) polkit: `polkitd` loads `20-gnome-initial-setup.rules` and the
  accounts-daemon `create user` request from `gnome-initial-setup` succeeds
  without `auth_admin`/`Not authorized` errors; capture the polkit and
  accounts-daemon lines.
- (b) groups: `adduser` logs adding the new user to `adm audio kvm render sudo
  video fastrpc docker` (plus auto `users`); if GIS selected Administrator,
  accounts-daemon's follow-up `adduser <user> sudo` must return success (no
  ERROR/exit failure); `id <newuser>` shows all groups; the explicit duplicate
  `adduser <newuser> sudo; echo rc=$?` should be rc=0.
- (c) no `AutomaticLogin` lines in `/etc/gdm3/daemon.conf`; GDM native path
  launches GNOME Initial Setup from `gdm-launch-environment` as uid 107;
  "Start using" produces a `gdm-password` session for the new user directly,
  no password prompt, no greeter after GIS; `/run/gdm3/gdm.ran-initial-setup`
  exists and desktop is running.

### 6. Undo (restore exact pre-test board state)

Capture the created user name first, then stop the desktop/GDM, delete the
test user, remove the test-created AccountsService entry, and extract the
backup. `tar` overwrites the backed-up files; removing the whole
`/var/lib/AccountsService/users` directory before extraction avoids leaving
any test-only entry. `/run` is cleared by the reboot.

```sh
NEWUSER=<user created in the test>
adb -s 44afa12f shell "
systemctl stop gdm3
loginctl terminate-user $NEWUSER 2>/dev/null || true
userdel -r $NEWUSER 2>/dev/null || true
rm -rf /home/$NEWUSER /var/lib/AccountsService/users /run/user/*
tar xzf /root/gis-pre-test/backup.tar.gz -C /
systemctl daemon-reload
sync; reboot"
timeout 180 adb -s 44afa12f wait-for-device
```

After reboot, verify `getent passwd p` exists, `/etc/gdm3/daemon.conf` is back
to the backed-up (old-hack) version, `49-qcom-first-user.rules` and the old
unit/scripts are back, and `/etc/adduser.conf` no longer has our appended
lines. If the board is to be reflashed with the full build afterwards (final
acceptance), this undo is only for returning the shared board to btmac's
working state; do not leave the test state on it.

If the test user was not created (GIS failed before creation), just extract
the backup, restore `/run` via reboot, and report the failure.

## URM focused-cgroup / polkit fix (board-tested on the reset image)

First native GIS run failed on user creation with
`org.freedesktop.Accounts.Error.PermissionDenied: Authentication is required`
(journal-test-2-gis-fail.txt). Cause: `urm.service`'s contextual classifier
moves every new process into `/sys/fs/cgroup/urm.slice/focused.apps`, so GIS (and
gnome-shell/gnome-session, every desktop app) leaves its logind session scope;
polkit then cannot map it to session c1 and Debian's
`20-gnome-initial-setup.rules` returns `auth_admin`.

Fix at the source: the classifier has a built-in allowlist switch.
`contextual-classifier/ContextualClassifier.cpp` loads
`/etc/urm/classifier/allow-list.txt` if it exists; when present,
`shouldProcBeIgnored()` ignores every process whose `comm` is not listed, so no
process is moved out of its session scope. The allow-list file is a plain list
(no comments): the three workloads from `/etc/urm/target/PerApp.yaml`
(`gst-launch-1.0`, `cyclictest`, `nativehaltest`) are kept so URM still tunes
them. `urm.service` stays active, so `post_boot.sh` (schedutil governor,
swappiness=100, THP off for <15GB RAM) and explicit URM signals still run.

Shipped as `boards/quectel-pi-h1/rootfs/etc/urm/classifier/allow-list.txt`
through the board vendor deb. Board measurement with the file present:
GIS pid 1317 cgroup `0::/user.slice/user-107.slice/session-c1.scope`,
gnome-shell pid 914 same, `urm.slice/focused.apps/cgroup.procs` empty, and
`pkcheck --action-id org.freedesktop.accounts.user-administration --process 1317`
returned rc=0 (authorized).

## NetworkManager p2p0 unmanaged

NM 1.52.1 managed qcacld's `p2p0` as a station and retried the runtime
connection `xiupax_5g` (profile has `interface-name=p2p0`) every ~30 s,
failing association and MAC changes. Shipped
`boards/quectel-pi-h1/rootfs/etc/NetworkManager/conf.d/10-qcom-p2p0-unmanaged.conf`
via the vendor deb:

```
[keyfile]
unmanaged-devices=interface-name:p2p0;interface-name:p2p-dev-p2p0
```

`wlan0` remains managed. The `xiupax_5g.nmconnection` profile is runtime state
(not in the image); if Wi-Fi should use `wlan0`, recreate it bound to `wlan0`
or without `interface-name`.

## GIS click-through + final board results (2026-12-17 23:36-23:57)

AT-SPI-driven click-through as uid 107 (python3-gi Atspi already installed,
no packages installed): `/tmp/gis_atspi.py` + uinput keyboard/mouse for the
one GTK entry that needed real focus (timezone search box).

Pages walked (visible button labels per page; raw snaps gis-page-*.txt):
1. Welcome! -> button `Next`.
2. Typing -> buttons `Previous`, `Next` (default English US).
3. Network (Wi-Fi) -> buttons `Previous`, `Skip`; clicked `Skip`, no Wi-Fi
   connection was made during the wizard.
4. Privacy -> buttons `Previous`, `Next` (Location Services check box left
   at default).
5. Time Zone -> buttons `Previous`, `Next`; Next insensitive until a location
   was chosen. Search entry typed `Shanghai`; final location selected by
   clicking the timezone map (landed on Asia/Omsk, so the clock moved to +06;
   restored to Asia/Vladivostok after capture).
6. About You -> buttons `Previous`, `Next`; Full Name `p`, Username `p`,
   parental-controls check box left unchecked.
7. Password -> buttons `Previous`, `Next`, `Show Password` x2; entered
   Password and Confirm Password `p123456!` (8 bullets), accepted.
8. Summary: `All done!` / `Debian GNU/Linux is ready to be used.` -> clicked
   `Start Using Debian GNU/Linux`.

Exact test credentials: full name `p`, username `p`, password `p123456!`.

Result (journal-test-3-success.txt, checks-abc-handoff.txt):
- Handoff: GDM started `gdm-password` for p at 19:51:51 from the GIS greeter
  API (no greeter/login prompt between wizard and desktop); session 4 p,
  class=user, type=wayland, seat0, remote=no, state=active.
- `/run/gdm3/gdm.ran-initial-setup` written; `/home/p/.config/gnome-initial-setup-done`
  = `yes`; `/home/p/.local/share/keyrings/{login.keyring,user.keystore}`
  copied; GIS process gone; greeter session c1 closed; `gnome-initial-setup-
  first-login.service` skipped by the done marker.
- (a) Polkit/accounts: polkitd loaded 12 rules (20-gnome-initial-setup.rules
  active, 49 rule absent); accounts-daemon `create user 'p'` by GIS pid 1317
  succeeded; no auth_admin/denied errors.
- (b) Groups: adduser added `users, adm, audio, kvm, render, sudo, video,
  fastrpc, docker`; accounts-daemon's follow-up `adduser p sudo` warned
  `already a member of sudo` and returned 0; manual duplicate also rc=0.
  `id p`: uid=1000 gid=1000 groups adm,sudo,audio,video,users,kvm,render,
  fastrpc,docker.
- (c) `/etc/gdm3/daemon.conf` has no uncommented `AutomaticLogin` line.
- Desktop user mode (checks-user-desktop-atspi.txt, checks-final-state.txt):
  gnome-shell pid 2907 uid 1000 cgroup
  `user.slice/user-1000.slice/user@1000.service/session.slice/org.gnome.Shell@wayland.service`;
  `XDG_CURRENT_DESKTOP=GNOME`, `DESKTOP_SESSION=gnome`,
  `XDG_SESSION_CLASS=user`, `GNOME_SHELL_SESSION_MODE` unset; AT-SPI shows
  visible `toggle button name='Activities'` (0,0 72x32) and desktop icons.

NM conf board test (checks-nm-reload.txt, checks-nm-wlan0-connect.txt):
- Pushed `10-qcom-p2p0-unmanaged.conf` to `/etc/NetworkManager/conf.d/`,
  `NetworkManager --print-config` shows `[keyfile] unmanaged-devices=...`.
- `systemctl reload NetworkManager` applied it: `nmcli device status` shows
  `p2p0:wifi:unmanaged` and `p2p-dev-p2p0:wifi-p2p:unmanaged`, while
  `wlan0:wifi:disconnected` remains managed.
- wlan0 connect test: `nmcli device wifi connect xiupax_5g ifname wlan0
  password ... name gis-wlan0-test` -> "Device 'wlan0' successfully activated",
  state connected, IP4 192.168.3.112/24 via DHCP. The old xiupax_5g profile
  bound to p2p0 was left untouched; a runtime test profile gis-wlan0-test now
  exists.

## Final acceptance: full build, flash, fresh first boot (2026-12-17 22:09-22:41)

Build: started `setsid ./build-firmware.sh quectel-pi-h1` (rc wrapper writes
build.rc). Run 1 (`build-run1-permfail.log`, rc=1) rebuilt kernel, goodix/
qcacld, vendor deb (new allow-list + NM conf), indexed the repo, and ran the
full debos recipe to `Recipe done` / `Compressing to /artifacts/rootfs.tar`;
then failed at line 328 writing `out/quectel-pi-h1/rootfs.tar.id: Permission
denied` because stale generated files were root-owned from an earlier
root-run (no passwordless sudo). Recovery: removed the stale root-owned
`rootfs.tar.id` and `linux-quectel-pi-h1.efi` (output dir is user-writable),
recorded the new rootfs stamp + rootfs.tar.id + rootfs-pkgs stamp matching
the completed debos tar, then reran the same build command (`build.log`,
rc=0): kernel/vendor/rootfs-pkgs rebuilt/skipped as stamped, incremental
rootfs update completed, and stage 6 produced the UKI + flash images.
Final artifacts (22:54): `linux-quectel-pi-h1.efi` 32M,
`flash/efi.img` 512M, `flash/system-small.img` 8.0G, `flash/rawprogram0.xml`.

Flash (`flash.log`): `adb shell 'sync; sh -c "/sbin/reboot edl"'` -> 05c6:9008;
`qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml` rc=0,
`flashed "efi" successfully`, `flashed "system" successfully`. Board returned
on adb after ~30 s, uname `7.2.0-qcom-next-20260826`.

Fresh image first boot (`fresh-boot-recon.txt`): no pre-created user or
AccountsService entries; native GDM initial-setup session c1 as uid 107
`gnome-initial-setup`, PAM `gdm-launch-environment`, session
`gnome-initial-setup`, shell env `GNOME_SHELL_SESSION_MODE=initial-setup`,
`XDG_SESSION_CLASS=greeter`; GIS pid 1306 cgroup
`0::/user.slice/user-107.slice/session-c1.scope`; `focused.apps` empty.
Vendor files present in image: `/etc/urm/classifier/allow-list.txt` and
`/etc/NetworkManager/conf.d/10-qcom-p2p0-unmanaged.conf`; all old hacks absent
(first-boot-finish unit, `/usr/lib/quectel-pi-h1`, custom wayland desktop,
49 rule, AccountsService gnome-initial-setup entry, first-login override);
daemon.conf has no uncommented AutomaticLogin; adduser.conf has EXTRA_GROUPS +
ADD_EXTRA_GROUPS=1.

Fresh click-through (AT-SPI as uid 107, same credentials p / p / p123456!,
Wi-Fi skipped, timezone map clicked -> Asia/Omsk then restored UTC): all pages
walked (fresh-page-*.txt), Start Using -> direct `gdm-password` session for p at
01:40:11 with no greeter/password prompt (`fresh-journal-success.txt`).
Handoff markers: `/run/gdm3/gdm.ran-initial-setup`, p `.config/
gnome-initial-setup-done`, keyrings copied, GIS gone, greeter c1 closed,
first-login skipped. (a) polkit 12 rules, accounts-daemon create user p by GIS
succeeded, no denials. (b) adduser groups users,adm,audio,kvm,render,sudo,
video,fastrpc,docker; accounts-daemon duplicate sudo warned already-member,
duplicate manual `adduser p sudo` rc=0 (`fresh-checks-abc-nm-macs.txt`).
(c) daemon.conf only `[daemon]`. Desktop (`fresh-user-desktop-atspi.txt`):
shell pid 2054 cgroup `user@1000.service/session.slice/org.gnome.Shell@wayland.service`,
`XDG_CURRENT_DESKTOP=GNOME`, `XDG_SESSION_CLASS=user`,
`GNOME_SHELL_SESSION_MODE` unset; AT-SPI visible `toggle button name='Activities'`
0,0 72x32 plus desktop icons.

Fresh image regressions (`fresh-checks-abc-nm-macs.txt`, `fresh-final-state.txt`):
NM read the new conf at boot; `nmcli device status` shows `p2p0:wifi:unmanaged`,
`wlan0:wifi:disconnected` (no p2p0/xiupax activation loop in journal). MACs:
`wlan0=dc:2e:97:af:4d:75`, `eth0=dc:2e:97:af:4e:a2`, `hci0=DC:2E:97:AF:4C:48`
(hciconfig UP RUNNING) — all three match. Timezone restored to UTC; board left
booted on the fresh image with user p logged in; no commit made.
