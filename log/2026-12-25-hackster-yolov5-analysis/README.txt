Hackster YOLOv5-on-Quectel-Pi-H1: static conclusions and NPU/QNN TODO
Date: 2026-12-25
Sibling files:
  log/2026-12-25-hackster-yolov5-analysis/taskA-sdk-static.md
      per-claim static audit with file paths and line numbers
  log/2026-12-25-hackster-yolov5-analysis/hackster-article.md
      sanitized local copy of the article text
Related evidence:
  log/2026-12-23-npu-investigation/README.txt (+ agent1-board.md, agent2-apt-repo.md)
  log/2026-12-23-npu-apt-trial/task1-fastcv.md, task2-candidates.md, task3-fastcv-cdsp.md
  skills/known-issues/SKILL.md (F5-F7, NPU row, work order)

Board state: current board is offline (adb devices empty; last observed as
05c6:9008 QDL/EDL in log/2026-12-23-npu-apt-trial/task1-fastcv.md section 9).
Nothing in this document was retested on hardware; all statements are static
findings or cite earlier logs.

1. Article tech-stack conclusions on the current Debian SDK
-----------------------------------------------------------
- Article claim 1 (prebuilt Debian 13 ships QNN 2.29 vs Edge Impulse QNN 2.47
  ABI mismatch crashing libQnnTFLiteDelegate.so): does NOT exist in this SDK.
  The SDK builds its own Debian rootfs (debian/recipes/rootfs.yaml) and installs
  no QNN/QAIRT/Edge Impulse package (out/quectel-pi-h1/rootfs.tar dpkg status
  has none; QLI apt index has no qnn/snpe/qairt package either). The vendor
  prebuilt Debian image from the article was not available locally.
  The version-mixing risk remains: if a QNN/QAIRT runtime is added, pin ONE
  version across the .eim model, libQnnTFLiteDelegate / QNN EP, libQnnHtp* and
  V68 skel. Pi-H1 Yocto already records a 2.40 libQnnHtp.so vs 2.47 skel crash,
  so 2.47 vs 2.50 is the same class of risk as the article's 2.29 vs 2.47.
- Article claim 2 (build with Quectel Pi-H1-Linux-SDK Yocto, buildconfig
  QSM565DWF ... DEBIAN/UBUNTU/LINUX): NOT APPLICABLE. This SDK is Debian +
  debos; le2.1/meta-qcom is kept only as the kernel pin and the tracked Yocto
  layer meta-quectel was dissolved into boards/quectel-pi-h1 on 2026-12-16.
  Pi-H1-Linux-SDK is a separate Yocto tree in the adjacent directory.
- Article claim 3 (QCM6490_dspso.zip /usr/lib/dsp app firmware vs
  QCM6490_fw.zip CDSP RTOS mismatch, fixed in hexagon-dsp-binaries_%.bbappend):
  NOT PRESENT in the current Debian image. firmware-qcom-dsp and
  hexagon-dsp-binaries-* are both built from the same Debian source
  hexagon-dsp-binaries at the same version 0~20261019-1~bpo13+1. Paths differ
  from the article too: no /usr/lib/dsp and no /usr/lib/firmware/updates/qcom/
  qcs6490; binaries live under /usr/share/hexagon-dsp/... and
  /usr/lib/firmware/qcom/qcm6490/... . In the separate Pi-H1 Yocto tree both
  zips and the bbappend still exist; sampled overlapping app files hash
  identically, so the specific zip mismatch cannot be reproduced there either,
  but the base hexagon-dsp-binaries_20251125 vs 2026-11-17 zip split is still a
  latent risk in that tree.
- Article claim 4 (HDMI/LT9611UXC vs LT9611UXD driver bug, 1440p): already
  solved by a different design. Current kernel is 7.2.0-qcom-next-20260826;
  the board uses the vendored UXD driver plus in-tree lontium-lt9611uxc with
  arbitration/EDID patches (known-issues I5). The article's mainline 2026
  lontium-lt9611uxd.c GPIO-release bug is not the driver used here. 1440p is
  present in the current in-tree lontium-lt9611uxc.c; UXD was verified at
  2560x1440 and UXC at 1920x1080 (UXC 1440p not separately verified on board).
- Article claim 5 (disable auto-suspend by masking sleep/suspend.target):
  NOT APPLICABLE. Current rootfs does not mask systemd sleep targets; the SDK
  instead fixed the suspend hang (USB wakeup + udev rule + resume script) and
  verified suspend/resume on 2026-12-18 (known-issues I7,
  log/2026-12-18-suspend-wake/).
- Article claim 6 (QCS6490 is Hexagon V66): FACTUALLY WRONG. QCS6490/QCM6490 is
  Hexagon/HTP V68 (V66 corresponds to QCS615). meta-qcom QAIRT maps qcm6490 to
  hexagon-v68; Pi-H1 qcom-ml.inc sets HEXAGON_VERSION = "v68".
