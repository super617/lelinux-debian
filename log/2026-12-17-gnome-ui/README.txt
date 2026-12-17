GNOME UI investigation — Activities button and Settings entry missing
Board: 44afa12f (QCS6490, Debian, kernel 7.2.0-qcom-next-20260826), panel DSI-1 1280x800
Date: 2026-12-17 19:28–19:56  (board rebooted several times by teammate wbt during the window)
Mode: read-only. No reboot, no flash, no install, no config change.

=====================================================================
1. What was asked
=====================================================================
(1) Screenshot of the real screen as user p, pull it and look at it.
(2) Monitor logical layout / scale / rotation; is the top bar off-screen?
(3) gnome-shell journal errors, extensions, dconf lockdown.
(4) Is gnome-control-center.desktop present / NoDisplay?

=====================================================================
2. RESULT SUMMARY (short version)
=====================================================================
- (2) Layout is NOT the problem. Logical monitor 0,0 scale 1.0 transform 0
  (=normal), single monitor DSI-1 1280x800@60.03, DRM plane 1280x800 at
  crate-pos 1280x800+0+0, rotation=1 (normal). Nothing is off-screen and
  there is no scale/rotation mismatch.
- The shell's top bar exists, is mapped and is laid out inside the screen:
  AT-SPI shows  panel ext=0,0 1280x32 showing=True  with left box
  0,0 72x32 (Activities), clock 554,0 173x32, right box 1176,0 104x32.
  So the bar is not "pushed off screen"; whatever is wrong is a rendering
  or a presentation issue we could not observe without pixels.
- (4) Settings: /usr/share/applications/org.gnome.Settings.desktop EXISTS,
  Name=Settings, Exec=gnome-control-center, Icon=org.gnome.Settings,
  NO NoDisplay/Hidden, but **OnlyShowIn=GNOME;**. gnome-control-center
  1:48.4-1~deb13u1 is installed and /usr/bin/gnome-control-center exists.
  If the session's XDG_CURRENT_DESKTOP does not contain "GNOME", this
  desktop entry (and therefore the Settings icon and the shell menu item
  that looks it up by id) is hidden. NOT verified yet in the user session
  (see "open items").
  Earlier transient conclusion, withdrawn: I first read the application
  directory through `ls | head -40`, which stops at gnome-wwan-panel and
  hid org.gnome.Settings.desktop. The desktop file is present.
- (3) No extensions, no dconf lockdown, no JS exception in the user shell.
- (1) Screenshot could NOT be taken. Three independent paths failed
  (details in 4). There is therefore NO pixel evidence in this log.

=====================================================================
3. EVIDENCE
=====================================================================
3.1 DisplayConfig (as user p, session bus of uid 1000)
$ sudo -u p XDG_RUNTIME_DIR=/run/user/1000 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    gdbus call --session --dest org.gnome.Mutter.DisplayConfig \
    --object-path /org/gnome/Mutter/DisplayConfig \
    --method org.gnome.Mutter.DisplayConfig.GetCurrentState
(uint32 1, [(('DSI-1', 'unknown', 'unknown', 'unknown'),
  [('1280x800@60.026', 1280, 800, 60.025730133056641, 1.0,
    [1.0, 1.25, 1.4953271150588989],
    {'is-current': <true>, 'is-preferred': <true>})],
  {'is-builtin': <true>, 'display-name': <'Built-in display'>, ...})],
 [(0, 0, 1.0, uint32 0, true, [('DSI-1', ...)], @a{sv} {})],
 {'layout-mode': <uint32 1>, 'supports-changing-layout-mode': <true>})
=> one logical monitor at (0,0), scale 1.0, transform index 0 = normal,
   primary, preferred mode current. No fractional scale in use.

3.2 DRM atomic state  (/sys/kernel/debug/dri/0/state)
plane[48]: plane-0
        crtc=crtc-0
        fb=<75/76/79 — changes every frame, see 4.4>
                allocated by = gnome-shell
                format=XR30 little-endian (0x30335258)
                modifier=0x500000000000001
                size=1280x800
        crtc-pos=1280x800+0+0
        src-pos=1280.000000x800.000000+0.000000+0.000000
        rotation=1
