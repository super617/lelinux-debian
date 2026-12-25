# Hackster 文章技术栈在当前 Debian SDK 的静态核查（Task A）

- 文章：`hackster-article.md`（原文 `/tmp/hackster2.md` 副本；URL 见文中）
- 核查对象：`/home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK`，HEAD `15713a8`（`vendor: update camx-camera deb with suspend recovery`）
- 对照 Yocto 树：`/home/igni/Downloads/debian/Pi-H1-Linux-SDK`（HEAD `49e1535e04`，2026-12-10）
- 方法：纯静态阅读源文件 + 解包/读取工作区已有 `out/quectel-pi-h1/rootfs.tar` 的 `var/lib/dpkg/status` 和文件列表；**板子不在线，未编译、未安装、未刷新镜像、未上板验证**。
- 当前内核：`7.2.0-qcom-next-20260826`（`META_QCOM_TAG=qli-2.1.1`，见 `versions.env`；`board.env` 中 `BOARD_KERNEL_REV=20quecpih1`；`out/quectel-pi-h1/rootfs.tar` 内已安装 `linux-image-7.2.0-qcom-next-20260826 = 7.2.0-qcom-next-20260826-20quecpih1`）。
- 当前 rootfs 快照：`out/quectel-pi-h1/rootfs.tar`（Debian trixie / GNOME，含 dpkg 状态）；其 `linux-image` 版本与当前 `board.env` 一致。

## 0. 一句话结论表

| 文章技术点 | 当前 SDK 结论 | 关键依据 |
|---|---|---|
| 1. 预构建 Debian 13 镜像 QNN 2.29 vs Edge Impulse QNN 2.47 ABI 不匹配；Edge Impulse runner + `.eim` 跑 YOLOv5 到 NPU/CDSP | **不适用（当前 SDK 没有预构建 QNN 2.29，也没有任何 QNN/QAIRT/Edge Impulse）**；若要复现该栈：**需要额外打包** QNN/QAIRT + Edge Impulse runner/依赖；**版本匹配风险仍在**（2.47/2.50 混用会崩） | `debian/recipes/rootfs.yaml` 无 qnn/qairt/edge；`out/.../rootfs.tar` dpkg 无 `qaint/qairt`/`libQnn*`/`qnn-*`；仅有 FastRPC/CDSP 基础；`le2.1/meta-qcom` 的 QAIRT 2.50 配方未进 Debian 镜像构建 |
| 2. 用 Quectel Yocto（Pi-H1-Linux-SDK）构建 | **不适用**：当前 SDK 是 Debian + debos 流水线，不是 Yocto；`le2.1/meta-qcom` 只用于取内核 pin，`meta-quectel` 早已删除 | `build-firmware.sh`、`tools/lib.sh:kernel_pins`、`skills/known-issues/SKILL.md` 头部；Pi-H1-Linux-SDK 仍在另一目录 |
| 3. QCM6490_dspso.zip 的 `/usr/lib/dsp` 应用固件与 QCM6490_fw.zip 的 CDSP RTOS 版本不匹配（改 `hexagon-dsp-binaries_%.bbappend`） | **不适用于当前 Debian 镜像**：镜像不用这两个 zip，而是 Debian 同源同版本包（`firmware-qcom-dsp` 与 `hexagon-dsp-binaries-*` 都是 `0~20261019-1~bpo13+1`，后者正是前者的 Source）；路径也不同（`/usr/share/hexagon-dsp/...`，无 `/usr/lib/dsp`、无 `updates/qcom/qcs6490`）。在本地 Pi-H1 Yocto 副本里两个 zip 与 bbappend 仍在，且两份 zip 的应用文件哈希相同（文章所述差异无法从本地 zip 复现），但配方仍按两个来源拆分，基础 `hexagon-dsp-binaries_20251125.bb` 与 2026-11-17 的 update zip 年代不一致 | rootfs dpkg stanzas；`debian/recipes/rootfs.yaml`；Pi-H1 `firmware-qcm6490.inc`、`hexagon-dsp-binaries_%.bbappend`、`hexagon-dsp-binaries_20251125.bb` |
| 4. HDMI/LT9611UXC vs LT9611UXD 驱动问题与 1440p | **已解决 / 不适用**：当前板载是 UXD，另支持 UXC；两驱动均 `=m` 且从模块列表加载，只 blacklist `lt9611c`；`lontium-lt9611uxc.c` 已含 2560x1440@60 模式；UXD 用板级 vendor 驱动（7.2 适配 `devm_drm_bridge_alloc`），不是文章提到的 2026 mainline `lt9611uxd.c`，故其 GPIO 释放 bug 不适用；硬件验证状态：UXD 2560x1440、UXC 1920x1080（UXC 1440p 未单独上板验证） | `board.env` `KERNEL_FILES`；DTS `hdmi-bridge@41/2b`；`board.config`；`rootfs.tar` 模块；`known-issues` I5/§5；`supported-chips`；`display/SKILL.md` |
| 5. 禁用自动 suspend（mask sleep/suspend.target） | **不适用（当前 SDK 未 mask，改用修复 suspend/wake 解决）**：当前 rootfs 无 `/etc/systemd/system/{sleep,suspend,...}.target -> /dev/null`，`logind.conf`/`sleep.conf` 为默认注释；SDK 2026-12-18 已修复 suspend 挂死（USB wakeup + udev + resume 脚本）并验证。文章所说的 Yocto `qcom-multimedia-image.bbappend` mask 也不在本地 Pi-H1 副本里 | `log/2026-12-18-suspend-wake/`；`boards/quectel-pi-h1/rootfs/...`；`rootfs.tar`；Pi-H1 `qcom-multimedia-image.bbappend` |
| 6. 文章称 Hexagon V66 | **事实错误：QCS6490/QCM6490 是 Hexagon/HTP V68**（V66 对应 QCS615）。当前 SDK 的 meta-qcom QAIRT 配方和 Pi-H1 的 `qcom-ml.inc`/npu-llm/onnxruntime-qnn 都按 V68 映射 QCM6490 | Pi-H1 `qcom-ml.inc:1`；`le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb:77-78,140`；Pi-H1 `npu-llm/README.md:1,4,27`；`qwen35-npu/files/README.md:10` |

