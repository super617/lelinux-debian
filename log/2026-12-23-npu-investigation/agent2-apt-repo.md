# 任务B：高通 apt 源与 SDK 已有资源调研报告

- 日期：2026-12-23
- 主机：`/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK`（只读调研，未改动 SDK 文件）
- 目标板：adb serial `ebaf82c6`（仅该设备，只读；未 `apt install`）
- 关联任务：NPU/QNN/SNPE/FastRPC 在 QCS6490 / Quectel Pi H1 的 Debian 支持情况调研

---

## 1. 本 SDK 仓库内命中的相关资源

### 1.1 grep 范围与命令

```bash
cd /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK
git grep -inE '\b(fastrpc|qnn|snpe|hexagon|npu|cdsp|ai-engine|ai_engine|adsprpc|cdsprpc)\b' \
  -- ':!boards/quectel-pi-h1/kmods' ':!boards/quectel-pi-h1/firmware' \
     ':!le2.1/kernel' ':!le2.1/meta-qcom' ':!third_party'
find . -maxdepth 4 \( -iname '*qairt*' -o -iname '*qnn*' -o -iname '*snpe*' \
  -o -iname '*hexagon*' -o -iname '*fastrpc*' \) -not -path './le2.1/kernel/*' -not -path './out/*'
grep -niE 'qnn|snpe|qairt|fastrpc|hexagon|npu|ai-engine' \
  le2.1/meta-qcom/dynamic-layers third_party/qcom-linux-skills ...
```

结论：仓库内**没有任何已实现的 QNN/SNPE/QAIRT NPU 用户态代码或产物**；只有 FastRPC/Hexagon DSP 相关的 Debian recipe、`meta-qcom` Yocto 配方和调研记录。`boards/quectel-pi-h1/` 内没有 QNN/SNPE/QAIRT/AI 固件、kmod、rootfs 文件或 board.env 配置。

### 1.2 命中文件与要点

| 路径 | 要点 |
|---|---|
| `debian/recipes/rootfs.yaml:241,245,323` | APT 偏好：`src:fastrpc:any`、`src:hexagon-dsp-binaries:any` 放 backports（Pin 900）；`src:fastrpc:any` 从 QLI 提权到 1000 |
| `debian/recipes/rootfs.yaml:483,487,515-521,531-545,737` | 默认安装 `fastrpc-support`、`hexagon-dsp-binaries`；QLI 开启时安装 `fastrpc-tests`（注释称来自 QLI overlay）；创建 `fastrpc` 组并把 `debian` 用户加入；`EXTRA_GROUPS="adm audio kvm render sudo video fastrpc docker"` |
| `debian/recipes/variant.yaml:279` | variant recipe 里额外列了 `qcom-fastcv-utils`（基础 rootfs 未装） |
| `debian/qcom-deb-images/debos-recipes/*.yaml` | 与 `debian/recipes/rootfs.yaml` 同一套内容（`rootfs.yaml`/`variant.yaml`/`rootfs-quectel-pi-h1.yaml`）；`variant.yaml:279` 含 `qcom-fastcv-utils`；`.github/known-failures/{trixie,forky}.yaml` 列有 `fastrpc_test_adsp`、`fastrpc_test_cdsp`、`fastrpc_test` known failure |
| `le2.1/meta-qcom/recipes-bsp/hexagon-dsp-binaries/hexagon-dsp-binaries_20260910.bb` + `.inc` | 源 `git://github.com/linux-msm/dsp-binaries;branch=trunk`；产出 per-board 包 `hexagon-dsp-binaries-qualcomm-qcm6490-idp`、`hexagon-dsp-binaries-thundercomm-rb3gen2`、`firmware-qcom-dsp` 等（对应 Debian backports 包名） |
| `le2.1/meta-qcom/recipes-support/fastrpc/fastrpc_1.0.7.bb` | 上游 `https://github.com/qualcomm/fastrpc` v1.0.7；装 `libadsprpc.so`、`libcdsprpc.so`、`libsdsp*`、`lib*_default_listener`、`adsprpcd/cdsprpcd/gdsprpcd/sdsprpcd` systemd 服务、`60-fastrpc.rules`、`sysusers.d/fastrpc.conf`、`fastrpc_test`/`dsp_check` |
| `le2.1/meta-qcom/recipes-support/hexagonrpc/hexagonrpc_git.bb` | `linux-msm/hexagonrpc` 0.3.2+；FastRPC 的替代实现，面向 sensors/CHRE（不是 QNN） |
| `le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb` | **QAIRT SDK 2.50.0.260828** 配方：`SRC_URI = https://softwarecenter.qualcomm.com/api/download/software/sdks/Qualcomm_AI_Runtime_Community/All/2.50.0.260828/v2.50.0.260828.zip`（约 2.2 GB，sha256 `a346ea0e...`）；装 QNN headers、平台 `.so`、`qnn-*` 工具、Hexagon unsigned skel 到 `/usr/share/qcom/<soc>/.../dsp/cdsp`；**QCS6490 对应 `qcm6490/Thundercomm/RB3gen2/dsp/cdsp` = hexagon-v68**；`patchelf` 把 `libcdsprpc.so` NEEDED 改为 `libcdsprpc.so.1`；`RDEPENDS fastrpc`；拆 `qairt-sdk-hexagon-v66/v68/v73/v75` |
| `le2.1/meta-qcom/dynamic-layers/ai/recipes-ml/onnxruntime-qnn/onnxruntime-qnn_2.4.0.bb` | ONNX Runtime QNN Execution Provider 插件；`DEPENDS` 含 `qairt-sdk`、onnxruntime；产出 `libonnxruntime_providers_qnn.so`；补丁适配 Debian 头文件路径/multiarch |
| `le2.1/meta-qcom/dynamic-layers/qcom-distro/recipes-ml/tflite/tensorflow-lite_%.bbappend` | 仅把 qcom distro 的 protobuf 依赖切到 `protobuf-camx`，无 NPU 内容 |
| `skills/known-issues/SKILL.md`、`skills/supported-chips/SKILL.md`、`skills/vendor-packaging/SKILL.md` | 未把 NPU/QNN/SNPE 列为支持项；支持表里只有 GPU build-only、Iris VPU verified；fastrpc/cdsp 仅出现在日志/构建证据和 package 依赖说明里 |
| `boards/quectel-pi-h1/` | 没有 QNN/SNPE/QAIRT/AI 固件、kmod、rootfs 文件或 board.env 配置；`firmware/` 只有 LT9611、QCA9377 固件 |
| `log/2026-12-17-display-arbitration/{exp1-build,kernel-build,panelfix-build}.txt` | 本 SDK 内核构建真实编译 `drivers/misc/fastrpc.ko` |
| `log/2026-12-17-flash-crashdump/serial-{1,2,3,4}.txt` | 板子启动日志：`remoteproc remoteproc2: Booting fw image qcom/qcs6490/cdsp.mbn`、`qcom,fastrpc ... compute-cb@N: Adding to iommu group`、`Started cdsprpcd.service - cDSP RPC daemon` |
| `log/2026-12-16-camx-qcs6490/README.txt` | 同类“Yocto 有 / Debian 没打包”的调研先例；记录 QLI Debian 包缺口、二进制可公开下载、Yocto 包名与 Debian 包名差异 |
| `docs/board/factory-baseline-before-install.txt` | 原厂 Yocto 1.7 基线：`cdsp = CDSP.HT.2.5.c3-00133-KODIAK-4`；Layer 列表含 `meta-tensorflow`；无 QNN/SNPE 安装记录 |
| `third_party/qcom-linux-skills/` | 只命中 `qcom-flash-qdl` 的 `pnputil` 和 `qcom-deb-build-image` 的 `fastrpc-test` overlay 描述；无 QNN/SNPE/NPU 内容 |

