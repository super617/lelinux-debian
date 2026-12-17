# GIS "Start using" lands on the login screen instead of the desktop (contract)

## Symptom (user)
Create the user in gnome-initial-setup, click "Start using" -> GDM login screen
asks for the password again instead of opening the desktop.

## Root cause (lead, from journal-b0.txt in this dir)
debian/recipes/rootfs.yaml installs quectel-pi-h1-first-boot-finish.service, which
POLLS every 3 s for a uid>=1000 user and, as soon as accounts-daemon creates it,
restarts gdm3:
  187.588 accounts-daemon: create user 'p'   (GIS, still on its summary page)
  188.255 set password
  188.958 first-boot-finish: user 'p' exists -> autologin off, restarting gdm3
  189.055 gdm-autologin session closed for user gnome-initial-setup
  -> new greeter; later p logs in by password (gdm-password, 197.5).
The script's own comment says "back to the login screen": the design is the bug.
It also races GIS (kills it mid-flow) and is a sleep-loop.

## Goal
After "Start using" the new user's GNOME desktop opens, no second password prompt.
Wizard never runs again; autologin is off afterwards; the polkit allow rule is
removed; groups are added. Event-driven, no polling loop.

## Candidate designs (measure, then choose; propose to the lead before editing)
A. Upstream mode: gdm3's own initial-setup support (daemon.conf [daemon]
   InitialSetupEnable=true, gdm launches GIS in its launch environment when no
   user exists; GIS then starts the user session through the GDM greeter API).
   Check Debian gdm3 48 supports it (strings /usr/sbin/gdm3 | grep -i initial;
   gdm source/NEWS), why the recipe comment says Debian supports only
   existing-user mode, and whether it would remove the autologin hack + the
   polkit rule entirely. Preferred if it works.
B. Keep the current autologin GIS session, but replace the gdm restart:
   when GIS finishes, hand over to the new user (e.g. AutomaticLogin=<user> once,
   or GIS's own log-in-user path) and do the cleanup on an event (GIS session end,
   or the user's first login via a oneshot), never while GIS is still running.
Record which one and why in README.txt.

## Test protocol (board is shared: wait for the lead's GO before touching it)
To reproduce first boot on the existing board without reflashing: back up
/etc/gdm3/daemon.conf, /var/lib/AccountsService/users, /etc/polkit-1/rules.d,
then remove the test user (userdel -r) and restore the first-boot state the recipe
creates; document every step so it can be undone. Final acceptance is a full build +
full flash, run GIS on the panel (the lead/user clicks), journal shows the user
session started without a gdm-password login.

Rules: English, comments <=2 lines, edit tool only for tracked files, no board names
in shared code (the recipe already names /usr/lib/quectel-pi-h1 - do not add more),
no commit, no version bumps. Evidence + README.txt in this directory.