---

## 1. 当前 SDK 的构建方式（对文章第 2 点）

### 1.1 不是 Yocto 构建

- `skills/known-issues/SKILL.md` 第 9-13 行：

  > **The tree is Debian-only.** The tracked Yocto layer `le2.1/meta-quectel` was dissolved into `boards/quectel-pi-h1/` on 2026-12-16 (path-only move, no source change); only `le2.1/meta-qcom` remains, as the kernel pin.

- `tools/lib.sh:19-23`：`kernel_pins()` 只读取
  `le2.1/meta-qcom/recipes-kernel/linux/linux-qcom-next_git.bb` 的 `SRCREV`、tag、版本。
- `build-firmware.sh:330`：构建 rootfs 用
  `debian/qcom-deb-images/debos-recipes/rootfs.yaml`；rootfs 包来自 `debian/recipes/rootfs.yaml`（第 320-326 行把 `debian/recipes/*.yaml` 拷进 debos-recipes 后运行 debos）。
- 当前 `le2.1/` 实际目录：`kernel/`、`meta-qcom/`、`ws/`；没有 `meta-quectel`、没有 `meta-qcom-qim-product-sdk` 参与构建。
- `versions.env`：`: "${META_QCOM_TAG:=qli-2.1.1}"`，`QCOM_DEB_IMAGES_COMMIT=d4db691b...`，`DEBIAN_MODE=rolling`。没有 QNN/QAIRT pin。

### 1.2 对照：Pi-H1-Linux-SDK 仍是独立 Yocto 树

- `/home/igni/Downloads/debian/Pi-H1-Linux-SDK` 存在，`layers/` 里有 `meta-qcom-hwe`、`meta-qcom-qim-product-sdk`、`meta-quectel`、`meta-qcom-distro` 等；文章提到的：
  - `layers/meta-qcom-hwe/recipes-firmware/firmware/firmware-qcm6490.inc` 存在；
  - `layers/meta-qcom-hwe/recipes-firmware/firmware/hexagon-dsp-binaries_%.bbappend` 存在；
  - `quectel_build/prebuilt_bpfw/QCM6490_dspso.zip`（25,698,985 B）和 `QCM6490_fw.zip`（223,182,667 B）存在；
  - `layers/meta-qcom-hwe/recipes-firmware/packagegroups/packagegroup-firmware-qcm6490.bb` 同时推荐基础 `hexagon-dsp-binaries-thundercomm-rb3gen2-{adsp,cdsp}` 与 `custom-bsp` 的 `hexagon-dsp-binaries-qcm6490-updates`（第 5-23 行）。
- 因此：文章第 2 点的 Yocto 构建路径在**当前 SDK 不适用**；Pi-H1-Linux-SDK 只作为对照和可能的配方参考，不参与当前 Debian 构建。

---

## 2. 当前 rootfs 的包、APT pin、QNN/QAIRT/Edge Impulse 缺失（对文章第 1 点）

### 2.1 `debian/recipes/rootfs.yaml` 实际安装项

关键包（行号为当前文件）：

```yaml
# debian/recipes/rootfs.yaml
241:      "src:fastrpc:any"
243:      "src:firmware-nonfree:any"
245:      "src:hexagon-dsp-binaries:any"
301:      tee /etc/apt/sources.list.d/qli.sources <<EOF
322:      "src:fastrpc:any" }}
323:      Pin: release o=Qualcomm,l=qli
...
483:      - fastrpc-support
487:      - hexagon-dsp-binaries
...
672:      - firmware-qcom-soc
```

