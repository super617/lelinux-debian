# Task 2 — NPU/CDSP apt candidate inspection (read-only) — 2026-12-23

Board: adb serial `ebaf82c6` (Quectel Pi H1; `/proc/device-tree/model` = `Quectel Pi H1`,
compatible = `quectel,pi-h1 qcom,qcs6490-idp qcom,qcm6490 qcom,qcs6490`).
Kernel/OS: `Linux debian 7.2.0-qcom-next-20260826 #19quecpih1` / Debian 13 trixie.
Constraint: no package installed; all probe files were created under `/tmp/debprobe`
on the board and deleted at the end. No other board was touched.

## Conclusions (summary)

1. **Backports `hexagon-dsp-binaries` / `-qualcomm-qcm6490-idp` 0~20261124-1~bpo13+1**
   - Candidate exists in trixie-backports (900 > installed 0~20261019 at 100).
   - `hexagon-dsp-binaries` candidate contains only docs/lintian files (no yaml).
   - `hexagon-dsp-binaries-qualcomm-qcm6490-idp` candidate still ships the same yaml:
     machine key `"Qualcomm Technologies, Inc. QCM6490 IDP"` with
     `DSP_LIBRARY_PATH: qcm6490/Qualcomm/QCM6490-IDP/dsp`.
   - Extracted trees grepped for `quectel` / `pi-h1` / `pi h1` → **no match**.
   - New upstream release adds/changes machines for Talos Lyra EVK, Kalambo CRD,
     SA8797P Ride etc.; qcs6490 change is only "update ADSP modules for RUBIK Pi 3".
     There is **no** new Quectel Pi H1 machine mapping in this version.

2. **Candidate usefulness for NPU/CDSP calls**
   - **`libfastrpc-dev` 1.0.10-1qli1~bpo13+1** (matches installed `libfastrpc1`
     1.0.10-1qli1~bpo13+1). Contents: headers only (`/usr/include/fastrpc/*.h`)
     plus `.so` symlinks in `/usr/lib/aarch64-linux-gnu`; no `.a`, no `.pc`.
     **Directly useful only if we compile/link our own FastRPC client** against
     the already installed `libfastrpc1` / `fastrpc-support` (headers define
     `remote_handle64`, `remote_session_control`, `rpcmem`, `dspqueue`, etc.).
     No runtime effect by itself. **Worth installing only for building test/client
     code; otherwise skip.**
   - **`mesa-teflon-delegate` 26.1.6-1~bpo13+1** contains one file
     `/usr/lib/teflon/libteflon.so` (11 MB), exports
     `tflite_plugin_create_delegate` / `tflite_plugin_destroy_delegate`.
     NEEDED libs are only `libz`, `libzstd`, `libdrm`, `libexpat`, `libm`, `libc`
     (no libfastrpc / libcdsprpc / libcdsp). It embeds Mesa Gallium pieces and
     opens `/dev/dri` (strings include `msm: driver missing`, `kgsl: driver missing`,
     `etnaviv`, `panfrost`, `v3d`; `/dev/dri/renderD128` exists on the board).
     This is a **GPU/TFLite delegate (Mesa)**, not an NPU/CDSP path. It does not
     call FastRPC or Hexagon DSP. **Not directly helpful for NPU/CDSP**; only an
     optional GPU TFLite experiment (version matches installed Mesa 26.1.6).
   - **`qcom-sensors-*` / `sensinghub` / `libsensinghub*` 2.1.1 / 2.3.4** are the
     Qualcomm Sensors / Sensing Hub userspace stack (sensor API protobufs,
     sensor daemon + `/etc/sensors/config/*.json`, session client). They use
     `libfastrpc1` for the sensor daemon but are **not** an NPU/CDSP compute API.
     `qcom-sensors-core`, `-core-dev`, `-services`, `-registry` candidates are
     transitional packages containing only docs; test-apps are sensor utilities.
     Not directly helpful for NPU/CDSP/FastCV calls; skip for this purpose.
     (Their extra deps `libqcci1`, `libqencdec1`, `libqmi-common1`,
     `libqmi-framework-dev` are available from QLI but not installed.)

3. **Pre-install FastCV-related skels under `/usr/share/hexagon-dsp`** (read-only)
   - Installed hexagon-dsp package version at probe time: `0~20261019-1~bpo13+1`.
   - `qcs6490/radxa/dragon-q6a/dsp/cdsp/` has the richer FastCV/NN set:
     `libcvpdsp_2_1.so`, `libcvpdsp_2_1_intermediate.so`, `libnn_preproc.so`,
     `libnn_preproc_postproc.so`, `libvpp_svc_skel.so`,
     `libdsp_streamer_{add_constant,binning,vpt}.so`, `libhcp_rpc_skel.so`,
     `fastrpc_shell_3`, `fastrpc_shell_unsigned_3`.
   - `qcm6490/Thundercomm/RB3gen2/dsp/cdsp/` has
     `libcvpdsp_2_1.so`, `libcvpdsp_2_1_intermediate.so`,
     `libvpp_svc_skel.so`, `libhcp_rpc_skel.so`, `fastrpc_shell_3`,
     `fastrpc_shell_unsigned_3` (no `libnn_preproc*.so`).
     This directory is also what `qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp` and
     `qcs6490/Thundercomm/RubikPi3/dsp/cdsp` symlink to.
   - No files were changed by this probe; task 1's hexagon-dsp upgrade must be
     checked against these paths (20261124 only updates RubikPi3 ADSP modules on
     qcs6490 per changelog, not radxa dragon-q6a cdsp).

## Commands executed for download (board)

```sh
adb -s ebaf82c6 shell 'mkdir -p /tmp/debprobe; cd /tmp/debprobe; \
  apt-get download hexagon-dsp-binaries=0~20261124-1~bpo13+1 \
  hexagon-dsp-binaries-qualcomm-qcm6490-idp=0~20261124-1~bpo13+1'
# output:
# Get:1 http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 hexagon-dsp-binaries all 0~20261124-1~bpo13+1 [20.7 kB]
# Get:2 http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 hexagon-dsp-binaries-qualcomm-qcm6490-idp all 0~20261124-1~bpo13+1 [20.3 kB]
# Fetched 41.0 kB in 1s (61.5 kB/s)

adb -s ebaf82c6 shell 'cd /tmp/debprobe; apt-get download libfastrpc-dev mesa-teflon-delegate \
  qcom-sensors-api qcom-sensors-api-dev qcom-sensors-core qcom-sensors-core-dev \
  qcom-sensors-services qcom-sensors-test-apps qcom-sensors-test-core \
  qcom-sensors-test-core-dev qcom-sensors-registry sensinghub \
  sensinghub-sensors-daemon sensinghub-session-client libsensinghub1 libsensinghub-dev'
# output:
# Get:1 http://deb.debian.org/debian trixie-backports/main arm64 mesa-teflon-delegate arm64 26.1.6-1~bpo13+1 [1,053 kB]
# Get:2 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 libfastrpc-dev arm64 1.0.10-1qli1~bpo13+1 [35.7 kB]
# Get:3 ... libsensinghub1 2.3.4-0qli1~bpo13+1 [327 kB]
# Get:4 ... libsensinghub-dev 2.3.4-0qli1~bpo13+1 [177 kB]
# Get:5 ... sensinghub 2.3.4-0qli1~bpo13+1 [4,872 B]
# Get:6 ... sensinghub-sensors-daemon 2.3.4-0qli1~bpo13+1 [70.8 kB]
# Get:7 ... sensinghub-session-client 2.3.4-0qli1~bpo13+1 [25.7 kB]
# Get:8 ... qcom-sensors-api 2.1.1-0qli1~bpo13+1 [202 kB]
# Get:9 ... qcom-sensors-api-dev 2.1.1-0qli1~bpo13+1 [101 kB]
# Get:10 ... qcom-sensors-core 2.1.1-0qli1~bpo13+1 [12.9 kB]
# Get:11 ... qcom-sensors-core-dev 2.1.1-0qli1~bpo13+1 [12.9 kB]
# Get:12 ... qcom-sensors-services 2.1.1-0qli1~bpo13+1 [12.9 kB]
# Get:13 ... qcom-sensors-test-apps 2.1.1-0qli1~bpo13+1 [156 kB]
# Get:14 ... qcom-sensors-test-core 2.1.1-0qli1~bpo13+1 [182 kB]
# Get:15 ... qcom-sensors-test-core-dev 2.1.1-0qli1~bpo13+1 [21.4 kB]
# Get:16 ... qcom-sensors-registry 2.1.1-0qli1~bpo13+1 [12.9 kB]
# Fetched 2,409 kB in 5s (524 kB/s)

# extraction for inspection (inside board /tmp/debprobe):
#   mkdir -p ext ext2
#   for d in hexagon-dsp-binaries_*.deb hexagon-dsp-binaries-qualcomm-qcm6490-idp_*.deb; do dpkg-deb -x "$d" ext; done
#   for d in <all task2 debs>; do dpkg-deb -x "$d" ext2; done
```

## Raw outputs

### 1) Board environment, sources, task-1 apt policy and changelog
```text
### board
Linux debian 7.2.0-qcom-next-20260826 #19quecpih1 SMP PREEMPT Wed Dec 23 03:48:36 UTC 2026 aarch64 GNU/Linux
PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
NAME="Debian GNU/Linux"
VERSION_ID="13"
VERSION="13 (trixie)"
VERSION_CODENAME=trixie
model: Quectel Pi H1
compatible: quectel,pi-h1 qcom,qcs6490-idp qcom,qcm6490 qcom,qcs6490 
### sources
--- /etc/apt/sources.list.d/debian-backports.sources
# Debian backports
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie-backports
Components: main contrib non-free non-free-firmware
Enabled: yes
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
--- /etc/apt/sources.list.d/debian.sources
# Debian archive
Types: deb
URIs: http://deb.debian.org/debian/
Suites: trixie
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
Enabled: yes

# Debian stable updates
Types: deb
URIs: http://deb.debian.org/debian/
Suites: trixie-updates
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
Enabled: yes

# Debian security updates
Types: deb
URIs: http://deb.debian.org/debian-security/
Suites: trixie-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
Enabled: yes
--- /etc/apt/sources.list.d/qli.sources
# Qualcomm Linux repository
Types: deb
URIs: https://deb.debusine.qualcomm.com/qualcomm/qli
Suites: trixie
Components: main contrib non-free-firmware non-free
Enabled: yes
Signed-By:
 -----BEGIN PGP PUBLIC KEY BLOCK-----
 .
 mDMEag8p/xYJKwYBBAHaRw8BAQdAdB6JSNF1OXxnsTgp4VTUekW52BM7e6ZQVRsq
 QT5QDaS0JEFyY2hpdmUgc2lnbmluZyBrZXkgZm9yIHF1YWxjb21tL3FsaYiQBBMW
 CgA4FiEEOwuFfyf8aPE5SQakb8qSvoHfw8IFAmoPKf8CGwMFCwkIBwIGFQoJCAsC
 BBYCAwECHgECF4AACgkQb8qSvoHfw8Lz1gEA9XocADbvqUgZQc0LceThn7vMI98d
 kTJoiInuulQ6rEUBANo+GOKILH71VRnZ5jWtsu7IlVk7oUMlTtC0eE5tcBwB
 =bX6V
 -----END PGP PUBLIC KEY BLOCK-----
### task1 apt-cache policy
=== hexagon-dsp-binaries ===
hexagon-dsp-binaries:
  Installed: 0~20261019-1~bpo13+1
  Candidate: 0~20261124-1~bpo13+1
  Version table:
     0~20261124-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
 *** 0~20261019-1~bpo13+1 100
        100 /var/lib/dpkg/status
=== hexagon-dsp-binaries-qualcomm-qcm6490-idp ===
hexagon-dsp-binaries-qualcomm-qcm6490-idp:
  Installed: 0~20261019-1~bpo13+1
  Candidate: 0~20261124-1~bpo13+1
  Version table:
     0~20261124-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
 *** 0~20261019-1~bpo13+1 100
        100 /var/lib/dpkg/status
### task1 changelog excerpt
hexagon-dsp-binaries (0~20261124-1~bpo13+1) trixie-backports; urgency=medium

  * Rebuild for trixie-backports.

 -- Robie Basak <robie.basak@oss.qualcomm.com>  Tue, 08 Dec 2026 15:59:13 +0000

hexagon-dsp-binaries (0~20261124-1) unstable; urgency=medium

  * New upstream release:
    - conf: add DSP_LIBRARY_PATH for Talos Lyra EVK
    - config: convert Link: entries to Reuse:
    - config: describe target machines in config.txt
    - config: install matching adsp1 binaries for SA8797P Ride
    - eliza: update ADSP, CDSP  dynamic modules for Eliza-MTP platform
    - kalambo: add links for Kalambo CRD platform
    - nord: update hpass dynamic modules for SA8797P-Ride-Embedded platform
    - nord: update machine name for SA8797P-Ride platform.
    - qcs6490: update ADSP modules for RUBIK Pi 3
    - schema: move to the top-level directory
    - scripts/check: fail if git file listing fails
    - scripts/checkfw: report warnings as GitHub annotations
    - scripts: add Reuse: config.txt entries
    - scripts: drop Link: config.txt entries
    - scripts: drop static conf.d YAML files support
    - scripts: generate conf.d target configuration from config.txt
    - shikra: update CDSP dynamic modules for shikra platform
    - sm8750: update ADSP dynamic modules for SM8750-MTP platform
  * New linux-firmware release 20261124:
    - copy-firmware: allow partial installations
    - qcom: update ADSP firmware for sm8750 platform
    - qcom: update ADSP, CDSP firmware for eliza platform
    - qcom: update CDSP firmware for shikra platform
    - qcom: update Rubik Pi 3 ADSP firmware
    - qcom: Update the ThinkPad T14s G6 CDSP
    - qcom:x1e80100: Support for Lenovo Yoga Slim7 Snapdragon platform CDSP
    - Update HPASS firmware for Qualcomm nord platform.
  * New binary packages:
    - hexagon-dsp-binaries-qualcomm-kalambo-crd
    - hexagon-dsp-binaries-qualcomm-sa8797p-ride
    - hexagon-dsp-binaries-qualcomm-talos-lyra-evk
  * Removed binary packages:
    - hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded

  [ Loïc Minier ]
  * d/check-symlinks: disable apt_pkg to parse control
  * d/check-symlinks: strip substvars before parsing

  [ Dmitry Baryshkov ]
  * d/release-update: name new and removed binary packages
  * d/regen.sh: follow the new config.txt format
  * d/regen.sh: describe packages using Machine: names
  * d/copyright: adapt for the conf/schema files move
  * d/control: add transitional package for SA8797P Ride Embedded

 -- Dmitry Baryshkov <dbaryshkov@gmail.com>  Tue, 01 Dec 2026 13:53:35 +0200

hexagon-dsp-binaries (0~20261019-1~bpo13+1) trixie-backports; urgency=medium

  * Rebuild for trixie-backports.

 -- Loïc Minier <loic.minier@oss.qualcomm.com>  Wed, 28 Oct 2026 18:00:11 +0100

hexagon-dsp-binaries (0~20261019-1) unstable; urgency=medium

  * New upstream release:
    - config: fix whitespace
    - config: sort sections
    - eliza: add ADSP dynamic modules for Eliza-MTP platform
    - eliza: add links for eliza CQS EVK Platform
    - glymur: update adsp dynamic modules for Glymur-CRD platform
    - hawi: add ADSP dynamic modules for Hawi-MTP platform
    - hawi: add CDSP dynamic modules for Hawi-MTP platform
    - maili: add ADSP dynamic modules and CDSP links for Maili-MTP platform
    - nord: add hpass dynamic modules for SA8797P-Ride-Embedded platform
    - nord: add nsp dynamic modules for SA8797P-Ride-Embedded platform
    - qcm2290:add links for Arduino Imola platform
    - qcom: update ADSP firmware for x1e80100 platform
    - qcs615: update audio dynamic modules for QCS615 RIDE platform
    - qcs6490: update ADSP modules for RUBIK Pi 3
    - qcs8300: add links for Monaco Draco EVK platform
```