关键原始片段：

```yaml
# debian/recipes/rootfs.yaml
      - fastrpc-support
      - hexagon-dsp-binaries
...
  - action: apt
    description: Install fastrpc-tests from QLI overlay
    packages:
      # fastrpc-tests pulls in fastrpc-support
      - fastrpc-tests
...
      if getent group fastrpc >/dev/null 2>&1; then
          getent passwd debian >/dev/null 2>&1 && usermod -a -G fastrpc debian || true
      fi
```

```text
# le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb
SUMMARY = "Qualcomm AI Runtime SDK"
It integrates the components to enable efficient inference on CPU, GPU, and NPU/HTP accelerators
SRC_URI = "https://softwarecenter.qualcomm.com/api/download/software/sdks/Qualcomm_AI_Runtime_Community/All/${PV}/v${PV}.zip"
SRC_URI[sha256sum] = "a346ea0e2c8631b46d57261a4969994cd9cc34124a8355bbc7b08b2c8bd859a5"
cp -r ${S}/lib/hexagon-v68/unsigned/* ${D}${datadir}/qcom/qcm6490/Thundercomm/RB3gen2/dsp/cdsp
RDEPENDS:${PN} += "fastrpc"
```

```text
# le2.1/meta-qcom/dynamic-layers/ai/recipes-ml/onnxruntime-qnn/onnxruntime-qnn_2.4.0.bb
SUMMARY = "ONNX Runtime QNN Execution Provider Plugin"
-Donnxruntime_USE_QNN=ON
-Donnxruntime_QNN_HOME=${RECIPE_SYSROOT}/usr
FILES:${PN} += "${libdir}/libonnxruntime_providers_qnn.so"
```

---

## 2. 板子 `ebaf82c6` 只读 apt 调研

### 2.1 设备与源配置

```bash
adb devices -l
# List of devices attached
# ebaf82c6               device usb:4-2.2 transport_id:19

adb -s ebaf82c6 shell 'uname -a; cat /etc/os-release'
# Linux debian 7.2.0-qcom-next-20260826 #19quecpih1 SMP PREEMPT Wed Dec 23 03:48:36 UTC 2026 aarch64 GNU/Linux
# PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
# VERSION_ID="13"
# DEBIAN_VERSION_FULL="13.8"
# uid=0(root)
```

板上启用源：

```text
# /etc/apt/sources.list.d/*.sources
Debian archive: http://deb.debian.org/debian/ suites: trixie, trixie-updates, trixie-security
Debian backports: http://deb.debian.org/debian suites: trixie-backports
Qualcomm Linux repository:
  URIs: https://deb.debusine.qualcomm.com/qualcomm/qli
  Suites: trixie
  Components: main contrib non-free-firmware non-free
```

QLI `Release` 元数据（来自 `/var/lib/apt/lists/deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_InRelease`）：

```text
Origin: Qualcomm
Label: qli
Suite: trixie
Codename: trixie
Components: main contrib non-free non-free-firmware
```

板上缓存列表（2026-12-17~23 拉取）：

```text
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_main_binary-arm64_Packages   720712  Dec 21 23:48
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_main_binary-all_Packages      16885  Dec 21 20:53
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_contrib_binary-arm64_Packages 23990  Dec  8 23:41
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_contrib_binary-all_Packages    3352  Dec 23 17:03
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_non-free_binary-arm64_Packages 46861 Dec 17 00:06
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_non-free_binary-all_Packages    6974 Dec 17 00:06
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_non-free-firmware_binary-arm64_Packages 1222 Dec 3 00:32
deb.debusine.qualcomm.com_qualcomm_qli_dists_trixie_non-free-firmware_binary-all_Packages   1996 Sep 22 19:49
```

板上 `adb shell` 测试 `curl`/`wget`：

```text
adb -s ebaf82c6 shell 'command -v curl wget'
# (无输出; timeout: failed to run command 'curl': No such file or directory)
```

主机侧尝试直接抓 QLI Packages 索引：

```bash
curl -sSI https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/main/binary-arm64/Packages.gz
# HTTP/2 404
curl -sS https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/
# 返回 debusine web HTML 页面，不是静态 Packages 目录
```

因此包清单以板上 `/var/lib/apt/lists/` 缓存为准（共 **692 个唯一二进制包名**）：

```bash
adb -s ebaf82c6 shell 'for f in /var/lib/apt/lists/*deb.debusine*Packages*; do cat "$f"; done' > /tmp/qli_all.txt
awk '/^Package: /{print $2}' /tmp/qli_all.txt | sort -u > /tmp/qli_pkgs.txt
wc -l /tmp/qli_all.txt /tmp/qli_pkgs.txt
# 16119 /tmp/qli_all.txt
#   692 /tmp/qli_pkgs.txt
```

### 2.2 板上已安装的关键包（`dpkg -l | grep -iE "fastrpc|hexagon|qcom|qnn|snpe|npu|cdsp|adsprpc|dsp"`）

```text
ii  fastrpc-support                                     1.0.10-1qli1~bpo13+1                   arm64  Qualcomm FastRPC - support daemons and udev rules
ii  fastrpc-tests                                       1.0.10-1qli1~bpo13+1                   arm64  Qualcomm FastRPC - test programs
ii  libfastrpc1                                         1.0.10-1qli1~bpo13+1                   arm64  Qualcomm FastRPC and library
ii  firmware-qcom-dsp                                   0~20261019-1~bpo13+1                   all    Binary firmware for DSP on Qualcomm SoCs
ii  firmware-qcom-soc                                   20261019-1~bpo13+1                     all    Binary firmware for Qualcomm SoCs
ii  hexagon-dsp-binaries                               0~20261019-1~bpo13+1                   all    Hexagon DSP binaries and libraries
ii  hexagon-dsp-binaries-qualcomm-qcm6490-idp           0~20261019-1~bpo13+1                   all    Hexagon DSP binaries and libraries for Qualcomm QCM6490-IDP
ii  hexagon-dsp-binaries-thundercomm-rb3gen2            0~20261019-1~bpo13+1                   all    Hexagon DSP binaries and libraries for Thundercomm RB3gen2
...（另装了 ~35 个其它板级 hexagon-dsp-binaries-* 包，因装了元包）
ii  camx-modules-7.2.0-qcom-next-20260826               1.0.6                                  arm64  Qualcomm 2.1 camera_qcm6490 driver 1.0.6
ii  camx-1.7-middleware                                  1.7.0
ii  camx-1.7-runtime                                     1.7.0
ii  camx-v4l2-bridge                                     1.0
ii  userspace-resource-manager                          0.5.1-0qli1~bpo13+1                    arm64  System Resource Provisioning Framework
ii  userspace-resource-manager-extensions               0.5.1-0qli1~bpo13+1                    arm64  System Resource Provisioning Framework - extensions
ii  mesa-vulkan-drivers                                  26.1.6-1~bpo13+1
ii  mesa-opencl-icd:arm64                                26.1.6-1~bpo13+1
ii  libgl1-mesa-dri:arm64                                26.1.6-1~bpo13+1
```