- `variant.yaml`：允许 `minimal/console/xfce/gnome/weston/weston-multimedia`（第 13 行）；没有任何 QNN/QAIRT/Edge Impulse 包。`weston-multimedia` 只装 CamX/Iris/AudioReach/Adreno 相关（第 262-265 行等），不含 QNN/QAIRT。
- `debian/qcom-deb-images/debos-recipes/rootfs-quectel-pi-h1.yaml`：存在，是旧的 Quectel 派生专用 recipe（注释写“QuecPi Alpha 专用”），**不在 `debian/recipes/` 下，`build-firmware.sh` 只拷 `debian/recipes/*.yaml` 并调用 `rootfs.yaml`，因此不参与当前构建**。它同样只显式装 `fastrpc-support`/`hexagon-dsp-binaries`/`firmware-qcom-soc`/`quectel-pi-h1-vendor`（第 478-482、516-524、658-659、667-670 行），且其第 759 行仍 blacklist `lontium_lt9611uxc`（与当前 `rootfs.yaml` 第 729-733 行只 blacklist `lontium_lt9611c` 不同，是陈旧副本，别拿它当当前行为）。
- APT pin：
  - `debian/recipes/rootfs.yaml:148-154` 写 `/etc/apt/preferences.d/local-kernel.pref`：`linux-image-* linux-headers-* linux-libc-dev`，`Pin: release o=Qualcomm`，`Pin-Priority: -1`，阻止 QLI 内核替换本地内核。
  - `rootfs.yaml:330-334` 写 `/etc/apt/preferences.d/qli.pref`：`src:alsa-ucm-conf:any src:fastrpc:any`，`Pin: release o=Qualcomm,l=qli`，`Pin-Priority: 1000`。
  - 同一 `rootfs.yaml:236-245` 的 backports 优先列表包含 `src:fastrpc:any`、`src:hexagon-dsp-binaries:any`、`src:firmware-nonfree:any`，所以固件/DSP/FastRPC 实际来自 trixie-backports（实际 rootfs 的 `/etc/apt/preferences.d/debian-backports.pref` 也可在 `rootfs.tar` 看到）。
  - `qli.sources` 指向 `https://deb.debusine.qualcomm.com/qualcomm/qli`，suite trixie，components main contrib non-free-firmware non-free；当前镜像内也保留该源。

### 2.2 当前镜像实际安装的固件/DSP 包（从 `out/quectel-pi-h1/rootfs.tar` 的 dpkg status）

```
fastrpc-support               1.0.10-1qli1~bpo13+1      Source: fastrpc
libfastrpc1                   1.0.10-1qli1~bpo13+1      Source: fastrpc
firmware-qcom-soc             20261019-1~bpo13+1        Source: firmware-nonfree
firmware-qcom-dsp             0~20261019-1~bpo13+1      Source: hexagon-dsp-binaries
hexagon-dsp-binaries          0~20261019-1~bpo13+1
hexagon-dsp-binaries-qualcomm-qcm6490-idp
                              0~20261019-1~bpo13+1      Source: hexagon-dsp-binaries
hexagon-dsp-binaries-thundercomm-rb3gen2
                              0~20261019-1~bpo13+1      Source: hexagon-dsp-binaries
userspace-resource-manager    0.5.1-0qli1~bpo13+1
```

- `firmware-qcom-soc` 的 `Depends: firmware-qcom-dsp (>= 0~20251125-1~)`；`firmware-qcom-dsp` 与 `hexagon-dsp-binaries-*` **同 source `hexagon-dsp-binaries`、同版本 `0~20261019-1~bpo13+1`**。
- 文件布局（与文章 Yocto 路径不同）：
  - `firmware-qcom-dsp` 安装 CDSP/ADSP RTOS：
    `/usr/lib/firmware/qcom/qcm6490/{adsp.mbn,cdsp.mbn,adspr.jsn,cdspr.jsn,battmgr.jsn,...}`、`/usr/lib/firmware/qcom/qcs6490/...`
  - `firmware-qcom-soc` 也装 QoS/qcm6490/qcs6490 的 tplg、ipa、wpss、a660_zap 等；
  - `hexagon-dsp-binaries-thundercomm-rb3gen2` / `-qualcomm-qcm6490-idp` 安装 Hexagon 应用库/程序到：
    `/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/{adsp,cdsp}/...`、
    `/usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/{adsp,cdsp}/...`
    并有 `/usr/share/hexagon-dsp/conf.d/*.yaml` 的 `DSP_LIBRARY_PATH` 映射。
  - rootfs 中**没有** `/usr/lib/dsp` 目录，也**没有** `/usr/lib/firmware/updates/qcom/qcs6490` 路径（`tar tf` 结果为空/无匹配）。

### 2.3 QNN/QAIRT 与 Edge Impulse 在当前镜像中确实缺失

