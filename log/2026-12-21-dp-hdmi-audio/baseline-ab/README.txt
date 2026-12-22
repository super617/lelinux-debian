Gate 2 baseline-only board A/B on adb serial 44afa12f (2026-12-21)
===================================================================

Scope
-----
Hypothesis tested: the live experimental board UCM (`HiFi.conf` md5
`3fcb910477dd978262fe525139ed081d`) is the cause of the Dummy Output state.
Topology (`Quectel-Pi-H1-tplg.bin`, md5 `d4f2db76918c0177aea1c31f8e631c11`)
and kernel/driver were intentionally left unchanged. Only `adb -s 44afa12f`
was used; `ebaf82c6` was never contacted. No reboot, package install,
flashing, topology/driver/SDK edit, audio playback/capture test, or other
test was performed. This is a temporary board-side diagnostic, not a
packaged/persistent fix.

Backup / before state
---------------------
Host log directory:
  log/2026-12-21-dp-hdmi-audio/baseline-ab/

Board independent backup directory:
  /root/audio-baseline-ab-20261221-1021/
  - current/HiFi.conf                (original live 3416-byte UCM)
  - current/conf.d-Quectel-Pi-H1.conf
  - current/tmp-HiFi-list.txt, current/tmp-HiFi-md5.txt
  - current/md5.txt, current/sha256.txt, current/dpkg-V.txt
  - current/wpctl-before.txt, current/pw-dump-before.json
  - current/pw-cli-info48-before.txt, current/pw-cli-enumprofile65-after.txt
  - current/alsaucm-before.txt, current/alsaucm-after.txt
  - baseline/HiFi.conf.HEAD          (committed HEAD extraction, c9ca8912...)

Host raw evidence files:
  00-before-HiFi.conf                (live experimental UCM, 3416 bytes)
  00-before-file-hashes.txt          (HiFi, tplg, IDP tplg hashes/modes)
  00-before-cards-pcm.txt
  00-before-dpkg-V.txt
  00-before-alsaucm.txt
  00-before-wpctl.txt
  00-before-pw-dump.json
  00-before-pw-cli-info48.txt
  00-before-pw-cli-enumprofile48.txt
  00-before-pw-cli-profile48.txt
  HiFi.conf.HEAD                     (git show HEAD extraction)
  01-push.txt, 01-install-hash.txt
  02-wireplumber-restart.txt
  03-after-wpctl.txt
  03-after-pw-cli-info65.txt
  03-after-pw-cli-enumprofile65.txt
  03-after-pw-cli-profile65.txt
  03-after-pw-cli-ls-device.txt
  03-after-pw-dump65.json
  03-after-alsaucm.txt
  03-after-hashes-dpkgv.txt
  03-after-wireplumber-journal.txt

Before hashes and measured state:
  HiFi.conf md5   3fcb910477dd978262fe525139ed081d
  HiFi.conf sha256 709bac5f5a4d1f09f52bbd6a1d7ac2ffc30dfd9d6789124ee6e5d039fc20c495
  dpkg -V quectel-pi-h1-vendor:
    ??5?????? /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf
  Topology unchanged:
    Quectel-Pi-H1-tplg.bin md5 d4f2db76918c0177aea1c31f8e631c11 (27824 bytes)
    QCM6490-IDP-tplg.bin   md5 2fd1bddb9ddba0daa3cef165d01208be
  wpctl status (user p): Sinks `* 39. Dummy Output`; Sources empty.
  pw-cli profile (device 48) before: only `off` and `pro-audio`
  profiles (no HiFi/UCM profile loaded).

Committed UCM extraction and push
---------------------------------
Command:
  git show HEAD:boards/quectel-pi-h1/rootfs/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf \
    > log/2026-12-21-dp-hdmi-audio/baseline-ab/HiFi.conf.HEAD
  md5sum log/.../baseline-ab/HiFi.conf.HEAD
Expected and measured md5:
  c9ca891231285e33fcb33007500830b4  HiFi.conf.HEAD