plane[54]/[60]/[66] (plane-1..3): crtc=(null) fb=0  -> unused
crtc-0 and crtc-1 exist; crtc-1 has no plane.
=> exactly one full-screen plane, 1:1 source:dest, no scaling, no rotation,
   no oversized framebuffer. Nothing suggests a porch/size mismatch at the
   atomic level. (Panel timing correctness itself is not proven from this,
   but nothing is clipped: the source and destination rectangles are equal.)

3.3 AT-SPI actor tree of gnome-shell (as user p, AT_SPI_BUS_ADDRESS=
    unix:path=/run/user/1000/at-spi/bus, script: atspi_tree.py)
desktop frame "main" ext=0,0 1024x768 showing=False
  application "gnome-shell"
    window "Main stage" ext=0,54 87x55 showing=True visible=True
      panel "" ext=0,0 1280x800 showing=True visible=True
        panel "Window group" ...
          panel "Wayland window" ext=89,41 1102x762 showing=True visible=True
        panel "Overview" ... showing=False
        panel "" ext=0,0 1280x32 showing=True visible=True      <-- the top bar
          panel "" ext=0,0 1280x32 showing=True visible=True
            panel "" ext=0,0 72x32  showing=True visible=True   <-- Activities box
            panel "" ext=554,0 173x32 showing=True visible=True <-- clock
            panel "" ext=1176,0 104x32 showing=True visible=True<-- status area
        panel "Top window group" ...
  application "gnome-control-center"
    frame "Settings" ext=0,0 980x640 showing=True visible=True  <-- Settings was running
Notes: AT-SPI names are empty for these St widgets (the shell does not
publish accessible names here), so this proves presence and geometry only,
not the text/label content. The "Main stage" extents (87x55) are an AT-SPI
artifact and contradict the 1280x800 stage implied by the panel widths; do
not read anything into them.

3.4 Journal, user shell (pid 1984 on the 19:33 boot, 1785 on the 19:38 boot)
  Running GNOME Shell (using mutter 48.7) as a Wayland display server
  Enabling experimental feature 'scale-monitor-framebuffer'
  Enabling experimental feature 'xwayland-native-scaling'
  Added device '/dev/dri/card0' (msm) using atomic mode setting.
  Created gbm renderer for '/dev/dri/card0'
  GPU /dev/dri/card0 selected primary from builtin panel presence
  Obtained a high priority EGL context
  Will monitor session 4 / 2
  GNOME Shell started at ...
  Registering session with GDM
=> no JS ERROR, no exception, no theme/CSS failure in the *user* shell.
   Benign-only noise: ibus-daemon not installed, colord auth, geolocation
   portal entry missing, exfat not configured for the SD card.

   The only JS exception on the box belongs to the *gdm greeter* shell
   (pid 1084/985) when the user logs in and it is torn down:
     gnome-shell[1084]: JS ERROR: Gio.IOErrorEnum: Xwayland exited unexpectedly
                       @resource:///org/gnome/shell/ui/init.js:21:20
     gnome-shell[1084]: Execution of main.js threw exception: Module
                       resource:///org/gnome/shell/ui/init.js threw an exception
   This is the greeter dying, not the user session.

3.5 Extensions / lockdown / safe mode
  gsettings get org.gnome.shell enabled-extensions      -> @as []
  gsettings get org.gnome.shell disabled-extensions      -> @as []
  gsettings get org.gnome.shell disable-user-extensions  -> false
  /etc/dconf/db/                                          -> empty, no local.d
  /run/user/1000/gnome-shell-disable-extensions           -> present
  => no third-party extension can be responsible. The marker file means
     gnome-session started the shell with extensions disabled (safe mode,
     set after a previous shell crash — consistent with the greeter crash
     above). It does not change the panel layout.
  dconf user overrides: only org/gnome/shell/welcome-dialog-last-shown-version
  ('48.7'), input-sources, app-folders (upstream defaults, incl. YaST/Pardus),
  evolution migrated flag, night-light-schedule-automatic=false.
  Nothing there hides a panel widget.

