===============================================================================
QCS6490 / Quectel Pi H1 — NPU / FastRPC 调研总报告
日期: 2026-12-23
设备: adb serial ebaf82c6 (仅此设备，全程只读；仅板端 /tmp 写入，未装包)
详细分报告:
  log/2026-12-23-npu-investigation/agent1-board.md       (任务A 板端实测)
  log/2026-12-23-npu-investigation/agent2-apt-repo.md    (任务B apt 源与资源调研)
===============================================================================

------------------------------------------------------------------------------
1) 复现命令清单
------------------------------------------------------------------------------
# 1.1 板端身份与系统
adb devices -l
adb -s ebaf82c6 shell 'uname -a; cat /etc/os-release; cat /sys/class/socinfo/soc_id; \
  cat /sys/devices/soc0/machine; cat /proc/device-tree/model; cat /proc/device-tree/compatible'

# 1.2 remoteproc / CDSP / ADSP 状态
adb -s ebaf82c6 shell 'ls -l /sys/class/remoteproc/; \
  for d in /sys/class/remoteproc/remoteproc*; do echo "== $d"; \
    cat $d/name; cat $d/state; cat $d/firmware; done'
adb -s ebaf82c6 shell 'dmesg | grep -iE "cdsp|adsp|fastrpc|remoteproc|q6v5|pil" | tail -100'
adb -s ebaf82c6 shell 'journalctl -b -k --no-pager | grep -iE "cdsp|adsp|q6v5|fastrpc|remoteproc" | head -40'
adb -s ebaf82c6 shell 'ls /sys/bus/rpmsg/devices/; lsmod | grep -iE "fastrpc|qcom_q6v5|glink|rpmsg"'

# 1.3 固件文件
adb -s ebaf82c6 shell 'ls -la /lib/firmware/qcom/qcs6490/; \
  md5sum /lib/firmware/qcom/qcs6490/cdsp.mbn /lib/firmware/qcom/qcm6490/cdsp.mbn'

# 1.4 FastRPC 用户态与 DSP 库布局
adb -s ebaf82c6 shell 'dpkg -l | grep -iE "fastrpc|hexagon|qcom|qnn|snpe"'
adb -s ebaf82c6 shell 'which fastrpc_test; ls -la /usr/bin/*fastrpc*; \
  ldconfig -p | grep -iE "fastrpc|cdsprpc|adsprpc"; ls -la /dev/fastrpc*'
adb -s ebaf82c6 shell 'ls -la /usr/lib/rfsa/adsp /usr/lib/dsp /usr/share/hexagon-dsp 2>&1; \
  ls -la /usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp/'
adb -s ebaf82c6 shell 'cat /usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml; \
  systemctl list-units "*rpcd*" --all --no-pager; journalctl -u cdsprpcd --no-pager -n 30'

# 1.5 fastrpc_test 实测（默认失败 + 失败点定位）
adb -s ebaf82c6 shell 'fastrpc_test --help; fastrpc-healthcheck --help'
adb -s ebaf82c6 shell 'cd /tmp; fastrpc_test > /tmp/fr_default.out 2>&1; echo RC=$?; cat /tmp/fr_default.out'
adb -s ebaf82c6 shell 'cd /tmp; strace -f -e trace=openat,ioctl -o /tmp/fr.strace \
  fastrpc_test -d 3 -U 1 -t linux; grep -E "fastrpc|FASTRPC" /tmp/fr.strace | tail -60'

# 1.6 绕过验证（仅写 /tmp）
adb -s ebaf82c6 shell 'mkdir -p /tmp/frdsp; \
  ln -sf /usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/cdsp/* /tmp/frdsp/; \
  ln -sf /usr/share/fastrpc_test/v68/* /tmp/frdsp/; \
  ln -sf /usr/lib/aarch64-linux-gnu/fastrpc_test/* /tmp/frdsp/; \
  cd /tmp/frdsp && fastrpc_test -d 3 -U 1 -t linux; echo RC=$?'
adb -s ebaf82c6 shell 'cd /tmp/frdsp && fastrpc_test -d 3 -U 0 -t linux'   # signed PD