- `rootfs.tar` 的 dpkg status 中没有 `qnn`/`qairt`/`edge-impulse` 相关包；`debian/recipes/rootfs.yaml` 也没有对应条目。唯一带 QNN 字样的 `libonnx1t64`/`libonnxruntime1.21` 是 Debian 包，不是 Qualcomm QNN 运行时。
- `rootfs.tar` 中没有 `/usr/lib/libQnn*.so`、没有 `/usr/bin/qnn*`；唯一的 `libQnn*` 文件是 `hexagon-dsp-binaries` 全平台依赖带入的**其它 SoC**（hawi/glymur/eliza/kaanapali/maili/sm8750）DSP 端库，`qcm6490` 目录下没有 QNN host/runtime 库。
- `rootfs.tar` 中没有 `edge-impulse`/`opencv`/`pyaudio`/`sox`/`nodejs`/`npm` 包（静态 awk 查询无匹配）；这些都需要按文章步骤另行安装或打包。
- 基础 FastRPC 在：内核 `CONFIG_QCOM_FASTRPC=m`（`rootfs.tar` 内 `/boot/config-7.2.0-qcom-next-20260826`），模块 `/usr/lib/modules/7.2.0-qcom-next-20260826/kernel/drivers/misc/fastrpc.ko` 及 qcom_q6v5* remoteproc 模块在 rootfs；`fastrpc-support`/`libfastrpc1` 在镜像。**NPU/QNN/Edge Impulse 不是当前 SDK 已支持/已验证功能**：`skills/supported-chips/SKILL.md` B 表只有 GPU（build-only）和 VPU Iris（verified），没有 NPU/QNN 行；全文也没有 QNN/Edge Impulse 支持条目。
- 当前 SDK 的 `le2.1/meta-qcom`（QLI 2.1.1 上游层）里有 Yocto 配方，但**不在 Debian 构建路径中**：
  - `le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb`
    - 版本 `PV=2.50.0.260828`，安装 host 库到 `/usr/lib`、工具到 `/usr/bin`，Hexagon v68 库到
      `/usr/share/qcom/qcm6490/Thundercomm/RB3gen2/dsp/cdsp`（第 59-101、140 行）；不是 `/usr/lib/dsp`。
  - `le2.1/meta-qcom/dynamic-layers/ai/recipes-ml/onnxruntime-qnn/onnxruntime-qnn_2.4.0.bb`
    - `DEPENDS` 含 `qairt-sdk`（`PV=2.4.0`，源码 tag `v2.4.0`），使用 `-Donnxruntime_QNN_HOME=${RECIPE_SYSROOT}/usr`；该目录仅在 `dynamic-layers/ai` 被启用时参与 Yocto 构建，**当前 Debian 构建不执行 bitbake，也不安装它**。
  - `le2.1/meta-qcom/conf/layer.conf:22-24` 定义 `ai` 动态层；当前 `le2.1/meta-qcom` 的固件配方（如 `recipes-bsp/hexagon-dsp-binaries/hexagon-dsp-binaries_20260910.bb`）同样是 Yocto 配方，不是当前 Debian rootfs 的包来源。
- 对照 Pi-H1 Yocto：
  - `layers/meta-qcom-qim-product-sdk/recipes-qcom-ml/qcom-ml.inc:9` `QNPSDK_SRC_VER="2.47.0.260601"`；
  - `qcom-qnn-sdk.bb:35-48` 安装 QNN host 库到 `/usr/lib`、`qnn*` 到 `/usr/bin`、DSP 侧到 `/usr/lib/rfsa/adsp`；
  - `layers/meta-quectel/recipes-quectel/onnxruntime/onnxruntime-qnn_2.3.0.bb` 使用 PyPI `onnxruntime_qnn 2.3.0` wheel，内含 QAIRT 2.47，并把 `libQnnHtpV68Skel.so` 装到 `/usr/lib/dsp/cdsp`（第 7-19、136-138 行；`README-DEPS.md` 明确“QAIRT 2.47.0”）。
  - 也就是说 QAIRT/QNN 在这套仓库里分别有 **2.50（当前 meta-qcom 上游配方）** 与 **2.47（Pi-H1 Yocto 配方）**，而当前 Debian 镜像 **一个都没装**。

### 2.4 Edge Impulse runner 与 QNN 2.47/2.50 兼容性风险（静态判断）