### 2.3 关键包版本与来源（`apt-cache policy` / `apt-cache show` / `apt-cache madison` 原始输出）

```text
===== fastrpc-support =====
fastrpc-support:
  Installed: 1.0.10-1qli1~bpo13+1
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
 *** 1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
        100 /var/lib/dpkg/status
     1.0.10-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
Package: fastrpc-support
Version: 1.0.10-1qli1~bpo13+1
Architecture: arm64
Depends: acl, libfastrpc1 (= 1.0.10-1qli1~bpo13+1), systemd | systemd-standalone-sysusers | systemd-sysusers, libc6 (>= 2.34), libyaml-0-2
Description: Qualcomm FastRPC - support daemons and udev rules
Homepage: https://github.com/qualcomm/fastrpc
Section: misc
Filename: pool/contrib/f/fastrpc/fastrpc-support_1.0.10-1qli1~bpo13+1_arm64.deb

===== fastrpc-tests =====
fastrpc-tests:
  Installed: 1.0.10-1qli1~bpo13+1
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
 *** 1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
        100 /var/lib/dpkg/status
Depends: fastrpc-support, libc6 (>= 2.34), libfastrpc1 (>= 1.0.10)
Description: Qualcomm FastRPC - test programs
Filename: pool/contrib/f/fastrpc/fastrpc-tests_1.0.10-1qli1~bpo13+1_arm64.deb

===== libfastrpc1 =====
libfastrpc1:
  Installed: 1.0.10-1qli1~bpo13+1
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
 *** 1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
        100 /var/lib/dpkg/status
Depends: libbsd0 (>= 0.0), libc6 (>= 2.38), libyaml-0-2
Description: Qualcomm FastRPC and library
Filename: pool/contrib/f/fastrpc/libfastrpc1_1.0.10-1qli1~bpo13+1_arm64.deb

===== libfastrpc-dev =====
libfastrpc-dev:
  Installed: (none)
  Candidate: 1.0.10-1qli1~bpo13+1
  Version table:
     1.0.10-1qli1~bpo13+1 1000
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
     1.0.10-1~bpo13+1 900
        100 http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
Depends: libfastrpc1 (= 1.0.10-1qli1~bpo13+1)
Description: Qualcomm FastRPC - development files

===== hexagon-dsp-binaries =====
hexagon-dsp-binaries:
  Installed: 0~20261019-1~bpo13+1
  Candidate: 0~20261124-1~bpo13+1
  Version table:
     0~20261124-1~bpo13+1 900
        500 http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
 *** 0~20261019-1~bpo13+1 100
        100 /var/lib/dpkg/status
Section: non-free-firmware/libs
Filename: pool/non-free-firmware/h/hexagon-dsp-binaries/hexagon-dsp-binaries_0~20261124-1~bpo13+1_all.deb

===== hexagon-dsp-binaries-qualcomm-qcm6490-idp =====
hexagon-dsp-binaries-qualcomm-qcm6490-idp:
  Installed: 0~20261019-1~bpo13+1
  Candidate: 0~20261124-1~bpo13+1
  Version table:
     0~20261124-1~bpo13+1 900
        500 http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
 *** 0~20261019-1~bpo13+1 100
        100 /var/lib/dpkg/status
Package: hexagon-dsp-binaries-qualcomm-qcm6490-idp
Depends: hexagon-dsp-binaries-thundercomm-rb3gen2 (= 0~20261124-1~bpo13+1), firmware-qcom-dsp (= 0~20261124-1~bpo13+1)
Section: non-free-firmware/libs
Filename: pool/non-free-firmware/h/hexagon-dsp-binaries/hexagon-dsp-binaries-qualcomm-qcm6490-idp_0~20261124-1~bpo13+1_all.deb

===== firmware-qcom-dsp =====
firmware-qcom-dsp:
  Installed: 0~20261019-1~bpo13+1
  Candidate: 0~20261124-1~bpo13+1
  Version table:
     0~20261124-1~bpo13+1 900
        500 http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
 *** 0~20261019-1~bpo13+1 100
        100 /var/lib/dpkg/status
Description: Binary firmware for DSP on Qualcomm SoCs
Homepage: https://github.com/linux-msm/hexagon-dsp-binaries/
Section: non-free-firmware/libs

===== hexagonrpcd =====
hexagonrpcd:
  Installed: (none)
  Candidate: 0.3.2-2
  Version table:
     0.3.2-2 500
        500 http://deb.debian.org/debian trixie/main arm64 Packages
Homepage: https://github.com/linux-msm/hexagonrpc
Section: otherosfs

===== libhexagonrpc0.3 =====
libhexagonrpc0.3:
  Installed: (none)
  Candidate: 0.3.2-2
  Version table:
     0.3.2-2 500
        500 http://deb.debian.org/debian trixie/main arm64 Packages
```

`apt-cache depends hexagon-dsp-binaries-qualcomm-qcm6490-idp`：

```text
hexagon-dsp-binaries-qualcomm-qcm6490-idp
  Depends: hexagon-dsp-binaries-thundercomm-rb3gen2
  Depends: firmware-qcom-dsp
```

`apt-cache madison` 摘要：

```text
fastrpc-support | 1.0.10-1qli1~bpo13+1 | https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
fastrpc-support | 1.0.10-1~bpo13+1   | http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
fastrpc-tests   | 1.0.10-1qli1~bpo13+1 | https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
libfastrpc1     | 1.0.10-1qli1~bpo13+1 | https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
libfastrpc1     | 1.0.10-1~bpo13+1   | http://deb.debian.org/debian trixie-backports/contrib arm64 Packages
libfastrpc-dev  | 1.0.10-1qli1~bpo13+1 | https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages
hexagon-dsp-binaries | 0~20261124-1~bpo13+1 | http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
hexagon-dsp-binaries-qualcomm-qcm6490-idp | 0~20261124-1~bpo13+1 | http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
firmware-qcom-dsp | 0~20261124-1~bpo13+1 | http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
firmware-qcom-soc | 20261019-1~bpo13+1 | http://deb.debian.org/debian trixie-backports/non-free-firmware arm64 Packages
firmware-qcom-soc | 20250410-2          | http://deb.debian.org/debian trixie/non-free-firmware arm64 Packages
```

