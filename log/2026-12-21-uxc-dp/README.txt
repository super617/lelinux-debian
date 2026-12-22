UXC DP display/audio debug log (2026-12-21)

Board: Quectel Pi H1 UXC, SSH p@192.168.3.114, user p / password p.

Network drop during DP debugging
- Board was not offline due to eth0/YT6801: the previous boot entered deep
  suspend at 16:06:55:
    systemd-logind[593]: Power key pressed short.
    systemd-logind[593]: The system will suspend now!
    NetworkManager[704]: manager: NetworkManager state is now ASLEEP
    kernel: PM: suspend entry (deep)
- After restart, eth0 came back at 192.168.3.114, 1000Mb/s full duplex,
  default route 192.168.3.1.
- On the board, installed debug-only logind drop-in (not committed to image):
    /etc/systemd/logind.conf.d/99-debug-no-suspend.conf
    [Login]
    HandlePowerKey=ignore
    HandleSuspendKey=ignore
    HandleHibernateKey=ignore
    IdleAction=ignore
  Verified with busctl properties (all "ignore").

DP video / hotplug findings
- Single USB-C DP display works: card0-DP-1 connected + enabled,
  3840x2160, link rate 540000, 4 lanes, fb0=msmdrfb; DP0 Jack=on.
- Runtime DP attach verified on current boot:
  - Boot had no display CRTC (dmesg "Cannot find any crtc or sizes" at 12s).
  - DP monitor attached at ~261s: xhci-hcd.4.auto + Genesys hub/touch
    enumerated; DP-1 became connected/enabled; fb0 switched at 264s.
  - SBU mux: gpio165=out low (enable), gpio166=out high (orientation reverse).
- DP + HDMI both connected at 3840x2160 failed modeset:
    [dpu error] LM_2, invalid DSPP_-1
    [dpu error] LM_3, invalid DSPP_-1
    [dpu error] unable to find appropriate mixers
    [dpu error] failed to reserve hw resources: -119
  sc7280 DPU has LM_0 (DSPP_0) and LM_2/LM_3 pair with no DSPP; both
  4K modesets cannot be reserved. Unplugging HDMI lets single DP light.
  This is not changed here; dual-display at lower modes was not tested.
- Runtime unplug of DP was not physically re-tested in this pass (attach
  path verified; detach uses pmic_glink_altmode safe/notify path).

DP/HDMI volume research and fix
- Both HDMI FE (MultiMedia1/PCM0) and DP FE (MultiMedia5/PCM4) have an
  AudioReach stream volume control:
    stream0.vol_ctrl0 MultiMedia1 Playback Volu  (numid 127)
    stream4.vol_ctrl4 MultiMedia5 Playback Volu  (numid 131)
  min=0, max=65535, default raw value 8192 = 0x2000 (Q13 unity gain,
  0 dB; kernel VOL_CTRL_DEFAULT_GAIN=0x2000). Max 0xffff is 8x / +18 dB.
- Chosen boost: 12288 = 0x3000 = 1.5x = about +3.5 dB, set in the
  SectionVerb EnableSequence so both stream controls are boosted
  regardless of which UCM output profile is active; restored to 8192 on
  DisableSequence.
- Verified on board after PipeWire restart:
    stream0.vol_ctrl0 = 12288
    stream4.vol_ctrl4 = 12288
  pw-play to DisplayPort and HDMI sinks: exit 0, no q6apm/qcom-apm/ASoC
  errors, PCM4p hw_params period_size=3360 buffer_size=26880.
- Potential clipping if content already peaks near 0 dBFS; if louder is
  needed, 16384 (0x4000, 2x/+6 dB) is the next step.

Commit
  b4a17c6 audio: boost HDMI and DisplayPort stream gain
  (board.env VENDOR_VER 11->12 + HiFi.conf)
- Build: ./build-firmware.sh quectel-pi-h1 -> rc=0;
  rootfs.tar HiFi.conf md5 b7a3b237f23bdb9453447b4c4586ed70 matches repo.
- Patches 0008-0010 kept excluded from the build and restored afterwards.

Follow-up
  DP hotplug dwc3 Oops fix (patch 0014, commit 9a9135b) and verification:
  see log/2026-12-21-uxc-hotplug/README.txt