- 文章现象：预构建 Debian 镜像是 QNN 2.29，Edge Impulse 模型用 QNN 2.47，gdb 栈指向 `libQnnTFLiteDelegate.so`，在启动时 segfault。
- 当前 SDK 下这个 **具体的 2.29 vs 2.47 冲突不存在**，因为当前镜像是自己由 `debian/recipes/rootfs.yaml` + debos 生成、不是 Quectel 下载页的预构建 Debian，且没有装 QNN 2.29，也没有装任何 QNN。文章没有附带可核查的 QNN 2.29 文件/镜像，本次静态也无法复现其 gdb 现场。
- 但风险保留且是**必须显式管理**的：
  - Edge Impulse Linux runner 和 `.eim` 模型依赖 QNN/QAIRT 运行时；当前镜像不提供，如果按文章执行 `setup-edge-impulse-qc-linux.sh`，运行时可能由外部脚本/模型目录带入，版本不受当前 SDK 控制。
  - 若后续把 QAIRT 加入当前镜像，必须把 **QNN 插件、HTP backend、V68 skeleton、模型编译用的 QNN/QAIRT 版本**一起锁定到同一版本；不能把模型目录的 2.47 与系统的 2.50 或其他 QLI 包混用。
  - 本地 Pi-H1 代码已有同类告警：`layers/meta-quectel/recipes-quectel/qwen35-npu/files/README.md:209-211` 写明 “A 2.40.x `libQnnHtp.so` loading a 2.47.x `libQnnHtpV68Skel.so` crashes”；`DEPENDS_NOTES.md` 也强调插件与 ORT 核心版本锁死。因此 **2.47 与 2.50 代差有同等风险**，不能假设小版本兼容；Edge Impulse 若按 2.47 编译 `.eim`，系统给 2.50 仍有 ABI/结构布局风险（文章里 2.29 vs 2.47 的 delegate struct 改版就是先例）。
  - 若要复现该文章技术栈，按当前 SDK 规则（`skills/vendor-packaging/SKILL.md`）必须把 QNN/QAIRT（如需）与 Edge Impulse runner 做成 local-repo 的 deb 安装，而不是手工拷文件；且要选与 Edge Impulse `.eim` 匹配的 QAIRT 版本，并在板上实测。

---

## 3. DSP 固件不匹配 bug 在当前 SDK 是否存在（对文章第 3 点）

### 3.1 当前 Debian 镜像：不消费那两个 Yocto zip，且固件/应用库同源同版本

- `debian/recipes/rootfs.yaml:672` 安装 `firmware-qcom-soc`；其传递依赖/实际镜像还安装了 `firmware-qcom-dsp` 和 `hexagon-dsp-binaries`（`rootfs.tar` dpkg 状态见 §2.2）。
- dpkg 状态证明：`firmware-qcom-dsp`（`Source: hexagon-dsp-binaries`）与 `hexagon-dsp-binaries-qualcomm-qcm6490-idp` / `-thundercomm-rb3gen2`（`Source: hexagon-dsp-binaries`）全部是 `0~20261019-1~bpo13+1`，由同一 Debian source package 构建并同日安装；不存在 Yocto 的 `QCM6490_dspso.zip`（应用库）与 `QCM6490_fw.zip`（RTOS）两来源混装。
- 路径也不同：
  - RTOS：`/usr/lib/firmware/qcom/qcm6490/{adsp,cdsp}.mbn`（来自 `firmware-qcom-dsp`），不是文章 Yocto 的 `/usr/lib/firmware/updates/qcom/qcs6490/`；
  - Hexagon 应用库：`/usr/share/hexagon-dsp/qcm6490/...` + `conf.d` YAML 的 `DSP_LIBRARY_PATH`，不是 `/usr/lib/dsp`。
- 结论：**在当前 Debian 镜像构建路径下，文章第 3 条的 Yocto 双来源版本错配 bug 不存在**（不是“已打补丁”，而是构建通道根本不同、且 Debian 包同源锁版本）。**未验证**：该 Debian 固件组合下 QNN/NPU 推理是否真能起 DSP（没有 QNN/Edge Impulse，且板子不在线；只能静态说包版本一致）。

### 3.2 对照本地 Pi-H1-Linux-SDK：文章提到的文件仍在，且仍是分离来源

- `layers/meta-qcom-hwe/recipes-firmware/firmware/firmware-qcm6490.inc`：
  - 第 4-9 行：`QUECTEL_PREBUILT_BPFW_DIR` 指向 `quectel_build/prebuilt_bpfw`；`QCM6490_FW_LOCAL_ZIP` 指向 `QCM6490_fw.zip`；
  - 第 16-17/45-48 行：从 `softwarecenter.qualcomm.com` artifactory / 本地 zip 取 `QCM6490_fw.zip`，pin 了 sha256。
- `layers/meta-qcom-hwe/recipes-firmware/firmware/hexagon-dsp-binaries_%.bbappend`：
  - 第 8 行 `QCM6490_SRC_URI ?= "file://${QUECTEL_PREBUILT_BPFW_DIR}/QCM6490_dspso.zip;name=QCM6490_dspso"`；
  - 第 23-35 行 `do_install:append:qcom` 把 `*_dspso/usr/lib/dsp` 下内容装到 `${socdir}${libdir}/dsp`（即 `/usr/lib/dsp`）；
  - 第 37-48 行添加 `${PN}-qcm6490-updates` 等 update 包。
  - 本地这个 bbappend **仍从 QCM6490_dspso.zip 取应用固件**，没有出现文章所说的“把 `hexagon-dsp-binaries_%.bbappend` 改成全部从 QCM6490_fw.zip 取”的修改（至少不是当前本地版本）。
