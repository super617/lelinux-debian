Analog audio baseline regression on adb serial 44afa12f (2026-12-21)
===================================================================

Scope / constraints
-------------------
- Only `adb -s 44afa12f` was used. `ebaf82c6` was never contacted.
- Read instructions: skills/audio-wcd9370/SKILL.md,
  ../baseline-ab/README.txt, and baseline-regression/README.txt.
- No UCM, mixer, topology, kernel, service, package, reboot, flash or
  source-code change was made. Analysis scripts read-only on the WAV file.
- Pure analog baseline regression: `speaker-test -D hw:0,2` playback and
  `arecord -D hw:0,1` capture, with the committed baseline UCM currently
  installed on the board.

Gate check before tests (2026-12-21 10:31:21 +0800)
---------------------------------------------------
Command: adb -s 44afa12f shell (script captured in 10-state-before.txt)
Result:
  pcm0p closed
  pcm1c closed   (PCM1 capture)
  pcm2p closed   (PCM2 playback)
  pcm3c closed
  pcm4p closed
  fuser /dev/snd/pcmC0D1c /dev/snd/pcmC0D2p: no users
  wpctl status (user p): Streams section empty; no active user streams.
  PipeWire/WirePlumber processes running but holding no PCMs.
Gate passed: PCM1 capture and PCM2 playback both closed, no active streams.

Backup / baseline state
-----------------------
Host evidence directory:
  log/2026-12-21-dp-hdmi-audio/baseline-regression/

Kernel / uptime:
  Linux debian 7.2.0-qcom-next-20260826 #17quecpih1 SMP PREEMPT
  Sat Dec 19 11:14:20 UTC 2026 aarch64
  uptime: 1 day, 14:23 (at 10:31:21 +0800)

Board UCM:
  /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf
  stat:   -rw-r--r-- root root 3036 Dec 21 10:21
  md5:    c9ca891231285e33fcb33007500830b4
  sha256: 7bdb1718b7575b87179994df82aa395220a062d94ef66f13e2fb869602e4a37d
  conf.d/qcm6490/Quectel-Pi-H1.conf md5: 4c9fbefb77b95075502fc129b3ed6a29
  dpkg -V quectel-pi-h1-vendor:
    ??5?????? /usr/share/alsa/ucm2/Qualcomm/qcm6490/Quectel-Pi-H1/HiFi.conf
    (expected: temporary board-side UCM push, not packaged)

Topology (unchanged):
  Quectel-Pi-H1-tplg.bin md5 d4f2db76918c0177aea1c31f8e631c11 (27824 bytes)
  QCM6490-IDP-tplg.bin   md5 2fd1bddb9ddba0daa3cef165d01208be

/proc/asound/cards:
  0 [QuectelPiH1]: qcm6490 - Quectel-Pi-H1
/proc/asound/pcm:
  00-00 MultiMedia1 Playback
  00-01 MultiMedia2 Capture
  00-02 MultiMedia3 Playback
  00-03 MultiMedia4 Capture
  00-04 MultiMedia5 Playback

Mixer state (selected, see 14-amixer-contents-before.txt):
  AUX_RDAC Switch=on, LO Switch=on
  RX INT2_1 MIX1 INP0=5 (RX0), RX INT2_2 MUX=2 (RX1)
  RX_MACRO RX0 MUX=1 (AIF1_PB), RX_MACRO RX1 MUX=1 (AIF1_PB)
  HPHL Switch=off, HPHR Switch=off

PipeWire (user p):
  Device 65 Built-in Audio [alsa]
  Sink 67 Built-in Audio Line Out playback (WCD9370 AUX)
  Sources 68 On-board digital microphone (LPI_DMIC1),
          69 Headset microphone

dmesg timeline before tests
---------------------------
Full snapshot saved: 13-dmesg-before.txt (1820 lines, oldest t=40561.872405 s,
newest t=138207.924710 s at collection time; ring buffer has rolled over
boot-time audio lines).
Audio grep on current dmesg before test:
  dmesg | grep -Ei "wcd937x|q6apm|qcom-apm|soundwire|asoc|Headset Jack|audio-codec|sdw|q6prm|lpass"
  GREP_RC=1 (no matches; expected because boot lines rolled out).

Test 1: playback speaker-test (2026-12-21 10:31:39 +0800)
---------------------------------------------------------
Command (on board):
  timeout 20 speaker-test -D hw:0,2 -c2 -t sine -l1
Exit code: SPEAKER_TEST_RC=0
Raw output:
  speaker-test 1.2.14

  Playback device is hw:0,2
  Stream parameters are 48000Hz, S16_LE, 2 channels
  Sine wave rate is 440.0000Hz
  Rate set to 48000Hz (requested 48000Hz)
  Buffer size range from 960 to 130560
  Period size range from 480 to 16320
  Periods = 4
  was set period_size = 12000
  was set buffer_size = 48000
   0 - Front Left
   1 - Front Right
  Time per period = 5.252666