3.6 Packages
  gnome-shell 48.7-0+deb13u2, gnome-shell-common 48.7-0+deb13u2,
  mutter-common 48.7-0+deb13u1, gnome-control-center 1:48.4-1~deb13u1,
  adwaita-icon-theme 48.1-1, fonts-cantarell 0.303.1-4
  /usr/share/gnome-shell/gnome-shell-theme.gresource (561391 bytes) present,
  with gnome-shell-icons.gresource / -osk-layouts / -dbus-interfaces.
  => no missing theme, icon theme, font or shell-common package. A missing
     theme/icons would have been a clean explanation for "nothing visible
     in the bar"; it is ruled out.

3.7 Shell theme CSS is stock, not mangled
  gresource extract /usr/share/gnome-shell/gnome-shell-theme.gresource \
    /org/gnome/shell/theme/gnome-shell-dark.css   -> 174887 bytes,
  header "This stylesheet is generated, DO NOT EDIT / Copyright 2009, 2015
  Red Hat, Inc.", 64 hits on "panel-button", e.g.
    #panel .panel-button { transition-duration: 150ms;
      border: 3px solid transparent; background-color: transparent;
      border-radius: 999px; font-weight: bold; }
=> the panel widgets are styled exactly as upstream ships them, so the bar
   and its label should be painted with normal text. A truncated/garbled
   theme (the failure mode we hit before with overlay writes) is ruled out.

3.9 Screenshot attempts (all failed — this is why there are no pixels)

(a) gnome-shell D-Bus screenshot, as user p:
$ sudo -u p XDG_RUNTIME_DIR=/run/user/1000 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    gdbus call --session --dest org.gnome.Shell.Screenshot \
      --object-path /org/gnome/Shell/Screenshot \
      --method org.gnome.Shell.Screenshot.Screenshot false false /tmp/s.png
Error: GDBus.Error:org.freedesktop.DBus.Error.AccessDenied:
       Screenshot is not allowed
  Same answer on two different boots and two different shell pids. The
  string is not greppable in /usr/share/gnome-shell (JS is compiled into
  libgnome-shell.so as a compressed gresource), so the exact predicate that
  denies it could not be read. Verified only that the denial is not about
  the caller's identity: the call was made from the session-owning uid with
  the session bus and XDG_RUNTIME_DIR of that uid.

(b) xdg-desktop-portal Screenshot (the path a normal app would use),
    monitoring org.freedesktop.portal.Request.Response:
$ ... gdbus call --session --dest org.freedesktop.portal.Desktop \
      --object-path /org/freedesktop/portal/desktop \
      --method org.freedesktop.portal.Screenshot.Screenshot "" "{}"
(objectpath '/org/freedesktop/portal/desktop/request/1_94/t',)
signal ... path=/org/freedesktop/portal/desktop/request/1_94/t
        interface=org.freedesktop.portal.Request; member=Response
   uint32 2            <-- 2 = "other error", no uri in results
   array [ ]
  Backends: xdg-desktop-portal 1.20.3+ds-1, -gnome 48.0-2, -gtk 1.15.3-1,
  both impl services started. No error line appears in the journal for the
  failed request. In the *greeter* session (uid 108) the same call returns
  UnknownMethod "No such interface org.freedesktop.portal.Screenshot",
  i.e. the interface is only exported for the user session.

(c) gnome-screenshot / grim / ffmpeg: not installed (installing is out of
    scope: read-only task, and the iron rule says debs go through the repo).

(d) Framebuffer / DRM readback fallbacks:
  /dev/fb0 exists (1280x800, 32bpp, stride 5120). Reading 800*5120 bytes:
    bytes 4096000, unique pixels 2: b'\x00\x00\x00\x00' x1023984 and
    b'\xaa\xaa\xaa\x00' x16
  i.e. essentially all-zero plus 16 stray pixels: the msm fbdev emulation
  buffer is not being updated from the scanout, so it is useless as a
  screen capture (and must not be read as "the screen is black").
  DRM readback of the real scanout buffer (log/.../drm_dump.py, GETFB2 +
  PRIME_HANDLE_TO_FD + mmap on /dev/dri/card0) fails with ENOENT: the fb id
  printed in /sys/kernel/debug/dri/0/state is already gone by the time the
  ioctl runs (the id changes every frame: 75 -> 76 -> 79 between two reads
  a second apart), so the plane's framebuffer object cannot be looked up.