- `layers/meta-qcom-hwe/recipes-firmware/firmware/linux-firmware-updates-hlosfw.inc:1-38`：
  - 第 2 行 `require firmware-qcm6490.inc`；
  - 第 7 行取 `QCM6490_fw.zip`；第 21-38 行安装 `updates` 到 overlay 路径（对应文章说的 CDSP RTOS 在 `updates/qcm6490`/`updates/qcs6490` 下）。
- 两个 zip 的存在与重叠文件哈希实测（只读 `unzip -p ... | sha256sum`，不落盘解压到 repo）：
  - `QCM6490_dspso.zip` 与 `QCM6490_fw.zip` 的 `usr/lib/dsp/cdsp/fastrpc_shell_unsigned_3` 同为 `f3490a05...`；
  - `usr/lib/dsp/cdsp/libc++.so.1` 同为 `1198a3e1...`；
  - `usr/lib/dsp/adsp/fastrpc_shell_0` 同为 `7f9ae2ca...`；
  - 两个 zip 内文件时间都是 `2026-11-17 16:28`。
  - 所以**文章所说的“QCM6490_dspso.zip 与 QCM6490_fw.zip 的应用固件版本不同”在本地这两份 zip 上无法复现**（至少上述 3 个文件字节相同）；但 RTOS 与应用的编译版本关系、以及基础 `hexagon-dsp-binaries_20251125.bb`（版本 `20251125`，SRCREV `a0ea88b0...`，第 1-25 行）与 2026-11-17 update zip 的混用结构仍存在，属于潜在同类风险；文章修复未落在本地 bbappend 上。
  - 注意：当前 Debian 镜像的 `cdsp.mbn` 哈希 `43e9c89e...`、`fastrpc_shell_unsigned_3` `e1b57b2b...` 与 Pi-H1 zip 的 `6e55695f...` / `f3490a05...` 均不同，说明 Debian backports 包是另一套更新/打包的固件，**不能把 Pi-H1 的 zip 手工拷进当前 Debian 镜像**（既违反 vendor-packaging 规则，也会重新引入不同版本混用风险）。

---

## 4. 当前内核与显示（LT9611UXC/UXD、1440p）（对文章第 4 点）

### 4.1 当前内核怎么处理两种 LT9611

- 内核版本：`le2.1/kernel/Makefile` `VERSION=7 PATCHLEVEL=2 SUBLEVEL=0`；`versions.env` `META_QCOM_TAG=qli-2.1.1`；`board.env:11` `BOARD_KERNEL_REV=20quecpih1`。
- `boards/quectel-pi-h1/board.env:16-22` `KERNEL_FILES` 把板级驱动源码放入内核树：
  - `boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lontium-lt9611uxd.c` → `drivers/gpu/drm/bridge/lontium-lt9611uxd.c`
  - `boards/quectel-pi-h1/kernel/drivers/lt9611uxd/lcd_panel_info.h`
  - `boards/quectel-pi-h1/kernel/drivers/panel-waveshare/panel-waveshare-dsi.c` → `drivers/gpu/drm/panel/panel-waveshare-dsi.c`
- `boards/quectel-pi-h1/kernel/board.config:1-4`：
  ```c
  CONFIG_DRM_LONTIUM_LT9611UXC=m
  CONFIG_DRM_LONTIUM_LT9611UXD=m
  CONFIG_DRM_PANEL_WAVESHARE_DSI=m
  ```
- 上游 7.2 树里本来没有 `lontium-lt9611uxd.c`：
  - `git -C le2.1/kernel ls-files 'drivers/gpu/drm/bridge/*lt9611*'` 只有 `lontium-lt9611.c`、`lontium-lt9611c.c`、`lontium-lt9611uxc.c`；
  - `lontium-lt9611uxd.c` 是工作树新增文件（`git status` 显示 `?? drivers/gpu/drm/bridge/lontium-lt9611uxd.c`）。
  - 因此文章提到的“2026 mainline 新增 `lontium-lt9611uxd.c`，error path 没 `devm_gpiod_put(enable_gpio)` 导致 `failed to acquire enable gpio, error -16, busy`”**不是当前 SDK 使用的驱动代码**；当前 UXD 是板级 vendor 驱动 + 7.2 适配，`enable_gpio` 通过 `devm_gpiod_get_optional(..., "enable", ...)` 管理（board 源码 1081-1084 行；`devm_` 资源随 probe 失败释放），并用 `devm_drm_bridge_alloc()` 适配 7.2 的 `drm_bridge_add()` 要求（`display/SKILL.md` §0.3）。