### 2) Hexagon DSP candidate listings + extracted yaml + task-2 dpkg-deb -c listings
```text
### dpkg-deb -c newer hexagon candidates
=== hexagon-dsp-binaries_0~20261124-1~bpo13+1_all.deb ===
drwxr-xr-x root/root         0 2026-12-09 00:59 ./
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/doc/hexagon-dsp-binaries/
-rw-r--r-- root/root       531 2026-11-25 18:41 ./usr/share/doc/hexagon-dsp-binaries/README.Debian
-rw-r--r-- root/root      1507 2026-11-25 06:25 ./usr/share/doc/hexagon-dsp-binaries/WHENCE.gz
-rw-r--r-- root/root      4190 2026-12-09 00:59 ./usr/share/doc/hexagon-dsp-binaries/changelog.Debian.gz
-rw-r--r-- root/root    143049 2026-12-09 00:59 ./usr/share/doc/hexagon-dsp-binaries/copyright
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       376 2026-12-09 00:59 ./usr/share/lintian/overrides/hexagon-dsp-binaries
=== hexagon-dsp-binaries-qualcomm-qcm6490-idp_0~20261124-1~bpo13+1_all.deb ===
drwxr-xr-x root/root         0 2026-12-09 00:59 ./
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/doc/hexagon-dsp-binaries-qualcomm-qcm6490-idp/
-rw-r--r-- root/root      1507 2026-11-25 06:25 ./usr/share/doc/hexagon-dsp-binaries-qualcomm-qcm6490-idp/WHENCE.gz
-rw-r--r-- root/root      4190 2026-12-09 00:59 ./usr/share/doc/hexagon-dsp-binaries-qualcomm-qcm6490-idp/changelog.Debian.gz
-rw-r--r-- root/root    143049 2026-12-09 00:59 ./usr/share/doc/hexagon-dsp-binaries-qualcomm-qcm6490-idp/copyright
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/conf.d/
-rw-r--r-- root/root       213 2026-12-09 00:59 ./usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/qcm6490/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/qcm6490/Qualcomm/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-12-09 00:59 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       439 2026-12-09 00:59 ./usr/share/lintian/overrides/hexagon-dsp-binaries-qualcomm-qcm6490-idp
lrwxrwxrwx root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/adsp -> ../../../Thundercomm/RB3gen2/dsp/adsp
lrwxrwxrwx root/root         0 2026-12-09 00:59 ./usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp -> ../../../Thundercomm/RB3gen2/dsp/cdsp
### extracted new qcm6490-idp yaml
# SPDX-License-Identifier: MIT
# Generated from config.txt
# yaml-language-server: $schema=schema.json
machines:
  "Qualcomm Technologies, Inc. QCM6490 IDP":
    DSP_LIBRARY_PATH: qcm6490/Qualcomm/QCM6490-IDP/dsp
### grep quectel/pi-h1 in new hexagon debs extracted tree
(no match)
### full dpkg-deb -c for task2 debs
=== libfastrpc-dev_1.0.10-1qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-12-01 00:30 ./
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/include/
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/include/fastrpc/
-rw-r--r-- root/root      7999 2026-12-01 00:30 ./usr/include/fastrpc/AEEStdDef.h
-rw-r--r-- root/root     21724 2026-12-01 00:30 ./usr/include/fastrpc/AEEStdErr.h
-rw-r--r-- root/root      2822 2026-12-01 00:30 ./usr/include/fastrpc/HAP_debug.h
-rw-r--r-- root/root      7692 2026-12-01 00:30 ./usr/include/fastrpc/HAP_farf.h
-rw-r--r-- root/root     24708 2026-12-01 00:30 ./usr/include/fastrpc/dspqueue.h
-rw-r--r-- root/root     72273 2026-12-01 00:30 ./usr/include/fastrpc/remote.h
-rw-r--r-- root/root      6036 2026-12-01 00:30 ./usr/include/fastrpc/rpcmem.h
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/lib/
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/lib/aarch64-linux-gnu/
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/share/
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/share/doc/libfastrpc-dev/
-rw-r--r-- root/root      2805 2026-12-01 00:30 ./usr/share/doc/libfastrpc-dev/changelog.Debian.gz
-rw-r--r-- root/root      3685 2026-12-01 00:30 ./usr/share/doc/libfastrpc-dev/copyright
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/share/man/
drwxr-xr-x root/root         0 2026-12-01 00:30 ./usr/share/man/man3/
-rw-r--r-- root/root      2181 2026-12-01 00:30 ./usr/share/man/man3/fastrpc.3.gz
lrwxrwxrwx root/root         0 2026-12-01 00:30 ./usr/lib/aarch64-linux-gnu/libadsp_default_listener.so -> libadsp_default_listener.so.1.0.0
lrwxrwxrwx root/root         0 2026-12-01 00:30 ./usr/lib/aarch64-linux-gnu/libadsprpc.so -> libadsprpc.so.1.0.0
lrwxrwxrwx root/root         0 2026-12-01 00:30 ./usr/lib/aarch64-linux-gnu/libcdsp_default_listener.so -> libcdsp_default_listener.so.1.0.0
lrwxrwxrwx root/root         0 2026-12-01 00:30 ./usr/lib/aarch64-linux-gnu/libcdsprpc.so -> libcdsprpc.so.1.0.0
lrwxrwxrwx root/root         0 2026-12-01 00:30 ./usr/lib/aarch64-linux-gnu/libsdsp_default_listener.so -> libsdsp_default_listener.so.1.0.0
lrwxrwxrwx root/root         0 2026-12-01 00:30 ./usr/lib/aarch64-linux-gnu/libsdsprpc.so -> libsdsprpc.so.1.0.0
=== mesa-teflon-delegate_26.1.6-1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-09-18 05:33 ./
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/lib/
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/lib/teflon/
-rw-r--r-- root/root  11112944 2026-09-18 05:33 ./usr/lib/teflon/libteflon.so
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/share/
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/share/bug/
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/share/bug/mesa-teflon-delegate/
-rw-r--r-- root/root        44 2026-09-18 05:33 ./usr/share/bug/mesa-teflon-delegate/control
-rwxr-xr-x root/root       448 2026-09-18 05:33 ./usr/share/bug/mesa-teflon-delegate/script
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/share/doc/mesa-teflon-delegate/
-rw-r--r-- root/root     13872 2026-09-18 05:33 ./usr/share/doc/mesa-teflon-delegate/changelog.Debian.gz
-rw-r--r-- root/root      1987 2026-07-30 02:31 ./usr/share/doc/mesa-teflon-delegate/changelog.gz
-rw-r--r-- root/root     14898 2026-07-07 21:53 ./usr/share/doc/mesa-teflon-delegate/copyright
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-09-18 05:33 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       386 2026-07-07 21:53 ./usr/share/lintian/overrides/mesa-teflon-delegate
=== libsensinghub1_2.3.4-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-11-06 20:11 ./
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/
-rw-r--r-- root/root     67616 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libQshQmiIDL.so.1.0.0
-rw-r--r-- root/root    264400 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libQshSession.so.1.0.0
-rw-r--r-- root/root    133336 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libqshUtil.so.1.0.0
-rw-r--r-- root/root     67520 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubapi-c.so.1.0.0
-rw-r--r-- root/root   1191488 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubapi.so.1.0.0
-rw-r--r-- root/root     67776 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghublogger.so.1.0.0
-rw-r--r-- root/root     67688 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubsession.so.1.0.0
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/libsensinghub1/
-rw-r--r-- root/root      1794 2026-11-06 20:11 ./usr/share/doc/libsensinghub1/changelog.Debian.gz
-rw-r--r-- root/root       687 2026-11-06 18:43 ./usr/share/doc/libsensinghub1/changelog.gz
-rw-r--r-- root/root      1863 2026-11-06 20:11 ./usr/share/doc/libsensinghub1/copyright
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       639 2026-11-06 20:11 ./usr/share/lintian/overrides/libsensinghub1
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libQshQmiIDL.so.1 -> libQshQmiIDL.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libQshSession.so.1 -> libQshSession.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libqshUtil.so.1 -> libqshUtil.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubapi-c.so.1 -> libsensinghubapi-c.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubapi.so.1 -> libsensinghubapi.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghublogger.so.1 -> libsensinghublogger.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubsession.so.1 -> libsensinghubsession.so.1.0.0
=== libsensinghub-dev_2.3.4-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-11-06 20:11 ./
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/include/
-rw-r--r-- root/root      6981 2026-11-06 20:11 ./usr/include/ISession.h
-rw-r--r-- root/root      3507 2026-11-06 20:11 ./usr/include/ISessionLogger.h
-rw-r--r-- root/root      4367 2026-11-06 20:11 ./usr/include/LoggerFactory.h
-rw-r--r-- root/root      1628 2026-11-06 20:11 ./usr/include/NullLogger.h
-rw-r--r-- root/root      5895 2026-11-06 20:11 ./usr/include/SensorsDiagLogger.h
-rw-r--r-- root/root      5656 2026-11-06 20:11 ./usr/include/SessionFactory.h
-rw-r--r-- root/root    610146 2026-11-06 20:11 ./usr/include/descriptor.pb.h
-rw-r--r-- root/root     37655 2026-11-06 20:11 ./usr/include/descriptor.proto
-rw-r--r-- root/root     69747 2026-11-06 20:11 ./usr/include/nanopb.pb.h
-rw-r--r-- root/root      8084 2026-11-06 20:11 ./usr/include/nanopb.proto
-rw-r--r-- root/root      2285 2026-11-06 20:11 ./usr/include/qshJsonParser.h
-rw-r--r-- root/root      1338 2026-11-06 20:11 ./usr/include/qshLog.h
-rw-r--r-- root/root      4492 2026-11-06 20:11 ./usr/include/qshPb.h
-rw-r--r-- root/root      4271 2026-11-06 20:11 ./usr/include/qshPbSensorUtils.h
-rw-r--r-- root/root       358 2026-11-06 20:11 ./usr/include/qshSSR.h
-rw-r--r-- root/root      2269 2026-11-06 20:11 ./usr/include/qshTarget.h
-rw-r--r-- root/root      8359 2026-11-06 20:11 ./usr/include/qshTimeUtil.h
-rw-r--r-- root/root       685 2026-11-06 20:11 ./usr/include/qshTrace.h
-rw-r--r-- root/root      1569 2026-11-06 20:11 ./usr/include/qshWakelock.h
-rw-r--r-- root/root      3569 2026-11-06 20:11 ./usr/include/qshWorker.h
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/include/sensinghub/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/
-rw-r--r-- root/root     69747 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/nanopb.pb.h
-rw-r--r-- root/root       514 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_accel.pb.h
-rw-r--r-- root/root       487 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_ambient_light.pb.h
-rw-r--r-- root/root       499 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_ambient_temperature.pb.h
-rw-r--r-- root/root      2685 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_amd.pb.h
-rw-r--r-- root/root      4160 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_cal.pb.h
-rw-r--r-- root/root     15182 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_client.pb.h
-rw-r--r-- root/root     10312 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_client_glink.pb.h
-rw-r--r-- root/root       471 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_color.pb.h
-rw-r--r-- root/root      4973 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_device_context.pb.h
-rw-r--r-- root/root      5505 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_device_mode.pb.h
-rw-r--r-- root/root      4051 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_device_orient.pb.h
-rw-r--r-- root/root     17459 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_direct_channel.pb.h
-rw-r--r-- root/root       410 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_game_rv.pb.h
-rw-r--r-- root/root       414 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_geomag_rv.pb.h
-rw-r--r-- root/root       410 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_gravity.pb.h
-rw-r--r-- root/root       469 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_gyro.pb.h
-rw-r--r-- root/root       405 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_gyro_cal.pb.h
-rw-r--r-- root/root      3011 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_hall.pb.h
-rw-r--r-- root/root      2488 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_hinge_angle.pb.h
-rw-r--r-- root/root      2857 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_human_presence_detect.pb.h
-rw-r--r-- root/root       477 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_humidity.pb.h
-rw-r--r-- root/root       467 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_mag.pb.h
-rw-r--r-- root/root       403 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_mag_cal.pb.h
-rw-r--r-- root/root      2281 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_ontable_detect.pb.h
-rw-r--r-- root/root      2830 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_pedometer.pb.h
-rw-r--r-- root/root      1221 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_persist_motion_detect.pb.h
-rw-r--r-- root/root      1289 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_persist_stationary_detect.pb.h
-rw-r--r-- root/root      5771 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_physical_sensor_test.pb.h
-rw-r--r-- root/root      2699 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_presence.pb.h
-rw-r--r-- root/root       477 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_pressure.pb.h
-rw-r--r-- root/root      5526 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_proximity.pb.h
-rw-r--r-- root/root       404 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_rotv.pb.h
-rw-r--r-- root/root      5090 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_sar.pb.h
-rw-r--r-- root/root       497 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_sensor_temperature.pb.h
-rw-r--r-- root/root      1056 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_sig_motion.pb.h
-rw-r--r-- root/root     16102 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_std.pb.h
-rw-r--r-- root/root      2095 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_std_event_gated_sensor.pb.h
-rw-r--r-- root/root     23327 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_std_sensor.pb.h
-rw-r--r-- root/root     11414 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_std_type.pb.h
-rw-r--r-- root/root      7062 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_suid.pb.h
-rw-r--r-- root/root       878 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_tilt.pb.h
-rw-r--r-- root/root     19723 2026-11-06 20:11 ./usr/include/sensinghub/nanopb_gen/sns_transport_ppe.pb.h
-rw-r--r-- root/root      2480 2026-11-06 20:11 ./usr/include/sns_accel.pb.h
-rw-r--r-- root/root      5813 2026-11-06 20:11 ./usr/include/sns_accel.proto
-rw-r--r-- root/root      2505 2026-11-06 20:11 ./usr/include/sns_ambient_light.pb.h
-rw-r--r-- root/root      4086 2026-11-06 20:11 ./usr/include/sns_ambient_light.proto
-rw-r--r-- root/root      2547 2026-11-06 20:11 ./usr/include/sns_ambient_temperature.pb.h
-rw-r--r-- root/root      4141 2026-11-06 20:11 ./usr/include/sns_ambient_temperature.proto
-rw-r--r-- root/root     11894 2026-11-06 20:11 ./usr/include/sns_amd.pb.h
-rw-r--r-- root/root      1664 2026-11-06 20:11 ./usr/include/sns_amd.proto
-rw-r--r-- root/root     19481 2026-11-06 20:11 ./usr/include/sns_cal.pb.h
-rw-r--r-- root/root      3499 2026-11-06 20:11 ./usr/include/sns_cal.proto
-rw-r--r-- root/root    117537 2026-11-06 20:11 ./usr/include/sns_client.pb.h
-rw-r--r-- root/root      5993 2026-11-06 20:11 ./usr/include/sns_client.proto
-rw-r--r-- root/root      9968 2026-11-06 20:11 ./usr/include/sns_client_api_v01.h
-rw-r--r-- root/root     85993 2026-11-06 20:11 ./usr/include/sns_client_glink.pb.h
-rw-r--r-- root/root      3312 2026-11-06 20:11 ./usr/include/sns_client_glink.proto
-rw-r--r-- root/root      4061 2026-11-06 20:11 ./usr/include/sns_client_ipc.proto
-rw-r--r-- root/root      2437 2026-11-06 20:11 ./usr/include/sns_color.pb.h
-rw-r--r-- root/root      4469 2026-11-06 20:11 ./usr/include/sns_color.proto
-rw-r--r-- root/root     27908 2026-11-06 20:11 ./usr/include/sns_device_context.pb.h
-rw-r--r-- root/root      2051 2026-11-06 20:11 ./usr/include/sns_device_context.proto
-rw-r--r-- root/root     24642 2026-11-06 20:11 ./usr/include/sns_device_mode.pb.h
-rw-r--r-- root/root      3093 2026-11-06 20:11 ./usr/include/sns_device_mode.proto
-rw-r--r-- root/root     13101 2026-11-06 20:11 ./usr/include/sns_device_orient.pb.h
-rw-r--r-- root/root      2406 2026-11-06 20:11 ./usr/include/sns_device_orient.proto
-rw-r--r-- root/root    132775 2026-11-06 20:11 ./usr/include/sns_direct_channel.pb.h
-rw-r--r-- root/root      6653 2026-11-06 20:11 ./usr/include/sns_direct_channel.proto
-rw-r--r-- root/root      2398 2026-11-06 20:11 ./usr/include/sns_game_rv.pb.h
-rw-r--r-- root/root      2273 2026-11-06 20:11 ./usr/include/sns_game_rv.proto
-rw-r--r-- root/root      2412 2026-11-06 20:11 ./usr/include/sns_geomag_rv.pb.h
-rw-r--r-- root/root      2380 2026-11-06 20:11 ./usr/include/sns_geomag_rv.proto
-rw-r--r-- root/root      2386 2026-11-06 20:11 ./usr/include/sns_gravity.pb.h
-rw-r--r-- root/root      1661 2026-11-06 20:11 ./usr/include/sns_gravity.proto
-rw-r--r-- root/root      2430 2026-11-06 20:11 ./usr/include/sns_gyro.pb.h
-rw-r--r-- root/root      3877 2026-11-06 20:11 ./usr/include/sns_gyro.proto
-rw-r--r-- root/root      2398 2026-11-06 20:11 ./usr/include/sns_gyro_cal.pb.h
-rw-r--r-- root/root      1292 2026-11-06 20:11 ./usr/include/sns_gyro_cal.proto
-rw-r--r-- root/root     13995 2026-11-06 20:11 ./usr/include/sns_hall.pb.h
-rw-r--r-- root/root      3193 2026-11-06 20:11 ./usr/include/sns_hall.proto
-rw-r--r-- root/root     12425 2026-11-06 20:11 ./usr/include/sns_hinge_angle.pb.h
-rw-r--r-- root/root      3418 2026-11-06 20:11 ./usr/include/sns_hinge_angle.proto
-rw-r--r-- root/root     12150 2026-11-06 20:11 ./usr/include/sns_human_presence_detect.pb.h
-rw-r--r-- root/root      2021 2026-11-06 20:11 ./usr/include/sns_human_presence_detect.proto
-rw-r--r-- root/root      2458 2026-11-06 20:11 ./usr/include/sns_humidity.pb.h
-rw-r--r-- root/root      3369 2026-11-06 20:11 ./usr/include/sns_humidity.proto
-rw-r--r-- root/root      2423 2026-11-06 20:11 ./usr/include/sns_mag.pb.h
-rw-r--r-- root/root      3870 2026-11-06 20:11 ./usr/include/sns_mag.proto
-rw-r--r-- root/root      2391 2026-11-06 20:11 ./usr/include/sns_mag_cal.pb.h
-rw-r--r-- root/root      1297 2026-11-06 20:11 ./usr/include/sns_mag_cal.proto
-rw-r--r-- root/root      9095 2026-11-06 20:11 ./usr/include/sns_ontable_detect.pb.h
-rw-r--r-- root/root      1792 2026-11-06 20:11 ./usr/include/sns_ontable_detect.proto
-rw-r--r-- root/root     18030 2026-11-06 20:11 ./usr/include/sns_pedometer.pb.h
-rw-r--r-- root/root      1715 2026-11-06 20:11 ./usr/include/sns_pedometer.proto
-rw-r--r-- root/root      4191 2026-11-06 20:11 ./usr/include/sns_persist_motion_detect.pb.h
-rw-r--r-- root/root      1212 2026-11-06 20:11 ./usr/include/sns_persist_motion_detect.proto
-rw-r--r-- root/root      4311 2026-11-06 20:11 ./usr/include/sns_persist_stationary_detect.pb.h
-rw-r--r-- root/root      1259 2026-11-06 20:11 ./usr/include/sns_persist_stationary_detect.proto
-rw-r--r-- root/root     27164 2026-11-06 20:11 ./usr/include/sns_physical_sensor_test.pb.h
-rw-r--r-- root/root      2950 2026-11-06 20:11 ./usr/include/sns_physical_sensor_test.proto
-rw-r--r-- root/root     12401 2026-11-06 20:11 ./usr/include/sns_presence.pb.h
-rw-r--r-- root/root      1268 2026-11-06 20:11 ./usr/include/sns_presence.proto
-rw-r--r-- root/root      2458 2026-11-06 20:11 ./usr/include/sns_pressure.pb.h
-rw-r--r-- root/root      3291 2026-11-06 20:11 ./usr/include/sns_pressure.proto
-rw-r--r-- root/root     27748 2026-11-06 20:11 ./usr/include/sns_proximity.pb.h
-rw-r--r-- root/root      5363 2026-11-06 20:11 ./usr/include/sns_proximity.proto
-rw-r--r-- root/root      2365 2026-11-06 20:11 ./usr/include/sns_rotv.pb.h
-rw-r--r-- root/root      2508 2026-11-06 20:11 ./usr/include/sns_rotv.proto
-rw-r--r-- root/root     31254 2026-11-06 20:11 ./usr/include/sns_sar.pb.h
-rw-r--r-- root/root      5630 2026-11-06 20:11 ./usr/include/sns_sar.proto
-rw-r--r-- root/root      2540 2026-11-06 20:11 ./usr/include/sns_sensor_temperature.pb.h
-rw-r--r-- root/root      3497 2026-11-06 20:11 ./usr/include/sns_sensor_temperature.proto
-rw-r--r-- root/root      3870 2026-11-06 20:11 ./usr/include/sns_sig_motion.pb.h
-rw-r--r-- root/root      1116 2026-11-06 20:11 ./usr/include/sns_sig_motion.proto
-rw-r--r-- root/root     98415 2026-11-06 20:11 ./usr/include/sns_std.pb.h
-rw-r--r-- root/root      7837 2026-11-06 20:11 ./usr/include/sns_std.proto
-rw-r--r-- root/root      4343 2026-11-06 20:11 ./usr/include/sns_std_event_gated_sensor.pb.h
-rw-r--r-- root/root      2132 2026-11-06 20:11 ./usr/include/sns_std_event_gated_sensor.proto
-rw-r--r-- root/root     62067 2026-11-06 20:11 ./usr/include/sns_std_sensor.pb.h
-rw-r--r-- root/root     18643 2026-11-06 20:11 ./usr/include/sns_std_sensor.proto
-rw-r--r-- root/root     54118 2026-11-06 20:11 ./usr/include/sns_std_type.pb.h
-rw-r--r-- root/root      4621 2026-11-06 20:11 ./usr/include/sns_std_type.proto
-rw-r--r-- root/root     40159 2026-11-06 20:11 ./usr/include/sns_suid.pb.h
-rw-r--r-- root/root      5356 2026-11-06 20:11 ./usr/include/sns_suid.proto
-rw-r--r-- root/root      3660 2026-11-06 20:11 ./usr/include/sns_tilt.pb.h
-rw-r--r-- root/root      1637 2026-11-06 20:11 ./usr/include/sns_tilt.proto
-rw-r--r-- root/root    159893 2026-11-06 20:11 ./usr/include/sns_transport_ppe.pb.h
-rw-r--r-- root/root      8629 2026-11-06 20:11 ./usr/include/sns_transport_ppe.proto
-rw-r--r-- root/root       654 2026-11-06 20:11 ./usr/include/suid.h
-rw-r--r-- root/root      4054 2026-11-06 20:11 ./usr/include/suidLookUp.h
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/pkgconfig/
-rw-r--r-- root/root       375 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/pkgconfig/sensing-hub.pc
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/libsensinghub-dev/
-rw-r--r-- root/root      1794 2026-11-06 20:11 ./usr/share/doc/libsensinghub-dev/changelog.Debian.gz
-rw-r--r-- root/root       687 2026-11-06 18:43 ./usr/share/doc/libsensinghub-dev/changelog.gz
-rw-r--r-- root/root      1863 2026-11-06 20:11 ./usr/share/doc/libsensinghub-dev/copyright
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/libsensinghub-dev/examples/
-rw-r--r-- root/root       378 2026-11-06 18:43 ./usr/share/doc/libsensinghub-dev/examples/Android.bp
-rw-r--r-- root/root       733 2026-11-06 18:43 ./usr/share/doc/libsensinghub-dev/examples/Makefile.am
-rw-r--r-- root/root     34340 2026-11-06 18:43 ./usr/share/doc/libsensinghub-dev/examples/SessionClient.cpp
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       101 2026-11-06 20:11 ./usr/share/lintian/overrides/libsensinghub-dev
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libQshQmiIDL.so -> libQshQmiIDL.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libQshSession.so -> libQshSession.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libqshUtil.so -> libqshUtil.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubapi-c.so -> libsensinghubapi-c.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubapi.so -> libsensinghubapi.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghublogger.so -> libsensinghublogger.so.1.0.0
lrwxrwxrwx root/root         0 2026-11-06 20:11 ./usr/lib/aarch64-linux-gnu/libsensinghubsession.so -> libsensinghubsession.so.1.0.0
=== sensinghub_2.3.4-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-11-06 20:11 ./
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/sensinghub/
-rw-r--r-- root/root      1794 2026-11-06 20:11 ./usr/share/doc/sensinghub/changelog.Debian.gz
-rw-r--r-- root/root       687 2026-11-06 18:43 ./usr/share/doc/sensinghub/changelog.gz
-rw-r--r-- root/root      1863 2026-11-06 20:11 ./usr/share/doc/sensinghub/copyright
=== sensinghub-sensors-daemon_2.3.4-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-11-06 20:11 ./
drwxr-xr-x root/root         0 2026-11-06 20:11 ./etc/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./etc/sensors/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./etc/sensors/config/
-rw-r--r-- root/root       864 2026-11-06 20:11 ./etc/sensors/config/8380_ak991x_dri_0.json
-rw-r--r-- root/root       864 2026-11-06 20:11 ./etc/sensors/config/8380_ak991x_dri_1.json
-rw-r--r-- root/root      1882 2026-11-06 20:11 ./etc/sensors/config/8380_bu52053nvx_0.json
-rw-r--r-- root/root      5285 2026-11-06 20:11 ./etc/sensors/config/8380_crd_ak991x_display.json
-rw-r--r-- root/root      5287 2026-11-06 20:11 ./etc/sensors/config/8380_crd_ak991x_keyboard.json
-rw-r--r-- root/root      6196 2026-11-06 20:11 ./etc/sensors/config/8380_crd_lsm6dsv_display.json
-rw-r--r-- root/root      6196 2026-11-06 20:11 ./etc/sensors/config/8380_crd_lsm6dsv_keyboard.json
-rw-r--r-- root/root     11348 2026-11-06 20:11 ./etc/sensors/config/8380_crd_tcs3430_0.json
-rw-r--r-- root/root      6512 2026-11-06 20:11 ./etc/sensors/config/8380_crd_tmd2755.json
-rw-r--r-- root/root       470 2026-11-06 20:11 ./etc/sensors/config/8380_dynamic_sensors.json
-rw-r--r-- root/root       109 2026-11-06 20:11 ./etc/sensors/config/8380_irq.json
-rw-r--r-- root/root      4362 2026-11-06 20:11 ./etc/sensors/config/8380_lps22df_0.json
-rw-r--r-- root/root      1785 2026-11-06 20:11 ./etc/sensors/config/8380_lsm6dsv_0.json
-rw-r--r-- root/root       305 2026-11-06 20:11 ./etc/sensors/config/8380_lsm6dsv_0_16g.json
-rw-r--r-- root/root      1786 2026-11-06 20:11 ./etc/sensors/config/8380_lsm6dsv_1.json
-rw-r--r-- root/root       305 2026-11-06 20:11 ./etc/sensors/config/8380_lsm6dsv_1_16g.json
-rw-r--r-- root/root       331 2026-11-06 20:11 ./etc/sensors/config/8380_power_0.json
-rw-r--r-- root/root       193 2026-11-06 20:11 ./etc/sensors/config/8380_qsh_ble_0.json
-rw-r--r-- root/root       201 2026-11-06 20:11 ./etc/sensors/config/8380_sns_amd_sw_disabled.json
-rw-r--r-- root/root       194 2026-11-06 20:11 ./etc/sensors/config/8380_sns_amd_sw_enabled.json
-rw-r--r-- root/root      5994 2026-11-06 20:11 ./etc/sensors/config/8380_sns_ccd.json
-rw-r--r-- root/root       845 2026-11-06 20:11 ./etc/sensors/config/8380_sns_geomag_rv.json
-rw-r--r-- root/root        86 2026-11-06 20:11 ./etc/sensors/config/8380_sns_sim.json
-rw-r--r-- root/root       210 2026-11-06 20:11 ./etc/sensors/config/8380_sns_tilt_sw_disabled.json
-rw-r--r-- root/root       204 2026-11-06 20:11 ./etc/sensors/config/8380_sns_tilt_sw_enabled.json
-rw-r--r-- root/root       907 2026-11-06 20:11 ./etc/sensors/config/8380_stm_lid_angle.json
-rw-r--r-- root/root       346 2026-11-06 20:11 ./etc/sensors/config/8480_ccd_base.json
-rw-r--r-- root/root      6835 2026-11-06 20:11 ./etc/sensors/config/8480_crd_lsm6dsv_0.json
-rw-r--r-- root/root      6836 2026-11-06 20:11 ./etc/sensors/config/8480_crd_lsm6dsv_1.json
-rw-r--r-- root/root      4311 2026-11-06 20:11 ./etc/sensors/config/8480_crd_mmc56x3x_0.json
-rw-r--r-- root/root      6830 2026-11-06 20:11 ./etc/sensors/config/8480_crd_r2_lsm6dsv_0.json
-rw-r--r-- root/root      6831 2026-11-06 20:11 ./etc/sensors/config/8480_crd_r2_lsm6dsv_1.json
-rw-r--r-- root/root     21819 2026-11-06 20:11 ./etc/sensors/config/8480_crd_tcs3530_0.json
-rw-r--r-- root/root      5959 2026-11-06 20:11 ./etc/sensors/config/8480_default_sensors.json
-rw-r--r-- root/root       537 2026-11-06 20:11 ./etc/sensors/config/8480_dynamic_sensors.json
-rw-r--r-- root/root       402 2026-11-06 20:11 ./etc/sensors/config/8480_idp_cob_lsm6dsv_0.json
-rw-r--r-- root/root       402 2026-11-06 20:11 ./etc/sensors/config/8480_idp_cob_lsm6dsv_1.json
-rw-r--r-- root/root       402 2026-11-06 20:11 ./etc/sensors/config/8480_idp_lsm6dsv_0.json
-rw-r--r-- root/root       402 2026-11-06 20:11 ./etc/sensors/config/8480_idp_lsm6dsv_1.json
-rw-r--r-- root/root      2919 2026-11-06 20:11 ./etc/sensors/config/8480_idp_mmc56x3x_0.json
-rw-r--r-- root/root     21848 2026-11-06 20:11 ./etc/sensors/config/8480_idp_tcs3530_0.json
-rw-r--r-- root/root       167 2026-11-06 20:11 ./etc/sensors/config/8480_irq.json
-rw-r--r-- root/root      3336 2026-11-06 20:11 ./etc/sensors/config/8480_lps22df_0.json
-rw-r--r-- root/root      6570 2026-11-06 20:11 ./etc/sensors/config/8480_lsm6dsv_0.json
-rw-r--r-- root/root      6571 2026-11-06 20:11 ./etc/sensors/config/8480_lsm6dsv_1.json
-rw-r--r-- root/root      1590 2026-11-06 20:11 ./etc/sensors/config/8480_mmc56x3x_0.json
-rw-r--r-- root/root       381 2026-11-06 20:11 ./etc/sensors/config/8480_power_0.json
-rw-r--r-- root/root       248 2026-11-06 20:11 ./etc/sensors/config/8480_qsh_ble_0.json
-rw-r--r-- root/root       410 2026-11-06 20:11 ./etc/sensors/config/8480_vertigo_lsm6dsv_0.json
-rw-r--r-- root/root       410 2026-11-06 20:11 ./etc/sensors/config/8480_vertigo_lsm6dsv_1.json
-rw-r--r-- root/root      2920 2026-11-06 20:11 ./etc/sensors/config/8480_vertigo_mmc56x3x_0.json
-rw-r--r-- root/root      5899 2026-11-06 20:11 ./etc/sensors/config/agatti_ak991x_0.json
-rw-r--r-- root/root      3638 2026-11-06 20:11 ./etc/sensors/config/agatti_bmp285_0.json
-rw-r--r-- root/root      1373 2026-11-06 20:11 ./etc/sensors/config/agatti_bu52053nvx_0.json
-rw-r--r-- root/root      5249 2026-11-06 20:11 ./etc/sensors/config/agatti_default_sensors.json
-rw-r--r-- root/root      7721 2026-11-06 20:11 ./etc/sensors/config/agatti_lsm6dso_0.json
-rw-r--r-- root/root       286 2026-11-06 20:11 ./etc/sensors/config/agatti_power_0.json
-rw-r--r-- root/root      5878 2026-11-06 20:11 ./etc/sensors/config/agatti_qrd_ak991x_0.json
-rw-r--r-- root/root      7699 2026-11-06 20:11 ./etc/sensors/config/agatti_qrd_lsm6dso_0.json
-rw-r--r-- root/root      6676 2026-11-06 20:11 ./etc/sensors/config/agatti_qrd_tmd2725.json
-rw-r--r-- root/root      6696 2026-11-06 20:11 ./etc/sensors/config/agatti_tmd2725.json
-rw-r--r-- root/root      5416 2026-11-06 20:11 ./etc/sensors/config/default_sensors.json
-rw-r--r-- root/root      5330 2026-11-06 20:11 ./etc/sensors/config/json.lst
-rw-r--r-- root/root       917 2026-11-06 20:11 ./etc/sensors/config/kaanapali_ak991x_0.json
-rw-r--r-- root/root      1836 2026-11-06 20:11 ./etc/sensors/config/kaanapali_bu52053nvx_0.json
-rw-r--r-- root/root       355 2026-11-06 20:11 ./etc/sensors/config/kaanapali_ccd_base.json
-rw-r--r-- root/root       309 2026-11-06 20:11 ./etc/sensors/config/kaanapali_ccd_v6_0_amd.json
-rw-r--r-- root/root      2330 2026-11-06 20:11 ./etc/sensors/config/kaanapali_ccd_v6_0_regs.json
-rw-r--r-- root/root      5908 2026-11-06 20:11 ./etc/sensors/config/kaanapali_ccd_v6_0_sensors.json
-rw-r--r-- root/root      1248 2026-11-06 20:11 ./etc/sensors/config/kaanapali_ccd_v6_0_walk.json
-rw-r--r-- root/root       843 2026-11-06 20:11 ./etc/sensors/config/kaanapali_dae.json
-rw-r--r-- root/root      6406 2026-11-06 20:11 ./etc/sensors/config/kaanapali_default_sensors.json
-rw-r--r-- root/root       785 2026-11-06 20:11 ./etc/sensors/config/kaanapali_dynamic_sensors.json
-rw-r--r-- root/root      2682 2026-11-06 20:11 ./etc/sensors/config/kaanapali_fcal_mmc56x3x_0.json
-rw-r--r-- root/root      1815 2026-11-06 20:11 ./etc/sensors/config/kaanapali_hdk_bu52053nvx_0.json
-rw-r--r-- root/root       592 2026-11-06 20:11 ./etc/sensors/config/kaanapali_hdk_lsm6dsv_0.json
-rw-r--r-- root/root       592 2026-11-06 20:11 ./etc/sensors/config/kaanapali_hdk_lsm6dsv_1.json
-rw-r--r-- root/root      1623 2026-11-06 20:11 ./etc/sensors/config/kaanapali_hdk_mmc56x3x_0.json
-rw-r--r-- root/root      6945 2026-11-06 20:11 ./etc/sensors/config/kaanapali_hdk_sx932x_0.json
-rw-r--r-- root/root      6066 2026-11-06 20:11 ./etc/sensors/config/kaanapali_hdk_tmd3765_0.json
-rw-r--r-- root/root       153 2026-11-06 20:11 ./etc/sensors/config/kaanapali_irq.json
-rw-r--r-- root/root      3402 2026-11-06 20:11 ./etc/sensors/config/kaanapali_lps22df_0.json
-rw-r--r-- root/root      8958 2026-11-06 20:11 ./etc/sensors/config/kaanapali_lsm6dsv_0.json
-rw-r--r-- root/root      8959 2026-11-06 20:11 ./etc/sensors/config/kaanapali_lsm6dsv_1.json
-rw-r--r-- root/root      1644 2026-11-06 20:11 ./etc/sensors/config/kaanapali_mmc56x3x_0.json
-rw-r--r-- root/root      5304 2026-11-06 20:11 ./etc/sensors/config/kaanapali_mtp_ak991x_platform_0.json
-rw-r--r-- root/root       763 2026-11-06 20:11 ./etc/sensors/config/kaanapali_mtp_lsm6dsv_0.json
-rw-r--r-- root/root       763 2026-11-06 20:11 ./etc/sensors/config/kaanapali_mtp_lsm6dsv_1.json
-rw-r--r-- root/root       399 2026-11-06 20:11 ./etc/sensors/config/kaanapali_mtp_mmc56x3x_0.json
-rw-r--r-- root/root       289 2026-11-06 20:11 ./etc/sensors/config/kaanapali_power_0.json
-rw-r--r-- root/root      5886 2026-11-06 20:11 ./etc/sensors/config/kaanapali_qrd_default_sensors.json
-rw-r--r-- root/root      9364 2026-11-06 20:11 ./etc/sensors/config/kaanapali_qrd_lsm6dsv_0.json
-rw-r--r-- root/root      3041 2026-11-06 20:11 ./etc/sensors/config/kaanapali_qrd_mmc56x3x_0.json
-rw-r--r-- root/root      6034 2026-11-06 20:11 ./etc/sensors/config/kaanapali_qrd_tmd3765_0.json
-rw-r--r-- root/root      3042 2026-11-06 20:11 ./etc/sensors/config/kaanapali_qrdv2_mmc56x3x_0.json
-rw-r--r-- root/root      2851 2026-11-06 20:11 ./etc/sensors/config/kaanapali_sht4x_0.json
-rw-r--r-- root/root      6966 2026-11-06 20:11 ./etc/sensors/config/kaanapali_sx932x_0.json
-rw-r--r-- root/root      6080 2026-11-06 20:11 ./etc/sensors/config/kaanapali_tmd3765_0.json
-rw-r--r-- root/root      5382 2026-11-06 20:11 ./etc/sensors/config/kaanapali_vertigo_ak991x_platform_0.json
-rw-r--r-- root/root       600 2026-11-06 20:11 ./etc/sensors/config/kaanapali_vertigo_lsm6dsv_0.json
-rw-r--r-- root/root       600 2026-11-06 20:11 ./etc/sensors/config/kaanapali_vertigo_lsm6dsv_1.json
-rw-r--r-- root/root       407 2026-11-06 20:11 ./etc/sensors/config/kaanapali_vertigo_mmc56x3x_0.json
-rw-r--r-- root/root      8126 2026-11-06 20:11 ./etc/sensors/config/kailua_iot_icm4x6xx_0.json
-rw-r--r-- root/root      3676 2026-11-06 20:11 ./etc/sensors/config/kailua_iot_icp101xx_0.json
-rw-r--r-- root/root      8066 2026-11-06 20:11 ./etc/sensors/config/kailua_iot_navmez_icm4x6xx_0.json
-rw-r--r-- root/root      8066 2026-11-06 20:11 ./etc/sensors/config/kailua_iot_navmez_rev2_icm4x6xx_0.json
-rw-r--r-- root/root       285 2026-11-06 20:11 ./etc/sensors/config/kailua_iot_rb5p_power_0.json
-rw-r--r-- root/root      5967 2026-11-06 20:11 ./etc/sensors/config/kailua_iot_tdkmez_ak991x_0.json
-rw-r--r-- root/root      8002 2026-11-06 20:11 ./etc/sensors/config/kailua_iot_tdkmez_icm4x6xx_0.json
-rw-r--r-- root/root      5638 2026-11-06 20:11 ./etc/sensors/config/kodiak_ak991x_0.json
-rw-r--r-- root/root      2837 2026-11-06 20:11 ./etc/sensors/config/kodiak_bu52053nvx_0.json
-rw-r--r-- root/root      5480 2026-11-06 20:11 ./etc/sensors/config/kodiak_default_sensors.json
-rw-r--r-- root/root       293 2026-11-06 20:11 ./etc/sensors/config/kodiak_dynamic_sensors.json
-rw-r--r-- root/root       238 2026-11-06 20:11 ./etc/sensors/config/kodiak_gyro_cal.json
-rw-r--r-- root/root       392 2026-11-06 20:11 ./etc/sensors/config/kodiak_idp_ak991x_0.json
-rw-r--r-- root/root       384 2026-11-06 20:11 ./etc/sensors/config/kodiak_idp_lsm6dst_0.json
-rw-r--r-- root/root       384 2026-11-06 20:11 ./etc/sensors/config/kodiak_idp_lsm6dst_1.json
-rw-r--r-- root/root       142 2026-11-06 20:11 ./etc/sensors/config/kodiak_irq.json
-rw-r--r-- root/root      3998 2026-11-06 20:11 ./etc/sensors/config/kodiak_lps22hh_0.json
-rw-r--r-- root/root      7458 2026-11-06 20:11 ./etc/sensors/config/kodiak_lsm6dst_0.json
-rw-r--r-- root/root      7459 2026-11-06 20:11 ./etc/sensors/config/kodiak_lsm6dst_1.json
-rw-r--r-- root/root       278 2026-11-06 20:11 ./etc/sensors/config/kodiak_power_0.json
-rw-r--r-- root/root       272 2026-11-06 20:11 ./etc/sensors/config/kodiak_psd_enable.json
-rw-r--r-- root/root      7957 2026-11-06 20:11 ./etc/sensors/config/kodiak_sx932x_0.json
-rw-r--r-- root/root      6776 2026-11-06 20:11 ./etc/sensors/config/kodiak_tmd3702_0.json
-rw-r--r-- root/root      1860 2026-11-06 20:11 ./etc/sensors/config/pakala_bu52053nvx_0.json
-rw-r--r-- root/root       353 2026-11-06 20:11 ./etc/sensors/config/pakala_ccd_base.json
-rw-r--r-- root/root       309 2026-11-06 20:11 ./etc/sensors/config/pakala_ccd_v6_0_amd.json
-rw-r--r-- root/root      2330 2026-11-06 20:11 ./etc/sensors/config/pakala_ccd_v6_0_regs.json
-rw-r--r-- root/root      5908 2026-11-06 20:11 ./etc/sensors/config/pakala_ccd_v6_0_sensors.json
-rw-r--r-- root/root      1248 2026-11-06 20:11 ./etc/sensors/config/pakala_ccd_v6_0_walk.json
-rw-r--r-- root/root       843 2026-11-06 20:11 ./etc/sensors/config/pakala_dae.json
-rw-r--r-- root/root      6198 2026-11-06 20:11 ./etc/sensors/config/pakala_default_sensors.json
-rw-r--r-- root/root       521 2026-11-06 20:11 ./etc/sensors/config/pakala_dynamic_sensors.json
-rw-r--r-- root/root       556 2026-11-06 20:11 ./etc/sensors/config/pakala_dynamic_sensors_template.json
-rw-r--r-- root/root      2644 2026-11-06 20:11 ./etc/sensors/config/pakala_fcal_mmc56x3x_0.json
-rw-r--r-- root/root       379 2026-11-06 20:11 ./etc/sensors/config/pakala_hdk_lsm6dso_0.json
-rw-r--r-- root/root       379 2026-11-06 20:11 ./etc/sensors/config/pakala_hdk_lsm6dso_1.json
-rw-r--r-- root/root       151 2026-11-06 20:11 ./etc/sensors/config/pakala_irq.json
-rw-r--r-- root/root      3338 2026-11-06 20:11 ./etc/sensors/config/pakala_lps22df_0.json
-rw-r--r-- root/root      7800 2026-11-06 20:11 ./etc/sensors/config/pakala_lsm6dso_0.json
-rw-r--r-- root/root      7801 2026-11-06 20:11 ./etc/sensors/config/pakala_lsm6dso_1.json
-rw-r--r-- root/root      1668 2026-11-06 20:11 ./etc/sensors/config/pakala_mmc56x3x_0.json
-rw-r--r-- root/root       379 2026-11-06 20:11 ./etc/sensors/config/pakala_mtp_lsm6dso_0.json
-rw-r--r-- root/root       379 2026-11-06 20:11 ./etc/sensors/config/pakala_mtp_lsm6dso_1.json
-rw-r--r-- root/root       390 2026-11-06 20:11 ./etc/sensors/config/pakala_mtp_mmc56x3x_0.json
-rw-r--r-- root/root       287 2026-11-06 20:11 ./etc/sensors/config/pakala_power_0.json
-rw-r--r-- root/root      5885 2026-11-06 20:11 ./etc/sensors/config/pakala_qrd_default_sensors.json
-rw-r--r-- root/root      7645 2026-11-06 20:11 ./etc/sensors/config/pakala_qrd_icm4x6xx_0.json
-rw-r--r-- root/root      3003 2026-11-06 20:11 ./etc/sensors/config/pakala_qrd_mmc56x3x_0.json
-rw-r--r-- root/root      6060 2026-11-06 20:11 ./etc/sensors/config/pakala_qrd_tmd3765_0.json
-rw-r--r-- root/root      2867 2026-11-06 20:11 ./etc/sensors/config/pakala_sht4x_0.json
-rw-r--r-- root/root      6990 2026-11-06 20:11 ./etc/sensors/config/pakala_sx932x_0.json
-rw-r--r-- root/root      6091 2026-11-06 20:11 ./etc/sensors/config/pakala_tmd3765_0.json
-rw-r--r-- root/root       387 2026-11-06 20:11 ./etc/sensors/config/pakala_vertigo_lsm6dso_0.json
-rw-r--r-- root/root       387 2026-11-06 20:11 ./etc/sensors/config/pakala_vertigo_lsm6dso_1.json
-rw-r--r-- root/root       398 2026-11-06 20:11 ./etc/sensors/config/pakala_vertigo_mmc56x3x_0.json
-rw-r--r-- root/root      5514 2026-11-06 20:11 ./etc/sensors/config/qcm6490_default_sensors.json
-rw-r--r-- root/root       307 2026-11-06 20:11 ./etc/sensors/config/qcm6490_power_0.json
-rw-r--r-- root/root      7957 2026-11-06 20:11 ./etc/sensors/config/qcm6490_rbx_icm4x6xx_0.json
-rw-r--r-- root/root      5922 2026-11-06 20:11 ./etc/sensors/config/qcm6490_rbx_navmez_ak991x_0.json
-rw-r--r-- root/root      7957 2026-11-06 20:11 ./etc/sensors/config/qcm6490_rbx_navmez_icm4x6xx_0.json
-rw-r--r-- root/root      7957 2026-11-06 20:11 ./etc/sensors/config/qcm6490_rbx_navmez_rev2_icm4x6xx_0.json
-rw-r--r-- root/root      3688 2026-11-06 20:11 ./etc/sensors/config/qcm6490_rbx_navmezz_icp101xx_0.json
-rw-r--r-- root/root      5861 2026-11-06 20:11 ./etc/sensors/config/qrb5165_ak991x_0.json
-rw-r--r-- root/root       251 2026-11-06 20:11 ./etc/sensors/config/qrb5165_amd_sw_enabled.json
-rw-r--r-- root/root       835 2026-11-06 20:11 ./etc/sensors/config/qrb5165_dae.json
-rw-r--r-- root/root      2274 2026-11-06 20:11 ./etc/sensors/config/qrb5165_default_sensors.json
-rw-r--r-- root/root      8128 2026-11-06 20:11 ./etc/sensors/config/qrb5165_icm4x6xx_0.json
-rw-r--r-- root/root      3677 2026-11-06 20:11 ./etc/sensors/config/qrb5165_icp101xx_0.json
-rw-r--r-- root/root       150 2026-11-06 20:11 ./etc/sensors/config/qrb5165_irq.json
-rw-r--r-- root/root      8068 2026-11-06 20:11 ./etc/sensors/config/qrb5165_navmez_icm4x6xx_0.json
-rw-r--r-- root/root      8068 2026-11-06 20:11 ./etc/sensors/config/qrb5165_navmez_rev2_icm4x6xx_0.json
-rw-r--r-- root/root       712 2026-11-06 20:11 ./etc/sensors/config/qrb5165_power_0.json
-rw-r--r-- root/root      5951 2026-11-06 20:11 ./etc/sensors/config/qrb5165_tdkmez_ak991x_0.json
-rw-r--r-- root/root      8004 2026-11-06 20:11 ./etc/sensors/config/qrb5165_tdkmez_icm4x6xx_0.json
-rw-r--r-- root/root      8004 2026-11-06 20:11 ./etc/sensors/config/qrb5165_tdkmez_iim4622x_0.json
-rw-r--r-- root/root       208 2026-11-06 20:11 ./etc/sensors/config/qrbx210_amd_sw_enabled.json
-rw-r--r-- root/root       832 2026-11-06 20:11 ./etc/sensors/config/qrbx210_dae.json
-rw-r--r-- root/root      8142 2026-11-06 20:11 ./etc/sensors/config/qrbx210_icm4x6xx_0.json
-rw-r--r-- root/root      3670 2026-11-06 20:11 ./etc/sensors/config/qrbx210_icp101xx_0.json
-rw-r--r-- root/root       147 2026-11-06 20:11 ./etc/sensors/config/qrbx210_irq.json
-rw-r--r-- root/root      8087 2026-11-06 20:11 ./etc/sensors/config/qrbx210_navmez_icm4x6xx_0.json
-rw-r--r-- root/root       283 2026-11-06 20:11 ./etc/sensors/config/qrbx210_power_0.json
-rw-r--r-- root/root      5966 2026-11-06 20:11 ./etc/sensors/config/qrbx210_tdkmez_ak991x_0.json
-rw-r--r-- root/root      8087 2026-11-06 20:11 ./etc/sensors/config/qrbx210_tdkmez_icm4x6xx_0.json
-rw-r--r-- root/root       854 2026-11-06 20:11 ./etc/sensors/config/sensing_hub_info.json
-rw-r--r-- root/root      8630 2026-11-06 20:11 ./etc/sensors/config/shikra_cq_bmi3x0_0.json
-rw-r--r-- root/root      2922 2026-11-06 20:11 ./etc/sensors/config/shikra_cq_itp_mmc56x3x_0.json
-rw-r--r-- root/root      3301 2026-11-06 20:11 ./etc/sensors/config/shikra_cq_lps22df_0.json
-rw-r--r-- root/root      1678 2026-11-06 20:11 ./etc/sensors/config/shikra_cq_mmc56x3x_0.json
-rw-r--r-- root/root      3778 2026-11-06 20:11 ./etc/sensors/config/shikra_cq_sht4x_0.json
-rw-r--r-- root/root      7244 2026-11-06 20:11 ./etc/sensors/config/shikra_cq_tmd2755_0.json
-rw-r--r-- root/root      2915 2026-11-06 20:11 ./etc/sensors/config/shikra_cq_vertigo_mmc56x3x_0.json
-rw-r--r-- root/root      8623 2026-11-06 20:11 ./etc/sensors/config/shikra_iq_bmi3x0_0.json
-rw-r--r-- root/root      3294 2026-11-06 20:11 ./etc/sensors/config/shikra_iq_lps22df_0.json
-rw-r--r-- root/root      3771 2026-11-06 20:11 ./etc/sensors/config/shikra_iq_sht4x_0.json
-rw-r--r-- root/root       324 2026-11-06 20:11 ./etc/sensors/config/sns_amd.json
-rw-r--r-- root/root       141 2026-11-06 20:11 ./etc/sensors/config/sns_aont.json
-rw-r--r-- root/root      3185 2026-11-06 20:11 ./etc/sensors/config/sns_ccd_v6_0.json
-rw-r--r-- root/root      4969 2026-11-06 20:11 ./etc/sensors/config/sns_ccd_v6_0_sensors.json
-rw-r--r-- root/root     17928 2026-11-06 20:11 ./etc/sensors/config/sns_ccd_v6_0_te_cd_regs.json
-rw-r--r-- root/root       315 2026-11-06 20:11 ./etc/sensors/config/sns_cm.json
-rw-r--r-- root/root       753 2026-11-06 20:11 ./etc/sensors/config/sns_dae.json
-rw-r--r-- root/root       769 2026-11-06 20:11 ./etc/sensors/config/sns_device_orient.json
-rw-r--r-- root/root      7090 2026-11-06 20:11 ./etc/sensors/config/sns_diag_filter.json
-rw-r--r-- root/root       164 2026-11-06 20:11 ./etc/sensors/config/sns_direct_channel.json
-rw-r--r-- root/root       701 2026-11-06 20:11 ./etc/sensors/config/sns_distance_bound.json
-rw-r--r-- root/root       490 2026-11-06 20:11 ./etc/sensors/config/sns_dpc.json
-rw-r--r-- root/root       566 2026-11-06 20:11 ./etc/sensors/config/sns_flight_md.json
-rw-r--r-- root/root      1260 2026-11-06 20:11 ./etc/sensors/config/sns_fmv.json
-rw-r--r-- root/root       390 2026-11-06 20:11 ./etc/sensors/config/sns_gyro_cal.json
-rw-r--r-- root/root       239 2026-11-06 20:11 ./etc/sensors/config/sns_mag_cal.json
-rw-r--r-- root/root       173 2026-11-06 20:11 ./etc/sensors/config/sns_offbody_detect_phone.json
-rw-r--r-- root/root       638 2026-11-06 20:11 ./etc/sensors/config/sns_pedometer.json
-rw-r--r-- root/root       416 2026-11-06 20:11 ./etc/sensors/config/sns_rmd.json
-rw-r--r-- root/root       372 2026-11-06 20:11 ./etc/sensors/config/sns_rotv.json
-rw-r--r-- root/root       874 2026-11-06 20:11 ./etc/sensors/config/sns_smd.json
-rw-r--r-- root/root       362 2026-11-06 20:11 ./etc/sensors/config/sns_tilt.json
-rw-r--r-- root/root      1154 2026-11-06 20:11 ./etc/sensors/config/sns_tilt_to_wake.json
-rw-r--r-- root/root       432 2026-11-06 20:11 ./etc/sensors/config/sns_transport_ppe.json
-rw-r--r-- root/root      8287 2026-11-06 20:11 ./etc/sensors/config/talos_bmi3x0_0.json
-rw-r--r-- root/root      7882 2026-11-06 20:11 ./etc/sensors/config/talos_evk_icm4x6xx_0.json
-rw-r--r-- root/root     14781 2026-11-06 20:11 ./etc/sensors/config/talos_evk_power_0.json
-rw-r--r-- root/root      3144 2026-11-06 20:11 ./etc/sensors/config/talos_lps22df_0.json
-rw-r--r-- root/root      3702 2026-11-06 20:11 ./etc/sensors/config/talos_sht4x_0.json
drwxr-xr-x root/root         0 2026-11-06 20:11 ./etc/sensors/proto/
-rw-r--r-- root/root     37655 2026-11-06 20:11 ./etc/sensors/proto/descriptor.proto
-rw-r--r-- root/root      8084 2026-11-06 20:11 ./etc/sensors/proto/nanopb.proto
-rw-r--r-- root/root      5813 2026-11-06 20:11 ./etc/sensors/proto/sns_accel.proto
-rw-r--r-- root/root      4086 2026-11-06 20:11 ./etc/sensors/proto/sns_ambient_light.proto
-rw-r--r-- root/root      4141 2026-11-06 20:11 ./etc/sensors/proto/sns_ambient_temperature.proto
-rw-r--r-- root/root      1664 2026-11-06 20:11 ./etc/sensors/proto/sns_amd.proto
-rw-r--r-- root/root      3499 2026-11-06 20:11 ./etc/sensors/proto/sns_cal.proto
-rw-r--r-- root/root      5993 2026-11-06 20:11 ./etc/sensors/proto/sns_client.proto
-rw-r--r-- root/root      3312 2026-11-06 20:11 ./etc/sensors/proto/sns_client_glink.proto
-rw-r--r-- root/root      4061 2026-11-06 20:11 ./etc/sensors/proto/sns_client_ipc.proto
-rw-r--r-- root/root      4469 2026-11-06 20:11 ./etc/sensors/proto/sns_color.proto
-rw-r--r-- root/root      2051 2026-11-06 20:11 ./etc/sensors/proto/sns_device_context.proto
-rw-r--r-- root/root      3093 2026-11-06 20:11 ./etc/sensors/proto/sns_device_mode.proto
-rw-r--r-- root/root      2406 2026-11-06 20:11 ./etc/sensors/proto/sns_device_orient.proto
-rw-r--r-- root/root      6653 2026-11-06 20:11 ./etc/sensors/proto/sns_direct_channel.proto
-rw-r--r-- root/root      2273 2026-11-06 20:11 ./etc/sensors/proto/sns_game_rv.proto
-rw-r--r-- root/root      2380 2026-11-06 20:11 ./etc/sensors/proto/sns_geomag_rv.proto
-rw-r--r-- root/root      1661 2026-11-06 20:11 ./etc/sensors/proto/sns_gravity.proto
-rw-r--r-- root/root      3877 2026-11-06 20:11 ./etc/sensors/proto/sns_gyro.proto
-rw-r--r-- root/root      1292 2026-11-06 20:11 ./etc/sensors/proto/sns_gyro_cal.proto
-rw-r--r-- root/root      3193 2026-11-06 20:11 ./etc/sensors/proto/sns_hall.proto
-rw-r--r-- root/root      3418 2026-11-06 20:11 ./etc/sensors/proto/sns_hinge_angle.proto
-rw-r--r-- root/root      2021 2026-11-06 20:11 ./etc/sensors/proto/sns_human_presence_detect.proto
-rw-r--r-- root/root      3369 2026-11-06 20:11 ./etc/sensors/proto/sns_humidity.proto
-rw-r--r-- root/root      3870 2026-11-06 20:11 ./etc/sensors/proto/sns_mag.proto
-rw-r--r-- root/root      1297 2026-11-06 20:11 ./etc/sensors/proto/sns_mag_cal.proto
-rw-r--r-- root/root      1792 2026-11-06 20:11 ./etc/sensors/proto/sns_ontable_detect.proto
-rw-r--r-- root/root      1715 2026-11-06 20:11 ./etc/sensors/proto/sns_pedometer.proto
-rw-r--r-- root/root      1212 2026-11-06 20:11 ./etc/sensors/proto/sns_persist_motion_detect.proto
-rw-r--r-- root/root      1259 2026-11-06 20:11 ./etc/sensors/proto/sns_persist_stationary_detect.proto
-rw-r--r-- root/root      2950 2026-11-06 20:11 ./etc/sensors/proto/sns_physical_sensor_test.proto
-rw-r--r-- root/root      1268 2026-11-06 20:11 ./etc/sensors/proto/sns_presence.proto
-rw-r--r-- root/root      3291 2026-11-06 20:11 ./etc/sensors/proto/sns_pressure.proto
-rw-r--r-- root/root      5363 2026-11-06 20:11 ./etc/sensors/proto/sns_proximity.proto
-rw-r--r-- root/root      2508 2026-11-06 20:11 ./etc/sensors/proto/sns_rotv.proto
-rw-r--r-- root/root      5630 2026-11-06 20:11 ./etc/sensors/proto/sns_sar.proto
-rw-r--r-- root/root      3497 2026-11-06 20:11 ./etc/sensors/proto/sns_sensor_temperature.proto
-rw-r--r-- root/root      1116 2026-11-06 20:11 ./etc/sensors/proto/sns_sig_motion.proto
-rw-r--r-- root/root      7837 2026-11-06 20:11 ./etc/sensors/proto/sns_std.proto
-rw-r--r-- root/root      2132 2026-11-06 20:11 ./etc/sensors/proto/sns_std_event_gated_sensor.proto
-rw-r--r-- root/root     18643 2026-11-06 20:11 ./etc/sensors/proto/sns_std_sensor.proto
-rw-r--r-- root/root      4621 2026-11-06 20:11 ./etc/sensors/proto/sns_std_type.proto
-rw-r--r-- root/root      5356 2026-11-06 20:11 ./etc/sensors/proto/sns_suid.proto
-rw-r--r-- root/root      1637 2026-11-06 20:11 ./etc/sensors/proto/sns_tilt.proto
-rw-r--r-- root/root      8629 2026-11-06 20:11 ./etc/sensors/proto/sns_transport_ppe.proto
drwxr-xr-x root/root         0 2026-11-06 20:11 ./etc/sensors/registry/
-rw-r--r-- root/root        11 2026-11-06 20:11 ./etc/sensors/registry/sns_reg_version
-rw-r--r-- root/root       269 2026-11-06 20:11 ./etc/sensors/sns_reg_config
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/bin/
-rwxr-xr-x root/root     67600 2026-11-06 20:11 ./usr/bin/sensors.qti
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/firmware/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/firmware/qcom/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/firmware/qcom/shikra/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/firmware/qcom/shikra/sensors/
-rw-r--r-- root/root       262 2026-11-06 20:11 ./usr/lib/firmware/qcom/shikra/sensors/sns_reg_config
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/systemd/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/lib/systemd/system/
-rw-r--r-- root/root      1554 2026-11-06 20:11 ./usr/lib/systemd/system/sensors.qti.service
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/sensinghub-sensors-daemon/
-rw-r--r-- root/root      1794 2026-11-06 20:11 ./usr/share/doc/sensinghub-sensors-daemon/changelog.Debian.gz
-rw-r--r-- root/root       687 2026-11-06 18:43 ./usr/share/doc/sensinghub-sensors-daemon/changelog.gz
-rw-r--r-- root/root      1863 2026-11-06 20:11 ./usr/share/doc/sensinghub-sensors-daemon/copyright
drwxr-xr-x root/root         0 2026-11-06 20:11 ./var/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./var/lib/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./var/lib/tqftpserv/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./var/lib/tqftpserv/sensors/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./var/lib/tqftpserv/sensors/registry/
-rw-r--r-- root/root         0 2026-11-06 20:11 ./var/lib/tqftpserv/sensors/registry/sensors_registry
-rw-r--r-- root/root        11 2026-11-06 20:11 ./var/lib/tqftpserv/sensors/registry/sns_reg_version
=== sensinghub-session-client_2.3.4-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-11-06 20:11 ./
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/bin/
-rwxr-xr-x root/root     67760 2026-11-06 20:11 ./usr/bin/SessionClient
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/doc/sensinghub-session-client/
-rw-r--r-- root/root      1794 2026-11-06 20:11 ./usr/share/doc/sensinghub-session-client/changelog.Debian.gz
-rw-r--r-- root/root       687 2026-11-06 18:43 ./usr/share/doc/sensinghub-session-client/changelog.gz
-rw-r--r-- root/root      1863 2026-11-06 20:11 ./usr/share/doc/sensinghub-session-client/copyright
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-11-06 20:11 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       101 2026-11-06 20:11 ./usr/share/lintian/overrides/sensinghub-session-client
=== qcom-sensors-api_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-01 22:19 ./etc/
drwxr-xr-x root/root         0 2026-10-01 22:19 ./etc/sensors/
drwxr-xr-x root/root         0 2026-10-01 22:19 ./etc/sensors/proto/
-rw-r--r-- root/root      1407 2026-10-01 22:19 ./etc/sensors/proto/sns_accel_cal.proto
-rw-r--r-- root/root      2960 2026-10-01 22:19 ./etc/sensors/proto/sns_activity_recognition.proto
-rw-r--r-- root/root      1257 2026-10-01 22:19 ./etc/sensors/proto/sns_aont.proto
-rw-r--r-- root/root      4076 2026-10-01 22:19 ./etc/sensors/proto/sns_ccd_gesture.proto
-rw-r--r-- root/root      4402 2026-10-01 22:19 ./etc/sensors/proto/sns_client_batch.proto
-rw-r--r-- root/root      4333 2026-10-01 22:19 ./etc/sensors/proto/sns_client_sensor.proto
-rw-r--r-- root/root      5625 2026-10-01 22:19 ./etc/sensors/proto/sns_da_test.proto
-rw-r--r-- root/root      3615 2026-10-01 22:19 ./etc/sensors/proto/sns_delta_angle.proto
-rw-r--r-- root/root     15016 2026-10-01 22:19 ./etc/sensors/proto/sns_diag.proto
-rw-r--r-- root/root     16579 2026-10-01 22:19 ./etc/sensors/proto/sns_diag_sensor.proto
-rw-r--r-- root/root      2321 2026-10-01 22:19 ./etc/sensors/proto/sns_dpc.proto
-rw-r--r-- root/root      1451 2026-10-01 22:19 ./etc/sensors/proto/sns_electro_neuro_graph.proto
-rw-r--r-- root/root      1976 2026-10-01 22:19 ./etc/sensors/proto/sns_fmv.proto
-rw-r--r-- root/root      2557 2026-10-01 22:19 ./etc/sensors/proto/sns_gyro_rot_matrix.proto
-rw-r--r-- root/root      2042 2026-10-01 22:19 ./etc/sensors/proto/sns_heart_beat.proto
-rw-r--r-- root/root      2386 2026-10-01 22:19 ./etc/sensors/proto/sns_heart_rate.proto
-rw-r--r-- root/root      2082 2026-10-01 22:19 ./etc/sensors/proto/sns_offbody_detect.proto
-rw-r--r-- root/root      3737 2026-10-01 22:19 ./etc/sensors/proto/sns_pose_6dof.proto
-rw-r--r-- root/root      1854 2026-10-01 22:19 ./etc/sensors/proto/sns_ppg.proto
-rw-r--r-- root/root      5008 2026-10-01 22:19 ./etc/sensors/proto/sns_registry.proto
-rw-r--r-- root/root      4176 2026-10-01 22:19 ./etc/sensors/proto/sns_rgb.proto
-rw-r--r-- root/root      4204 2026-10-01 22:19 ./etc/sensors/proto/sns_skin_temperature.proto
-rw-r--r-- root/root      1355 2026-10-01 22:19 ./etc/sensors/proto/sns_step_detect.proto
-rw-r--r-- root/root      3075 2026-10-01 22:19 ./etc/sensors/proto/sns_thermopile.proto
-rw-r--r-- root/root      1415 2026-10-01 22:19 ./etc/sensors/proto/sns_tilt_to_wake.proto
-rw-r--r-- root/root      1630 2026-10-01 22:19 ./etc/sensors/proto/sns_time.proto
-rw-r--r-- root/root      6318 2026-10-01 22:19 ./etc/sensors/proto/sns_touchslider.proto
-rw-r--r-- root/root      3330 2026-10-01 22:19 ./etc/sensors/proto/sns_ultra_violet.proto
-rw-r--r-- root/root      1696 2026-10-01 22:19 ./etc/sensors/proto/sns_wrist_tilt_gesture.proto
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/
-rw-r--r-- root/root    998552 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsensinghubapiprop.so.2.1.1
-rw-r--r-- root/root     67624 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsensinghubapipropc.so.2.1.1
-rw-r--r-- root/root     67800 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsns_direct_channel_stub.so.2.1.1
-rw-r--r-- root/root     67800 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsns_remote_proc_state_stub.so.2.1.1
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api/copyright
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       522 2026-10-24 00:09 ./usr/share/lintian/overrides/qcom-sensors-api
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsensinghubapiprop.so.2 -> libsensinghubapiprop.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsensinghubapipropc.so.2 -> libsensinghubapipropc.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsns_direct_channel_stub.so.2 -> libsns_direct_channel_stub.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsns_remote_proc_state_stub.so.2 -> libsns_remote_proc_state_stub.so.2.1.1
=== qcom-sensors-api-dev_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-01 22:19 ./usr/include/
drwxr-xr-x root/root         0 2026-10-01 22:19 ./usr/include/cpp/
-rw-r--r-- root/root      2405 2026-10-01 22:19 ./usr/include/cpp/sns_accel_cal.pb.h
-rw-r--r-- root/root     21735 2026-10-01 22:19 ./usr/include/cpp/sns_activity_recognition.pb.h
-rw-r--r-- root/root     11357 2026-10-01 22:19 ./usr/include/cpp/sns_aont.pb.h
-rw-r--r-- root/root     65498 2026-10-01 22:19 ./usr/include/cpp/sns_ccd_gesture.pb.h
-rw-r--r-- root/root     38612 2026-10-01 22:19 ./usr/include/cpp/sns_client_batch.pb.h
-rw-r--r-- root/root     52363 2026-10-01 22:19 ./usr/include/cpp/sns_client_sensor.pb.h
-rw-r--r-- root/root     76972 2026-10-01 22:19 ./usr/include/cpp/sns_da_test.pb.h
-rw-r--r-- root/root     42565 2026-10-01 22:19 ./usr/include/cpp/sns_delta_angle.pb.h
-rw-r--r-- root/root    305859 2026-10-01 22:19 ./usr/include/cpp/sns_diag.pb.h
-rw-r--r-- root/root    336879 2026-10-01 22:19 ./usr/include/cpp/sns_diag_sensor.pb.h
-rw-r--r-- root/root     19212 2026-10-01 22:19 ./usr/include/cpp/sns_dpc.pb.h
-rw-r--r-- root/root      2535 2026-10-01 22:19 ./usr/include/cpp/sns_electro_neuro_graph.pb.h
-rw-r--r-- root/root      2358 2026-10-01 22:19 ./usr/include/cpp/sns_fmv.pb.h
-rw-r--r-- root/root      4033 2026-10-01 22:19 ./usr/include/cpp/sns_gyro_rot_matrix.pb.h
-rw-r--r-- root/root      2396 2026-10-01 22:19 ./usr/include/cpp/sns_heart_beat.pb.h
-rw-r--r-- root/root     14741 2026-10-01 22:19 ./usr/include/cpp/sns_heart_rate.pb.h
-rw-r--r-- root/root     15038 2026-10-01 22:19 ./usr/include/cpp/sns_offbody_detect.pb.h
-rw-r--r-- root/root      2389 2026-10-01 22:19 ./usr/include/cpp/sns_pose_6dof.pb.h
-rw-r--r-- root/root      2399 2026-10-01 22:19 ./usr/include/cpp/sns_ppg.pb.h
-rw-r--r-- root/root     80039 2026-10-01 22:19 ./usr/include/cpp/sns_registry.pb.h
-rw-r--r-- root/root      2423 2026-10-01 22:19 ./usr/include/cpp/sns_rgb.pb.h
-rw-r--r-- root/root      2526 2026-10-01 22:19 ./usr/include/cpp/sns_skin_temperature.pb.h
-rw-r--r-- root/root      3904 2026-10-01 22:19 ./usr/include/cpp/sns_step_detect.pb.h
-rw-r--r-- root/root      2472 2026-10-01 22:19 ./usr/include/cpp/sns_thermopile.pb.h
-rw-r--r-- root/root      3948 2026-10-01 22:19 ./usr/include/cpp/sns_tilt_to_wake.pb.h
-rw-r--r-- root/root     13092 2026-10-01 22:19 ./usr/include/cpp/sns_time.pb.h
-rw-r--r-- root/root    108634 2026-10-01 22:19 ./usr/include/cpp/sns_touchslider.pb.h
-rw-r--r-- root/root      2498 2026-10-01 22:19 ./usr/include/cpp/sns_ultra_violet.pb.h
-rw-r--r-- root/root      4104 2026-10-01 22:19 ./usr/include/cpp/sns_wrist_tilt_gesture.pb.h
drwxr-xr-x root/root         0 2026-10-01 22:19 ./usr/include/nanopb/
-rw-r--r-- root/root       407 2026-10-01 22:19 ./usr/include/nanopb/sns_accel_cal.pb.h
-rw-r--r-- root/root      5248 2026-10-01 22:19 ./usr/include/nanopb/sns_activity_recognition.pb.h
-rw-r--r-- root/root      1985 2026-10-01 22:19 ./usr/include/nanopb/sns_aont.pb.h
-rw-r--r-- root/root      8371 2026-10-01 22:19 ./usr/include/nanopb/sns_ccd_gesture.pb.h
-rw-r--r-- root/root      6070 2026-10-01 22:19 ./usr/include/nanopb/sns_client_batch.pb.h
-rw-r--r-- root/root      7195 2026-10-01 22:19 ./usr/include/nanopb/sns_client_sensor.pb.h
-rw-r--r-- root/root     10419 2026-10-01 22:19 ./usr/include/nanopb/sns_da_test.pb.h
-rw-r--r-- root/root      7560 2026-10-01 22:19 ./usr/include/nanopb/sns_delta_angle.pb.h
-rw-r--r-- root/root     43548 2026-10-01 22:19 ./usr/include/nanopb/sns_diag.pb.h
-rw-r--r-- root/root     50522 2026-10-01 22:19 ./usr/include/nanopb/sns_diag_sensor.pb.h
-rw-r--r-- root/root      4166 2026-10-01 22:19 ./usr/include/nanopb/sns_dpc.pb.h
-rw-r--r-- root/root       475 2026-10-01 22:19 ./usr/include/nanopb/sns_electro_neuro_graph.pb.h
-rw-r--r-- root/root       402 2026-10-01 22:19 ./usr/include/nanopb/sns_fmv.pb.h
-rw-r--r-- root/root      1079 2026-10-01 22:19 ./usr/include/nanopb/sns_gyro_rot_matrix.pb.h
-rw-r--r-- root/root       416 2026-10-01 22:19 ./usr/include/nanopb/sns_heart_beat.pb.h
-rw-r--r-- root/root      3569 2026-10-01 22:19 ./usr/include/nanopb/sns_heart_rate.pb.h
-rw-r--r-- root/root      3830 2026-10-01 22:19 ./usr/include/nanopb/sns_offbody_detect.pb.h
-rw-r--r-- root/root       414 2026-10-01 22:19 ./usr/include/nanopb/sns_pose_6dof.pb.h
-rw-r--r-- root/root       443 2026-10-01 22:19 ./usr/include/nanopb/sns_ppg.pb.h
-rw-r--r-- root/root      9858 2026-10-01 22:19 ./usr/include/nanopb/sns_registry.pb.h
-rw-r--r-- root/root       467 2026-10-01 22:19 ./usr/include/nanopb/sns_rgb.pb.h
-rw-r--r-- root/root       493 2026-10-01 22:19 ./usr/include/nanopb/sns_skin_temperature.pb.h
-rw-r--r-- root/root      1033 2026-10-01 22:19 ./usr/include/nanopb/sns_step_detect.pb.h
-rw-r--r-- root/root       481 2026-10-01 22:19 ./usr/include/nanopb/sns_thermopile.pb.h
-rw-r--r-- root/root      1054 2026-10-01 22:19 ./usr/include/nanopb/sns_tilt_to_wake.pb.h
-rw-r--r-- root/root      2286 2026-10-01 22:19 ./usr/include/nanopb/sns_time.pb.h
-rw-r--r-- root/root     14109 2026-10-01 22:19 ./usr/include/nanopb/sns_touchslider.pb.h
-rw-r--r-- root/root       485 2026-10-01 22:19 ./usr/include/nanopb/sns_ultra_violet.pb.h
-rw-r--r-- root/root      1102 2026-10-01 22:19 ./usr/include/nanopb/sns_wrist_tilt_gesture.pb.h
-rw-r--r-- root/root      4934 2026-10-01 22:19 ./usr/include/sns_direct_channel.h
-rw-r--r-- root/root      4549 2026-10-01 22:19 ./usr/include/sns_remote_proc_state.h
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/
drwxr-xr-x root/root         0 2026-10-01 22:19 ./usr/lib/aarch64-linux-gnu/pkgconfig/
-rw-r--r-- root/root       345 2026-10-01 22:19 ./usr/lib/aarch64-linux-gnu/pkgconfig/sensors-api.pc
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api-dev/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api-dev/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api-dev/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-api-dev/copyright
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsensinghubapiprop.so -> libsensinghubapiprop.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsensinghubapipropc.so -> libsensinghubapipropc.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsns_direct_channel_stub.so -> libsns_direct_channel_stub.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsns_remote_proc_state_stub.so -> libsns_remote_proc_state_stub.so.2.1.1
=== qcom-sensors-core_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core/copyright
=== qcom-sensors-core-dev_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core-dev/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core-dev/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core-dev/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-core-dev/copyright
=== qcom-sensors-services_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-services/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-services/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-services/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-services/copyright
=== qcom-sensors-registry_2.1.1-0qli1~bpo13+1_all.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-registry/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-registry/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-registry/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-registry/copyright
=== qcom-sensors-test-apps_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/bin/
-rwxr-xr-x root/root    332552 2026-10-24 00:09 ./usr/bin/see_workhorse
-rwxr-xr-x root/root    134568 2026-10-24 00:09 ./usr/bin/ssc_drva_test
-rwxr-xr-x root/root     68728 2026-10-24 00:09 ./usr/bin/ssc_sensor_info
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-apps/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-apps/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-apps/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-apps/copyright
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/lintian/overrides/
-rw-r--r-- root/root        83 2026-10-24 00:09 ./usr/share/lintian/overrides/qcom-sensors-test-apps
=== qcom-sensors-test-core_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/
-rw-r--r-- root/root    200504 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libSEESalt.so.2.1.1
-rw-r--r-- root/root    332664 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libUSTANative.so.2.1.1
-rw-r--r-- root/root     68232 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiaglog-c.so.2.1.1
-rw-r--r-- root/root     68232 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiaglog.so.2.1.1
-rw-r--r-- root/root     68168 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiagshim-c.so.2.1.1
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core/copyright
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/lintian/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/lintian/overrides/
-rw-r--r-- root/root       564 2026-10-24 00:09 ./usr/share/lintian/overrides/qcom-sensors-test-core
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libSEESalt.so.2 -> libSEESalt.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libUSTANative.so.2 -> libUSTANative.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiaglog-c.so.2 -> libsnsdiaglog-c.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiaglog.so.2 -> libsnsdiaglog.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiagshim-c.so.2 -> libsnsdiagshim-c.so.2.1.1
=== qcom-sensors-test-core-dev_2.1.1-0qli1~bpo13+1_arm64.deb ===
drwxr-xr-x root/root         0 2026-10-24 00:09 ./
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/
drwxr-xr-x root/root         0 2026-10-01 22:19 ./usr/include/
-rw-r--r-- root/root      3891 2026-10-01 22:19 ./usr/include/see_salt.h
-rw-r--r-- root/root     12786 2026-10-01 22:19 ./usr/include/see_salt_payloads.h
-rw-r--r-- root/root       980 2026-10-01 22:19 ./usr/include/see_salt_rc.h
-rw-r--r-- root/root     15684 2026-10-01 22:19 ./usr/include/see_salt_request.h
-rw-r--r-- root/root      4372 2026-10-01 22:19 ./usr/include/see_salt_sensor.h
-rw-r--r-- root/root      5687 2026-10-01 22:19 ./usr/include/sensor_diag_log.h
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/
drwxr-xr-x root/root         0 2026-10-01 22:19 ./usr/lib/aarch64-linux-gnu/pkgconfig/
-rw-r--r-- root/root       342 2026-10-01 22:19 ./usr/lib/aarch64-linux-gnu/pkgconfig/sensors-test-core.pc
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core-dev/
-rw-r--r-- root/root       368 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core-dev/NEWS.Debian.gz
-rw-r--r-- root/root       805 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core-dev/changelog.Debian.gz
-rw-r--r-- root/root     57712 2026-10-24 00:09 ./usr/share/doc/qcom-sensors-test-core-dev/copyright
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libSEESalt.so -> libSEESalt.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libUSTANative.so -> libUSTANative.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiaglog-c.so -> libsnsdiaglog-c.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiaglog.so -> libsnsdiaglog.so.2.1.1
lrwxrwxrwx root/root         0 2026-10-24 00:09 ./usr/lib/aarch64-linux-gnu/libsnsdiagshim-c.so -> libsnsdiagshim-c.so.2.1.1
```