=====================================================================
5. Interpretation (what is ruled out and what is left)
=====================================================================
Ruled out, with evidence:
  - off-screen top bar due to logical size / scale / rotation (3.1, 3.2)
  - panel clipped by an oversized framebuffer or a plane positioned away
    from 0,0 (3.2)
  - missing shell theme / icon theme / font package (3.6)
  - a truncated or mangled shell theme CSS (3.7)
  - extension interference or dconf lockdown (3.5)
  - gnome-shell JS failure in the user session (3.4)
  - missing Settings desktop entry (3.6/3.7 - present, valid, no NoDisplay)

Still open, in the order I would test them:
  O1. XDG_CURRENT_DESKTOP of the user session. org.gnome.Settings.desktop
      has OnlyShowIn=GNOME;. If the shell session advertises something else
      (e.g. empty, or a "GNOME-Flashback"-like value), GIO hides that entry:
      no Settings icon in the overview/search and no "Settings" item from
      the shell menu that resolves org.gnome.Settings.desktop. Check:
      tr '\0' '\n' < /proc/<gnome-shell pid>/environ | grep XDG_CURRENT_DESKTOP
      This needs a logged-in session (the board is currently sitting at the
      gdm greeter with AutomaticLoginEnable=false, so no uid-1000 session
      exists; the earlier boots where p was logged in came from someone
      logging in on the panel).
  O2. Whether the top bar is actually scanned out. Pixels are the only
      proof and every capture path is blocked (3.7). Cheapest decisive
      evidence is a photo of the panel, or allowing one of:
        - install gnome-screenshot from the local repo / apt (needs
          write access, so it was not done),
        - capture from the shell's own screenshot UI (PrintScreen key on the
          panel: gnome-shell's built-in screenshot runs in-process and is
          not subject to the D-Bus denial),
        - run the board's session under a screencast (OBS/portal) later.
  O4. Whether the symptom still exists right now. The board was rebooted at
      least three times during this investigation and now boots to a normal
      gdm greeter (AutomaticLoginEnable=false, no uid-1000 session). Every
      piece of state above describes a shell that looks healthy. If the
      missing Activities button was a leftover of a crashed/safe-mode
      session (see the greeter crash in 3.4 and the
      gnome-shell-disable-extensions marker in 3.5), it may be gone after
      this reboot - worth a look at the panel before chasing it further.
      Decisive cheap test for pixels: press PrintScreen on the panel. That
      runs gnome-shell's own in-process screenshot UI (~/Pictures/
      Screenshots), which is not subject to the D-Bus denial in 3.8.
  O3. Why gnome-shell refuses D-Bus/portal screenshots at all. This is a
      second, independent defect on this image (the portal is the supported
      path and it returns error 2 without a journal line). It is worth
      fixing on its own, and until it is fixed no agent can self-verify UI
      on this board.

=====================================================================
6. Repro / artifacts in this directory
=====================================================================
  drm_dump.py    GETFB2 + PRIME_HANDLE_TO_FD + mmap of plane-0's buffer
  atspi_tree.py  dumps the shell's accessible tree with extents/states
  recon.sh       one-shot read-only recon (sessions, desktop files, dconf,
                 journal, drm state)
  fb0.raw, fb0b.raw   /dev/fb0 dumps (both effectively empty, see 4d)
The board rebooted three times during the investigation (teammate wbt), so
pids and session numbers above belong to different boots; each block states
which boot it came from.

=====================================================================
7. ADDENDUM (gis, 2026-12-17 21:30) — root cause found: GNOME Shell session
   mode (gdm greeter / initial-setup), not a broken desktop or missing package
=====================================================================