Board push/install command:
  adb -s 44afa12f shell "mkdir -p /root/audio-baseline-ab-20261221-1021/baseline"
  adb -s 44afa12f push log/.../baseline-ab/HiFi.conf.HEAD \
    /root/audio-baseline-ab-20261221-1021/baseline/HiFi.conf.HEAD
  adb -s 44afa12f shell "cp -f /root/audio-baseline-ab-20261221-1021/baseline/HiFi.conf.HEAD \
    /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf; \
    chown root:root /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf; \
    chmod 644 /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf"
Installed file measured:
  md5    c9ca891231285e33fcb33007500830b4
  sha256 7bdb1718b7575b87179994df82aa395220a062d94ef66f13e2fb869602e4a37d

WirePlumber restart (user p, explicit runtime dir and session bus):
  adb -s 44afa12f shell "runuser -u p -- env \
    XDG_RUNTIME_DIR=/run/user/1000 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    systemctl --user restart wireplumber.service; \
    echo WP_RESTART_RC=\$?; sleep 3; \
    runuser -u p -- env XDG_RUNTIME_DIR=/run/user/1000 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    systemctl --user is-active wireplumber.service"
Result: WP_RESTART_RC=0; WirePlumber active.

After state / result
--------------------
Success. Temporary committed UCM was retained on the board; it is not a
packaged/persistent change and must not be represented as the final image.

  HiFi.conf md5    c9ca891231285e33fcb33007500830b4
  tplg md5         d4f2db76918c0177aea1c31f8e631c11 (unchanged)
  dpkg -V          still flags HiFi.conf modified (expected, manual test)
  wpctl status (user p):
    Devices: 65. Built-in Audio [alsa]
    Sinks: * 67. Built-in Audio Line Out playback (WCD9370 AUX)
    Sources: * 68. Built-in Audio On-board digital microphone (LPI_DMIC1)
              69. Built-in Audio Headset microphone
    No Dummy Output; GNOME Settings streams attach to the real sink/source.
  pw-dump/pw-cli profile (device re-enumerated 48 -> 65):
    profile 0: off (available yes)
    profile 1: "HiFi (Headphones, Headset Mic, Mic)" (available no)
    profile 2: "HiFi (Headset Mic, Line Out, Mic)" (available yes, current)
    profile 3: pro-audio (available unknown)
  Route availability from pw-dump 65:
    [Out] Line Out available unknown; [In] Mic available unknown;
    [In] Headset Mic available no; [Out] Headphones available no.
  alsaucm dump text still lists HiFi devices Headphones, Headset Mic, Mic,
  Line Out.

Note: after the WirePlumber restart the old device id 48 became stale
(Metadata) and the card re-enumerated as id 65. Therefore
`03-after-pw-cli-*48*`/`03-after-pw-dump48.json` are stale/superseded and
`*65*` files are the authoritative after state.

Conclusion
----------
Confirmed under the stated single-variable condition: restoring the
committed UCM (`c9ca8912...`) while keeping the live topology (d4f2db...)
and kernel/driver unchanged removes Dummy Output and produces the real
WCD9370 Line Out sink, the on-board DMIC source (`LPI_DMIC1`), and the
headset mic source. The live experimental UCM (`3fcb9104...`) is therefore
causally implicated in the Dummy Output state observed before this A/B.
No claim is made about playback/capture audio quality, HDMI/DP, or
persistence; the final board resources still need deb packaging.

Rollback steps (not needed now; temporary UCM was kept because the test passed)
-------------------------------------------------------------------------------
To restore the original experimental board UCM (`3fcb9104...`):
  adb -s 44afa12f push log/2026-12-21-dp-hdmi-audio/baseline-ab/00-before-HiFi.conf \
    /root/audio-baseline-ab-20261221-1021/rollback-HiFi.conf
  adb -s 44afa12f shell "cp -f /root/audio-baseline-ab-20261221-1021/rollback-HiFi.conf \
    /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf; \
    chown root:root /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf; \
    chmod 644 /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf; \
    md5sum /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf"
  # Expected rollback md5: 3fcb910477dd978262fe525139ed081d
  adb -s 44afa12f shell "runuser -u p -- env \
    XDG_RUNTIME_DIR=/run/user/1000 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    systemctl --user restart wireplumber.service"
The original experimental file is also preserved on the board at:
  /root/audio-baseline-ab-20261221-1021/current/HiFi.conf
and all pre-existing `/tmp/HiFi.*` files were left untouched.