### 3) Task-2 metadata: apt policy / apt show / downloaded debs / installed state
```text
### task2 apt-cache policy
=== libfastrpc-dev ===
libfastrpc-dev:
  Installed: (none)
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
     1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
     1.0.10-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
=== libfastrpc1 ===
libfastrpc1:
  Installed: 1.0.10-1qli1~bpo13+1
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
 *** 1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
        100 /var/lib/dpkg/status
     1.0.10-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
=== fastrpc-support ===
fastrpc-support:
  Installed: 1.0.10-1qli1~bpo13+1
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
 *** 1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
        100 /var/lib/dpkg/status
     1.0.10-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
=== mesa-teflon-delegate ===
mesa-teflon-delegate:
  Installed: (none)
  Candidate: 26.1.6-1~bpo13+1
  Version table:
     26.1.6-1~bpo13+1qli1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/main arm64 Packages
     26.1.6-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/main arm64 Packages
     25.0.7-2+deb13u1 500
        500 http://deb.debian.org/debian trixie/main arm64 Packages
=== qcom-sensors-api ===
qcom-sensors-api:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-api-dev ===
qcom-sensors-api-dev:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-core ===
qcom-sensors-core:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-core-dev ===
qcom-sensors-core-dev:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-services ===
qcom-sensors-services:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-test-apps ===
qcom-sensors-test-apps:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-test-core ===
qcom-sensors-test-core:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-test-core-dev ===
qcom-sensors-test-core-dev:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
=== qcom-sensors-registry ===
qcom-sensors-registry:
  Installed: (none)
  Candidate: 2.1.1-0qli1~bpo13+1
  Version table:
     2.1.1-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free all Packages
=== libsensinghub1 ===
libsensinghub1:
  Installed: (none)
  Candidate: 2.3.4-0qli1~bpo13+1
  Version table:
     2.3.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
=== libsensinghub-dev ===
libsensinghub-dev:
  Installed: (none)
  Candidate: 2.3.4-0qli1~bpo13+1
  Version table:
     2.3.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
=== sensinghub ===
sensinghub:
  Installed: (none)
  Candidate: 2.3.4-0qli1~bpo13+1
  Version table:
     2.3.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
=== sensinghub-sensors-daemon ===
sensinghub-sensors-daemon:
  Installed: (none)
  Candidate: 2.3.4-0qli1~bpo13+1
  Version table:
     2.3.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
=== sensinghub-session-client ===
sensinghub-session-client:
  Installed: (none)
  Candidate: 2.3.4-0qli1~bpo13+1
  Version table:
     2.3.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
=== libqcci1 ===
libqcci1:
  Installed: (none)
  Candidate: 0.1.4-0qli1~bpo13+1
  Version table:
     0.1.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/main arm64 Packages
=== libqencdec1 ===
libqencdec1:
  Installed: (none)
  Candidate: 0.1.4-0qli1~bpo13+1
  Version table:
     0.1.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/main arm64 Packages
=== libqmi-common1 ===
libqmi-common1:
  Installed: (none)
  Candidate: 0.1.4-0qli1~bpo13+1
  Version table:
     0.1.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/main arm64 Packages
=== libqmi-framework-dev ===
libqmi-framework-dev:
  Installed: (none)
  Candidate: 0.1.4-0qli1~bpo13+1
  Version table:
     0.1.4-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/main arm64 Packages
### task2 apt-cache show (first version per package; Depends/Description)
=== libfastrpc-dev ===
Package: libfastrpc-dev
Version: 1.0.10-1qli1~bpo13+1
Installed-Size: 171
Depends: libfastrpc1 (= 1.0.10-1qli1~bpo13+1)
Description: Qualcomm FastRPC - development files
Size: 35672
Package: libfastrpc-dev
Version: 1.0.10-1~bpo13+1
Installed-Size: 171
Depends: libfastrpc1 (= 1.0.10-1~bpo13+1)
=== mesa-teflon-delegate ===
Package: mesa-teflon-delegate
Version: 26.1.6-1~bpo13+1qli1
Installed-Size: 10899
Depends: libc6 (>= 2.38), libdrm2 (>= 2.4.124-1), libexpat1 (>= 2.0.1), libzstd1 (>= 1.5.5), zlib1g (>= 1:1.1.4)
Description: Mesa TensorFlow Lite external delegate
Size: 1054108
Package: mesa-teflon-delegate
Version: 26.1.6-1~bpo13+1
Installed-Size: 10899
Depends: libc6 (>= 2.38), libdrm2 (>= 2.4.124-1), libexpat1 (>= 2.0.1), libzstd1 (>= 1.5.5), zlib1g (>= 1:1.1.4)
=== qcom-sensors-api ===
Package: qcom-sensors-api
Version: 2.1.1-0qli1~bpo13+1
Installed-Size: 1383
Depends: libc6 (>= 2.17), libfastrpc1 (>= 1.0.7), libgcc-s1 (>= 3.0), libprotobuf32t64 (>= 3.21.12), libsensinghub1 (>= 2.3.2), libstdc++6 (>= 14)
Description: Qualcomm Sensors API (runtime libraries)
Size: 201996
=== qcom-sensors-api-dev ===
Package: qcom-sensors-api-dev
Version: 2.1.1-0qli1~bpo13+1
Installed-Size: 1516
Depends: libfastrpc-dev, libsensinghub-dev, qcom-sensors-api (= 2.1.1-0qli1~bpo13+1)
Description: Qualcomm Sensors API (development files)
Size: 100712
=== qcom-sensors-test-apps ===
Package: qcom-sensors-test-apps
Version: 2.1.1-0qli1~bpo13+1
Installed-Size: 594
Depends: qcom-sensors-api (>= 2.1.1), qcom-sensors-core, qcom-sensors-test-core (>= 2.1.1), libc6 (>= 2.38), libgcc-s1 (>= 3.0), libglib2.0-0t64 (>= 2.12.0), libsensinghub1 (>= 2.3.2), libstdc++6 (>= 13.1)
Description: Qualcomm Sensors test applications
Size: 155908
=== sensinghub ===
Package: sensinghub
Version: 2.3.4-0qli1~bpo13+1
Installed-Size: 11
Depends: sensinghub-sensors-daemon (= 2.3.4-0qli1~bpo13+1), sensinghub-session-client (= 2.3.4-0qli1~bpo13+1)
Description: Qualcomm Sensing Hub (metapackage)
Size: 4872
=== sensinghub-sensors-daemon ===
Package: sensinghub-sensors-daemon
Version: 2.3.4-0qli1~bpo13+1
Installed-Size: 1232
Depends: libc6 (>= 2.34), libfastrpc1
Description: Qualcomm Sensing Hub (sensors daemon)
Size: 70820
=== sensinghub-session-client ===
Package: sensinghub-session-client
Version: 2.3.4-0qli1~bpo13+1
Installed-Size: 82
Depends: libsensinghub1 (= 2.3.4-0qli1~bpo13+1), libc6 (>= 2.34), libgcc-s1 (>= 3.0), libstdc++6 (>= 13.1)
Description: Qualcomm Sensing Hub (session client)
Size: 25696
=== libsensinghub1 ===
Package: libsensinghub1
Version: 2.3.4-0qli1~bpo13+1
Installed-Size: 1846
Depends: libc6 (>= 2.38), libgcc-s1 (>= 3.0), libprotobuf32t64 (>= 3.21.12), libqcci1 (>= 0.1.4), libqencdec1 (>= 0.1.4), libqmi-common1 (>= 0.1.4), libstdc++6 (>= 14)
Description: Qualcomm Sensing Hub (runtime libraries)
Size: 326884
=== libsensinghub-dev ===
Package: libsensinghub-dev
Version: 2.3.4-0qli1~bpo13+1
Installed-Size: 2378
Depends: libfastrpc-dev, libqmi-framework-dev, libsensinghub1 (= 2.3.4-0qli1~bpo13+1)
Description: Qualcomm Sensing Hub (development files)
Size: 177400
### task2 downloaded files
-rw-r--r-- 1 root root   20672 Dec 15 17:51 /tmp/debprobe/hexagon-dsp-binaries_0~20261124-1~bpo13+1_all.deb
-rw-r--r-- 1 root root   20316 Dec 15 17:51 /tmp/debprobe/hexagon-dsp-binaries-qualcomm-qcm6490-idp_0~20261124-1~bpo13+1_all.deb
-rw-r--r-- 1 root root   35672 Dec  1 00:32 /tmp/debprobe/libfastrpc-dev_1.0.10-1qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root  326884 Nov  6 20:14 /tmp/debprobe/libsensinghub1_2.3.4-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root  177400 Nov  6 20:14 /tmp/debprobe/libsensinghub-dev_2.3.4-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root 1053436 Sep 24 00:02 /tmp/debprobe/mesa-teflon-delegate_26.1.6-1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root  201996 Oct 24 00:10 /tmp/debprobe/qcom-sensors-api_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root  100712 Oct 24 00:10 /tmp/debprobe/qcom-sensors-api-dev_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root   12928 Oct 24 00:10 /tmp/debprobe/qcom-sensors-core_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root   12932 Oct 24 00:10 /tmp/debprobe/qcom-sensors-core-dev_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root   12888 Oct 24 00:10 /tmp/debprobe/qcom-sensors-registry_2.1.1-0qli1~bpo13+1_all.deb
-rw-r--r-- 1 root root   12880 Oct 24 00:10 /tmp/debprobe/qcom-sensors-services_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root  155908 Oct 24 00:10 /tmp/debprobe/qcom-sensors-test-apps_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root  182308 Oct 24 00:10 /tmp/debprobe/qcom-sensors-test-core_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root   21444 Oct 24 00:10 /tmp/debprobe/qcom-sensors-test-core-dev_2.1.1-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root    4872 Nov  6 20:14 /tmp/debprobe/sensinghub_2.3.4-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root   70820 Nov  6 20:14 /tmp/debprobe/sensinghub-sensors-daemon_2.3.4-0qli1~bpo13+1_arm64.deb
-rw-r--r-- 1 root root   25696 Nov  6 20:14 /tmp/debprobe/sensinghub-session-client_2.3.4-0qli1~bpo13+1_arm64.deb
### task2 installed relevant packages
ii  fastrpc-support                                     1.0.10-1qli1~bpo13+1                   arm64        Qualcomm FastRPC - support daemons and udev rules
ii  fastrpc-tests                                       1.0.10-1qli1~bpo13+1                   arm64        Qualcomm FastRPC - test programs
ii  hexagon-dsp-binaries                                0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries
ii  hexagon-dsp-binaries-qualcomm-qcm6490-idp           0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm QCM6490-IDP dsp adsp
ii  libdrm2:arm64                                       2.4.124-2                              arm64        Userspace interface to kernel DRM services -- runtime
ii  libegl-mesa0:arm64                                  26.1.6-1~bpo13+1                       arm64        free implementation of the EGL API -- Mesa vendor library
ii  libfastrpc1                                         1.0.10-1qli1~bpo13+1                   arm64        Qualcomm FastRPC and library
ii  libgl1-mesa-dri:arm64                               26.1.6-1~bpo13+1                       arm64        free implementation of the OpenGL API -- DRI modules
ii  libglx-mesa0:arm64                                  26.1.6-1~bpo13+1                       arm64        free implementation of the OpenGL API -- GLX vendor library
ii  libprotobuf32t64:arm64                              3.21.12-11+deb13u1                     arm64        protocol buffers C++ library
ii  mesa-libgallium:arm64                               26.1.6-1~bpo13+1                       arm64        shared infrastructure for Mesa drivers
ii  mesa-opencl-icd:arm64                               26.1.6-1~bpo13+1                       arm64        free implementation of the OpenCL API -- ICD runtime
ii  mesa-utils-bin:arm64                                9.0.0-2+b2                             arm64        Miscellaneous Mesa utilities -- native applications
ii  mesa-vulkan-drivers:arm64                           26.1.6-1~bpo13+1                       arm64        Mesa Vulkan graphics drivers
### task2 device nodes
crw-r----- 1 root fastrpc 10, 264 Dec 23 18:34 /dev/fastrpc-adsp
crw-r----- 1 root fastrpc 10, 263 Dec 23 18:34 /dev/fastrpc-cdsp
crw------- 1 root root    10, 262 Dec 23 18:34 /dev/fastrpc-cdsp-secure

/dev/dri:
total 0
drwxr-xr-x   3 root root        100 Dec 23 18:34 .
drwxr-xr-x  20 root root       6700 Dec 23 18:34 ..
drwxr-xr-x   2 root root         80 Dec 23 18:34 by-path
crw-rw----+  1 root video  226,   0 Dec 23 18:34 card0
crw-rw----+  1 root render 226, 128 Dec 23 18:34 renderD128
### task2 existing libfastrpc files
/.
/usr
/usr/lib
/usr/lib/aarch64-linux-gnu
/usr/lib/aarch64-linux-gnu/libadsp_default_listener.so.1.0.0
/usr/lib/aarch64-linux-gnu/libadsprpc.so.1.0.0
/usr/lib/aarch64-linux-gnu/libcdsp_default_listener.so.1.0.0
/usr/lib/aarch64-linux-gnu/libcdsprpc.so.1.0.0
/usr/lib/aarch64-linux-gnu/libsdsp_default_listener.so.1.0.0
/usr/lib/aarch64-linux-gnu/libsdsprpc.so.1.0.0
/usr/share
/usr/share/doc
/usr/share/doc/libfastrpc1
/usr/share/doc/libfastrpc1/changelog.Debian.gz
/usr/share/doc/libfastrpc1/copyright
/usr/share/lintian
/usr/share/lintian/overrides
/usr/share/lintian/overrides/libfastrpc1
/usr/lib/aarch64-linux-gnu/libadsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libadsprpc.so.1
/usr/lib/aarch64-linux-gnu/libcdsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libcdsprpc.so.1
/usr/lib/aarch64-linux-gnu/libsdsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libsdsprpc.so.1
### task2 existing fastrpc-support files
/.
/usr
/usr/bin
/usr/bin/fastrpc-healthcheck
/usr/lib
/usr/lib/systemd
/usr/lib/systemd/system
/usr/lib/systemd/system/adsprpcd.service
/usr/lib/systemd/system/adsprpcd@.service
/usr/lib/systemd/system/adsprpcd_audiopd.service
/usr/lib/systemd/system/adsprpcd_audiopd@.service
/usr/lib/systemd/system/cdsp1rpcd.service
/usr/lib/systemd/system/cdsprpcd.service
/usr/lib/systemd/system/cdsprpcd@.service
/usr/lib/systemd/system/gdsp0rpcd.service
/usr/lib/systemd/system/gdsp1rpcd.service
/usr/lib/systemd/system/sdsprpcd.service
/usr/lib/sysusers.d
/usr/lib/sysusers.d/fastrpc.conf
/usr/lib/udev
/usr/lib/udev/rules.d
/usr/lib/udev/rules.d/59-fastrpc-remoteproc.rules
/usr/lib/udev/rules.d/60-fastrpc.rules
/usr/sbin
/usr/sbin/adsprpcd
/usr/sbin/cdsprpcd
/usr/sbin/gdsprpcd
/usr/sbin/sdsprpcd
/usr/share
/usr/share/doc
/usr/share/doc/fastrpc-support
/usr/share/doc/fastrpc-support/NEWS.Debian.gz
/usr/share/doc/fastrpc-support/changelog.Debian.gz
/usr/share/doc/fastrpc-support/copyright
/usr/share/man
/usr/share/man/man1
/usr/share/man/man1/fastrpc-healthcheck.1.gz
/usr/share/man/man8
/usr/share/man/man8/dsprpcd.8.gz
/usr/share/man/man8/adsprpcd.8.gz
/usr/share/man/man8/cdsprpcd.8.gz
/usr/share/man/man8/gdsprpcd.8.gz
/usr/share/man/man8/sdsprpcd.8.gz
```