ROOT CAUSE
The user was not looking at the normal GNOME user session. GNOME Shell removes
the Activities button and disables Settings in two non-user modes:
  - 'gdm' greeter mode: panel.left=[], allowSettings absent (js/ui/sessionMode.js
    in gnome-shell 48.7; source checked), env GNOME_SHELL_SESSION_MODE=gdm,
    XDG_CURRENT_DESKTOP=GNOME-Greeter:GNOME.
  - initial-setup mode: /usr/share/gnome-shell/modes/initial-setup.json sets
    panel.left=[] and center=[]; GIS session runs with
    GNOME_SHELL_SESSION_MODE=initial-setup.
Only 'user' mode has panel.left=['activities'] and allowSettings=true.

On this image the old first-boot recipe never leaves the user on the desktop:
first boot starts the GIS autologin session in initial-setup mode (no
Activities/Settings); after GIS creates user p, quectel-pi-h1-first-boot-finish
restarts gdm3 (killing GIS) -> GDM login screen in 'gdm' mode (again no
Activities/Settings). The service also runs on every later boot once any
uid>=1000 user exists: current boot 21:29:52 shows first-boot-finish
"user 'p' exists -> autologin off, restarting gdm3" and gdm.service restarted
within 0.4 s of starting. The board therefore sits at the greeter, which looks
like a GNOME shell with the top-left Activities button and Settings missing.

Evidence gathered now on the board (adb 44afa12f) and from the flashed image:
  - loginctl: only manager + greeter sessions for uid 108 Debian-gdm; no user
    session. Greeter gnome-shell env: GNOME_SHELL_SESSION_MODE=gdm,
    XDG_SESSION_CLASS=greeter, XDG_CURRENT_DESKTOP=GNOME-Greeter:GNOME.
  - loginctl shows greeter session c2, ps shows gdm3 + gdm-wayland-session +
    gnome-shell (uid 108); no gnome-initial-setup and no user process.
  - Packages are intact: gnome-shell 48.7-0+deb13u2, gnome-control-center
    1:48.4-1~deb13u1, gnome-initial-setup 48.1-1, gnome-session 48.0-1+deb13u1,
    gnome-menus 3.36.0-3, gnome-settings-daemon 48.1-1, mutter 48.7-0+deb13u1.
    build.log incremental rootfs at 16:48 installed only kmod-wlan + upgraded
    linux-image/headers, goodix-ts, yt6801, vendor; 0 packages removed.
  - /usr/share/applications/org.gnome.Settings.desktop exists (Exec=
    gnome-control-center, OnlyShowIn=GNOME;, no NoDisplay/Hidden). The earlier
    "Settings missing from ls" was just head -40 cutting off the file.
  - AccountsService p has Session= empty; GDM fallback prefers session name
    "gnome" (gdm-session.c get_fallback_session_name()), so a real login as p
    lands in user mode. Prior boots prove this: p logged in via gdm-password
    (21:02:47, 21:14:42), user shell started, no GIS process; task 29 AT-SPI
    showed Activities box + Settings frame in that session.
  - Screenshot still unavailable read-only: no grim/gnome-screenshot installed
    (task 29's D-Bus/DRM attempts failed); root cause does not need pixels.

PROPOSED FIX (do not apply in this task; already staged as the approved GIS
design A edit in debian/recipes/rootfs.yaml):
  1. Remove the GIS autologin session + first-boot-finish service (polling and
     gdm3 restart). Let gdm3's native initial-setup mode hand off directly to
     the new user's session when GIS finishes; user then starts in 'user' mode
     with Activities and Settings, and no per-boot gdm restart occurs.
  2. Keep the custom wayland-sessions/gnome-initial-setup.desktop removed (also
     in design A) so the wizard desktop cannot be selected as a normal session.
  3. No GNOME package/theme/config change is needed; no packages were removed.
  4. Final verify after build+flash: `tr '\0' '\n' < /proc/<user gnome-shell
     pid>/environ | grep GNOME_SHELL_SESSION_MODE` must be unset or 'user' in p's
     session, and panel.left must include 'activities' (AT-SPI left box present).

Raw session-mode / package / journal evidence: evidence-session-mode.txt.