# 1.7 板端网络与 QLI apt 源清单（只读，不装包）
adb -s ebaf82c6 shell 'ping -c 2 -W 3 deb.debian.org; ip route; cat /etc/apt/sources.list.d/*.sources'
adb -s ebaf82c6 shell 'wget -T 8 -S --spider https://deb.debusine.qualcomm.com/qualcomm/qli/dists/trixie/Release'
adb -s ebaf82c6 shell 'apt-cache search fastrpc; apt-cache search hexagon; apt-cache search qnn; \
  apt-cache search snpe; apt-cache search qairt; apt-cache search qualcomm-ai'
adb -s ebaf82c6 shell 'for f in /var/lib/apt/lists/*deb.debusine*Packages*; do cat "$f"; done' \
  > /tmp/qli_all.txt
awk '/^Package: /{print $2}' /tmp/qli_all.txt | sort -u > /tmp/qli_pkgs.txt; wc -l /tmp/qli_pkgs.txt
grep -iE "qnn|snpe|qairt|npu|ai[-_]?engine" /tmp/qli_pkgs.txt    # 空

------------------------------------------------------------------------------
2) 板端现状
------------------------------------------------------------------------------
- SoC / 板型: QCS6490，model "Quectel Pi H1"，
  compatible "quectel,pi-h1 qcom,qcs6490-idp qcom,qcm6490 qcom,qcs6490"
- 发行版: Debian GNU/Linux 13 (trixie), DEBIAN_VERSION_FULL=13.8
- 内核: 7.2.0-qcom-next-20260826 #19quecpih1 SMP PREEMPT aarch64
- remoteproc:
    remoteproc0 modem  offline  qcom/qcs6490/modem.mbn (缺 modem.mbn，与 FastRPC 无关)
    remoteproc1 adsp   running  qcom/qcs6490/adsp.mbn  (12,111,452 B)
    remoteproc2 cdsp   running  qcom/qcs6490/cdsp.mbn  (3,641,344 B)
  cdsp/adsp 均在启动阶段成功加载固件、glink-edge.fastrpcglink 端点存在。
- 固件路径: /lib/firmware/qcom/qcs6490/{cdsp.mbn,cdspr.jsn,adsp.mbn} 均为软链，
  实体在 /lib/firmware/qcom/qcm6490/cdsp.mbn（md5 1e19c398564a31f76bbe0aabe62e325f）。
- FastRPC 栈（apt 已装，来源 QLI trixie/contrib，版本 1.0.10-1qli1~bpo13+1）:
    fastrpc-support, fastrpc-tests, libfastrpc1
    hexagon-dsp-binaries 及其板级包（含 hexagon-dsp-binaries-qualcomm-qcm6490-idp）
    firmware-qcom-dsp / firmware-qcom-soc
  服务在跑: adsprpcd.service, adsprpcd_audiopd.service, cdsprpcd.service
  节点: /dev/fastrpc-adsp, /dev/fastrpc-cdsp (root:fastrpc 0640), /dev/fastrpc-cdsp-secure
  库: libcdsprpc.so.1, libadsprpc.so.1 (ldconfig 可见)；内核模块 fastrpc 已加载。
- 板端网络可用: eth0 192.168.3.114/24，默认路由 192.168.3.1；
  ping deb.debian.org 通(~76ms)，https://deb.debusine.qualcomm.com/... Release HTTP 200。
- **CDSP 实测可用**：把 shell/skel 放入搜索路径后，
  `fastrpc_test -d 3 -U 1 -t linux` 3/3 PASS（Sum=499500, Max=999, RC=0）；
  signed PD (`-U 0`) 亦 3/3 PASS；ADSP `-d 0 -U 0` 3/3 PASS。

------------------------------------------------------------------------------
3) 关键事实：默认 fastrpc_test 失败的根因（配置缺口，非固件/权限/库/签名）
------------------------------------------------------------------------------
- 默认运行 `fastrpc_test`(CDSP d=3) 结果: RC=3，3/3 FAIL，
  `ERROR 0x80000600: Unable to create FastRPC session on domain 3`。
- strace 定位失败点为 `ioctl(fd, FASTRPC_IOCTL_INIT_CREATE, ...)`；
  INIT_CREATE 之前库按固定路径逐个 openat `fastrpc_shell_unsigned_3` 全部 ENOENT：
    cwd, /usr/lib/rfsa/adsp/cdsp, /usr/lib/rfsa/adsp,
    /usr/lib/dsp/cdsp, /usr/lib/dsp, /vendor/dsp, /vendor/dsp/cdsp
  这些目录都没有 fastrpc_shell_3/shell_unsigned_3 及 skel .so。