### 4) Host inspection of `libteflon.so` (pulled from extracted deb)
```text
### commands executed on host after pulling extracted libteflon.so
$ adb -s ebaf82c6 pull /tmp/debprobe/ext2/usr/lib/teflon/libteflon.so /tmp/task2probe/libteflon.so
$ file /tmp/task2probe/libteflon.so
libteflon.so: ELF 64-bit LSB shared object, ARM aarch64, version 1 (SYSV), dynamically linked, BuildID[sha1]=6a40e81f74dbe68303ce146f9c0157bc4517f918, stripped
$ readelf -d libteflon.so | grep -E "NEEDED|SONAME"
 0x0000000000000001 (NEEDED)             Shared library: [libz.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libzstd.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libdrm.so.2]
 0x0000000000000001 (NEEDED)             Shared library: [libexpat.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libm.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [ld-linux-aarch64.so.1]
 0x000000000000000e (SONAME)             Library soname: [libteflon.so]
$ readelf --dyn-syms -W libteflon.so | grep -E "tflite_plugin|teflon"
   241: 00000000000383e0   220 FUNC    GLOBAL DEFAULT   12 tflite_plugin_destroy_delegate
   245: 0000000000038160   612 FUNC    GLOBAL DEFAULT   12 tflite_plugin_create_delegate
$ strings libteflon.so | grep -iE "freedreno|a6xx|a7xx|adreno|panfrost|v3d|etnaviv|kgsl|msm|drm|renderD|/dev/dri|/dev/kgsl|vulkan|opencl|clCreate|libteflon|teflon_|TEFLON_" | grep -iE "driver missing|/dev/dri|/dev/kgsl|kgsl|msm|etna_drm|panfrost|v3d|freedreno|adreno|tflite|teflon" | sort -u
/dev/dri
etna_drm_screen_create
etna_drm_screen_create_renderonly
f2snorm_16_v3d
f2unorm_16_v3d
kgsl
kgsl: driver missing
libteflon.so
load_fb_layers_v3d
load_fep_w_v3d
m m$m)m.m3m8m=mBmHmLmPmSmWm[m^mbmfmjmomtmxm}m
msm: driver missing
pack_2x16_to_snorm_2x8_v3d
pack_2x16_to_unorm_10_2_v3d
pack_2x16_to_unorm_2x10_v3d
pack_2x16_to_unorm_2x8_v3d
pack_2x32_to_2x16_v3d
pack_32_to_r11g11b10_v3d
pack_4x16_to_4x8_v3d
pack_uint_32_to_r10g10b10a2_v3d
panfrost
panfrost: driver missing
snorm2f_16_v3d
store_tlb_sample_color_v3d
TEFLON_DEBUG
unorm2f_16_v3d
v3d: driver missing
```