- UXC 使用内核树 `drivers/gpu/drm/bridge/lontium-lt9611uxc.c`，并叠加板级补丁：
  - `boards/quectel-pi-h1/kernel/patches/0002-lt9611uxc-respect-panel-arbitration.patch`：在 probe 任何 I2C/GPIO 前按 `lcd_info.detected` 仲裁（panel/UXD/UXC）；
  - `patches/0003-lt9611uxc-settle-edid-before-drm.patch`：在 `drm_bridge_add` 前服务 HPD/等 EDID，避免 40% 黑屏。
- DTS `boards/quectel-pi-h1/dts/qcs6490-quectel-pi-h1.dts`：
  - `hdmi-bridge@41`（`compatible = "lontium,lt9611uxd"`，`reg = <0x41>`，`enable-gpios = <&tlmm 7 ...>`，`depends-on = <&panel_ws>`）在 215-260 行附近；
  - UXC 节点 `@2b` 继承自 rb3gen2 基线并加 `depends-on = <&panel_ws>`（169-176 行附近）；
  - 两个节点与 panel 共存于同一 DSI controller，仅一个实际 bind。
- 当前 rootfs 的模块与加载配置（`rootfs.tar` 实测）：
  - `/usr/lib/modules/7.2.0-qcom-next-20260826/kernel/drivers/gpu/drm/bridge/lontium-lt9611uxc.ko`、`lontium-lt9611uxd.ko` 等均在；
  - `/etc/modules-load.d/lt9611.conf` 同时加载 `lontium_lt9611uxd` 和 `lontium_lt9611uxc`；
  - `/etc/modprobe.d/lt9611-uxd-only.conf` 只有 `blacklist lontium_lt9611c`（匹配当前 `debian/recipes/rootfs.yaml:729-733`），**没有 blacklist `lontium_lt9611uxc`**。
- 1440p：
  - 当前 `le2.1/kernel/drivers/gpu/drm/bridge/lontium-lt9611uxc.c:108-127` 的 `lt9611uxc_modes[]` **包含** `{ 2560, 2720, 1440, 1481, 60 }`（第 110 行）；文章说的旧驱动缺 1440p 模式不再成立。
  - 验证状态（`skills/known-issues/SKILL.md:56,76-77`、`skills/supported-chips/SKILL.md:76-77`）：UXD carrier 实测 `card0-HDMI-A-1` 2560x1440、GDM 正常；UXC carrier 实测 1920x1080、黑屏概率问题由 `patches/0003` 修复（15/15 亮屏记录）。**UXC 在 2560x1440 未单独上板验证**，不能把“代码有 1440p 模式”说成 UXC 1440p 已实测通过。
- 结论：文章第 4 点所述的两个具体故障（mainline lt9611uxd GPIO 不释放；旧 UXC 无 1440p）在当前 SDK **不适用/已解决**；当前显示路径是 UXD vendor 驱动 + UXC in-tree 驱动 + 仲裁/EDID 补丁，状态见 I5/§5。

---

## 5. 自动 suspend（对文章第 5 点）

- 当前 Debian 侧**没有**文章 Yocto 的 mask 逻辑：
  - `debian/recipes/rootfs.yaml` 全文没有 `sleep.target`/`suspend.target`/`systemctl mask`；
  - `rootfs.tar` 中没有 `/etc/systemd/system/{sleep,suspend,hibernate,hybrid-sleep,suspend-then-hibernate}.target` 的 `/dev/null` 软链；只有 `/usr/lib/systemd/system/*.target` 原文件；
  - `/etc/systemd/logind.conf`、`/etc/systemd/sleep.conf` 都是 Debian 默认注释文件（`IdleAction`/`HandleLidSwitch`/`AllowSuspend` 等均未改）。
- 本地 Pi-H1-Linux-SDK 的 `layers/meta-quectel/recipes-products/images/qcom-multimedia-image.bbappend` 也确实没有 suspend/sleep mask 行（静态 grep 无匹配）；文章说的 mask 补丁不在本地该文件里。
- 当前 SDK 走的是**修根因**：`skills/known-issues/SKILL.md:58` I7 记录 2026-12-18 已修复并验证：
  - `wakeup-source` on `&usb_2`；`boards/quectel-pi-h1/rootfs/etc/udev/rules.d/70-quectel-usb2-wakeup.rules` 在 rootfs 中存在；
  - `boards/quectel-pi-h1/rootfs/usr/lib/systemd/system-sleep/50-adbd-usb-resume` 在 rootfs 中存在；
  - `deep` 与 `s2idle` 下 `systemctl suspend` 后 USB 键鼠/电源键可唤醒、HDMI 恢复（43 次 unblank 无 per-cycle leak）。
- 结论：文章第 5 点在当前 SDK **不适用（未采用禁用方案）**；SDK 选择保留 suspend 并修复唤醒（相关验证来自已有日志，本次板子离线未重测）。

---

## 6. Hexagon V66 vs V68（对文章第 6 点）