板上 `/etc/apt/preferences.d/`：

```text
debian-backports.pref: src:fastrpc:any src:hexagon-dsp-binaries:any 等 -> Pin 900
local-kernel.pref: linux-image-* linux-headers-* linux-libc-dev -> Pin -1 (o=Qualcomm)
qli.pref:
  Package: src:alsa-ucm-conf:any src:fastrpc:any
  Pin: release o=Qualcomm,l=qli
  Pin-Priority: 1000
```

### 2.4 包内容与用途（板上 `dpkg -L` 原始片段）

`fastrpc-support`：

```text
/usr/bin/fastrpc-healthcheck
/usr/lib/systemd/system/adsprpcd.service
/usr/lib/systemd/system/adsprpcd@.service
/usr/lib/systemd/system/adsprpcd_audiopd.service
/usr/lib/systemd/system/cdsprpcd.service
/usr/lib/systemd/system/cdsprpcd@.service
/usr/lib/systemd/system/gdsp0rpcd.service
/usr/lib/systemd/system/sdsp1rpcd.service
/usr/lib/sysusers.d/fastrpc.conf
/usr/lib/udev/rules.d/59-fastrpc-remoteproc.rules
/usr/lib/udev/rules.d/60-fastrpc.rules
/usr/sbin/adsprpcd
/usr/sbin/cdsprpcd
/usr/sbin/gdsprpcd
/usr/sbin/sdsprpcd
```

`libfastrpc1`：

```text
/usr/lib/aarch64-linux-gnu/libadsp_default_listener.so.1.0.0
/usr/lib/aarch64-linux-gnu/libadsprpc.so.1.0.0
/usr/lib/aarch64-linux-gnu/libcdsp_default_listener.so.1.0.0
/usr/lib/aarch64-linux-gnu/libcdsprpc.so.1.0.0
/usr/lib/aarch64-linux-gnu/libsdsp_default_listener.so.1.0.0
/usr/lib/aarch64-linux-gnu/libsdsprpc.so.1.0.0
/usr/lib/aarch64-linux-gnu/libadsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libadsprpc.so.1
/usr/lib/aarch64-linux-gnu/libcdsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libcdsprpc.so.1
/usr/lib/aarch64-linux-gnu/libsdsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libsdsprpc.so.1
```

`fastrpc-tests`：

```text
/usr/bin/fastrpc_test
/usr/lib/aarch64-linux-gnu/fastrpc_test/libcalculator.so
/usr/lib/aarch64-linux-gnu/fastrpc_test/libhap_example.so
/usr/lib/aarch64-linux-gnu/fastrpc_test/libmultithreading.so
```

`hexagon-dsp-binaries-qualcomm-qcm6490-idp`：

```text
/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml
/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/adsp
/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp
```

`hexagon-dsp-binaries-thundercomm-rb3gen2`（节选）：

```text
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/CFCM.so.1
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/SAPlusCmnModule.so.1
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/fastrpc_shell_0
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_device_mode_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_direct_channel_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_dynamic_loader_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsns_remote_proc_state_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libstabilitydomain_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/libsysmon*.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/sbc_*_module.so.1
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/adsp/smecns_v2_module_fvxiii.so.1
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/example_image.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_3
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libbenchmark_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++.so.1
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++abi.so.1
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1_intermediate.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libhcp_rpc_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libloadalgo_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libstabilitydomain_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmon*.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libvpp_svc_skel.so
/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/ubwcdma_dynlib.so
```

板上 `/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp/` 实际 `ls -la`：

```text
example_image.so
fastrpc_shell_3
fastrpc_shell_unsigned_3
libbenchmark_skel.so
libc++abi.so.1
libc++.so.1
libcvpdsp_2_1.so
libcvpdsp_2_1_intermediate.so
libhcp_rpc_skel.so
libloadalgo_skel.so
libstabilitydomain_skel.so
libsysmondomain_skel.so
libsysmonhvxthrottle_skel.so
libsysmonquery_skel.so
libsysmon_skel.so
libvpp_svc_skel.so
ubwcdma_dynlib.so
```

**没有** `libQnnHtp.so` / `libQnnHtpV68Skel.so` / `libQnnSystem.so` 等 QNN 库。

`firmware-qcom-dsp` 中 QCS6490/QCM6490 相关文件：

```text
/usr/lib/firmware/qcom/qcm6490/adsp.mbn
/usr/lib/firmware/qcom/qcm6490/battmgr.jsn
/usr/lib/firmware/qcom/qcm6490/cdsp.mbn
/usr/lib/firmware/qcom/qcs6490/Thundercomm/RubikPi3/adsp.mbn
/usr/lib/firmware/qcom/qcs6490/radxa/dragon-q6a/adsp.mbn
/usr/lib/firmware/qcom/qcs6490/radxa/dragon-q6a/cdsp.mbn
```

板上固件目录：

```text
$ ls /lib/firmware/qcom/qcm6490
a660_zap.mbn  adsp.mbn  adspr.jsn  adsps.jsn  adspua.jsn  battmgr.jsn
cdsp.mbn  cdspr.jsn  ipa_fws.mbn  QCM6490-IDP-tplg.bin  Quectel-Pi-H1-tplg.bin  qupv3fw.elf  wpss.mbn

$ ls /lib/firmware/qcom/qcs6490
a660_zap.mbn -> ../qcm6490/a660_zap.mbn
adsp.mbn     -> ../qcm6490/adsp.mbn
adspr.jsn    -> ../qcm6490/adspr.jsn
adsps.jsn    -> ../qcm6490/adsps.jsn
adspua.jsn   -> ../qcm6490/adspua.jsn
battmgr.jsn  -> ../qcm6490/battmgr.jsn
cdsp.mbn     -> ../qcm6490/cdsp.mbn
cdspr.jsn    -> ../qcm6490/cdspr.jsn
qupv3fw.elf  -> ../qcm6490/qupv3fw.elf
wpss.mbn     -> ../../ath11k/WCN6750/hw1.0/qcm6490/wpss.mbn
```

### 2.5 QNN/SNPE/QAIRT 检索：apt 中不存在

```bash
adb -s ebaf82c6 shell '
apt-cache search fastrpc
apt-cache search hexagon
apt-cache search qnn
apt-cache search snpe
apt-cache search qairt
apt-cache search qualcomm-ai
apt-cache pkgnames | grep -iE "qnn|snpe|qairt|npu|ai[-_]?engine|qualcomm.*(ai|npu|dsp|hexagon)"
'
```