### 5) `libfastrpc-dev` headers and symlinks
```text
### libfastrpc-dev headers and symlinks
usr/include/fastrpc/AEEStdDef.h
usr/include/fastrpc/AEEStdErr.h
usr/include/fastrpc/dspqueue.h
usr/include/fastrpc/HAP_debug.h
usr/include/fastrpc/HAP_farf.h
usr/include/fastrpc/remote.h
usr/include/fastrpc/rpcmem.h
lrwxrwxrwx 1 root root      33 Dec  1 00:30 libadsp_default_listener.so -> libadsp_default_listener.so.1.0.0
lrwxrwxrwx 1 root root      19 Dec  1 00:30 libadsprpc.so -> libadsprpc.so.1.0.0
lrwxrwxrwx 1 root root      33 Dec  1 00:30 libcdsp_default_listener.so -> libcdsp_default_listener.so.1.0.0
lrwxrwxrwx 1 root root      19 Dec  1 00:30 libcdsprpc.so -> libcdsprpc.so.1.0.0
lrwxrwxrwx 1 root root      33 Dec  1 00:30 libsdsp_default_listener.so -> libsdsp_default_listener.so.1.0.0
lrwxrwxrwx 1 root root      19 Dec  1 00:30 libsdsprpc.so -> libsdsprpc.so.1.0.0
### remote.h API markers
147:/** Maximum length of URI for remote_handle_open() calls */
154:    /** URI for remote_handle_open */
162:typedef uint64_t remote_handle64;
193:    remote_handle64 h64;    /** multi-domains remote handle */
201:    remote_handle64 h64;     /** multi-domains remote handle */
206:enum fastrpc_async_notify_type {
208:    FASTRPC_ASYNC_CALLBACK,  /** Callback notification using fastrpc_async_callback */
214:typedef uint64_t fastrpc_async_jobid;
217:typedef struct fastrpc_async_callback {
219:    void (*fn)(fastrpc_async_jobid jobid, void* context, int result);
222:}fastrpc_async_callback_t;
225:typedef struct fastrpc_async_descriptor {
226:    enum fastrpc_async_notify_type type;  /** Async response type */
227:    fastrpc_async_jobid jobid;            /** Job id of Async job queued to DSP */
228:    fastrpc_async_callback_t cb;          /** Async call back response type */
229:}fastrpc_async_descriptor_t;
356: * Get domain ID associated with an opened handle to remote interface of type remote_handle64.
357: * remote_handle64_control() returns domain for a given handle
429: * then call "remote_session_control" with FASTRPC_REMOTE_PROCESS_KILL requestID
476: * Structure for remote_session_control,
514: * Structure for remote_session_control,
535: * Structure for remote_session_control,
559: * Structure for remote_session_control,
571: * Structure for remote_session_control,
584:                                             * If size of uri is beyond session_uri_len, remote_session_control fails with AEE_EBADSIZE
627:    DSPRPC_CONTROL_UNSIGNED_MODULE,            /** Handle the unsigned module offload request, to be called before remote_handle_open() */
927: * Attributes for remote_register_buf_attr
1003: *                 subsequent remote_handle_invoke() calls and must be closed using
1004: *                 remote_handle_close() when no longer needed.
1019: *       remote_session_control() before opening the handle.
1024:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle_open)(__QAIC_IN_CHAR const char* name, __QAIC_OUT remote_handle *ph) __QAIC_REMOTE_ATTRIBUTE;
1025:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle64_open)( __QAIC_IN_CHAR  const char* name, __QAIC_OUT  remote_handle64 *ph) __QAIC_REMOTE_ATTRIBUTE;
1036: * the handle opened via remote_handle_open().
1038: * @param h [in] Remote handle obtained from remote_handle_open()
1069:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle_invoke)(__QAIC_IN remote_handle h, __QAIC_IN uint32_t dwScalars, __QAIC_IN remote_arg *pra) __QAIC_REMOTE_ATTRIBUTE;
1070:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle64_invoke)(__QAIC_IN remote_handle64 h, __QAIC_IN uint32_t dwScalars, __QAIC_IN remote_arg *pra) __QAIC_REMOTE_ATTRIBUTE;
1074: * Closes a remote handle previously opened with remote_handle_open()
1079: * @param h [in] Remote handle to close, obtained from remote_handle_open()
1092:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle_close)(__QAIC_IN remote_handle h) __QAIC_REMOTE_ATTRIBUTE;
1093:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle64_close)(__QAIC_IN remote_handle64 h) __QAIC_REMOTE_ATTRIBUTE;
1125:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle64_control)(__QAIC_IN remote_handle64 h, __QAIC_IN uint32_t req, __QAIC_IN_LEN(datalen)  void* data, __QAIC_IN uint32_t datalen) __QAIC_REMOTE_ATTRIBUTE;
1157:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_session_control)(__QAIC_IN uint32_t req, __QAIC_IN_LEN(datalen) void *data, __QAIC_IN uint32_t datalen) __QAIC_REMOTE_ATTRIBUTE;
1166: * @param h [in] Remote handle obtained from remote_handle_open()
1172: *                  See fastrpc_async_descriptor_t for details
1193: * @note The async job status can be queried using fastrpc_async_get_status()
1196:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle_invoke_async)(__QAIC_IN remote_handle h, __QAIC_IN fastrpc_async_descriptor_t *desc, __QAIC_IN uint32_t dwScalars, __QAIC_IN remote_arg *pra) __QAIC_REMOTE_ATTRIBUTE;
1197:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_handle64_invoke_async)(__QAIC_IN remote_handle64 h, __QAIC_IN fastrpc_async_descriptor_t *desc, __QAIC_IN uint32_t dwScalars, __QAIC_IN remote_arg *pra) __QAIC_REMOTE_ATTRIBUTE;
1207: * @param jobid [in] Job ID returned by remote_handle_invoke_async() when submitting 
1228:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(fastrpc_async_get_status)(__QAIC_IN fastrpc_async_jobid jobid,__QAIC_IN int timeout_us,__QAIC_OUT int *result);
1238: * - Polling via fastrpc_async_get_status() (for FASTRPC_ASYNC_POLL jobs)
1240: * @param jobid [in] Job ID returned by remote_handle_invoke_async() when submitting
1252:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(fastrpc_release_async_job)(__QAIC_IN fastrpc_async_jobid jobid);
1277:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_mmap)(__QAIC_IN int fd, __QAIC_IN uint32_t flags, __QAIC_IN uint32_t vaddrin, __QAIC_IN int size, __QAIC_OUT uint32_t* vaddrout) __QAIC_REMOTE_ATTRIBUTE;
1283: * Unmaps memory previously mapped using remote_mmap() from the remote domain.
1286: * @param vaddrout [in] Remote virtual address returned by remote_mmap()
1287: * @param size [in] Size of buffer to unmap in bytes. Must match the size used in remote_mmap().
1305: * over domain selection compared to remote_mmap().
1351: * version of remote_mmap().
1366:__QAIC_REMOTE_EXPORT __QAIC_RETURN int __QAIC_REMOTE(remote_mmap64)(__QAIC_IN int fd, __QAIC_IN uint32_t flags, __QAIC_IN __QAIC_INT64PTR vaddrin, __QAIC_IN int64_t size, __QAIC_OUT __QAIC_INT64PTR *vaddrout) __QAIC_REMOTE_ATTRIBUTE;
1372: * Unmaps memory previously mapped using remote_mmap64() from the remote domain.
### no static libs in libfastrpc-dev
usr/lib/aarch64-linux-gnu/pkgconfig/sensing-hub.pc
usr/lib/aarch64-linux-gnu/pkgconfig/sensors-api.pc
usr/lib/aarch64-linux-gnu/pkgconfig/sensors-test-core.pc
```