- 文章称 QCS6490 是 “Hexagon V66 DSPs”；**在 Qualcomm 的映射里 QCS6490/QCM6490 是 V68，V66 是 QCS615**：
  - `Pi-H1-Linux-SDK/layers/meta-qcom-qim-product-sdk/recipes-qcom-ml/qcom-ml.inc:1`：
    `HEXAGON_VERSION = "v68"`（`qcs9100=v73`、`qcs8300=v75`，第 2-4 行）；
  - 当前 SDK `le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb:77-78`：
    `hexagon-v66` 拷到 `datadir/qcom/qcs615/Qualcomm/QCS615-RIDE/dsp/cdsp`，
    `hexagon-v68` 拷到 `datadir/qcom/qcm6490/Thundercomm/RB3gen2/dsp/cdsp`；第 140 行 `FILES:...-hexagon-v68 += "${datadir}/qcom/qcm6490/Thundercomm/RB3gen2/dsp/cdsp"`；
  - Pi-H1 `layers/meta-quectel/recipes-quectel/npu-llm/README.md:1,4,27` 与 `qwen35-npu/files/README.md:10,209` 均明确 “QCS6490 / HTP v68”，且 `onnxruntime-qnn_2.3.0.bb` 只安装 `libQnnHtpV68Skel.so`/`V68Stub` 等 V68 库。
- 结论：**文章“V66”为事实错误，应为 V68**。本 SDK 的 meta-qcom 配方和 Pi-H1 SDK 的 QAIRT/QNN/模型资产都按 v68 处理 QCM6490；不要按 V66 选 QNN/QAIRT 的 skel/backend。

---

## 7. 给后续动作的静态建议

1. **若要在当前 SDK 复现文章 YOLOv5/Edge Impulse on NPU**：
   - 不能直接套用 Pi-H1 Yocto 的 bbappend/zip；按 `skills/vendor-packaging/SKILL.md` 把 QNN/QAIRT（或 Edge Impulse 运行时）打包成本地 `.deb` 进 `out/quectel-pi-h1/local-repo/`，由 `debian/recipes/rootfs.yaml` 的 `aptlocalrepo` 安装；
   - 明确锁定 **一个** QNN/QAIRT 版本（2.47 或 2.50），保证模型 `.eim`、`libQnnTFLiteDelegate`/QNN EP、`libQnnHtp*.so`、V68 skel/backend 全部来自同一版本；不要与 QLI/其他包混装；
   - Edge Impulse Linux runner、`edge_impulse_linux`、OpenCV/PyAudio/sox 等依赖当前 rootfs 均无，需一并打包或明确作为板上手工安装步骤（并记录日志/版本）。
2. **不要手工把 Pi-H1 的 `QCM6490_fw.zip`/`QCM6490_dspso.zip` 解压进当前 Debian 镜像**：当前 Debian 包与这些 zip 的哈希不同（cdsp.mbn `43e9...` vs `6e55...`；fastrpc_shell_unsigned_3 `e1b5...` vs `f349...`）；如确需 vendor 固件，先在 Pi-H1 Yocto 中验证 RTOS+应用版本匹配，再作为 deb 引入，并重新验证 DSP/NPU 启动。
3. **文章第 4/5 点的修改不要照搬**：当前 SDK 的 UXD 不是文章里的 mainline 2026 驱动；当前显示/挂起已有独立修复与验证记录。若要在当前板上复测，按 `skills/display/SKILL.md` 的 acceptance criteria 和 `log/2026-12-18-suspend-wake/` 的验证项进行（本次离线未做）。

---

## 8. 未验证项（必须显式保留）

- 未上板，未执行 `systemctl suspend`、HDMI/模式探测、DSP/NPU 推理、Edge Impulse runner、`qnn-net-run` 等任何运行期测试。
- 未重新执行 `./build-firmware.sh`、未安装/下载任何 QNN/QAIRT/Edge Impulse 包；报告只基于现有工作区源码与既有 `out/quectel-pi-h1/rootfs.tar` 静态内容。
- 文章提到的“预构建 Debian 镜像为 QNN 2.29”没有对应镜像/文件可在本地核对（未访问 Quectel 下载页）；因此只确认“当前 SDK 自己构建的镜像没有 QNN”，**未独立验证**厂商预构建镜像的 2.29 版本值。
- Edge Impulse `.eim` 与 2.47/2.50 的实际崩溃/兼容性未在当前板上复现；只依据文章描述和 Pi-H1 SDK 内已有的 2.40/2.47 混用崩溃记录判断风险。
- 当前 Debian 包 `firmware-qcom-dsp`/`hexagon-dsp-binaries 0~20261019-1~bpo13+1` 的固件组合能否让 QNN/Edge Impulse 正常工作，**未验证**（缺少 QNN 且板子离线）。
- 本地 Pi-H1 `QCM6490_dspso.zip` 与 `QCM6490_fw.zip` 仅对比了 3 个重叠应用文件的 sha256（相同）；未验证二者 CDSP RTOS 与应用的完整编译版本关系，也未验证其 Yocto 镜像运行结果。