实际输出：
- `apt-cache search fastrpc` → 只列出 `fastrpc-support`、`fastrpc-tests`、`libfastrpc1`、`libfastrpc-dev`（+ dbgsym）
- `apt-cache search hexagon` → `hexagon-dsp-binaries*`、`hexagonrpcd`、`libhexagonrpc0.3`、`libhexagonrpc-dev`
- `apt-cache search qnn` → 空
- `apt-cache search snpe` → 空
- `apt-cache search qairt` → 空
- `apt-cache search qualcomm-ai` → 空
- `apt-cache pkgnames` 过滤后无 `qnn`/`snpe`/`qairt`/`npu-llm`/`onnxruntime-qnn`
- 对 QLI 692 个包名过滤同样无 QNN/SNPE/QAIRT 包

QLI 仓库中完整非内核/非模块包名列表（692 个中过滤掉 `linux-*`、`*-modules-*`、`audioreach-modules`、`camx-modules`、`iris-vpu-modules`、`kgsl-modules` 后的全部）：

```text
adb
adbd
adb-dbgsym
adbd-dbgsym
adreno-common
adreno-egl1
adreno-gles1
adreno-gles2
adreno-opencl-dev
adreno-opencl-icd
adreno-vulkan-icd
alsa-ucm-conf
android-libbacktrace ... android-platform-system-core-headers
android-sdk-libsparse-utils
audioreach-calibration-data
audioreach-conf
audioreach-dkms
audioreach-graphmgr-utils
audioreach-kvh2xml-dev
audioreach-linux-dev
audioreach-pal
audioreach-pal-plugins
audioreach-pal-tests
audioreach-pipewire-plugin
audioreach-spf-dev
audioreach-vui-intf-dev
camx-dkms
camx-firmware-glymur
camx-firmware-hamoa
camx-glymur
camx-hamoa
camx-linux-dev
camx-nhx
camx-server-runtime-all
debusine-infra-test
equivs-dummy
etc1tool
fastboot
fastrpc-support
fastrpc-support-dbgsym
fastrpc-tests
fastrpc-tests-dbgsym
hprof-conv
iris-vpu-dkms
kgsl-dkms
libagm1 / libagm-dev / libagm-*plugins
libaudioreach-acdb1 / acdb-dev / ats1 / ats-dev / gpr1 / gpr-dev / gsl1 / gsl-dev / osal1 / osal-dev / pal1 / pal2 / pal-dev / util1 / util-dev
libaudioroute1 / libaudioroute-dev
libcamx-dev
libcamx-glymur1 / libcamx-glymur-dev
libcamx-hamoa1 / libcamx-hamoa-dev
libckqteec0
libdiag1 / libdiag-dev
libegl1-mesa-dev
libegl-mesa0
libfastcvopt1
libfastcvopt-dev
libfastrpc1
libfastrpc1-dbgsym
libfastrpc-dev
libgbm1 / libgbm-dev / libgbm-msm1 / libgbm-msm-dev
libgl1-mesa-dev / libgl1-mesa-dri / libgles2-mesa-dev / libglx-mesa0
libminkadaptor1 / libminkadaptor-dev
libminkteec1 / libminkteec-dev
libqcci1
libqcomtee0 / libqcomtee-dev
libqcsi1
libqencdec1
libqimsdk-smartvenc1 / libqimsdk-smartvenc-dev
libqmi-common1 / libqmi-framework-dev
libqmmf-common1 / libqmmf-dev / libqmmf-recorder-client1 / libqmmf-server-lib1
libsensinghub1
libsensinghub1-dbgsym
libsensinghub-dev
libsndparse1 / libsndparse-dev
libtinyalsa2 / libtinyalsa-dev
libtinycompress0 / libtinycompress-dev
liburm1 / liburm-dev
mesa-common-dev / mesa-drm-shim / mesa-libgallium / mesa-opencl-icd / mesa-teflon-delegate / mesa-va-drivers / mesa-vdpau-drivers / mesa-vulkan-drivers
mink-idl-compiler
minkipc-qteesupplicant
minkipc-tests
minkipc-tools
mink-optee-client-dev
mkbootimg
qcom-camera-server
qcom-diag
qcom-diag-router
qcom-fastcv-binaries
qcom-fastcv-utils
qcom-sensors-api
qcom-sensors-api-dev
qcom-sensors-core
qcom-sensors-core-dev
qcom-sensors-registry
qcom-sensors-services
qcom-sensors-test-apps
qcom-sensors-test-core
qcom-sensors-test-core-dev
qcomtee-tests
qmi-framework-utils
qtee-tas
qti-camera-server
sensinghub
sensinghub-sensors-daemon
sensinghub-session-client
tinyalsa / tinyalsa-tests / tinycompress
userspace-resource-manager
userspace-resource-manager-dbgsym
userspace-resource-manager-extensions
userspace-resource-manager-extensions-dbgsym
userspace-resource-manager-tests
```

### 2.6 QLI 中 AI/DSP 相邻但未安装的包（`apt-cache show` 原始元数据）