### 6) Pre-install `/usr/share/hexagon-dsp` skels and installed packages (task 3)
```text
### FastCV related skels before install (read-only find under /usr/share/hexagon-dsp)
/usr/share/hexagon-dsp/apq8096/Qualcomm/db820c/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/adsp/libQnnLpaiIslandV79_v5.so -> 
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/adsp/libQnnLpaiV79_v5.so -> 
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/adsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/cdsp/example_image_runner.so -> 
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/eliza/Qualcomm/Eliza-MTP/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/adsp/libasc_dbg_channel_skel.so -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/adsp/libQnnLpaiIsland.so -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/adsp/libQnnLpai.so -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/adsp/libQnnSystem.so -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/cdsp/example_image_runner.so -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/glymur/Qualcomm/Glymur-CRD/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libasc_dbg_channel_skel.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libois_channel_factory_test_skel.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libois_channel_skel.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libQnnLpaiIsland.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libQnnLpaiSkel.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libQnnLpai.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libQnnSystem.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/adsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/cdsp/example_image_runner.so -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/hawi/Qualcomm/Hawi-MTP/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libasc_dbg_channel_skel.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libois_channel_factory_test_skel.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libois_channel_skel.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libQnnLpaiIsland.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libQnnLpaiSkel.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libQnnLpai.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libQnnSystem.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/adsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/cdsp/example_image_runner.so -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/kaanapali/Qualcomm/Kaanapali-MTP/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libasc_dbg_channel_skel.so -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libois_channel_factory_test_skel.so -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libois_channel_skel.so -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libQnnLpaiIsland.so -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libQnnLpaiSkel.so -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libQnnLpai.so -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libQnnSystem.so -> 
/usr/share/hexagon-dsp/maili/Qualcomm/Maili-MTP/dsp/adsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/adsp1/fastrpc_shell -> 
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/adsp1/fastrpc_shell_unsigned -> 
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/adsp/fastrpc_shell -> 
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/cdsp/example_image_runner.so -> 
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/cdsp/fastrpc_shell -> 
/usr/share/hexagon-dsp/nord/Qualcomm/SA8797P-Ride-Embedded/dsp/cdsp/fastrpc_shell_unsigned -> 
/usr/share/hexagon-dsp/qcm2290/Thundercomm/RB1/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/qcm2290/Thundercomm/RB1/dsp/adsp/fluence_nn_module_fvx.so.1 -> 
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1_intermediate.so -> 
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1.so -> 
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libvpp_svc_skel.so -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libvpp_aie.so -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libvpp_frc.so -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libvpp_mvp.so -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libvpp_nr.so -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libvpp_qbr.so -> 
/usr/share/hexagon-dsp/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp/libvpp_svc_skel.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/adsp/fluence_nn_module_fvx.so.1 -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libcvpdsp_2_1_intermediate.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libcvpdsp_2_1.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libdsp_streamer_add_constant.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libdsp_streamer_binning.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libdsp_streamer_vpt.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libnn_preproc_postproc.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libnn_preproc.so -> 
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libvpp_svc_skel.so -> 
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/qcs8300/Qualcomm/QCS8300-RIDE/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/qrb4210/Thundercomm/RB2/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/qrb4210/Thundercomm/RB2/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/qrb4210/Thundercomm/RB2/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp1/fastrpc_shell_4 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp1/fastrpc_shell_unsigned_4 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/gdsp0/fastrpc_shell_5 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/gdsp0/fastrpc_shell_unsigned_5 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/gdsp1/fastrpc_shell_6 -> 
/usr/share/hexagon-dsp/sa8775p/Qualcomm/SA8775P-RIDE/dsp/gdsp1/fastrpc_shell_unsigned_6 -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/libvpp_aie.so -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/libvpp_diagtools.so -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/libvpp_frc.so -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/libvpp_mvp.so -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/libvpp_nr.so -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/libvpp_qbr.so -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/cdsp/libvpp_svc_skel.so -> 
/usr/share/hexagon-dsp/sdm845/Thundercomm/db845c/dsp/sdsp/fastrpc_shell_2 -> 
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/shikra/Qualcomm/Shikra-CQS-EVK/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libdsp_streamer_add_constant.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libdsp_streamer_binning.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libdsp_streamer_skel.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libdsp_streamer_vpt.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libdsp_streamer_workloop.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libnn_preproc_postproc.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libnn_preproc.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libvpp_aie.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libvpp_frc.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libvpp_mcnr.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libvpp_mvp.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libvpp_nr.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libvpp_qbr.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/cdsp/libvpp_svc_skel.so -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/sdsp/fastrpc_shell_2 -> 
/usr/share/hexagon-dsp/sm8250/Thundercomm/RB5/dsp/sdsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/adsp/libois_channel_factory_test_skel.so -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/adsp/libois_channel_skel.so -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/adsp/libQnnLpaiIslandV79_v5.so -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/adsp/libQnnLpaiV79_v5.so -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/adsp/libsns_direct_channel_skel.so -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/cdsp/example_image_runner.so -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/sm8750/Qualcomm/SM8750-MTP/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/adsp/fastrpc_shell_0 -> 
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/cdsp/example_image_runner.so -> 
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/cdsp/fastrpc_shell_3 -> 
/usr/share/hexagon-dsp/x1e80100/Qualcomm/Hamoa-IoT-EVK/dsp/cdsp/fastrpc_shell_unsigned_3 -> 
### qcs6490 / qcm6490 dsp directory symlinks
d /usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp -> 
d /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp -> 
d /usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp -> 
d /usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp -> 
l /usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/adsp -> ../../../Thundercomm/RB3gen2/dsp/adsp
l /usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp -> ../../../Thundercomm/RB3gen2/dsp/cdsp
l /usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/cdsp -> ../../../../qcm6490/Thundercomm/RB3gen2/dsp/cdsp
### all _skel.so under qcs6490 and qcm6490
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_device_mode_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_direct_channel_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_dynamic_loader_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_remote_proc_state_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libstabilitydomain_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsysmondomain_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsysmonquery_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsysmon_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libbenchmark_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libhcp_rpc_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libloadalgo_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libstabilitydomain_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmondomain_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonhvxthrottle_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonquery_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmon_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libvpp_svc_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/adsp/libstabilitydomain_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/adsp/libsysmondomain_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/adsp/libsysmonquery_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/adsp/libsysmon_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libbenchmark_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libhcp_rpc_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libloadalgo_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libstabilitydomain_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libsysmondomain_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libsysmonhvxthrottle_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libsysmonquery_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libsysmon_skel.so
/usr/share/hexagon-dsp/qcs6490/radxa/dragon-q6a/dsp/cdsp/libvpp_svc_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsns_device_mode_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsns_direct_channel_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsns_dynamic_loader_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsns_remote_proc_state_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libstabilitydomain_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsysmondomain_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsysmonquery_skel.so
/usr/share/hexagon-dsp/qcs6490/Thundercomm/RubikPi3/dsp/adsp/libsysmon_skel.so
### installed relevant packages
ii  fastrpc-support                                     1.0.10-1qli1~bpo13+1                   arm64        Qualcomm FastRPC - support daemons and udev rules
ii  fastrpc-tests                                       1.0.10-1qli1~bpo13+1                   arm64        Qualcomm FastRPC - test programs
ii  hexagon-dsp-binaries                                0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries
ii  hexagon-dsp-binaries-arduino-imola                  0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Arduino Imola dsp adsp
ii  hexagon-dsp-binaries-arduino-monza                  0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Arduino Monza dsp adsp
ii  hexagon-dsp-binaries-qualcomm-db820c                0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm db820c
ii  hexagon-dsp-binaries-qualcomm-eliza-cqs-evk         0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Eliza-CQS-EVK dsp adsp
ii  hexagon-dsp-binaries-qualcomm-eliza-mtp             0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Eliza-MTP
ii  hexagon-dsp-binaries-qualcomm-glymur-crd            0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Glymur-CRD
ii  hexagon-dsp-binaries-qualcomm-hamoa-iot-evk         0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Hamoa-IoT-EVK
ii  hexagon-dsp-binaries-qualcomm-hawi-mtp              0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Hawi-MTP
ii  hexagon-dsp-binaries-qualcomm-iq8275-evk            0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm IQ8275-EVK dsp adsp
ii  hexagon-dsp-binaries-qualcomm-iq9075-evk            0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm IQ9075-EVK dsp adsp
ii  hexagon-dsp-binaries-qualcomm-kaanapali-mtp         0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Kaanapali-MTP
ii  hexagon-dsp-binaries-qualcomm-lemans-draco-evk      0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Lemans-Draco-EVK dsp adsp
ii  hexagon-dsp-binaries-qualcomm-mahua-crd             0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Mahua-CRD dsp adsp
ii  hexagon-dsp-binaries-qualcomm-maili-mtp             0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Maili-MTP
ii  hexagon-dsp-binaries-qualcomm-monaco-draco-evk      0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Monaco-Draco-EVK dsp adsp
ii  hexagon-dsp-binaries-qualcomm-purwa-iot-evk         0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Purwa-IoT-EVK dsp adsp
ii  hexagon-dsp-binaries-qualcomm-qcm6490-idp           0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm QCM6490-IDP dsp adsp
ii  hexagon-dsp-binaries-qualcomm-qcs615-ride           0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm QCS615-RIDE
ii  hexagon-dsp-binaries-qualcomm-qcs8300-ride          0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm QCS8300-RIDE dsp adsp
ii  hexagon-dsp-binaries-qualcomm-sa8775p-ride          0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm SA8775P-RIDE
ii  hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded 0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm SA8797P-Ride-Embedded
ii  hexagon-dsp-binaries-qualcomm-sdm845-hdk            0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm SDM845-HDK dsp adsp
ii  hexagon-dsp-binaries-qualcomm-shikra-cqm-evk        0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Shikra-CQM-EVK dsp cdsp
ii  hexagon-dsp-binaries-qualcomm-shikra-cqs-evk        0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Shikra-CQS-EVK
ii  hexagon-dsp-binaries-qualcomm-shikra-iqs-evk        0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm Shikra-IQS-EVK dsp cdsp
ii  hexagon-dsp-binaries-qualcomm-sm8750-mtp            0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Qualcomm SM8750-MTP
ii  hexagon-dsp-binaries-radxa-dragon-q6a               0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for radxa dragon-q6a
ii  hexagon-dsp-binaries-thundercomm-db845c             0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Thundercomm db845c
ii  hexagon-dsp-binaries-thundercomm-rb1                0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Thundercomm RB1
ii  hexagon-dsp-binaries-thundercomm-rb2                0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Thundercomm RB2
ii  hexagon-dsp-binaries-thundercomm-rb3gen2            0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Thundercomm RB3gen2
ii  hexagon-dsp-binaries-thundercomm-rb5                0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Thundercomm RB5
ii  hexagon-dsp-binaries-thundercomm-rubikpi3           0~20261019-1~bpo13+1                   all          Hexagon DSP binaries and libraries for Thundercomm RubikPi3
ii  hexagon-dsp-config-qualcomm-db410c                  0~20261019-1~bpo13+1                   all          Hexagon DSP configuration for Qualcomm db410c
ii  libfastrpc1                                         1.0.10-1qli1~bpo13+1                   arm64        Qualcomm FastRPC and library
```

