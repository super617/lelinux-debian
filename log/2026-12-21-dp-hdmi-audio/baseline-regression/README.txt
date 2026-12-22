Read-only baseline regression on adb serial 44afa12f (2026-12-21)
=================================================================

Scope
-----
Read-only / low-risk regression of the currently restored committed board UCM
baseline on serial 44afa12f. Only `adb -s 44afa12f` was used; `ebaf82c6` was
never contacted. No UCM/driver/kernel/topology edit, no service restart, no
reboot, no register access, no flashing, and no SDK/source edit was performed.
Live capture/playback tests were conditional on the board being idle; see
"Test skipped: device busy" below.

Current baseline state (measured 2026-12-21 10:27 +08:00)
--------------------------------------------------------
Kernel: Linux debian 7.2.0-qcom-next-20260826 #17quecpih1 SMP PREEMPT
  Sat Dec 19 11:14:20 UTC 2026 aarch64; uptime 1 day 14:19.

Board UCM `/usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf`:
  md5     c9ca891231285e33fcb33007500830b4   (matches committed HEAD
          baseline logged in ../baseline-ab/README.txt)
  stat    root:root mode 644, 3036 bytes, mtime 2026-12-21 10:21:31 +0800
  dpkg -V quectel-pi-h1-vendor still flags HiFi.conf modified (expected:
          temporary board-side UCM push, not packaged).

Topology (unchanged):
  Quectel-Pi-H1-tplg.bin md5 d4f2db76918c0177aea1c31f8e631c11 (27824 bytes)
  QCM6490-IDP-tplg.bin   md5 2fd1bddb9ddba0daa3cef165d01208be

/proc/asound/cards:
  0 [QuectelPiH1]: qcm6490 - Quectel-Pi-H1
  PCMs: 00-00 MultiMedia1 Playback, 00-01 MultiMedia2 Capture,
        00-02 MultiMedia3 Playback, 00-03 MultiMedia4 Capture,
        00-04 MultiMedia5 Playback.

PipeWire / WirePlumber (user p, XDG_RUNTIME_DIR=/run/user/1000):
  Devices: 65. Built-in Audio [alsa]
  Sinks: * 67. Built-in Audio Line Out playback (WCD9370 AUX) [vol: 0.40]
  Sources: * 68. Built-in Audio On-board digital microphone (LPI_DMIC1)
            69. Built-in Audio Headset microphone
  No Dummy Output.
  Active streams at collection time:
    39. GNOME Settings -> input_FL/input_FR capture from DMIC (LPI_DMIC1) active
    64. GNOME Settings -> monitor_FL/monitor_FR of Line Out playback active

alsaucm dump text:
  Verb HiFi lists devices Headphones, Headset Mic, Mic
  ("On-board digital microphone (LPI_DMIC1)"), and Line Out
  ("Line Out playback (WCD9370 AUX)").

ALSA mixer baseline (selected state):
  Jack controls: Headphone Jack=off, Mic Jack=off, DP0 Jack=off.
  Line Out path: AUX_RDAC Switch=on, LO Switch=on,
    RX INT2_1 MIX1 INP0=RX0 (enum value 5), RX INT2_2 MUX=RX1 (value 2),
    RX_MACRO RX0 MUX=AIF1_PB, RX_MACRO RX1 MUX=AIF1_PB,
    RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia3=on,off,
    MultiMedia4 Mixer TX_CODEC_DMA_TX_3=on,off, MultiMedia2 Mixer=on,off.
  Other paths: HPHL/HPHR Switch=off, HPHL/HPHR_RDAC Switch=off,
    ADC1/ADC2 Switch=off, ADC2 Volume=10, DMIC0..5 Switch=off,
    VA DMIC MUX0=DMIC0, VA DMIC MUX1=DMIC1, VA_AIF1_CAP Mixer DEC0/1=on.
  Full mixer dump: 02-pcm-mixer.txt.

dmesg baseline:
  Current `dmesg` has 1820 lines; oldest entry is t=40146.82 s, so boot-time
  audio lines have rolled out of the current ring buffer. Grep of current
  dmesg for wcd|q6apm|qcom-apm|soundwire|asoc|Headset Jack|audio-codec|sdw
  returned no matches (GREP_RC=1).
  Boot-time lines are present in `journalctl -k`:
    wcd937x_codec audio-codec-0: missing qcom,mbhc-buttons-vthreshold-microvolt entry
    qcom-soundwire 3230000.soundwire: din-ports (3) mismatch with controller (4)
    qcom-soundwire 3210000.soundwire: din-ports (0) mismatch with controller (1)
    qcom-soundwire 3210000.soundwire: dout-ports (5) mismatch with controller (6)
    wcd937x_codec audio-codec-0: bound sdw:2:0:0217:010a:00:4 (...)
    wcd937x_codec audio-codec-0: bound sdw:3:0:0217:010a:00:3 (...)
    input: Quectel-Pi-H1 Headset Jack as .../sound/card0/input5
  No new runtime q6apm graph error was triggered because no playback or
  capture test was run.

Test skipped: device busy
------------------------
The board audio PCMs were already open and RUNNING by PipeWire user p
(pid 7815) at collection time:
  /proc/asound/card0/pcm1c/sub0/status: state: RUNNING, owner_pid 7815
    hw_params: MMAP_INTERLEAVED, S16_LE, channels 2, rate 48000
  /proc/asound/card0/pcm2p/sub0/status: state: RUNNING, owner_pid 7815
    hw_params: MMAP_INTERLEAVED, S16_LE, channels 2, rate 48000
  pcm0p, pcm3c, pcm4p: closed.
PipeWire also showed active GNOME Settings streams on the DMIC source and the
Line Out sink monitor. Because the device was occupied and idle/exclusive
safety could not be confirmed, `speaker-test -D hw:0,2` and
`arecord -D hw:0,1 ...` were NOT run. No WAV files, RMS, or peak values were
produced, and opening the device / background noise was not treated as
audible verification.

Evidence files (host)
---------------------
  00-state.txt          hashes, stat, cards/PCM list, dpkg -V, audio processes
  01-wpctl-alsaucm-dmesg.txt  wpctl status, alsaucm dump, dmesg grep
  02-pcm-mixer.txt      full /proc/asound PCM status/hw_params, dmesg check,
                        full amixer contents
  03-dmesg-check.txt    dmesg line count/head/tail, kernel journal audio lines,
                        uname/uptime

Unverified
----------
- Playback via `speaker-test -D hw:0,2` and capture via
  `arecord -D hw:0,1` were not executed; audible output, record content,
  RMS/peak and graph-state behavior under active playback/capture remain
  unverified in this run.
- HDMI/DP audio, line-out gain A/B and clipping, jack hotplug, and
  persistence of the temporary UCM (it stays manually installed and dpkg -V
  flags it) were not tested here.

No changes were made; no rollback is needed.