```text
===== qcom-fastcv-binaries =====
Package: qcom-fastcv-binaries
Version: 1.8.12-0qli1~bpo13+1
Architecture: all
Description: Qualcomm FastCV - DSP binaries
Homepage: https://www.qualcomm.com/developer/software/qualcomm-fastcv-sdk
Section: libs
Filename: pool/non-free/q/qcom-fastcv-binaries/qcom-fastcv-binaries_1.8.12-0qli1~bpo13+1_all.deb
Size: 3885120
Installed-Size: 28635
-> 500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free all Packages

===== qcom-fastcv-utils =====
Package: qcom-fastcv-utils
Version: 1.8.12-0qli1~bpo13+1
Architecture: arm64
Depends: libc6 (>= 2.34), libfastcvopt1 (= 1.8.12-0qli1~bpo13+1)
Description: Qualcomm FastCV - utilities
Filename: pool/non-free/q/qcom-fastcv-binaries/qcom-fastcv-utils_1.8.12-0qli1~bpo13+1_arm64.deb

===== libfastcvopt1 =====
Package: libfastcvopt1
Version: 1.8.12-0qli1~bpo13+1
Architecture: arm64
Depends: libc6 (>= 2.38), libfastrpc1 (>= 1.0.9), libglib2.0-0t64 (>= 2.32.0)
Description: Qualcomm FastCV - shared libraries
Filename: pool/non-free/q/qcom-fastcv-binaries/libfastcvopt1_1.8.12-0qli1~bpo13+1_arm64.deb

===== libfastcvopt-dev =====
Version: 1.8.12-0qli1~bpo13+1
Architecture: arm64
Depends: libfastcvopt1 (= 1.8.12-0qli1~bpo13+1)
Description: Qualcomm FastCV - development files

===== qcom-sensors-api =====
Package: qcom-sensors-api
Version: 2.1.1-0qli1~bpo13+1
Architecture: arm64
Depends: libc6 (>= 2.17), libfastrpc1 (>= 1.0.7), libgcc-s1 (>= 3.0), libprotobuf32t64 (>= 3.21.12), libsensinghub1 (>= 2.3.2), libstdc++6 (>= 14)
Description: Qualcomm Sensors API (runtime libraries)
Filename: pool/non-free/q/qcom-sensors/qcom-sensors-api_2.1.1-0qli1~bpo13+1_arm64.deb

===== qcom-sensors-core / qcom-sensors-services =====
qcom-sensors-core: 2.1.1-0qli1~bpo13+1 -> transitional -> libsensinghub1 (>= 2.3.2-0qli1~bpo13+1)
qcom-sensors-services: 2.1.1-0qli1~bpo13+1 -> transitional -> sensinghub-sensors-daemon (>= 2.3.2-0qli1~bpo13+1)

===== sensinghub =====
Package: sensinghub
Version: 2.3.4-0qli1~bpo13+1
Architecture: arm64
Depends: sensinghub-sensors-daemon (= 2.3.4-0qli1~bpo13+1), sensinghub-session-client (= 2.3.4-0qli1~bpo13+1)
Description: Qualcomm Sensing Hub (metapackage)
Filename: pool/contrib/q/qcom-sensing-hub/sensinghub_2.3.4-0qli1~bpo13+1_arm64.deb
-> 500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/contrib arm64 Packages

===== libsensinghub1 =====
Package: libsensinghub1
Version: 2.3.4-0qli1~bpo13+1
Architecture: arm64
Depends: libc6 (>= 2.38), libgcc-s1 (>= 3.0), libprotobuf32t64 (>= 3.21.12), libqcci1 (>= 0.1.4), libqencdec1 (>= 0.1.4), libqmi-common1 (>= 0.1.4), libstdc++6 (>= 14)
Description: Qualcomm Sensing Hub (runtime libraries)
Filename: pool/contrib/q/qcom-sensing-hub/libsensinghub1_2.3.4-0qli1~bpo13+1_arm64.deb

===== userspace-resource-manager =====
Package: userspace-resource-manager
Version: 0.5.1-0qli1~bpo13+1
Architecture: arm64
Depends: liburm1 (= 0.5.1-0qli1~bpo13+1), libc6 (>= 2.38), libgcc-s1 (>= 3.0), libstdc++6 (>= 13.1)
Recommends: userspace-resource-manager-extensions
Description: System Resource Provisioning Framework
 Userspace Resource Manager is a lightweight framework to dynamically provison
 of system resources like CPU, memory, Gpu, I/O, etc. It leverages kernel
 interfaces like procfs, sysfs and cgroups to infleunce the resource usage to
 ensure power and performance of applications.
Homepage: https://github.com/qualcomm/userspace-resource-manager
-> Installed: 0.5.1-0qli1~bpo13+1, 500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/main arm64 Packages

===== mesa-teflon-delegate =====
Package: mesa-teflon-delegate
Version: 26.1.6-1~bpo13+1qli1
Architecture: arm64
Depends: libc6 (>= 2.38), libdrm2 (>= 2.4.124-1), libexpat1 (>= 2.0.1), libzstd1 (>= 1.5.5), zlib1g (>= 1:1.1.4)
Description: Mesa TensorFlow Lite external delegate
 TensorFlow Lite delegate which can make use of NPUs to accelerate ML
 inference. It is implemented in the form of a external delegate, a shared
 library which the TensorFlow Lite runtime can load at startup.
-> 500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/main arm64 Packages
-> 900 http://deb.debian.org/debian trixie-backports/main arm64 Packages (26.1.6-1~bpo13+1)

===== qcom-va-driver =====
Package: qcom-va-driver
Version: 1.1.0-1~bpo13+1
Architecture: arm64
Description: VA-API driver for Qualcomm Iris V4L2 devices
Homepage: https://github.com/radxa-pkg/qcom-va-driver
-> 100 http://deb.debian.org/debian trixie-backports/main arm64 Packages
```

`qcom-fastcv-binaries` / `libfastcvopt1` / `qcom-fastcv-utils` 内容检查（只读下载到 `/tmp/debprobe`，用 `dpkg-deb -c` 查看后删除，**未安装**）：

```bash
adb -s ebaf82c6 shell 'cd /tmp && mkdir -p debprobe && cd debprobe && \
  apt-get download qcom-fastcv-binaries qcom-fastcv-utils libfastcvopt1; \
  for f in *.deb; do echo "=== $f ==="; dpkg-deb -c "$f" | head -60; done; rm -rf /tmp/debprobe'
```

原始输出要点：
- `qcom-fastcv-binaries` 内包含多 SoC 的 `/usr/share/hexagon-dsp/.../dsp/cdsp/`：
  - `qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so` (33760)
  - `qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so` (1391044)
  - `qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so` (951956)
  - 以及 eliza/glymur/hawi/kaanapali/nord/qcs615 等目录
- `libfastcvopt1`：
  - `/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1.8.0`
  - `/usr/lib/aarch64-linux-gnu/libfastcvopt.so.1.8.0`
- `qcom-fastcv-utils`：
  - `/usr/bin/fastcv_simple_test64`

`mesa-teflon-delegate` 是通用 Mesa TFLite delegate，**未在 QCS6490/HTP 上验证**。

### 2.7 板上运行时与设备状态（只读）

```text
$ adb -s ebaf82c6 shell 'ls -l /dev/fastrpc-*'
crw-r----- 1 root fastrpc 10, 264 Apr 14  2026 /dev/fastrpc-adsp
crw-r----- 1 root fastrpc 10, 263 Apr 14  2026 /dev/fastrpc-cdsp
crw------- 1 root root    10, 262 Apr 14  2026 /dev/fastrpc-cdsp-secure

$ adb -s ebaf82c6 shell 'lsmod | grep -iE "fastrpc|cdsp|qcom_q6v5|remoteproc"'
fastrpc                45056  0
qcom_q6v5_pas          45056  0
qcom_pil_info          16384  1 qcom_q6v5_pas
qcom_q6v5              20480  1 qcom_q6v5_pas
qcom_sysmon            20480  2 qcom_q6v5_pas,qcom_q6v5
qcom_common            16384  1 qcom_q6v5_pas
mdt_loader             12288  3 qcom_iris,msm,qcom_q6v5_pas

$ adb -s ebaf82c6 shell 'systemctl list-units --all | grep -iE "fastrpc|adsprpc|cdsprpc|hexagon|dsp"'
adsprpcd.service          loaded active running  aDSP RPC daemon
adsprpcd_audiopd.service  loaded active running  audiopd aDSP RPC daemon
cdsprpcd.service          loaded active running  cDSP RPC daemon

$ adb -s ebaf82c6 shell 'modinfo fastrpc'
filename:       /lib/modules/7.2.0-qcom-next-20260826/kernel/drivers/misc/fastrpc.ko
description:    Qualcomm FastRPC
name:           fastrpc
vermagic:       7.2.0-qcom-next-20260826 SMP preempt mod_unload aarch64

$ adb -s ebaf82c6 shell 'dmesg | grep -iE "fastrpc|cdsp" | head -25'
[ 1439.942977] qcom,fastrpc-cb a300000.remoteproc:glink-edge:fastrpc:compute-cb@2: unmmap pt 0x2ff000000 ERROR
[ 1448.762427] qcom,fastrpc-cb a300000.remoteproc:glink-edge:fastrpc:compute-cb@2: unmmap pt 0x2ff000000 ERROR
```