- Supporting NPU findings from 2026-12-23: FastRPC/CDSP and ADSP remoteproc are
  healthy on hardware; fastrpc_test -d 3 passed 3/3 only after a /tmp symlink
  workaround. Default fastrpc_test fails 0x80000600 because
  /usr/share/hexagon-dsp/conf.d/*.yaml has no machine entry for
  "Quectel Pi H1"; the QAIRT recipe installs skels under /usr/share/qcom/qcm6490
  while Debian fastrpc looks under /usr/share/hexagon-dsp. FastCV 1.8.12 is
  installed and fastcv_simple_test64 returns 0, but in CPU mode
  (FASTCV_OP_CPU_PERFORMANCE), not on CDSP.

2. TODO list (with acceptance criteria and evidence)
----------------------------------------------------
a. Package QAIRT/QNN userspace into the image as .deb per vendor-packaging rule
   - Build a local-repo deb (repo_put/aptlocalrepo), never copy files into the
     rootfs. Pin ONE QAIRT/QNN version and keep it aligned with the model and
     skel version: meta-qcom recipe is 2.50.0.260828, Pi-H1 Yocto is
     2.47.0.260601, Edge Impulse .eim in the article is 2.47; mixing is an ABI
     risk. QCS6490 must use Hexagon/HTP V68 skels.
   - Evidence: le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb
     (lines 77-78, 140); Pi-H1 qcom-ml.inc:1,9;
     skills/vendor-packaging/SKILL.md;
     log/2026-12-25-hackster-yolov5-analysis/taskA-sdk-static.md sections 2.3-2.4;
     log/2026-12-23-npu-investigation/README.txt section 5.
   - Acceptance: on-board qnn-net-run or an Edge Impulse .eim runs on HTP/CDSP
     (remote_handle_open/invoke on /dev/fastrpc-cdsp, non-CPU path), with the
     full version set and command/log recorded under log/<date>-<topic>/.

b. Fix Hexagon DSP library lookup and skel path alignment
   - Add a `Quectel Pi H1` machine mapping to
     /usr/share/hexagon-dsp/conf.d/*.yaml (e.g. DSP_LIBRARY_PATH:
     qcm6490/Thundercomm/RB3gen2/dsp), and align QAIRT skel installation
     (/usr/share/qcom/qcm6490/... in the recipe) with the path Debian fastrpc
     1.0.10 searches under /usr/share/hexagon-dsp/...
   - Evidence: log/2026-12-23-npu-investigation/README.txt section 3 and
     agent1-board.md; log/2026-12-23-npu-apt-trial/task1-fastcv.md;
     log/2026-12-23-npu-apt-trial/task2-candidates.md section 1.
   - Acceptance: WITHOUT clearing /tmp symlinks, default `fastrpc_test -d 3`
     passes 3/3; FastCV default client using FASTCV_OP_EXT_QDSP/EXT_CDSP passes
     on CDSP (current fastcv_simple_test64 only proves CPU mode).

c. Reproduce the article Edge Impulse workflow (optional)
   - Package/install Edge Impulse Linux runner, edge_impulse_linux Python SDK,
     OpenCV/PyAudio/sox and camera verification; keep its QNN/QAIRT/QNN-EP
     version aligned with item a.
   - Evidence: article hackster-article.md; skills/vendor-packaging/SKILL.md;
     taskA-sdk-static.md section 2.3 (none of these packages exist in the
     current rootfs).
   - Acceptance: edge-impulse-linux-runner --model-file ... and Python
     multi_model.py run two .eim models on NPU/CDSP with inference logs and
     version list recorded; if only CPU falls back, mark as fail.

d. Keep firmware/skel versions consistent
   - Do NOT manually copy Pi-H1 Yocto QCM6490_fw.zip / QCM6490_dspso.zip into
     the current image (hashes differ from the Debian-backports blobs).
     Track backports hexagon-dsp-binaries; candidate 0~20261124-1~bpo13+1 still
     has no `Quectel Pi H1` yaml mapping. Re-test CDSP/QAIRT after any upgrade.
   - Evidence: taskA-sdk-static.md section 3.2 and 7 items 2-3;
     log/2026-12-23-npu-apt-trial/task2-candidates.md section 1.
   - Acceptance: after an upgrade, re-run item b checks and NPU inference; record
     the package versions and results.

e. Explicitly NOT needed in this SDK
   - Article LT9611UXC/UXD kernel edits, auto-suspend target masking, and Yocto
     buildconfig flow are not applicable or are already solved by the existing
     display/suspend implementations (see conclusions above). Do not port them.