- 真实 DSP 库位于 hexagon-dsp-binaries 安装的
  /usr/share/hexagon-dsp/qcm6490/Qualcomm/QCM6490-IDP/dsp/{cdsp,adsp}；
  但 libfastrpc 通过读 `/sys/firmware/devicetree/base/model` 去匹配
  /usr/share/hexagon-dsp/conf.d/*.yaml 的 `machines:` 段来注入 DSP_LIBRARY_PATH。
  所有 yaml 只列了 "Qualcomm Technologies, Inc. QCM6490 IDP" 等 machine，
  **没有 "Quectel Pi H1" 映射**，故 cdsprpcd 启动日志报
  `Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file`，
  DSP_LIBRARY_PATH 未注入。尝试导出 DSP_LIBRARY_PATH / ADSP_LIBRARY_PATH 环境变量均无效。
- 绕过验证（只写 /tmp，不动板子文件系统）：把
  .../dsp/cdsp/* + /usr/share/fastrpc_test/v68/* + /usr/lib/aarch64-linux-gnu/fastrpc_test/*
  软链到 /tmp/frdsp 并从该 cwd 运行，即可命中 cwd 搜索路径，
  CDSP unsigned/signed、ADSP signed 均 3/3 PASS。
  （主 agent 已亲自复核通过。）
- 结论：FastRPC/CDSP 硬件与内核通路正常；缺口仅是 hexagon-dsp-binaries
  machine 映射未包含 Quectel Pi H1，导致默认搜索路径找不到 DSP shell/skel。
  后续可在本 SDK 的 recipe/firmware deb 中补 yaml 映射或按固定搜索路径安装 skel。

------------------------------------------------------------------------------
4) 高通 apt 源（QLI trixie）清单结论
------------------------------------------------------------------------------
- QLI 源: https://deb.debusine.qualcomm.com/qualcomm/qli trixie main contrib
  non-free non-free-firmware；板端缓存的 Packages 索引去重后共 **692 个包**。
- 有 / 可用的 AI、DSP 相邻包:
    fastrpc-support, fastrpc-tests, libfastrpc1, libfastrpc-dev
    hexagon-dsp-binaries*(含 qualcomm-qcm6490-idp/thundercomm-rb3gen2 等),
    firmware-qcom-dsp, firmware-qcom-soc
    qcom-fastcv-binaries (1.8.12, 含 QCM6490/RB3gen2 cdsp 的
      libdspCV_skel.so / libfastcvdsp_skel.so / libfastcvadsp.so),
    libfastcvopt1, qcom-fastcv-utils (fastcv_simple_test64)
    qcom-sensors-api / sensinghub / libsensinghub1 / sensinghub-sensors-daemon
    userspace-resource-manager, camx-*, adsprpc/cdsprpc
- **无 NPU 推理栈**:
    apt-cache search qnn / snpe / qairt / qualcomm-ai 均返回空；
    apt-cache pkgnames 与 QLI 692 包名过滤 "qnn|snpe|qairt|npu|ai[-_]?engine"
    为 **空**。没有任何 QNN / SNPE / QAIRT 包（也无与 NPU 相关的 onnxruntime-qnn）。
- 现有 QLI 源开箱可用的最多到 FastRPC DSP 通用计算 + FastCV(dsp skel) +
  SensingHub/sensors，**不含可直接调用 NPU/HTP 的推理运行时**。
  （mesa-teflon-delegate 为通用 Mesa TFLite delegate，未在 QCS6490/HTP 验证。）

------------------------------------------------------------------------------
5) 调用 NPU 的可行路线
------------------------------------------------------------------------------
目标：在 QCS6490 (Hexagon V68 HTP) 上通过 FastRPC/CDSP 跑 NPU 推理。
现状：apt 无 QNN/SNPE/QAIRT 任何包，必须自行打包引入；二进制来源与配方已有。

可用来源（详见 agent2-apt-repo.md）:
- 本 SDK meta-qcom 已有 Yocto 配方:
    le2.1/meta-qcom/recipes-ml/qairt/qairt-sdk_2.50.0.260828.bb
      - SRC: softwarecenter.qualcomm.com QAIRT Community 2.50.0.260828 zip (~2.2GB)
      - 含 QNN headers/平台 .so/qnn-* 工具/Hexagon unsigned skel；
        QCS6490 用 hexagon-v68 ->
        usr/share/qcom/qcm6490/Thundercomm/RB3gen2/dsp/cdsp；RDEPENDS fastrpc
    le2.1/meta-qcom/dynamic-layers/ai/.../onnxruntime-qnn_2.4.0.bb
      -> libonnxruntime_providers_qnn.so
- 主机相邻 Pi-H1-Linux-SDK（Yocto）已有可复用配方与缓存:
    qcom-qnn-sdk.bb / qcom-snpe-sdk.bb / onnxruntime-qnn_2.3.0.bb /
    npu-llm_1.0.bb / qwen35-npu / qcom-npu-test
    downloads/ 有 onnxruntime_qnn-2.3.0-cp313-cp313-manylinux_2_34_aarch64.whl
    (含 QAIRT 2.47 的 libQnn* 与 V68 skel/stub，只保留 V68)、
    npu-llm 的 libQnnHtp.so/libQnnHtpV68Skel.so/libQnnHtpV68Stub.so/
    libQnnSystem.so/libGenie.so/genie-t2t-run 与模型缓存等。
- 依赖关系: libQnnHtpV68Stub.so NEEDED libcdsprpc.so (HTP 走 CDSP/cdsprpcd)，
  与板上现有 fastrpc 栈一致；QCS6490 = Hexagon v68。

落地方式（遵守 SDK 铁律 vendor-packaging）:
  - 不允许 cp 到 rootfs、不允许 per-file debos overlay、不在 build-firmware.sh
    硬编码驱动名。
  - 必须把 QAIRT/QNN 库 + skel + 工具（及所需 onnxruntime-qnn wheel 或
    genie-t2t-run 等）打成 .deb，放入 out/<board>/local-repo/（repo_put），
    由 recipe 的 aptlocalrepo 安装；属主 root/root。
  - 同时需解决本次发现的搜索路径缺口（补 yaml machine 映射或安装到
    libfastrpc 默认搜索路径），否则 QNN 调用同样找不到 skel/shell。
  - 建议顺序: 先打最小 QAIRT/qnn-net-run + V68 skel deb，验证
    `qnn-platform-validator` / 最小 model 推理；再评估 onnxruntime-qnn
    与 npu-llm 模型包体积与许可。

------------------------------------------------------------------------------
6) 未验证项
------------------------------------------------------------------------------
- 尚未在板上安装任何 QAIRT/QNN/SNPE/onnxruntime-qnn 包，NPU/HTP 推理
  未做任何端到端硬件验证（仅有 FastRPC CDSP/ADSP 计算 3/3 PASS 的间接证据）。
- hexagon-dsp-binaries yaml 补 "Quectel Pi H1" 映射（或改安装路径）后
  默认 `fastrpc_test` 是否 3/3 PASS 未在板端验证（仅用 /tmp cwd 软链绕过验证）。
- `fastrpc-healthcheck` 对 SignedPD/UnsignedPD 报 No 且报
  "Missing shell build ID"/"Missing DSP modules"，与实际 signed/unsigned PD
  都可跑矛盾，其判断逻辑未核实。
- 现象未定因: adsp remoteproc(3700000) 约每 3 秒刷
  `Handover signaled, but it already happened`；
  实测通过后 CDSP 侧出现 `compute-cb@2: unmmap pt 0x2ff000000 ERROR`
  （是否影响功能/性能未评估）。
- 默认 fastrpc_test 失败的 yaml 映射缺口是否会随 hexagon-dsp-binaries
  上游新版本（当前候选 0~20261124-1~bpo13+1）修复，未验证。
- ADSP unsigned PD (-U 1) 失败（adsp 目录无 fastrpc_shell_unsigned_0）是否
  设计如此未进一步确认。
- mesa-teflon-delegate 在 QCS6490/HTP 上能否使用未验证。
- 相邻 Pi-H1-Linux-SDK 的 NPU 预编译包直接移植到本 Debian 镜像的
  ABI/glibc/依赖兼容性未验证。
- QAIRT zip 下载地址可用性、2.50 vs 2.47/2.40 版本选择与许可条款未评估。
===============================================================================