Full raw capture: 20-speaker-test.txt
Scope note: exit 0 confirms ALSA/q6apm accepted the stream and ran to
completion; audible sound level was not measured and is not claimed here.

Test 2: capture arecord (2026-12-21 10:31:50 +0800)
---------------------------------------------------
Command (on board):
  timeout 20 arecord -D hw:0,1 -f S16_LE -r 48000 -c2 -d 5 /tmp/br-dmic.wav
Exit code: ARECORD_RC=0
Raw output:
  Recording WAVE '/tmp/br-dmic.wav' : Signed 16 bit Little Endian, Rate 48000 Hz, Stereo
Board file: /tmp/br-dmic.wav 960044 bytes
Pulled to host:
  21-dmic-hw0,1-48k-s16le-c2-5s.wav (960044 bytes)
Full command/raw capture: 21-arecord.txt

WAV analysis (host, read-only; 22-wav-analysis.txt)
---------------------------------------------------
Format: 2 channels, 16-bit LE, 48000 Hz, 240000 frames, 5.000 s
--- Full recording ---
ch0: rms_lsb=238.897  peak_lsb=8424  min=-1353 max=8424 mean=-3.487
ch1: rms_lsb=238.884  peak_lsb=8423  min=-1354 max=8423 mean=-3.487
--- After dropping first 0.5 s (216000 frames) ---
ch0: rms_lsb=191.861  peak_lsb=1059  min=-973 max=1059 mean=-0.527
ch1: rms_lsb=191.860  peak_lsb=1057  min=-972 max=1057 mean=-0.526
--- Max 0.25 s window RMS after 0.5 s ---
ch0: 248.551 lsb
ch1: 248.545 lsb
No acoustic stimulus was applied. These numbers only describe what the
device opened and recorded; they do not demonstrate microphone pickup or
audible functionality.

After tests state / dmesg comparison
------------------------------------
State after (10:32:08 +0800, 30-state-after.txt):
  pcm0p/pcm1c/pcm2p/pcm3c/pcm4p all closed again.
  UCM md5 unchanged c9ca891231285e33fcb33007500830b4.
  Topology md5 unchanged d4f2db76918c0177aea1c31f8e631c11.
  amixer contents identical to before (34-amixer-diff.txt empty, diff rc 0).
  wpctl status: same Device 65, Sink 67, Sources 68/69, no active streams.

dmesg diff before vs after (13-dmesg-before.txt vs 31-dmesg-after.txt):
  32-dmesg-new.txt shows one new line in the ring buffer:
    > [138250.830836] regdmn_map_country_to_vos_regdmn: get regdmn for XX failed
  (one oldest line rolled out). This is a WiFi regdomain message, not audio.
  Audio/graph term grep over new lines: none
    NO_AUDIO_OR_GRAPH_LINES_IN_NEW_DMESG
  No new wcd937x / q6apm / qcom-apm / soundwire / ASoC / graph error.

Evidence files in this directory
--------------------------------
  10-state-before.txt             PCM status, hw_params, owner/process check
  11-backup-before.txt            UCM hashes/stat, topology md5, dpkg -V,
                                  cards/pcm, dmesg marker/count
  12-wpctl-alsaucm-mixer-before.txt  wpctl status, alsaucm dump, key mixer
  13-dmesg-before.txt             full dmesg snapshot (1820 lines)
  14-amixer-contents-before.txt   full amixer contents (1299 lines)
  20-speaker-test.txt             command, exit code, raw output
  21-arecord.txt                  command, exit code, raw output, adb pull
  21-dmic-hw0,1-48k-s16le-c2-5s.wav  recorded WAV
  22-wav-analysis.txt             WAV RMS/peak results
  30-state-after.txt              PCM/UCM/topology/wpctl after tests
  31-dmesg-after.txt              full dmesg snapshot after tests
  32-dmesg-new.txt                dmesg diff and audio-term grep
  33-amixer-contents-after.txt    full amixer contents after
  34-amixer-diff.txt              amixer before/after diff (empty)

Unverified / not claimed
------------------------
- Audible output from speaker-test was not measured (no acoustic/level or
  external recorder measurement; only ALSA exit 0 and no new kernel errors).
- Microphone/DMIC pickup was not verified: no acoustic stimulus was applied,
  so only device open, capture completion, and RMS/peak numbers are reported.
- HDMI/DP audio, line-out gain A/B, clipping, jack hotplug, and persistence
  of the temporary UCM (dpkg -V still flags it) were not tested.
- No changes were made on board or in SDK source; no rollback needed.