### 7) Cleanup verification (board)
```text
ls /tmp/debprobe:
ls: cannot access '/tmp/debprobe': No such file or directory
ls /tmp:
total 20
drwxrwxrwt 14 root       root        380 Dec 23 18:48 .
drwxr-xr-x 18 root       root       4096 Apr 14  2026 ..
drwxrwxrwt  2 root       root         40 Dec 23 18:34 .font-unix
drwxrwxrwx  2 root       root        500 Dec 23 18:38 frdsp
drwxrwxrwt  2 root       root         80 Dec 23 18:34 .ICE-unix
srw-rw-rw-  1 root       root          0 Dec 23 18:34 property-vault.socket
drwxr-xr-x  3 root       video        60 Dec 23 18:34 socket
drwx------  3 root       root         60 Dec 23 18:34 systemd-private-addd42165c7a464190427030acd2568e-bluetooth.service-eASw82
drwx------  3 root       root         60 Dec 23 18:34 systemd-private-addd42165c7a464190427030acd2568e-geoclue.service-AevBBP
drwx------  3 root       root         60 Dec 23 18:34 systemd-private-addd42165c7a464190427030acd2568e-ModemManager.service-zaUpiD
drwx------  3 root       root         60 Dec 23 18:34 systemd-private-addd42165c7a464190427030acd2568e-polkit.service-SjV065
drwx------  3 root       root         60 Dec 23 18:34 systemd-private-addd42165c7a464190427030acd2568e-systemd-logind.service-r18zxk
drwx------  3 root       root         60 Dec 23 18:34 systemd-private-addd42165c7a464190427030acd2568e-upower.service-ITzI2k
-r--r--r--  1 p          p            11 Dec 23 18:34 .X0-lock
-r--r--r--  1 Debian-gdm Debian-gdm   11 Dec 23 18:34 .X1024-lock
-r--r--r--  1 Debian-gdm Debian-gdm   11 Dec 23 18:34 .X1025-lock
drwxrwxrwt  2 root       root        120 Dec 23 18:34 .X11-unix
-r--r--r--  1 p          p            11 Dec 23 18:34 .X1-lock
drwxrwxrwt  2 root       root         40 Dec 23 18:34 .XIM-unix
dpkg check:
(none of the probed candidate packages installed)
```

---

## 8) 2026-12-25 复查（worker4，未能重跑板端）

接手 task2 复查时 `ebaf82c6` 不在 adb 模式（处于 QDL/EDL），无法上板重新
`apt-get download` / `dpkg-deb -x`；未执行任何 flash、重启或安装操作，也未触碰
其它设备。以上第 1~7 节为 2026-12-23 在 `ebaf82c6` 上的原始实测记录，
结论维持不变。主机 `/tmp/task2probe` 与 `/tmp/debprobe` 均不存在。

```text
$ adb devices -l
List of devices attached

$ adb -s ebaf82c6 shell 'echo alive'
error: device 'ebaf82c6' not found (RC=1)

$ lsusb | grep -iE '05c6|quectel|qualcomm'
Bus 004 Device 093: ID 05c6:9008 Qualcomm, Inc. Gobi Wireless Modem (QDL mode)
```

待板子恢复 Debian adb 后可再复核 `/tmp` 下 `/tmp/debprobe` 是否已清理，以及
`dpkg -l libfastrpc-dev mesa-teflon-delegate sensinghub qcom-sensors-api` 均未安装。