`fastrpc_test` 帮助输出（确认默认 V68）：

```text
$ adb -s ebaf82c6 shell 'timeout 10 fastrpc_test -h'
Usage:
    fastrpc_test [-d domain] [-U unsigned_PD] [-t target] [-a arch_version]
-d domain: 3: CDSP, ...
-U unsigned_PD: 0: signed, 1: unsigned; Default: 1
-t target: android or linux; Default: linux
-a arch_version: v68 or v75; Default: v68
```

`fastrpc-healthcheck`（板上实际运行，只读）：

```text
$ adb -s ebaf82c6 shell 'fastrpc-healthcheck'
DSP firmware path : /lib/firmware/
DSP build ID      : N/A
DSP dynamic libs path : N/A

DMA-BUF Heap Support:
System heap -> available

DSP Summary:
DSP      State      SignedPD  UnsignedPD* FastRPC Support
---------------------------------------------------------------------------------
ADSP     Online     No        No          No (Missing DSP modules)
CDSP     Online     No        No          No (Missing DSP modules)

* If Unsigned PD not supported, needs signing to run
```

（注：`fastrpc.ko` 已加载、`/dev/fastrpc-*` 存在、`cdsprpcd` 运行中，但 healthcheck 报 `No (Missing DSP modules)`，原因**未验证**。主机 `strings /tmp/fastrpc-healthcheck` 显示其检查 `/dev/fastrpc-adsp`、`/dev/fastrpc-cdsp`、`/usr/share/hexagon-dsp`、`/usr/lib/dsp`、`/usr/lib/rfsa/adsp`、`fastrpc_shell_*`、`libcdsprpc.so.1` 等；可能是检查旧模块名/路径或布局不匹配，仅记录现象。）

DSP 模块与库搜索：

```text
$ adb -s ebaf82c6 shell 'find /usr/lib -maxdepth 3 \( -iname "*dsp*" -o -iname "*fastrpc*" -o -iname "*qnn*" \)'
/usr/lib/systemd/system/adsprpcd.service
...
/usr/lib/systemd/system/cdsprpcd.service
...
/usr/lib/aarch64-linux-gnu/fastrpc_test
/usr/lib/aarch64-linux-gnu/libadsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libadsprpc.so.1
/usr/lib/aarch64-linux-gnu/libcdsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libcdsprpc.so.1
/usr/lib/aarch64-linux-gnu/libsdsp_default_listener.so.1
/usr/lib/aarch64-linux-gnu/libsdsprpc.so.1
/usr/lib/aarch64-linux-gnu/fastrpc_test/libcalculator.so
/usr/lib/aarch64-linux-gnu/fastrpc_test/libhap_example.so
/usr/lib/aarch64-linux-gnu/fastrpc_test/libmultithreading.so
/usr/lib/udev/rules.d/60-fastrpc.rules
/usr/lib/udev/rules.d/59-fastrpc-remoteproc.rules
/usr/lib/sysusers.d/fastrpc.conf
/usr/lib/rfsa/adsp
```

`/usr/lib/python3/dist-packages` 中无 qnn/snpe/onnx/tflite 模块（grep 无输出）；板上无 curl/wget。

---

## 3. 主机相邻资源（不在本 SDK 仓库内，未在本次板子验证）

在主机 `/home/igni/Downloads/debian/Pi-H1-Linux-SDK`（另一份 Yocto SDK）发现已有完整 QCS6490 NPU/Yocto 配方和下载缓存，可作为 Debian 打包移植参照：

### 3.1 Yocto 配方路径与要点

| 路径 | 要点 |
|---|---|
| `layers/meta-qcom-qim-product-sdk/recipes-qcom-ml/qnn-sdk/qcom-qnn-sdk.bb` | QNN SDK；`SRC_URI` 同 QAIRT zip（`QNPSDK_SRC_VER`）；装 `libQnn*` 到 `${libdir}`、`qnn-*`/`qtld-net-run` 到 `${bindir}`、`libQnn*` skel 到 `${libdir}/rfsa/adsp`、headers 到 `${includedir}` |
| `layers/meta-qcom-qim-product-sdk/recipes-qcom-ml/snpe-sdk/qcom-snpe-sdk.bb` | SNPE SDK；装 `libSnpe*`/`libSNPE.so`/`libhta_hexagon_runtime_snpe.so`、`snpe-*` 工具、`libSnpe*` skel 到 `/usr/lib/rfsa/adsp` |
| `layers/meta-quectel/recipes-quectel/onnxruntime/onnxruntime-qnn_2.3.0.bb` | 预编译 wheel 路线（`onnxruntime_qnn-2.3.0-cp313-cp313-manylinux_2_34_aarch64.whl`，sha256 `382e3137...`）；含 QAIRT 2.47 库；只保留 V68：`libonnxruntime_providers_qnn.so`、`libQnnHtp.so`、`libQnnSystem.so`、`libQnnHtpV68Stub.so`、`libQnnHtpV68Skel.so`、`libQnnHtpPrepare.so`、`libQnnHtpNetRunExtensions.so`；说明 `libQnnHtpV68Stub.so` NEEDED `libcdsprpc.so`（HTP 走 CDSP/`cdsprpcd`），`RDEPENDS: onnxruntime fastrpc python3-core`；装到 `/usr/lib/python3/dist-packages/onnxruntime_qnn/`，`/usr/lib/qwen35/qnn` 软链 |
| `layers/meta-quectel/recipes-quectel/npu-llm/npu-llm_1.0.bb` | genie-t2t-run + Qwen2.5-0.5B / Llama3.2-1B 的 V68 QAIRT context bin（模型包构建于 QAIRT 2.40.1）+ 语音 sherpa-onnx；装 `/usr/lib/npu-llm/{libQnnHtp.so,libQnnHtpV68Skel.so,libQnnHtpV68Stub.so,libQnnSystem.so,libGenie.so,libQnnHtpNetRunExtensions.so,genie-t2t-run}`、`/usr/bin/npu-llm`、`/usr/bin/npu-chat` |
| `layers/meta-quectel/recipes-quectel/qwen35-npu/qwen35-npu_1.0.bb` | Qwen3.5-0.8B ONNX Runtime QNN EP 服务；`native/qwen_text_engine.cpp` 链接 `libonnxruntime` 并注册 `libonnxruntime_providers_qnn.so`；HTP v68 |
| `layers/meta-quectel/recipes-quectel/qwen35-npu-model/` | Qwen3.5 NPU context 模型包 |
| `layers/meta-quectel/recipes-quectel/qcom-npu-test/` | NPU 测试 GUI/daemon（`npu_test_gui.py`、`npu_daemon.cpp`） |
| `layers/meta-quectel/recipes-quectel/tensorflow-lite/`、`qai-appbuilder/` | TFLite / QAI AppBuilder 配方 |
| `layers/meta-qcom-qim-product-sdk/recipes-gst/gstreamer/qcom-gstreamer1.0-plugins-oss-mlqnn.bb`、`...mlsnpe.bb` | GStreamer ML QNN / SNPE 插件 |
| `build-qcom-wayland/buildhistory/packages/...` | 已构建过的包清单：`qcom-qnn-sdk`、`qcom-snpe-sdk`、`onnxruntime-qnn`、`npu-llm`、`qwen35-npu`、`qcom-gstreamer1.0-plugins-oss-mlqnn`/`mlsnpe`；qcm6490_idp image 安装列表含 `qcom-qnn-sdk`、`qcom-snpe-sdk`、`onnxruntime-qnn`、`npu-llm`、`qwen35-npu`、`qcom-npu-test`、`fastrpc`、`hexagon-dsp-binaries-*`、`qcom-fastcv-binaries-dsp/cpu` |

`qcom-qnn-sdk` 已装文件（`build-qcom-wayland/buildhistory/packages/armv8-2a-qcom-linux/qcom-qnn-sdk/qcom-qnn-sdk/files-in-package.txt` 节选）：

```text
/usr/bin/qnn-context-binary-generator
/usr/bin/qnn-context-binary-utility
/usr/bin/qnn-net-run
/usr/bin/qnn-platform-validator
/usr/bin/qnn-profile-viewer
/usr/bin/qnn-throughput-net-run
/usr/bin/qtld-net-run
/usr/lib/libQnnHtp.so
/usr/lib/libQnnHtpV68Stub.so
/usr/lib/libQnnHtpPrepare.so
/usr/lib/libQnnHtpNetRunExtensions.so
/usr/lib/libQnnSystem.so
/usr/lib/libQnnCpu.so / libQnnGpu.so / libQnnDsp.so / libQnnHta.so / libQnnTFLiteDelegate.so ...
/usr/lib/rfsa/adsp/libQnnHtpV68Skel.so
/usr/lib/rfsa/adsp/libQnnHtpNetRunExtensions.so
/usr/lib/rfsa/adsp/libQnnHexagonSkel_dspApp.so
/usr/lib/rfsa/adsp/libQnnHtpV68.so
/usr/lib/rfsa/adsp/libQnnNetRunDirectV68Skel.so
/usr/lib/rfsa/adsp/libQnnSystem.so
...
```

### 3.2 下载缓存（`/home/igni/Downloads/debian/Pi-H1-Linux-SDK/downloads/`）

```text
npu-llm-libQnnHtp.so                          2251408
npu-llm-libQnnHtpV68Skel.so                   8668716
npu-llm-libQnnHtpV68Stub.so                    305152
npu-llm-libQnnHtpNetRunExtensions.so           649304
npu-llm-libQnnSystem.so                       3504888
npu-llm-libGenie.so                           7713520
npu-llm-genie-t2t-run                          108728
onnxruntime_qnn-2.3.0-cp313-cp313-manylinux_2_34_aarch64.whl  78730222
onnxruntime-1.27.0-cp313-cp313-manylinux_2_27_aarch64...whl   16438180
fastrpc_15.0.qcom_qcm6490.tar.gz               1405190
npu-llm-qwen-model.bin                        639623168
npu-llm-llama-model.bin                      1780002816
npu-llm-asr-model.int8.onnx                   239233841
npu-llm-tts-matcha.onnx / vocoder.onnx / sherpa-onnx-cp313.whl ...
*_ctx_qnn.bin（decode/prefill/body/merger/patch）
QCS615_dspso.zip / QCS8300_dspso.zip / QCS9100_dspso.zip
```

其它主机相邻路径：
- `/home/igni/Downloads/Hexagon8.4.8.4.07.Linux-x86.qik`（Hexagon SDK 8.4.8.4.07 Linux 安装包）
- `/home/igni/Downloads/qpi-h1-android16/external/fastrpc/CDSP-FINDINGS.md` 及 `fastrpc-dsp-load.c`、`fastrpc-cdsp-check.c`（Android 侧 FastRPC/CDSP 调研）
- `/home/igni/Downloads/qpi-h1-android16/log/AiPlayground_6490android_8550android_snpe221_V1.2.apk`（SNPE 2.21 Android APK）

---

## 4. 结论

1. **QCS6490 FastRPC 栈在 apt 中完全齐备，板上已随镜像安装**：
   - 用户态：`fastrpc-support`、`libfastrpc1`、`fastrpc-tests`（+ 可装 `libfastrpc-dev`）来自 QLI `trixie/contrib`，版本 `1.0.10-1qli1~bpo13+1`，Pin 1000 优先于 Debian backports 的 `1.0.10-1~bpo13+1`。
   - DSP 固件与 skel 库：`hexagon-dsp-binaries-qualcomm-qcm6490-idp`（backports，`0~20261019-1~bpo13+1` 已装，候选 `0~20261124-1~bpo13+1`），依赖 `hexagon-dsp-binaries-thundercomm-rb3gen2` + `firmware-qcom-dsp`。
   - 元包 `hexagon-dsp-binaries` 会把全部 ~35 个板级包装进镜像；精简版只需依赖 `hexagon-dsp-binaries-qualcomm-qcm6490-idp`。
2. **QNN/SNPE/QAIRT 在 Debian/QLI apt 中不存在任何包**：`apt-cache search`（qnn/snpe/qairt/qualcomm-ai）、`apt-cache pkgnames`、QLI 692 包列表均无命中。
3. **NPU 用户态缺口与 CamX 同类：缺的是 Debian 打包，不缺二进制来源**：
   - 本 SDK 内 `le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb`（QAIRT 2.50.0）与 `dynamic-layers/ai/.../onnxruntime-qnn_2.4.0.bb` 给出 Yocto 打包做法；QCS6490 对应 Hexagon **v68**（`qcm6490/Thundercomm/RB3gen2`）。
   - 相邻 `Pi-H1-Linux-SDK` 已有可直接复用的预编译缓存（QAIRT 2.47 wheel 路线 / QAIRT 2.40 genie-t2t-run 路线）和 Debian 适配经验（`onnxruntime-qnn_2.3.0.bb` 注释、`npu-llm`、`qwen35-npu`）。
4. 板上 `fastrpc` 组权限与 `cdsprpcd` 已就绪（`/dev/fastrpc-cdsp` rw root:fastrpc，`cdsprpcd.service` active，`fastrpc_test` 默认 `-a v68`），与 QNN HTP V68 依赖 `libcdsprpc.so.1` 的要求一致。
5. 未验证项：`fastrpc-healthcheck` 报 `Missing DSP modules` 与实际模块/设备不符，原因未明；`mesa-teflon-delegate` 在 QCS6490/HTP 上的可用性、以及相邻 `Pi-H1-Linux-SDK` 的 NPU 包在本 Debian 镜像上的行为均未在硬件上验证。
