# Task 3 / #7 — FastCV EXT_CDSP 模式能否真正走 CDSP 实测（2026-12-23）

- 板子：`ebaf82c6`（仅操作此设备；`Quectel Pi H1`，compatible
  `quectel,pi-h1 qcom,qcs6490-idp qcom,qcm6490 qcom,qcs6490`，QCS6490/Kodiak）
- 系统/内核：Debian GNU/Linux 13 (trixie) 13.8，`Linux debian 7.2.0-qcom-next-20260826 #19quecpih1 aarch64`
- 前提：task 1 已安装 `qcom-fastcv-binaries` / `qcom-fastcv-utils` / `libfastcvopt1`
  （`1.8.12-0qli1~bpo13+1`，QLI trixie/non-free）。
- 本任务新装：`libfastcvopt-dev`（同版本 1.8.12-0qli1~bpo13+1）+ 编译工具链
  `gcc`、`libc6-dev`（连同依赖共 27 个新包，见下文清单）。未卸载 task 1 的包。
- 说明：`/tmp/fcdsp` 在任务开始前因外部重启已不存在，本任务按 task 1 同样方式
  重新建立 27 个软链。

## 关键结论

1. **头文件与导出符号**
   - `fastcvExt.h` 定义 `FASTCV_OP_EXT_CDSP`（`fcvOperationModeExt`，数值 3）和
     `fcvSetOperationModeExt(fcvOperationModeExt)`。
   - `nm -D /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1` 确认导出
     `fcvSetOperationModeExt`、`fcvSetOperationMode`、`fcvDeinterleaveu8`、
     `fcvCleanUp`；另有 C++ 符号
     `_Z23fcvSetFunctionApiToCore12FCV_API_enum12FCV_IMPL_ext`。
   - 反汇编 `fcvSetOperationModeExt` 显示：只有 `modeExt=0`
     （`FASTCV_OP_EXT_QDSP`）映射到内部 `fcvSetOperationMode(0x80000400)`，
     `modeExt=1`（`FASTCV_OP_EXT_GPU`）映射到 `fcvSetOperationMode(0x80000020)`；
     `modeExt>=2`（包括 `FASTCV_OP_EXT_CDSP=3`）只做 syslog 并直接返回 1
     （`FASTCV_EFAIL`），**不会调用 `fcvSetOperationMode`**。

2. **`FASTCV_OP_EXT_CDSP` 实测结果：不能走 CDSP，静默走 CPU**
   - 自写最小客户端 `/tmp/task7/fastcv_extcdsp_test`（内容见文末）设置
     `fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP)` 并调用
     `fcvDeinterleaveu8`（16x8、stride 32/16、128B 对齐缓冲）。
   - 全部 EXT_CDSP 运行（默认 cwd=/tmp、cwd=/tmp/fcdsp、
     `DSP_LIBRARY_PATH`/`ADSP_LIBRARY_PATH=/tmp/fcdsp`、指向
     `/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp`、
     以及临时补 Quectel yaml 后）均返回
     `fcvSetOperationModeExt(3) returned 1`，进程退出码 2；
     Deinterleave 结果却与 CPU 期望完全一致（`mismatches=0`，CPU 路径）。
   - strace（`-f -tt -e trace=openat,ioctl`）A/B/C/D/L：只看到读取
     `/usr/share/hexagon-dsp/conf.d/*.yaml`、打开 `/dev/fastrpc-adsp`、
     3 次 `FASTRPC_IOCTL_GET_DSP_INFO`（fastrpc_apps_user_init 的探测）；
     **没有** `/dev/fastrpc-cdsp`、**没有** `FASTRPC_IOCTL_INIT_CREATE`、
     **没有**打开 `fastrpc_shell*_3` / `libfastcvdsp_skel.so` / `libdspCV_skel.so`。
   - journal 只有 `fastrpc_config_parser.c:194: Warning: No DSP library path found
     for machine [Quectel Pi H1] in any configuration file` 和 FastRPC init/deinit；
     `cdsprpcd` 无新日志，dmesg 无增量。
   - 结论：**`FASTCV_OP_EXT_CDSP` 在这个 QLI `libfastcvopt.so.1`（1.8.12）里根本
     没有被实现**，调用方拿到 EFAIL 后 `fcvDeinterleaveu8` 继续走 CPU 实现，
     所以数据 PASS 不代表 CDSP。

3. **同库可用的真正 CDSP 路径（绕过 EXT_CDSP）**
   - `FASTCV_OP_EXT_QDSP`（数值 0，映射到内部 `fcvSetOperationMode(0x80000400)`）
     **实际会走 CDSP**：
     - 在 `cwd=/tmp/fcdsp`（27 个软链包含 `fastrpc_shell_unsigned_3`、
       `libfastcvdsp_skel.so`、`libdspCV_skel.so` 等）下运行 `extqdsp`：
       **RC=0，mismatches=0，PASS**。
     - strace H：打开 `/dev/fastrpc-cdsp-secure` → `FASTRPC_IOCTL_INIT_CREATE = 0`
       → 打开 `fastrpc_shell_unsigned_3` → 子线程打开
       `libfastcvdsp_skel.so`、`libfastcvadsp.so`、`libdspCV_skel.so`。
     - journal：`Using KODIAK DSP libs`、`Successfully opened file
       fastrpc_shell_unsigned_3`、`remote_handle64_open: Successfully opened handle
       ... for file:///libfastcvdsp_skel.so...`、
       **`Q6 initialized successfully. Q6 FastCV functions mode 2 are enabled.`**。
     - `cdsprpcd` 服务日志有新增（Run H/K），dmesg 无新增内核日志。
   - 在 cwd=/tmp（无 /tmp/fcdsp）时，`extqdsp` 失败：strace 显示查找
     `fastrpc_shell_unsigned_3` 的搜索路径是 cwd + `/usr/lib/rfsa/adsp[/cdsp]` +
     `/usr/lib/dsp[/cdsp]` + `/vendor/dsp`，找不到 shell，`INIT_CREATE` 返回
     18446744071562069504（即 `0xfffffffff0000000`，journal 报 ioErr -2147482112），
     `Q6 initialized failed`，Deinterleave 输出全 0（mismatches=255，RC=1）。
   - **仅设环境变量无效**：`DSP_LIBRARY_PATH`/`ADSP_LIBRARY_PATH=/tmp/fcdsp` 或
     `/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp` 下，从 cwd=/tmp
     运行 extqdsp 仍找不到 shell（strace 未检查这些 env 路径），输出全 0，RC=1。
   - **临时补 yaml 映射有效**：临时创建
     `/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-quectel-pi-h1.yaml`：
     ```yaml
     machines:
       Quectel Pi H1:
         DSP_LIBRARY_PATH: qcm6490/Thundercomm/RB3gen2/dsp
     ```
     此时 cwd=/tmp 直接运行 extqdsp **RC=0 PASS**：strace 找到并打开
     `/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3`
     及 skel；journal `Q6 initialized successfully. Q6 FastCV functions mode 2 are
     enabled.`。同一 yaml 下 `FASTCV_OP_EXT_CDSP` 仍然返回 1（CPU 路径），
     证明 yaml 缺映射是自动找 shell/skel 失败的原因，但 EXT_CDSP 失败主因是库本身
     未实现该枚举。测试后已删除该临时 yaml（conf.d 恢复 34 个文件，无 quectel 文件）。
   - `fcvSetFunctionApiToCore(e_fcvDeinterleaveu8, FCV_IMPL_Qdsp_ext)`（dlsym C++
     符号）测试（run G）：数据 PASS，但 strace 只有 `/dev/fastrpc-adsp` 探测，
     未打开 cdsp，未加载 skel，不能作为有效绕过。

4. **建议**
   - 若要用 FastCV 的 CDSP：当前包版本使用 `FASTCV_OP_EXT_QDSP`（0）而不是
     `FASTCV_OP_EXT_CDSP`（3），并保证 shell/skel 可被找到：要么在 conf.d 增加
     `Quectel Pi H1` 的 `DSP_LIBRARY_PATH: qcm6490/Thundercomm/RB3gen2/dsp`（最干净），
     要么在 cwd 放 `fastrpc_shell_unsigned_3` 与相关 skel 软链。
   - 若必须使用 `FASTCV_OP_EXT_CDSP`，需要向高通反馈/等库修复
     `fcvSetOperationModeExt` 对 mode 2/3/4 的支持（当前返回 EFAIL 并回退 CPU）。

## 运行矩阵（APK/客户端每次均为同一 16x8 Deinterleave 数据）

| Run | mode | cwd / env / 额外条件和结果 | RC | 数据 | 是否走 CDSP |
|---|---|---|---|---|---|
| A | extcdsp | cwd=/tmp | 2 | mismatches=0 | 否（CPU；mode rc=1） |
| B | extcdsp | cwd=/tmp/fcdsp | 2 | mismatches=0 | 否（CPU；mode rc=1） |
| C | extcdsp | env DSP/ADSP_LIBRARY_PATH=/tmp/fcdsp | 2 | mismatches=0 | 否（CPU；mode rc=1） |
| D | extcdsp | env DSP/ADSP_LIBRARY_PATH=RB3gen2/cdsp | 2 | mismatches=0 | 否（CPU；mode rc=1） |
| E | extqdsp | cwd=/tmp，未补 yaml/无 fcdsp | 1 | mismatches=255 | 尝试打开 cdsp 但 shell 缺失，Q6 init 失败，输出全 0 |
| F | cpu | cwd=/tmp（`fcvSetOperationMode(3)` 基线） | 0 | mismatches=0 | 否（CPU） |
| G | setcore | cwd=/tmp（dlsym QDsp_ext per-API） | 0 | mismatches=0 | 否（仅 adsp 探测） |
| H | extqdsp | cwd=/tmp/fcdsp | 0 | mismatches=0 | **是**（`/dev/fastrpc-cdsp-secure` + `INIT_CREATE=0` + skel，Q6 mode 2） |
| I | extqdsp | env DSP/ADSP_LIBRARY_PATH=/tmp/fcdsp，cwd=/tmp | 1 | mismatches=255 | 否（shell 未找到） |
| J | extqdsp | env DSP/ADSP_LIBRARY_PATH=RB3gen2/cdsp，cwd=/tmp | 1 | mismatches=255 | 否（shell 未找到） |
| K | extqdsp | cwd=/tmp + 临时 Quectel Pi H1 yaml | 0 | mismatches=0 | **是**（自动找到 RB3gen2/cdsp shell 与 skel，Q6 mode 2） |
| L | extcdsp | cwd=/tmp + 临时 Quectel Pi H1 yaml | 2 | mismatches=0 | 否（CPU；mode rc=1） |

说明：run H/I/J/K/L 执行时追加到 stdout 的 `rc` 文件未落盘，表中 RC 取自当时
shell 命令回显的 `RC_H=0 / RC_I=1 / RC_J=1 / RC_K=0 / RC_L=2`。

## 板上新装包（27 个，保留未卸）

`apt-get install -y libfastcvopt-dev gcc libc6-dev` 输出：
`0 upgraded, 27 newly installed, 0 to remove and 36 not upgraded.`
（41.3 MB archives，175 MB disk）。完整安装日志见下；新增包清单：

`binutils`、`binutils-aarch64-linux-gnu`、`binutils-common:arm64`、`gcc`、
`gcc-14`、`gcc-14-aarch64-linux-gnu`、`gcc-aarch64-linux-gnu`、`libasan8:arm64`、
`libbinutils:arm64`、`libc6-dev:arm64`、`libcc1-0:arm64`、`libc-dev-bin`、
`libcrypt-dev:arm64`、`libctf0:arm64`、`libctf-nobfd0:arm64`、`libfastcvopt-dev`、
`libgcc-14-dev:arm64`、`libgprofng0:arm64`、`libhwasan0:arm64`、`libitm1:arm64`、
`liblsan0:arm64`、`libsframe1:arm64`、`libtsan2:arm64`、`libubsan1:arm64`、
`linux-libc-dev`、`manpages-dev`、`rpcsvc-proto`。

（版本：`libfastcvopt-dev 1.8.12-0qli1~bpo13+1`；`gcc 4:14.2.0-1 / gcc-14 14.2.0-19`；
`libc6-dev 2.41-12+deb13u6`；`binutils 2.44-3`；完整 `dpkg-query` 版本见 raw_packages。）

## 板上文件遗留与清理

- 系统配置：临时 `hexagon-dsp-binaries-quectel-pi-h1.yaml` 已删除；
  `/usr/share/hexagon-dsp/conf.d/` 仍为原始 34 个文件，无 quectel yaml。
- 未卸载本任务/task1 安装的包（apt 包保留）。
- `/tmp` 遗留（本任务创建）：
  - `/tmp/fcdsp/`：27 个软链（RB3gen2/cdsp 全部文件 + fastcv stub/libfastcvopt +
    fastrpc_test 库）
  - `/tmp/task7/`：源码 `fastcv_extcdsp_test.c`、二进制 `fastcv_extcdsp_test`、
    编译/测试输出 `run*.out|err`、strace `strace{A,B,C,E,G,H,I,K}.txt`、
    `before_pkgs.txt`/`after_pkgs.txt`、`cdsprpcd.*.txt`、`dmesg.*.txt`、`enums.c` 等
- 任务开始前已存在的 `/tmp/main_fcv.out`、`/tmp/main_fcv.strace` 未触碰（非本任务创建）。

---

## 8) 完整命令与原始输出

### 8.1 apt 安装完整日志（host 捕获）
```text
Reading package lists...
Building dependency tree...
Reading state information...
The following packages were automatically installed and are no longer required:
  libb2-1 libevent-2.1-7t64 libevent-core-2.1-7t64 libevent-pthreads-2.1-7t64
  libmd4c0 libopengl0 libpcre2-16-0 libqt6core6t64 libqt6dbus6 libqt6gui6
  libqt6opengl6 libqt6openglwidgets6 libqt6widgets6 libsdl2-2.0-0 libts0t64
  libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1
  libxcb-render-util0 libxcb-xinput0 libxss1
Use 'apt autoremove' to remove them.
The following additional packages will be installed:
  binutils binutils-aarch64-linux-gnu binutils-common gcc-14
  gcc-14-aarch64-linux-gnu gcc-aarch64-linux-gnu libasan8 libbinutils
  libc-dev-bin libcc1-0 libcrypt-dev libctf-nobfd0 libctf0 libgcc-14-dev
  libgprofng0 libhwasan0 libitm1 liblsan0 libsframe1 libtsan2 libubsan1
  linux-libc-dev manpages-dev rpcsvc-proto
Suggested packages:
  binutils-doc gprofng-gui binutils-gold gcc-multilib make autoconf automake
  libtool flex bison gdb gcc-doc gcc-14-doc gcc-14-locales
  gdb-aarch64-linux-gnu libc-devtools glibc-doc
The following NEW packages will be installed:
  binutils binutils-aarch64-linux-gnu binutils-common gcc gcc-14
  gcc-14-aarch64-linux-gnu gcc-aarch64-linux-gnu libasan8 libbinutils
  libc-dev-bin libc6-dev libcc1-0 libcrypt-dev libctf-nobfd0 libctf0
  libfastcvopt-dev libgcc-14-dev libgprofng0 libhwasan0 libitm1 liblsan0
  libsframe1 libtsan2 libubsan1 linux-libc-dev manpages-dev rpcsvc-proto
0 upgraded, 27 newly installed, 0 to remove and 36 not upgraded.
Need to get 41.3 MB of archives.
After this operation, 175 MB of additional disk space will be used.
Get:1 http://deb.debian.org/debian trixie/main arm64 libsframe1 arm64 2.44-3 [77.8 kB]
Get:2 http://deb.debian.org/debian trixie/main arm64 binutils-common arm64 2.44-3 [2,509 kB]
Get:3 http://deb.debian.org/debian trixie/main arm64 libbinutils arm64 2.44-3 [660 kB]
Get:4 http://deb.debian.org/debian trixie/main arm64 libgprofng0 arm64 2.44-3 [668 kB]
Get:6 http://deb.debian.org/debian trixie/main arm64 libctf-nobfd0 arm64 2.44-3 [152 kB]
Get:7 http://deb.debian.org/debian trixie/main arm64 libctf0 arm64 2.44-3 [84.2 kB]
Get:8 http://deb.debian.org/debian trixie/main arm64 binutils-aarch64-linux-gnu arm64 2.44-3 [820 kB]
Get:9 http://deb.debian.org/debian trixie/main arm64 binutils arm64 2.44-3 [262 kB]
Get:10 http://deb.debian.org/debian trixie/main arm64 libcc1-0 arm64 14.2.0-19 [42.2 kB]
Get:11 http://deb.debian.org/debian trixie/main arm64 libitm1 arm64 14.2.0-19 [24.2 kB]
Get:12 http://deb.debian.org/debian trixie/main arm64 libasan8 arm64 14.2.0-19 [2,578 kB]
Get:13 http://deb.debian.org/debian trixie/main arm64 liblsan0 arm64 14.2.0-19 [1,161 kB]
Get:14 http://deb.debian.org/debian trixie/main arm64 libtsan2 arm64 14.2.0-19 [2,383 kB]
Get:5 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 libfastcvopt-dev arm64 1.8.12-0qli1~bpo13+1 [92.6 kB]
Get:15 http://deb.debian.org/debian trixie/main arm64 libubsan1 arm64 14.2.0-19 [1,039 kB]
Get:16 http://deb.debian.org/debian trixie/main arm64 libhwasan0 arm64 14.2.0-19 [1,442 kB]
Get:17 http://deb.debian.org/debian trixie/main arm64 libgcc-14-dev arm64 14.2.0-19 [2,359 kB]
Get:18 http://deb.debian.org/debian trixie/main arm64 gcc-14-aarch64-linux-gnu arm64 14.2.0-19 [17.7 MB]
Get:19 http://deb.debian.org/debian trixie/main arm64 gcc-14 arm64 14.2.0-19 [529 kB]
Get:20 http://deb.debian.org/debian trixie/main arm64 gcc-aarch64-linux-gnu arm64 4:14.2.0-1 [1,440 B]
Get:21 http://deb.debian.org/debian trixie/main arm64 gcc arm64 4:14.2.0-1 [5,136 B]
Get:22 http://deb.debian.org/debian-security trixie-security/main arm64 libc-dev-bin arm64 2.41-12+deb13u6 [60.2 kB]
Get:23 http://deb.debian.org/debian trixie-backports/main arm64 linux-libc-dev all 7.3.8-1~bpo13+1 [2,766 kB]
Get:24 http://deb.debian.org/debian trixie/main arm64 libcrypt-dev arm64 1:4.4.38-1 [123 kB]
Get:25 http://deb.debian.org/debian trixie/main arm64 rpcsvc-proto arm64 1.4.3-1+b1 [60.5 kB]
Get:26 http://deb.debian.org/debian-security trixie-security/main arm64 libc6-dev arm64 2.41-12+deb13u6 [1,627 kB]
Get:27 http://deb.debian.org/debian trixie/main arm64 manpages-dev all 6.9.1-1 [2,122 kB]
dpkg-preconfigure: unable to re-open stdin: No such file or directory
Fetched 41.3 MB in 8s (5,227 kB/s)
Selecting previously unselected package libsframe1:arm64.
(Reading database ... (Reading database ... 5%(Reading database ... 10%(Reading database ... 15%(Reading database ... 20%(Reading database ... 25%(Reading database ... 30%(Reading database ... 35%(Reading database ... 40%(Reading database ... 45%(Reading database ... 50%(Reading database ... 55%(Reading database ... 60%(Reading database ... 65%(Reading database ... 70%(Reading database ... 75%(Reading database ... 80%(Reading database ... 85%(Reading database ... 90%(Reading database ... 95%(Reading database ... 100%(Reading database ... 110826 files and directories currently installed.)
Preparing to unpack .../00-libsframe1_2.44-3_arm64.deb ...
Unpacking libsframe1:arm64 (2.44-3) ...
Selecting previously unselected package binutils-common:arm64.
Preparing to unpack .../01-binutils-common_2.44-3_arm64.deb ...
Unpacking binutils-common:arm64 (2.44-3) ...
Selecting previously unselected package libbinutils:arm64.
Preparing to unpack .../02-libbinutils_2.44-3_arm64.deb ...
Unpacking libbinutils:arm64 (2.44-3) ...
Selecting previously unselected package libgprofng0:arm64.
Preparing to unpack .../03-libgprofng0_2.44-3_arm64.deb ...
Unpacking libgprofng0:arm64 (2.44-3) ...
Selecting previously unselected package libctf-nobfd0:arm64.
Preparing to unpack .../04-libctf-nobfd0_2.44-3_arm64.deb ...
Unpacking libctf-nobfd0:arm64 (2.44-3) ...
Selecting previously unselected package libctf0:arm64.
Preparing to unpack .../05-libctf0_2.44-3_arm64.deb ...
Unpacking libctf0:arm64 (2.44-3) ...
Selecting previously unselected package binutils-aarch64-linux-gnu.
Preparing to unpack .../06-binutils-aarch64-linux-gnu_2.44-3_arm64.deb ...
Unpacking binutils-aarch64-linux-gnu (2.44-3) ...
Selecting previously unselected package binutils.
Preparing to unpack .../07-binutils_2.44-3_arm64.deb ...
Unpacking binutils (2.44-3) ...
Selecting previously unselected package libcc1-0:arm64.
Preparing to unpack .../08-libcc1-0_14.2.0-19_arm64.deb ...
Unpacking libcc1-0:arm64 (14.2.0-19) ...
Selecting previously unselected package libitm1:arm64.
Preparing to unpack .../09-libitm1_14.2.0-19_arm64.deb ...
Unpacking libitm1:arm64 (14.2.0-19) ...
Selecting previously unselected package libasan8:arm64.
Preparing to unpack .../10-libasan8_14.2.0-19_arm64.deb ...
Unpacking libasan8:arm64 (14.2.0-19) ...
Selecting previously unselected package liblsan0:arm64.
Preparing to unpack .../11-liblsan0_14.2.0-19_arm64.deb ...
Unpacking liblsan0:arm64 (14.2.0-19) ...
Selecting previously unselected package libtsan2:arm64.
Preparing to unpack .../12-libtsan2_14.2.0-19_arm64.deb ...
Unpacking libtsan2:arm64 (14.2.0-19) ...
Selecting previously unselected package libubsan1:arm64.
Preparing to unpack .../13-libubsan1_14.2.0-19_arm64.deb ...
Unpacking libubsan1:arm64 (14.2.0-19) ...
Selecting previously unselected package libhwasan0:arm64.
Preparing to unpack .../14-libhwasan0_14.2.0-19_arm64.deb ...
Unpacking libhwasan0:arm64 (14.2.0-19) ...
Selecting previously unselected package libgcc-14-dev:arm64.
Preparing to unpack .../15-libgcc-14-dev_14.2.0-19_arm64.deb ...
Unpacking libgcc-14-dev:arm64 (14.2.0-19) ...
Selecting previously unselected package gcc-14-aarch64-linux-gnu.
Preparing to unpack .../16-gcc-14-aarch64-linux-gnu_14.2.0-19_arm64.deb ...
Unpacking gcc-14-aarch64-linux-gnu (14.2.0-19) ...
Selecting previously unselected package gcc-14.
Preparing to unpack .../17-gcc-14_14.2.0-19_arm64.deb ...
Unpacking gcc-14 (14.2.0-19) ...
Selecting previously unselected package gcc-aarch64-linux-gnu.
Preparing to unpack .../18-gcc-aarch64-linux-gnu_4%3a14.2.0-1_arm64.deb ...
Unpacking gcc-aarch64-linux-gnu (4:14.2.0-1) ...
Selecting previously unselected package gcc.
Preparing to unpack .../19-gcc_4%3a14.2.0-1_arm64.deb ...
Unpacking gcc (4:14.2.0-1) ...
Selecting previously unselected package libc-dev-bin.
Preparing to unpack .../20-libc-dev-bin_2.41-12+deb13u6_arm64.deb ...
Unpacking libc-dev-bin (2.41-12+deb13u6) ...
Selecting previously unselected package linux-libc-dev.
Preparing to unpack .../21-linux-libc-dev_7.3.8-1~bpo13+1_all.deb ...
Unpacking linux-libc-dev (7.3.8-1~bpo13+1) ...
Selecting previously unselected package libcrypt-dev:arm64.
Preparing to unpack .../22-libcrypt-dev_1%3a4.4.38-1_arm64.deb ...
Unpacking libcrypt-dev:arm64 (1:4.4.38-1) ...
Selecting previously unselected package rpcsvc-proto.
Preparing to unpack .../23-rpcsvc-proto_1.4.3-1+b1_arm64.deb ...
Unpacking rpcsvc-proto (1.4.3-1+b1) ...
Selecting previously unselected package libc6-dev:arm64.
Preparing to unpack .../24-libc6-dev_2.41-12+deb13u6_arm64.deb ...
Unpacking libc6-dev:arm64 (2.41-12+deb13u6) ...
Selecting previously unselected package libfastcvopt-dev.
Preparing to unpack .../25-libfastcvopt-dev_1.8.12-0qli1~bpo13+1_arm64.deb ...
Unpacking libfastcvopt-dev (1.8.12-0qli1~bpo13+1) ...
Selecting previously unselected package manpages-dev.
Preparing to unpack .../26-manpages-dev_6.9.1-1_all.deb ...
Unpacking manpages-dev (6.9.1-1) ...
Setting up manpages-dev (6.9.1-1) ...
Setting up libfastcvopt-dev (1.8.12-0qli1~bpo13+1) ...
Setting up binutils-common:arm64 (2.44-3) ...
Setting up linux-libc-dev (7.3.8-1~bpo13+1) ...
Setting up libctf-nobfd0:arm64 (2.44-3) ...
Setting up libsframe1:arm64 (2.44-3) ...
Setting up rpcsvc-proto (1.4.3-1+b1) ...
Setting up libubsan1:arm64 (14.2.0-19) ...
Setting up libhwasan0:arm64 (14.2.0-19) ...
Setting up libcrypt-dev:arm64 (1:4.4.38-1) ...
Setting up libasan8:arm64 (14.2.0-19) ...
Setting up libtsan2:arm64 (14.2.0-19) ...
Setting up libbinutils:arm64 (2.44-3) ...
Setting up libc-dev-bin (2.41-12+deb13u6) ...
Setting up libcc1-0:arm64 (14.2.0-19) ...
Setting up liblsan0:arm64 (14.2.0-19) ...
Setting up libitm1:arm64 (14.2.0-19) ...
Setting up libctf0:arm64 (2.44-3) ...
Setting up binutils-aarch64-linux-gnu (2.44-3) ...
Setting up libgprofng0:arm64 (2.44-3) ...
Setting up libc6-dev:arm64 (2.41-12+deb13u6) ...
Setting up libgcc-14-dev:arm64 (14.2.0-19) ...
Setting up binutils (2.44-3) ...
Setting up gcc-14-aarch64-linux-gnu (14.2.0-19) ...
Setting up gcc-aarch64-linux-gnu (4:14.2.0-1) ...
Setting up gcc-14 (14.2.0-19) ...
Setting up gcc (4:14.2.0-1) ...
Processing triggers for man-db (2.13.1-1) ...
Processing triggers for libc-bin (2.41-12+deb13u6) ...

Running kernel seems to be up-to-date (ABI upgrades are not detected).

Failed to check for processor microcode upgrades.

No services need to be restarted.

No containers need to be restarted.

No user sessions are running outdated binaries.

No VM guests are running outdated hypervisor (qemu) binaries on this host.
```

### 8.2 环境、apt policy/show、fcdsp 建立、编译与 ldd
```text
=== identity ===
Linux debian 7.2.0-qcom-next-20260826 #19quecpih1 SMP PREEMPT Wed Dec 23 03:48:36 UTC 2026 aarch64 GNU/Linux
uid=0(root) gid=0(root) groups=0(root)
Quectel Pi H1 
quectel,pi-h1 qcom,qcs6490-idp qcom,qcm6490 qcom,qcs6490 
PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
VERSION_ID="13"
VERSION_CODENAME=trixie
DEBIAN_VERSION_FULL=13.8
=== apt-cache policy ===
libfastcvopt-dev:
  Installed: 1.8.12-0qli1~bpo13+1
  Candidate: 1.8.12-0qli1~bpo13+1
  Version table:
 *** 1.8.12-0qli1~bpo13+1 500
        500 https://deb.debusine.qualcomm.com/qualcomm/qli trixie/non-free arm64 Packages
        100 /var/lib/dpkg/status
gcc:
  Installed: 4:14.2.0-1
  Candidate: 4:14.2.0-1
  Version table:
 *** 4:14.2.0-1 500
        500 http://deb.debian.org/debian trixie/main arm64 Packages
        100 /var/lib/dpkg/status
libc6-dev:
  Installed: 2.41-12+deb13u6
  Candidate: 2.41-12+deb13u6
  Version table:
 *** 2.41-12+deb13u6 500
        500 http://deb.debian.org/debian-security trixie-security/main arm64 Packages
        100 /var/lib/dpkg/status
     2.41-12+deb13u5 500
        500 http://deb.debian.org/debian trixie/main arm64 Packages
=== apt-cache show ===
Package: libfastcvopt-dev
Version: 1.8.12-0qli1~bpo13+1
Installed-Size: 1421
Depends: libfastcvopt1 (= 1.8.12-0qli1~bpo13+1)
Description: Qualcomm FastCV - development files
Package: gcc
Version: 4:14.2.0-1
Installed-Size: 36
Depends: cpp (= 4:14.2.0-1), cpp-aarch64-linux-gnu (= 4:14.2.0-1), gcc-14 (>= 14.2.0-6~), gcc-aarch64-linux-gnu (= 4:14.2.0-1)
Package: libc6-dev
Version: 2.41-12+deb13u6
Installed-Size: 10316
Depends: libc6 (= 2.41-12+deb13u6), libc-dev-bin (= 2.41-12+deb13u6), linux-libc-dev, libcrypt-dev, rpcsvc-proto
Package: libc6-dev
Version: 2.41-12+deb13u5
Installed-Size: 10315
Depends: libc6 (= 2.41-12+deb13u5), libc-dev-bin (= 2.41-12+deb13u5), linux-libc-dev, libcrypt-dev, rpcsvc-proto
=== before installed fastcv ===
Desired=Unknown/Install/Remove/Purge/Hold
| Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
|/ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||/ Name                 Version              Architecture Description
+++-====================-====================-============-===================================
ii  libfastcvopt-dev     1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - development files
ii  libfastcvopt1        1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - shared libraries
ii  qcom-fastcv-binaries 1.8.12-0qli1~bpo13+1 all          Qualcomm FastCV - DSP binaries
ii  qcom-fastcv-utils    1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - utilities
=== fcdsp setup ===
27
total 0
drwxrwxrwx  2 root root 580 Dec 23 19:04 .
drwxrwxrwt 15 root root 440 Dec 23 19:04 ..
lrwxrwxrwx  1 root root  76 Dec 23 19:04 example_image.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/example_image.so
lrwxrwxrwx  1 root root  75 Dec 23 19:04 fastrpc_shell_3 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_3
lrwxrwxrwx  1 root root  84 Dec 23 19:04 fastrpc_shell_unsigned_3 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3
lrwxrwxrwx  1 root root  80 Dec 23 19:04 libbenchmark_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libbenchmark_skel.so
lrwxrwxrwx  1 root root  74 Dec 23 19:04 libc++abi.so.1 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++abi.so.1
lrwxrwxrwx  1 root root  56 Dec 23 19:04 libcalculator.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libcalculator.so
lrwxrwxrwx  1 root root  71 Dec 23 19:04 libc++.so.1 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++.so.1
lrwxrwxrwx  1 root root  89 Dec 23 19:04 libcvpdsp_2_1_intermediate.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1_intermediate.so
lrwxrwxrwx  1 root root  76 Dec 23 19:04 libcvpdsp_2_1.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1.so
lrwxrwxrwx  1 root root  76 Dec 23 19:04 libdspCV_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so
lrwxrwxrwx  1 root root  76 Dec 23 19:04 libfastcvadsp.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so
lrwxrwxrwx  1 root root  80 Dec 23 19:04 libfastcvdsp_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so
lrwxrwxrwx  1 root root  56 Dec 23 19:04 libfastcvdsp_stub.so.1 -> /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1
lrwxrwxrwx  1 root root  60 Dec 23 19:04 libfastcvdsp_stub.so.1.8.0 -> /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1.8.0
lrwxrwxrwx  1 root root  44 Dec 23 19:04 libfastcvopt.so.1 -> /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1
lrwxrwxrwx  1 root root  48 Dec 23 19:04 libfastcvopt.so.1.8.0 -> /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1.8.0
lrwxrwxrwx  1 root root  57 Dec 23 19:04 libhap_example.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libhap_example.so
lrwxrwxrwx  1 root root  78 Dec 23 19:04 libhcp_rpc_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libhcp_rpc_skel.so
lrwxrwxrwx  1 root root  79 Dec 23 19:04 libloadalgo_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libloadalgo_skel.so
lrwxrwxrwx  1 root root  60 Dec 23 19:04 libmultithreading.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libmultithreading.so
lrwxrwxrwx  1 root root  86 Dec 23 19:04 libstabilitydomain_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libstabilitydomain_skel.so
lrwxrwxrwx  1 root root  83 Dec 23 19:04 libsysmondomain_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmondomain_skel.so
lrwxrwxrwx  1 root root  88 Dec 23 19:04 libsysmonhvxthrottle_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonhvxthrottle_skel.so
lrwxrwxrwx  1 root root  82 Dec 23 19:04 libsysmonquery_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonquery_skel.so
lrwxrwxrwx  1 root root  77 Dec 23 19:04 libsysmon_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmon_skel.so
lrwxrwxrwx  1 root root  78 Dec 23 19:04 libvpp_svc_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libvpp_svc_skel.so
lrwxrwxrwx  1 root root  77 Dec 23 19:04 ubwcdma_dynlib.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/ubwcdma_dynlib.so
=== compile command & ldd ===
COMPILE_RC=0
	linux-vdso.so.1 (0x0000ffff86e5c000)
	libfastcvopt.so.1 => /lib/aarch64-linux-gnu/libfastcvopt.so.1 (0x0000ffff86a10000)
	libfastcvdsp_stub.so.1 => /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1 (0x0000ffff869a0000)
	libcdsprpc.so.1 => /lib/aarch64-linux-gnu/libcdsprpc.so.1 (0x0000ffff86900000)
	libm.so.6 => /lib/aarch64-linux-gnu/libm.so.6 (0x0000ffff86850000)
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff86690000)
	libglib-2.0.so.0 => /lib/aarch64-linux-gnu/libglib-2.0.so.0 (0x0000ffff86500000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff86e10000)
	libyaml-0.so.2 => /lib/aarch64-linux-gnu/libyaml-0.so.2 (0x0000ffff864c0000)
	libbsd.so.0 => /lib/aarch64-linux-gnu/libbsd.so.0 (0x0000ffff86480000)
	libatomic.so.1 => /lib/aarch64-linux-gnu/libatomic.so.1 (0x0000ffff86450000)
	libpcre2-8.so.0 => /lib/aarch64-linux-gnu/libpcre2-8.so.0 (0x0000ffff86390000)
	libmd.so.0 => /lib/aarch64-linux-gnu/libmd.so.0 (0x0000ffff86360000)
 0x0000000000000001 (NEEDED)             Shared library: [libfastcvopt.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libfastcvdsp_stub.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libcdsprpc.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libm.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
```

### 8.3 新装包与 libfastcvopt-dev 文件
```text
=== package count before/after ===
 1283 /tmp/task7/before_pkgs.txt
 1310 /tmp/task7/after_pkgs.txt
 2593 total
=== newly installed packages ===
binutils
binutils-aarch64-linux-gnu
binutils-common:arm64
gcc
gcc-14
gcc-14-aarch64-linux-gnu
gcc-aarch64-linux-gnu
libasan8:arm64
libbinutils:arm64
libc6-dev:arm64
libcc1-0:arm64
libc-dev-bin
libcrypt-dev:arm64
libctf0:arm64
libctf-nobfd0:arm64
libfastcvopt-dev
libgcc-14-dev:arm64
libgprofng0:arm64
libhwasan0:arm64
libitm1:arm64
liblsan0:arm64
libsframe1:arm64
libtsan2:arm64
libubsan1:arm64
linux-libc-dev
manpages-dev
rpcsvc-proto
=== new packages with versions ===
binutils 2.44-3
binutils-aarch64-linux-gnu 2.44-3
binutils-common 2.44-3
gcc 4:14.2.0-1
gcc-14 14.2.0-19
gcc-14-aarch64-linux-gnu 14.2.0-19
gcc-aarch64-linux-gnu 4:14.2.0-1
libasan8 14.2.0-19
libbinutils 2.44-3
libc6-dev 2.41-12+deb13u6
libcc1-0 14.2.0-19
libc-dev-bin 2.41-12+deb13u6
libcrypt-dev 1:4.4.38-1
libctf0 2.44-3
libctf-nobfd0 2.44-3
libfastcvopt-dev 1.8.12-0qli1~bpo13+1
libgcc-14-dev 14.2.0-19
libgprofng0 2.44-3
libhwasan0 14.2.0-19
libitm1 14.2.0-19
liblsan0 14.2.0-19
libsframe1 2.44-3
libtsan2 14.2.0-19
libubsan1 14.2.0-19
linux-libc-dev 7.3.8-1~bpo13+1
manpages-dev 6.9.1-1
rpcsvc-proto 1.4.3-1+b1
=== dpkg -L libfastcvopt-dev ===
/.
/usr
/usr/include
/usr/include/fastcv
/usr/include/fastcv/fastcv.h
/usr/include/fastcv/fastcvExt.h
/usr/lib
/usr/lib/aarch64-linux-gnu
/usr/lib/aarch64-linux-gnu/pkgconfig
/usr/lib/aarch64-linux-gnu/pkgconfig/qcom-fastcv-binaries.pc
/usr/share
/usr/share/doc
/usr/share/doc/libfastcvopt-dev
/usr/share/doc/libfastcvopt-dev/changelog.Debian.gz
/usr/share/doc/libfastcvopt-dev/copyright
/usr/lib/aarch64-linux-gnu/libfastcvopt.so
```

### 8.4 头文件 API、nm -D 与 fcvSetOperationModeExt 反汇编
```text
=== fastcvExt.h operation mode API ===
// Declarations
//==============================================================================

//------------------------------------------------------------------------------
/// @brief
///    Defines operational mode of interface to allow the end developer to
///    dictate how the target optimized implementation should behave.
//------------------------------------------------------------------------------
typedef enum
{
   /// Target-optimized implementation uses as much QDSP Unit as possible
   /// For general DSP offloading, FASTCV_OP_EXT_QDSP is recommended
   /// For mobile targets, use FASTCV_OP_EXT_QDSP option
   FASTCV_OP_EXT_QDSP,

   /// Target-optimized implementation uses as much Graphics Processing Unit as possible
   FASTCV_OP_EXT_GPU,

   /// Target-optimized implementation uses as much ADSP Unit as possible on supported targets
   /// This mode is supported on IOT target only
   FASTCV_OP_EXT_ADSP,

   /// Target-optimized implementation uses as much CDSP Unit as possible on supported targets
   /// This mode is supported on IOT target only
   FASTCV_OP_EXT_CDSP,

   /// Target-optimized implementation uses as much MDSP Unit as possible on supported targets
   /// This mode is supported on IOT target only
   FASTCV_OP_EXT_MDSP

} fcvOperationModeExt;

//---------------------------------------------------------------------------
/// @brief
///   Selects HW units for all routines at run-time.  Can be called anytime to
///   update choice.
///
/// @param mode
///   See enum for details.
///
/// @return
///   FASTCV_SUCCESS if successful.
///   FASTCV_EFAIL if unsuccessful.
///
/// @ingroup misc
//---------------------------------------------------------------------------

FASTCV_API fcvStatus
fcvSetOperationModeExt( fcvOperationModeExt modeExt );

#ifdef __cplusplus
}//extern "C"
#endif

#endif
=== fastcv.h fcvSetOperationMode/cleanUI ===
950-//---------------------------------------------------------------------------
951-
952-FASTCV_API int
953:fcvSetOperationMode( fcvOperationMode mode );
954-
955-
956-//---------------------------------------------------------------------------
957-/// @brief
958-///    Clean up FastCV resources. Must be called before the program exits.
959-///
960-/// @ingroup misc
961-//---------------------------------------------------------------------------
962-
963-FASTCV_API void
964:fcvCleanUp( void );
965-
966-
967-// -----------------------------------------------------------------------------
=== fastcv.h Deinterleave ===
                     const uint32_t      hh_threshold,
                     const uint32_t      edge_denoise_factor );


//------------------------------------------------------------------------------
/// @brief
///   Performe image deinterleave for unsigned byte data.
///
/// @details
///   Deinterleave color compoentonts from src to dst0 and dst1.
///   Data in src [d0 t0 d1 t1 d2 t2...]
///   Results in dst0 [d0 d1 d2...]
///   Results in dst1 [t0 t1 t2...]
///
/// @param src
///   Input image
///   \n\b NOTE: should be 128-bit aligned.
///
/// @param srcWidth
///   Input image width, number of data pairs. For example, CrCb or CbCr pairs.
///   \n\b NOTE: should be a multiple of 8.
///
/// @param srcHeight
///   Input image height
///
/// @param srcStride
///   Stride of input image (i.e., number of bytes between column 0
///   of row 0 and column 0 of row 1).
///   If left at 0, srcStride is default to srcWidth * 2.
///   \n\b NOTE: should be a multiple of 8.
///
/// @param dst0
///   Pointer to one of the output image. For example,  Cb or Cr components.
///   \n\b NOTE: should be 128-bit aligned.
///
/// @param dst0Stride
///   Stride of one of the output image (i.e., number of bytes between column 0
///   of row 0 and column 0 of row 1).
///   If left at 0, dst0Stride is default to srcWidth.
///   \n\b NOTE: should be a multiple of 8.
///
/// @param dst1
///   Pointer to one of the output image. For example,  Cb or Cr components.
///   \n\b NOTE: should be 128-bit aligned.
///
/// @param dst1Stride
///   Stride of one of the output image (i.e., number of bytes between column 0
///   of row 0 and column 0 of row 1).
///   If left at 0, dst1Stride is default to srcWidth.
///   \n\b NOTE: should be a multiple of 8.
///
/// @return
///   No return value
///
/// @ingroup color_conversion
//------------------------------------------------------------------------------

FASTCV_API void
fcvDeinterleaveu8( const uint8_t* __restrict src,
                   uint32_t                  srcWidth,
                   uint32_t                  srcHeight,
                   uint32_t                  srcStride,
                   uint8_t* __restrict       dst0,
                   uint32_t                  dst0Stride,
                   uint8_t* __restrict       dst1,
                   uint32_t                  dst1Stride );
=== nm -D selected exports ===
00000000000c2e70 T fcvCleanUp
000000000010c160 T fcvDeinterleaveu8
00000000000c2d40 T fcvSetOperationMode
00000000000c2ff0 T fcvSetOperationModeExt
00000000000c2530 T _Z23fcvSetFunctionApiToCore12FCV_API_enum12FCV_IMPL_ext
=== nm -D fcvSetOperationModeExt disassembly ===

/usr/lib/aarch64-linux-gnu/libfastcvopt.so.1:     file format elf64-littleaarch64


Disassembly of section .text:

00000000000c2ff0 <fcvSetOperationModeExt@@Base>:
   c2ff0:	d503233f 	paciasp
   c2ff4:	a9bd7bfd 	stp	x29, x30, [sp, #-48]!
   c2ff8:	910003fd 	mov	x29, sp
   c2ffc:	d11043ff 	sub	sp, sp, #0x410
   c3000:	f90203ff 	str	xzr, [sp, #1024]
   c3004:	f0001621 	adrp	x1, 38a000 <fcvDotProductNorm128x4u8Qa@@Base+0x160ad0>
   c3008:	f9430021 	ldr	x1, [x1, #1536]
   c300c:	f9400022 	ldr	x2, [x1]
   c3010:	f90207e2 	str	x2, [sp, #1032]
   c3014:	d2800002 	mov	x2, #0x0                   	// #0
   c3018:	340009e0 	cbz	w0, c3154 <fcvSetOperationModeExt@@Base+0x164>
   c301c:	7100041f 	cmp	w0, #0x1
   c3020:	54000221 	b.ne	c3064 <fcvSetOperationModeExt@@Base+0x74>  // b.any
   c3024:	52800400 	mov	w0, #0x20                  	// #32
   c3028:	72b00000 	movk	w0, #0x8000, lsl #16
   c302c:	97ff18fd 	bl	89420 <fcvSetOperationMode@plt>
   c3030:	7100001f 	cmp	w0, #0x0
   c3034:	1a9f07e0 	cset	w0, ne	// ne = any
   c3038:	f0001621 	adrp	x1, 38a000 <fcvDotProductNorm128x4u8Qa@@Base+0x160ad0>
   c303c:	f9430021 	ldr	x1, [x1, #1536]
   c3040:	f94207e3 	ldr	x3, [sp, #1032]
   c3044:	f9400022 	ldr	x2, [x1]
   c3048:	eb020063 	subs	x3, x3, x2
   c304c:	d2800002 	mov	x2, #0x0                   	// #0
   c3050:	54000881 	b.ne	c3160 <fcvSetOperationModeExt@@Base+0x170>  // b.any
   c3054:	911043ff 	add	sp, sp, #0x410
   c3058:	a8c37bfd 	ldp	x29, x30, [sp], #48
   c305c:	d50323bf 	autiasp
   c3060:	d65f03c0 	ret
   c3064:	d2808003 	mov	x3, #0x400                 	// #1024
   c3068:	b0001204 	adrp	x4, 304000 <fcvV71_64@@Base+0x8a8>
   c306c:	f90213f3 	str	x19, [sp, #1056]
   c3070:	910023f3 	add	x19, sp, #0x8
   c3074:	f90217f4 	str	x20, [sp, #1064]
   c3078:	b0001214 	adrp	x20, 304000 <fcvV71_64@@Base+0x8a8>
   c307c:	910c8294 	add	x20, x20, #0x320
   c3080:	aa0303e1 	mov	x1, x3
   c3084:	f9021bf5 	str	x21, [sp, #1072]
   c3088:	aa1403e6 	mov	x6, x20
   c308c:	aa1403e5 	mov	x5, x20
   c3090:	f9021ff6 	str	x22, [sp, #1080]
   c3094:	910ce084 	add	x4, x4, #0x338
   c3098:	52800022 	mov	w2, #0x1                   	// #1
   c309c:	aa1303e0 	mov	x0, x19
   c30a0:	90001216 	adrp	x22, 303000 <fcvV8w_64@@Base+0x20>
   c30a4:	913dc2d6 	add	x22, x22, #0xf70
   c30a8:	90001215 	adrp	x21, 303000 <fcvV8w_64@@Base+0x20>
   c30ac:	913e02b5 	add	x21, x21, #0xf80
   c30b0:	97ff44c0 	bl	943b0 <__snprintf_chk@plt>
   c30b4:	aa1303e4 	mov	x4, x19
   c30b8:	aa1603e3 	mov	x3, x22
   c30bc:	aa1503e2 	mov	x2, x21
   c30c0:	52800021 	mov	w1, #0x1                   	// #1
   c30c4:	528000e0 	mov	w0, #0x7                   	// #7
   c30c8:	97ff2582 	bl	8c6d0 <__syslog_chk@plt>
   c30cc:	d2808003 	mov	x3, #0x400                 	// #1024
   c30d0:	b0001204 	adrp	x4, 304000 <fcvV71_64@@Base+0x8a8>
   c30d4:	aa1403e5 	mov	x5, x20
   c30d8:	aa0303e1 	mov	x1, x3
   c30dc:	aa1303e0 	mov	x0, x19
   c30e0:	910e6084 	add	x4, x4, #0x398
   c30e4:	52800022 	mov	w2, #0x1                   	// #1
   c30e8:	97ff44b2 	bl	943b0 <__snprintf_chk@plt>
   c30ec:	aa1303e4 	mov	x4, x19
   c30f0:	aa1603e3 	mov	x3, x22
   c30f4:	aa1503e2 	mov	x2, x21
   c30f8:	52800021 	mov	w1, #0x1                   	// #1
   c30fc:	528000e0 	mov	w0, #0x7                   	// #7
   c3100:	97ff2574 	bl	8c6d0 <__syslog_chk@plt>
   c3104:	d2808003 	mov	x3, #0x400                 	// #1024
   c3108:	b0001204 	adrp	x4, 304000 <fcvV71_64@@Base+0x8a8>
   c310c:	aa1403e5 	mov	x5, x20
   c3110:	aa0303e1 	mov	x1, x3
   c3114:	aa1303e0 	mov	x0, x19
   c3118:	910fc084 	add	x4, x4, #0x3f0
   c311c:	52800022 	mov	w2, #0x1                   	// #1
   c3120:	97ff44a4 	bl	943b0 <__snprintf_chk@plt>
   c3124:	aa1303e4 	mov	x4, x19
   c3128:	aa1603e3 	mov	x3, x22
   c312c:	aa1503e2 	mov	x2, x21
   c3130:	528000e0 	mov	w0, #0x7                   	// #7
   c3134:	52800021 	mov	w1, #0x1                   	// #1
   c3138:	97ff2566 	bl	8c6d0 <__syslog_chk@plt>
   c313c:	f94213f3 	ldr	x19, [sp, #1056]
   c3140:	52800020 	mov	w0, #0x1                   	// #1
   c3144:	f94217f4 	ldr	x20, [sp, #1064]
   c3148:	f9421bf5 	ldr	x21, [sp, #1072]
   c314c:	f9421ff6 	ldr	x22, [sp, #1080]
   c3150:	17ffffba 	b	c3038 <fcvSetOperationModeExt@@Base+0x48>
   c3154:	52808000 	mov	w0, #0x400                 	// #1024
   c3158:	72b00000 	movk	w0, #0x8000, lsl #16
   c315c:	17ffffb4 	b	c302c <fcvSetOperationModeExt@@Base+0x3c>
   c3160:	f90213f3 	str	x19, [sp, #1056]
   c3164:	f90217f4 	str	x20, [sp, #1064]
   c3168:	f9021bf5 	str	x21, [sp, #1072]
   c316c:	f9021ff6 	str	x22, [sp, #1080]
   c3170:	97ff3034 	bl	8f240 <__stack_chk_fail@plt>
   c3174:	d503201f 	nop
   c3178:	d503201f 	nop
   c317c:	d503201f 	nop
```

### 8.5 运行输出（run A..L 的 stdout/stderr/rc）
```text
===== run A stdout =====
FastCV test: mode=extcdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP=3) returned 1
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: MODE_FAIL rc=1 (FASTCV_SUCCESS=0) mismatches=0
===== run A stderr =====
===== run A rc =====
RC_A=2
===== run B stdout =====
FastCV test: mode=extcdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP=3) returned 1
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: MODE_FAIL rc=1 (FASTCV_SUCCESS=0) mismatches=0
===== run B stderr =====
===== run B rc =====
RC_B=2
===== run C stdout =====
FastCV test: mode=extcdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP=3) returned 1
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: MODE_FAIL rc=1 (FASTCV_SUCCESS=0) mismatches=0
===== run C stderr =====
===== run C rc =====
RC_C=2
===== run D stdout =====
FastCV test: mode=extcdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP=3) returned 1
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: MODE_FAIL rc=1 (FASTCV_SUCCESS=0) mismatches=0
===== run D stderr =====
===== run D rc =====
RC_D=2
===== run E stdout =====
FastCV test: mode=extqdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_QDSP=0) returned 0
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=255 (dst0[0..7]=0 0 0 0 0 0 0 0)
RESULT: DATA_FAIL mismatches=255
===== run E stderr =====
===== run E rc =====
RC_E=1
===== run F stdout =====
FastCV test: mode=cpu
fcvSetOperationMode(FASTCV_OP_CPU_PERFORMANCE=3) returned 0
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: PASS
===== run F stderr =====
===== run F rc =====
RC_F=0
===== run G stdout =====
FastCV test: mode=setcore
fcvSetFunctionApiToCore(e_fcvDeinterleaveu8=163, FCV_IMPL_Qdsp_ext=2) called
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: PASS
===== run G stderr =====
===== run G rc =====
RC_G=0
===== run H stdout =====
FastCV test: mode=extqdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_QDSP=0) returned 0
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: PASS
===== run H stderr =====
===== run H rc =====
cat: /tmp/task7/runH.rc: No such file or directory
===== run I stdout =====
FastCV test: mode=extqdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_QDSP=0) returned 0
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=255 (dst0[0..7]=0 0 0 0 0 0 0 0)
RESULT: DATA_FAIL mismatches=255
===== run I stderr =====
===== run I rc =====
cat: /tmp/task7/runI.rc: No such file or directory
===== run J stdout =====
FastCV test: mode=extqdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_QDSP=0) returned 0
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=255 (dst0[0..7]=0 0 0 0 0 0 0 0)
RESULT: DATA_FAIL mismatches=255
===== run J stderr =====
===== run J rc =====
cat: /tmp/task7/runJ.rc: No such file or directory
===== run K stdout =====
FastCV test: mode=extqdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_QDSP=0) returned 0
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: PASS
===== run K stderr =====
===== run K rc =====
cat: /tmp/task7/runK.rc: No such file or directory
===== run L stdout =====
FastCV test: mode=extcdsp
fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP=3) returned 1
call fcvDeinterleaveu8(src,width=16,height=8,srcStride=32,dstStride=16)
deinterleave mismatches=0 (dst0[0..7]=3 17 31 45 59 73 87 101)
RESULT: MODE_FAIL rc=1 (FASTCV_SUCCESS=0) mismatches=0
===== run L stderr =====
===== run L rc =====
cat: /tmp/task7/runL.rc: No such file or directory
```

### 8.6 strace 关键行汇总（openat/ioctl）
```text
===== straceA key lines (fastrpc/cdsp/shell/skel/ioctl) =====
57:4387  19:05:22.455634 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
58:4387  19:05:22.455873 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
59:4387  19:05:22.456211 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe1193538) = 0
60:4387  19:05:22.456459 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe1193538) = 0
61:4387  19:05:22.456654 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe1193538) = 0
===== straceB key lines (fastrpc/cdsp/shell/skel/ioctl) =====
57:4395  19:05:22.533633 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
58:4395  19:05:22.533822 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
59:4395  19:05:22.533954 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffcb442b58) = 0
60:4395  19:05:22.534084 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffcb442b58) = 0
61:4395  19:05:22.534182 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffcb442b58) = 0
===== straceC key lines (fastrpc/cdsp/shell/skel/ioctl) =====
57:4401  19:05:22.566136 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
58:4401  19:05:22.566194 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
59:4401  19:05:22.566244 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffded5d7c8) = 0
60:4401  19:05:22.566298 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffded5d7c8) = 0
61:4401  19:05:22.566335 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffded5d7c8) = 0
===== straceE key lines (fastrpc/cdsp/shell/skel/ioctl) =====
57:4413  19:05:22.631809 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
58:4413  19:05:22.631889 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
59:4413  19:05:22.631964 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d92a8) = 0
60:4413  19:05:22.632023 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d92a8) = 0
61:4413  19:05:22.632066 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d92a8) = 0
71:4413  19:05:22.638779 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
72:4413  19:05:22.639167 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d1758) = 0
73:4413  19:05:22.641017 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
74:4413  19:05:22.641508 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
75:4413  19:05:22.641665 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
76:4413  19:05:22.641850 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
77:4413  19:05:22.641977 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
78:4413  19:05:22.642096 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
79:4413  19:05:22.642214 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
80:4413  19:05:22.642329 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
81:4413  19:05:22.642453 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
82:4413  19:05:22.642573 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
83:4413  19:05:22.642690 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
84:4413  19:05:22.642806 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
85:4413  19:05:22.642926 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
86:4413  19:05:22.643046 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
87:4413  19:05:22.643162 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
88:4413  19:05:22.643278 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
89:4413  19:05:22.643392 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
90:4413  19:05:22.643509 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
91:4413  19:05:22.643629 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
92:4413  19:05:22.643749 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
93:4413  19:05:22.643865 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
94:4413  19:05:22.644410 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffed6d4970) = 18446744071562069504
95:4413  19:05:22.651810 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
===== straceG key lines (fastrpc/cdsp/shell/skel/ioctl) =====
57:4407  19:05:22.585130 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
58:4407  19:05:22.585187 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
59:4407  19:05:22.585260 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffd024d7d8) = 0
60:4407  19:05:22.585322 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffd024d7d8) = 0
61:4407  19:05:22.585378 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffd024d7d8) = 0
===== straceH key lines (fastrpc/cdsp/shell/skel/ioctl) =====
57:4460  19:06:02.521851 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
58:4460  19:06:02.522111 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
59:4460  19:06:02.522357 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed33f848) = 0
60:4460  19:06:02.522509 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed33f848) = 0
61:4460  19:06:02.522613 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed33f848) = 0
71:4460  19:06:02.527202 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
72:4460  19:06:02.527421 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed337cf8) = 0
73:4460  19:06:02.528263 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
74:4460  19:06:02.528495 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = 9
76:4460  19:06:02.530652 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffed33af10) = 0
77:4460  19:06:02.551333 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed337d38) = 0
78:4460  19:06:02.554951 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed337d18) = 0
93:4463  19:06:02.563186 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
94:4463  19:06:02.563378 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
95:4463  19:06:02.563565 openat(AT_FDCWD, "/dsp/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
96:4463  19:06:02.563748 openat(AT_FDCWD, "/dsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
97:4463  19:06:02.563933 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
98:4463  19:06:02.564116 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
99:4463  19:06:02.564301 openat(AT_FDCWD, "libfastcvdsp_skel.so", O_RDONLY) = 14
127:4463  19:06:02.582044 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
128:4463  19:06:02.582459 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
129:4463  19:06:02.582695 openat(AT_FDCWD, "/dsp/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
130:4463  19:06:02.582915 openat(AT_FDCWD, "/dsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
131:4463  19:06:02.583139 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
132:4463  19:06:02.583363 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
133:4463  19:06:02.583590 openat(AT_FDCWD, "libfastcvadsp.so", O_RDONLY) = 14
155:4463  19:06:02.602465 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
156:4463  19:06:02.602734 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
157:4463  19:06:02.602992 openat(AT_FDCWD, "/dsp/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
158:4463  19:06:02.603244 openat(AT_FDCWD, "/dsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
159:4463  19:06:02.603529 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
160:4463  19:06:02.603780 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
161:4463  19:06:02.604032 openat(AT_FDCWD, "libdspCV_skel.so", O_RDONLY) = 14
===== straceI key lines (fastrpc/cdsp/shell/skel/ioctl) =====
57:4448  19:05:41.138767 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
58:4448  19:05:41.138830 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
59:4448  19:05:41.138885 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc627f7a8) = 0
60:4448  19:05:41.138945 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc627f7a8) = 0
61:4448  19:05:41.138984 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc627f7a8) = 0
71:4448  19:05:41.140886 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
72:4448  19:05:41.140974 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc6277c58) = 0
73:4448  19:05:41.141670 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
74:4448  19:05:41.141821 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
75:4448  19:05:41.141882 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
76:4448  19:05:41.141932 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
77:4448  19:05:41.141980 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
78:4448  19:05:41.142026 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
79:4448  19:05:41.142070 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
80:4448  19:05:41.142118 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
81:4448  19:05:41.142164 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
82:4448  19:05:41.142210 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
83:4448  19:05:41.142256 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
84:4448  19:05:41.142300 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
85:4448  19:05:41.142347 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
86:4448  19:05:41.142392 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
87:4448  19:05:41.142438 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
88:4448  19:05:41.142484 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
89:4448  19:05:41.142528 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
90:4448  19:05:41.142572 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
91:4448  19:05:41.142618 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
92:4448  19:05:41.142664 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
93:4448  19:05:41.142708 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
94:4448  19:05:41.142810 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffc627ae70) = 18446744071562069504
95:4448  19:05:41.146463 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
===== straceK key lines (fastrpc/cdsp/shell/skel/ioctl) =====
48:4504  19:06:42.421616 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-quectel-pi-h1.yaml", O_RDONLY) = 4
58:4504  19:06:42.439656 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
59:4504  19:06:42.439931 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
60:4504  19:06:42.440192 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe6886ca8) = 0
61:4504  19:06:42.440445 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe6886ca8) = 0
62:4504  19:06:42.440641 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe6886ca8) = 0
72:4504  19:06:42.451141 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
73:4504  19:06:42.451676 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe687f158) = 0
74:4504  19:06:42.452966 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
75:4504  19:06:42.453543 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = 9
77:4504  19:06:42.457722 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffe6882370) = 0
78:4504  19:06:42.481157 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe687f198) = 0
79:4504  19:06:42.489420 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe687f178) = 0
94:4507  19:06:42.495352 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
95:4507  19:06:42.495508 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
96:4507  19:06:42.495674 openat(AT_FDCWD, "/dsp/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
97:4507  19:06:42.495838 openat(AT_FDCWD, "/dsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
98:4507  19:06:42.496002 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
99:4507  19:06:42.496158 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
100:4507  19:06:42.496322 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so", O_RDONLY) = 14
128:4507  19:06:42.507987 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
129:4507  19:06:42.508188 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
130:4507  19:06:42.508359 openat(AT_FDCWD, "/dsp/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
131:4507  19:06:42.508527 openat(AT_FDCWD, "/dsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
132:4507  19:06:42.508695 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
133:4507  19:06:42.508861 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
134:4507  19:06:42.509032 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so", O_RDONLY) = 14
156:4507  19:06:42.520085 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
157:4507  19:06:42.520263 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
158:4507  19:06:42.520384 openat(AT_FDCWD, "/dsp/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
159:4507  19:06:42.520502 openat(AT_FDCWD, "/dsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
160:4507  19:06:42.520622 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
161:4507  19:06:42.520741 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
162:4507  19:06:42.520861 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so", O_RDONLY) = 14
```

### 8.7 journal / cdsprpcd / dmesg 增量
```text
=== journal for fastcv_extcdsp_test (last 10 min) matching DSP events ===
Dec 23 19:05:08 debian fastcv_extcdsp_test[4330]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:08 debian fastcv_extcdsp_test[4337]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:08 debian fastcv_extcdsp_test[4344]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:08 debian fastcv_extcdsp_test[4351]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffffbd22d4e8  value of cdsp_domain_handle=0
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastrpc_apps_user.c:4385: Error 0x80000600: remote_init failed for domain 100000, errno Success, ioErr -2147482112
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastrpc_apps_user.c:4608: Error 0x80000600: domain_init (-1) failed for domain 100000 (errno Success)
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastrpc_apps_user.c:2040: Error 0x80000600: remote_handle64_open failed for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp (errno Success)
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastcv_lib_log: Q6 initialized failed. Q6 FastCV functions are disabled.
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffffbd22d4e8 cdsp_domain_handle=0
Dec 23 19:05:08 debian fastcv_extcdsp_test[4358]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:05:08 debian fastcv_extcdsp_test[4365]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:08 debian fastcv_extcdsp_test[4372]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:22 debian fastcv_extcdsp_test[4387]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:22 debian fastcv_extcdsp_test[4395]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:22 debian fastcv_extcdsp_test[4401]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:22 debian fastcv_extcdsp_test[4407]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffffadded4e8  value of cdsp_domain_handle=0
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastrpc_apps_user.c:4385: Error 0x80000600: remote_init failed for domain 100000, errno Success, ioErr -2147482112
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastrpc_apps_user.c:4608: Error 0x80000600: domain_init (-1) failed for domain 100000 (errno Success)
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastrpc_apps_user.c:2040: Error 0x80000600: remote_handle64_open failed for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp (errno Success)
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastcv_lib_log: Q6 initialized failed. Q6 FastCV functions are disabled.
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffffadded4e8 cdsp_domain_handle=0
Dec 23 19:05:22 debian fastcv_extcdsp_test[4413]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:05:40 debian fastcv_extcdsp_test[4428]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:40 debian fastcv_extcdsp_test[4428]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffffb061d4e8  value of cdsp_domain_handle=0
Dec 23 19:05:40 debian fastcv_extcdsp_test[4428]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:05:40 debian fastcv_extcdsp_test[4428]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:40 debian fastcv_extcdsp_test[4428]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:40 debian fastcv_extcdsp_test[4428]: apps_std_imp.c:1078: Successfully opened file fastrpc_shell_unsigned_3
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: apps_std_imp.c:1078: Successfully opened file libfastcvdsp_skel.so
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: apps_std_imp.c:1078: Successfully opened file libfastcvadsp.so
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: apps_std_imp.c:1078: Successfully opened file libdspCV_skel.so
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: fastrpc_apps_user.c:2044: remote_handle64_open: Successfully opened handle 0xaaaaf4a5ad60 (remote 0xe937d0) for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp on domain 100000 (spawn time 27877 us, load time 45759 us), num handles 1
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: fastcv_lib_log: End of domain_channel_open for CDSP
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: fastcv_lib_log: Q6 initialized successfully. Q6 FastCV functions mode 2 are enabled.
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffffb061d4e8 cdsp_domain_handle=187651225660768
Dec 23 19:05:41 debian fastcv_extcdsp_test[4428]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffff8659d4e8  value of cdsp_domain_handle=0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastrpc_apps_user.c:4385: Error 0x80000600: remote_init failed for domain 100000, errno Success, ioErr -2147482112
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastrpc_apps_user.c:4608: Error 0x80000600: domain_init (-1) failed for domain 100000 (errno Success)
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastrpc_apps_user.c:2040: Error 0x80000600: remote_handle64_open failed for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp (errno Success)
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastcv_lib_log: Q6 initialized failed. Q6 FastCV functions are disabled.
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffff8659d4e8 cdsp_domain_handle=0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4435]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffff8df0d4e8  value of cdsp_domain_handle=0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastrpc_apps_user.c:4385: Error 0x80000600: remote_init failed for domain 100000, errno Success, ioErr -2147482112
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastrpc_apps_user.c:4608: Error 0x80000600: domain_init (-1) failed for domain 100000 (errno Success)
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastrpc_apps_user.c:2040: Error 0x80000600: remote_handle64_open failed for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp (errno Success)
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastcv_lib_log: Q6 initialized failed. Q6 FastCV functions are disabled.
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffff8df0d4e8 cdsp_domain_handle=0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4440]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffff9686d4e8  value of cdsp_domain_handle=0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastrpc_apps_user.c:4385: Error 0x80000600: remote_init failed for domain 100000, errno Success, ioErr -2147482112
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastrpc_apps_user.c:4608: Error 0x80000600: domain_init (-1) failed for domain 100000 (errno Success)
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastrpc_apps_user.c:2040: Error 0x80000600: remote_handle64_open failed for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp (errno Success)
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastcv_lib_log: Q6 initialized failed. Q6 FastCV functions are disabled.
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffff9686d4e8 cdsp_domain_handle=0
Dec 23 19:05:41 debian fastcv_extcdsp_test[4448]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastrpc_config_parser.c:194: Warning: No DSP library path found for machine [Quectel Pi H1] in any configuration file
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffffbdacd4e8  value of cdsp_domain_handle=0
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: apps_std_imp.c:1078: Successfully opened file fastrpc_shell_unsigned_3
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: apps_std_imp.c:1078: Successfully opened file libfastcvdsp_skel.so
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: apps_std_imp.c:1078: Successfully opened file libfastcvadsp.so
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: apps_std_imp.c:1078: Successfully opened file libdspCV_skel.so
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastrpc_apps_user.c:2044: remote_handle64_open: Successfully opened handle 0xaaaabaddfd60 (remote 0xe8f210) for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp on domain 100000 (spawn time 28750 us, load time 66507 us), num handles 1
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastcv_lib_log: End of domain_channel_open for CDSP
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastcv_lib_log: Q6 initialized successfully. Q6 FastCV functions mode 2 are enabled.
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffffbdacd4e8 cdsp_domain_handle=187650256272736
Dec 23 19:06:02 debian fastcv_extcdsp_test[4460]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastrpc_config_parser.c:116: dsp_lib_paths is qcm6490/Thundercomm/RB3gen2/dsp
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffffa730d4e8  value of cdsp_domain_handle=0
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastrpc_apps_user.c:2044: remote_handle64_open: Successfully opened handle 0xaaaae4f27860 (remote 0xe93350) for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp on domain 100000 (spawn time 20102 us, load time 28556 us), num handles 1
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastcv_lib_log: End of domain_channel_open for CDSP
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastcv_lib_log: Q6 initialized successfully. Q6 FastCV functions mode 2 are enabled.
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffffa730d4e8 cdsp_domain_handle=187650962258016
Dec 23 19:06:26 debian fastcv_extcdsp_test[4483]: fastcv_lib_log: End of domain_channel_close for CDSP
Dec 23 19:06:27 debian fastcv_extcdsp_test[4493]: fastrpc_config_parser.c:116: dsp_lib_paths is qcm6490/Thundercomm/RB3gen2/dsp
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastrpc_config_parser.c:116: dsp_lib_paths is qcm6490/Thundercomm/RB3gen2/dsp
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastcv_lib_log: Begin of domain_channel_open cdsp_domain_handle=0xffffbce9d4e8  value of cdsp_domain_handle=0
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastcv_lib_log: Using KODIAK DSP libs
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastrpc_apps_user.c:3637: open_device_node: opened secure device node /dev/fastrpc-cdsp-secure -> fd 8 for domain 100000, sess 0
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: apps_std_imp.c:1078: Successfully opened file /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastrpc_apps_user.c:2044: remote_handle64_open: Successfully opened handle 0xaaaadde49860 (remote 0xe8f210) for file:///libfastcvdsp_skel.so?fastcvdsp_skel_handle_invoke&_modver=1.0&_dom=cdsp on domain 100000 (spawn time 39382 us, load time 41328 us), num handles 1
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastcv_lib_log: End of domain_channel_open for CDSP
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastcv_lib_log: Q6 initialized successfully. Q6 FastCV functions mode 2 are enabled.
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastcv_lib_log: Begin of domain_channel_close cdsp_domain_handle=0xffffbce9d4e8 cdsp_domain_handle=187650843908192
Dec 23 19:06:42 debian fastcv_extcdsp_test[4504]: fastcv_lib_log: End of domain_channel_close for CDSP
=== cdsprpcd before vs afterH diff ===
--- /tmp/task7/cdsprpcd.before.txt	2026-12-23 19:05:08.371346090 +0900
+++ /tmp/task7/cdsprpcd.afterH.txt	2026-12-23 19:06:02.658898495 +0900
@@ -1,3 +1,23 @@
+Dec 23 18:34:06 debian cdsprpcd[617]: log_config.c:472:file_watcher_thread: Couldn't find file cdsprpcd.farf, errno (No such file or directory) at /usr/share/hexagon-dsp/hexagon/v68;;/usr/lib/rfsa/adsp;/usr/lib/dsp;
+Dec 23 18:34:06 debian cdsprpcd[617]: fastrpc_apps_user.c:1803: Error 0x80000600: remote_handle64_invoke failed for module (null), handle 0xffff94000b70, method 5 on domain 100000 (sc 0x5000000) (errno Success)
+Dec 23 18:34:06 debian cdsprpcd[617]: listener_android.c:363: Warning: listener_start_thread domain support is unavailable on DSP in listener
+Dec 23 18:34:06 debian cdsprpcd[617]: listener_android.c:132: listener thread starting
+Dec 23 18:34:06 debian cdsprpcd[617]: fastrpc_apps_user.c:1803: Error 0x80000600: remote_handle64_invoke failed for module (null), handle 0xaaaade33efc0, method 2 on domain 100000 (sc 0x2020200) (errno Success)
+Dec 23 18:34:06 debian cdsprpcd[617]: fastrpc_apps_user.c:1919: Warning 0x80000600: remote_handle_open_domain: remotectl1 domains not supported for domain 100000
+Dec 23 18:34:06 debian cdsprpcd[617]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xf05acb50 for adsp_default_listener on domain 100000 (spawn time 24696 us, load time 4380 us)
+Dec 23 18:34:06 debian cdsprpcd[617]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xf05acdb0 for adsp_default_listener on domain 100000 (spawn time 1 us, load time 2170 us)
+Dec 23 18:34:06 debian cdsprpcd[617]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xb for '":;./\geteventfd on domain 100000 (spawn time 0 us, load time 0 us)
+Dec 23 18:34:06 debian systemd[1]: Started cdsprpcd.service - cDSP RPC daemon.
+Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
+Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
+Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
+Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
+Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
 Dec 23 18:38:13 debian cdsprpcd[617]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
 Dec 23 18:38:13 debian cdsprpcd[617]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0xa32ec360, sc:0x13050100
 Dec 23 18:52:56 debian systemd[1]: Stopping cdsprpcd.service - cDSP RPC daemon...
@@ -50,3 +70,13 @@
 Dec 23 18:57:15 debian cdsprpcd[607]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xf05accb0 for adsp_default_listener on domain 100000 (spawn time 1 us, load time 2151 us)
 Dec 23 18:57:15 debian cdsprpcd[607]: fastrpc_apps_user.c:1992: remote_handle_open: Successfully opened handle 0xb for '":;./\geteventfd on domain 100000 (spawn time 0 us, load time 0 us)
 Dec 23 18:57:15 debian systemd[1]: Started cdsprpcd.service - cDSP RPC daemon.
+Dec 23 19:05:08 debian cdsprpcd[607]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 19:05:08 debian cdsprpcd[607]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0x8865c360, sc:0x13050100
+Dec 23 19:05:22 debian cdsprpcd[607]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 19:05:22 debian cdsprpcd[607]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0x8865c360, sc:0x13050100
+Dec 23 19:05:41 debian cdsprpcd[607]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 19:05:41 debian cdsprpcd[607]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0x8865c360, sc:0x13050100
+Dec 23 19:05:41 debian cdsprpcd[607]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 19:05:41 debian cdsprpcd[607]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0x8865c360, sc:0x13050100
+Dec 23 19:05:41 debian cdsprpcd[607]: apps_std_imp.c:1172: Warning: apps_std_fopen_with_env failed with 0x2 for fastrpc_shell_unsigned_3 (No such file or directory)
+Dec 23 19:05:41 debian cdsprpcd[607]: mod_table.c:911: Error 0x2: open_mod_table_handle_invoke failed for handle:0x8865c360, sc:0x13050100
=== dmesg before vs afterH diff ===
```

### 8.8 遗留文件与当前安装状态
```text
=== /tmp leftovers (ours) ===
total 308
drwxrwxrwx  2 root root  1340 Dec 23 19:08 .
drwxrwxrwt 15 root root   440 Dec 23 19:08 ..
-rw-rw-rw-  1 root root 23897 Dec 23 19:03 after_pkgs.txt
-rw-rw-rw-  1 root root 23461 Dec 23 19:02 before_pkgs.txt
-rw-rw-rw-  1 root root 11884 Dec 23 19:06 cdsprpcd.afterH.txt
-rw-rw-rw-  1 root root  7140 Dec 23 19:05 cdsprpcd.before.txt
-rw-rw-rw-  1 root root  3012 Dec 23 19:06 dmesg.afterH.txt
-rw-rw-rw-  1 root root  3012 Dec 23 19:05 dmesg.before.txt
-rw-rw-rw-  1 root root   424 Dec 23 19:04 enums.c
-rwxrwxrwx  1 root root 71184 Dec 23 19:08 fastcv_extcdsp_test
-rw-rw-rw-  1 root root  3597 Dec 23 19:04 fastcv_extcdsp_test.c
-rw-rw-rw-  1 root root     0 Dec 23 19:05 journal.before.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runA.err
-rw-rw-rw-  1 root root   272 Dec 23 19:05 runA.out
-rw-rw-rw-  1 root root     7 Dec 23 19:05 runA.rc
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runB.err
-rw-rw-rw-  1 root root   272 Dec 23 19:05 runB.out
-rw-rw-rw-  1 root root     7 Dec 23 19:05 runB.rc
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runC.err
-rw-rw-rw-  1 root root   272 Dec 23 19:05 runC.out
-rw-rw-rw-  1 root root     7 Dec 23 19:05 runC.rc
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runD.err
-rw-rw-rw-  1 root root   272 Dec 23 19:05 runD.out
-rw-rw-rw-  1 root root     7 Dec 23 19:05 runD.rc
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runE.err
-rw-rw-rw-  1 root root   244 Dec 23 19:05 runE.out
-rw-rw-rw-  1 root root     7 Dec 23 19:05 runE.rc
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runF.err
-rw-rw-rw-  1 root root   230 Dec 23 19:05 runF.out
-rw-rw-rw-  1 root root     7 Dec 23 19:05 runF.rc
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runG.err
-rw-rw-rw-  1 root root   251 Dec 23 19:05 runG.out
-rw-rw-rw-  1 root root     7 Dec 23 19:05 runG.rc
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runH.err
-rw-rw-rw-  1 root root   230 Dec 23 19:05 runH.out
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runI.err
-rw-rw-rw-  1 root root   244 Dec 23 19:05 runI.out
-rw-rw-rw-  1 root root     0 Dec 23 19:05 runJ.err
-rw-rw-rw-  1 root root   244 Dec 23 19:05 runJ.out
-rw-rw-rw-  1 root root     0 Dec 23 19:06 runK.err
-rw-rw-rw-  1 root root   230 Dec 23 19:06 runK.out
-rw-rw-rw-  1 root root     0 Dec 23 19:06 runL.err
-rw-rw-rw-  1 root root   272 Dec 23 19:06 runL.out
-rw-rw-rw-  1 root root     0 Dec 23 19:05 straceA.err
-rw-rw-rw-  1 root root   272 Dec 23 19:05 straceA.out
-rw-rw-rw-  1 root root  7496 Dec 23 19:05 straceA.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:05 straceB.err
-rw-rw-rw-  1 root root   272 Dec 23 19:05 straceB.out
-rw-rw-rw-  1 root root  7496 Dec 23 19:05 straceB.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:05 straceC.err
-rw-rw-rw-  1 root root   272 Dec 23 19:05 straceC.out
-rw-rw-rw-  1 root root  7496 Dec 23 19:05 straceC.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:05 straceE.err
-rw-rw-rw-  1 root root   244 Dec 23 19:05 straceE.out
-rw-rw-rw-  1 root root 11442 Dec 23 19:05 straceE.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:05 straceG.err
-rw-rw-rw-  1 root root   251 Dec 23 19:05 straceG.out
-rw-rw-rw-  1 root root  7496 Dec 23 19:05 straceG.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:06 straceH.err
-rw-rw-rw-  1 root root   230 Dec 23 19:06 straceH.out
-rw-rw-rw-  1 root root 18936 Dec 23 19:06 straceH.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:05 straceI.err
-rw-rw-rw-  1 root root   244 Dec 23 19:05 straceI.out
-rw-rw-rw-  1 root root 11442 Dec 23 19:05 straceI.txt
-rw-rw-rw-  1 root root     0 Dec 23 19:06 straceK.err
-rw-rw-rw-  1 root root   230 Dec 23 19:06 straceK.out
-rw-rw-rw-  1 root root 19302 Dec 23 19:06 straceK.txt
=== /tmp/fcdsp ===
total 0
drwxrwxrwx  2 root root 580 Dec 23 19:04 .
drwxrwxrwt 15 root root 440 Dec 23 19:08 ..
lrwxrwxrwx  1 root root  76 Dec 23 19:04 example_image.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/example_image.so
lrwxrwxrwx  1 root root  75 Dec 23 19:04 fastrpc_shell_3 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_3
lrwxrwxrwx  1 root root  84 Dec 23 19:04 fastrpc_shell_unsigned_3 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3
lrwxrwxrwx  1 root root  80 Dec 23 19:04 libbenchmark_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libbenchmark_skel.so
lrwxrwxrwx  1 root root  74 Dec 23 19:04 libc++abi.so.1 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++abi.so.1
lrwxrwxrwx  1 root root  56 Dec 23 19:04 libcalculator.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libcalculator.so
lrwxrwxrwx  1 root root  71 Dec 23 19:04 libc++.so.1 -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libc++.so.1
lrwxrwxrwx  1 root root  89 Dec 23 19:04 libcvpdsp_2_1_intermediate.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1_intermediate.so
lrwxrwxrwx  1 root root  76 Dec 23 19:04 libcvpdsp_2_1.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libcvpdsp_2_1.so
lrwxrwxrwx  1 root root  76 Dec 23 19:04 libdspCV_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so
lrwxrwxrwx  1 root root  76 Dec 23 19:04 libfastcvadsp.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so
lrwxrwxrwx  1 root root  80 Dec 23 19:04 libfastcvdsp_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so
lrwxrwxrwx  1 root root  56 Dec 23 19:04 libfastcvdsp_stub.so.1 -> /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1
lrwxrwxrwx  1 root root  60 Dec 23 19:04 libfastcvdsp_stub.so.1.8.0 -> /usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1.8.0
lrwxrwxrwx  1 root root  44 Dec 23 19:04 libfastcvopt.so.1 -> /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1
lrwxrwxrwx  1 root root  48 Dec 23 19:04 libfastcvopt.so.1.8.0 -> /usr/lib/aarch64-linux-gnu/libfastcvopt.so.1.8.0
lrwxrwxrwx  1 root root  57 Dec 23 19:04 libhap_example.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libhap_example.so
lrwxrwxrwx  1 root root  78 Dec 23 19:04 libhcp_rpc_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libhcp_rpc_skel.so
lrwxrwxrwx  1 root root  79 Dec 23 19:04 libloadalgo_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libloadalgo_skel.so
lrwxrwxrwx  1 root root  60 Dec 23 19:04 libmultithreading.so -> /usr/lib/aarch64-linux-gnu/fastrpc_test/libmultithreading.so
lrwxrwxrwx  1 root root  86 Dec 23 19:04 libstabilitydomain_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libstabilitydomain_skel.so
lrwxrwxrwx  1 root root  83 Dec 23 19:04 libsysmondomain_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmondomain_skel.so
lrwxrwxrwx  1 root root  88 Dec 23 19:04 libsysmonhvxthrottle_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonhvxthrottle_skel.so
lrwxrwxrwx  1 root root  82 Dec 23 19:04 libsysmonquery_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmonquery_skel.so
lrwxrwxrwx  1 root root  77 Dec 23 19:04 libsysmon_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libsysmon_skel.so
lrwxrwxrwx  1 root root  78 Dec 23 19:04 libvpp_svc_skel.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libvpp_svc_skel.so
lrwxrwxrwx  1 root root  77 Dec 23 19:04 ubwcdma_dynlib.so -> /usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/ubwcdma_dynlib.so
=== /tmp fcdsp count ===
27
=== conf.d quectel yaml check ===
(no quectel yaml on board; temporary test yaml removed)
=== installed candidate packages ===
Desired=Unknown/Install/Remove/Purge/Hold
| Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
|/ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||/ Name             Version              Architecture Description
+++-================-====================-============-=====================================================
ii  binutils         2.44-3               arm64        GNU assembler, linker and binary utilities
ii  gcc              4:14.2.0-1           arm64        GNU C compiler
ii  libc6-dev:arm64  2.41-12+deb13u6      arm64        GNU C Library: Development Libraries and Header Files
ii  libfastcvopt-dev 1.8.12-0qli1~bpo13+1 arm64        Qualcomm FastCV - development files
=== fsck-like list /tmp top-level ===
total 32
drwxrwxrwt 15 root       root        440 Dec 23 19:08 .
drwxr-xr-x 18 root       root       4096 Apr 14  2026 ..
drwxrwxrwx  2 root       root        580 Dec 23 19:04 fcdsp
drwxrwxrwt  2 root       root         40 Dec 23 18:57 .font-unix
drwxrwxrwt  2 root       root         80 Dec 23 18:57 .ICE-unix
-rw-rw-rw-  1 root       root       1564 Dec 23 18:58 main_fcv.out
-rw-rw-rw-  1 root       root       7335 Dec 23 18:58 main_fcv.strace
srw-rw-rw-  1 root       root          0 Dec 23 18:57 property-vault.socket
drwxr-xr-x  3 root       video        60 Dec 23 18:57 socket
drwx------  3 root       root         60 Dec 23 18:57 systemd-private-21947a35502744518de21b898607d6b5-bluetooth.service-t1DX0B
drwx------  3 root       root         60 Dec 23 18:57 systemd-private-21947a35502744518de21b898607d6b5-geoclue.service-BkYzJh
drwx------  3 root       root         60 Dec 23 18:57 systemd-private-21947a35502744518de21b898607d6b5-ModemManager.service-rYL5A2
drwx------  3 root       root         60 Dec 23 18:57 systemd-private-21947a35502744518de21b898607d6b5-polkit.service-W8N5uL
drwx------  3 root       root         60 Dec 23 18:57 systemd-private-21947a35502744518de21b898607d6b5-systemd-logind.service-jwi5f1
drwx------  3 root       root         60 Dec 23 18:57 systemd-private-21947a35502744518de21b898607d6b5-upower.service-nVtH5N
drwxrwxrwx  2 root       root       1340 Dec 23 19:08 task7
-r--r--r--  1 p          p            11 Dec 23 18:57 .X0-lock
-r--r--r--  1 Debian-gdm Debian-gdm   11 Dec 23 18:57 .X1024-lock
-r--r--r--  1 Debian-gdm Debian-gdm   11 Dec 23 18:57 .X1025-lock
drwxrwxrwt  2 root       root        120 Dec 23 18:57 .X11-unix
-r--r--r--  1 p          p            11 Dec 23 18:57 .X1-lock
drwxrwxrwt  2 root       root         40 Dec 23 18:57 .XIM-unix
```

### 8.9 完整 strace 原始输出（A/B/C/E/G/H/I/K）
```text
===== straceA.txt (cwd=/tmp, extcdsp) =====
4387  19:05:22.392427 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4387  19:05:22.392988 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.393452 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.394783 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.395914 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4387  19:05:22.396078 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.397318 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4387  19:05:22.397486 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.398649 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4387  19:05:22.398820 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.400182 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4387  19:05:22.400452 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.401766 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.403097 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.404370 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.405837 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.407118 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.415667 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4387  19:05:22.415912 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4387  19:05:22.416607 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4387  19:05:22.417476 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4387  19:05:22.418365 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4387  19:05:22.419123 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4387  19:05:22.419877 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4387  19:05:22.420730 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4387  19:05:22.421628 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4387  19:05:22.422497 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4387  19:05:22.423251 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4387  19:05:22.424141 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4387  19:05:22.425043 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4387  19:05:22.425970 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4387  19:05:22.427020 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4387  19:05:22.428092 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4387  19:05:22.428983 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4387  19:05:22.429934 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4387  19:05:22.430835 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4387  19:05:22.431914 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4387  19:05:22.432823 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4387  19:05:22.433720 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4387  19:05:22.434726 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4387  19:05:22.435631 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4387  19:05:22.436588 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4387  19:05:22.437518 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4387  19:05:22.438495 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4387  19:05:22.439600 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4387  19:05:22.440496 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4387  19:05:22.441401 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4387  19:05:22.442340 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4387  19:05:22.443243 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4387  19:05:22.444159 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4387  19:05:22.445051 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4387  19:05:22.445985 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4387  19:05:22.446894 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4387  19:05:22.447799 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4387  19:05:22.448729 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
4387  19:05:22.454596 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4387  19:05:22.455634 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4387  19:05:22.455873 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4387  19:05:22.456211 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe1193538) = 0
4387  19:05:22.456459 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe1193538) = 0
4387  19:05:22.456654 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe1193538) = 0
4388  19:05:22.468441 +++ exited with 0 +++
4387  19:05:22.483756 +++ exited with 2 +++
===== straceB.txt (cwd=/tmp/fcdsp, extcdsp) =====
4395  19:05:22.490555 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4395  19:05:22.490902 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.491329 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.492569 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.493550 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4395  19:05:22.493645 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.494733 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4395  19:05:22.494830 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.495765 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4395  19:05:22.495856 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.497003 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4395  19:05:22.497182 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.498172 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.498876 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.499637 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.500410 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.501230 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.509918 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4395  19:05:22.510200 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4395  19:05:22.510765 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4395  19:05:22.511436 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4395  19:05:22.512044 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4395  19:05:22.512518 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4395  19:05:22.512991 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4395  19:05:22.513471 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4395  19:05:22.513964 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4395  19:05:22.514444 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4395  19:05:22.514916 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4395  19:05:22.515385 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4395  19:05:22.515858 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4395  19:05:22.516327 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4395  19:05:22.516795 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4395  19:05:22.517274 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4395  19:05:22.517834 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4395  19:05:22.518335 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4395  19:05:22.518811 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4395  19:05:22.519282 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4395  19:05:22.519755 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4395  19:05:22.520555 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4395  19:05:22.521097 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4395  19:05:22.521573 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4395  19:05:22.522104 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4395  19:05:22.522583 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4395  19:05:22.523054 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4395  19:05:22.523528 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4395  19:05:22.524000 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4395  19:05:22.524473 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4395  19:05:22.524944 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4395  19:05:22.525414 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4395  19:05:22.526783 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4395  19:05:22.527275 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4395  19:05:22.527746 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4395  19:05:22.528217 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4395  19:05:22.528689 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4395  19:05:22.529208 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
4395  19:05:22.533112 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4395  19:05:22.533633 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4395  19:05:22.533822 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4395  19:05:22.533954 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffcb442b58) = 0
4395  19:05:22.534084 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffcb442b58) = 0
4395  19:05:22.534182 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffcb442b58) = 0
4396  19:05:22.538031 +++ exited with 0 +++
4395  19:05:22.543868 +++ exited with 2 +++
===== straceC.txt (env=/tmp/fcdsp, extcdsp) =====
4401  19:05:22.550199 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4401  19:05:22.550780 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.550941 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.551389 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.551733 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4401  19:05:22.551788 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.552157 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4401  19:05:22.552208 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.552539 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4401  19:05:22.552587 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.552981 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4401  19:05:22.553059 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.553444 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.553801 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.554173 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.554552 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.554939 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.557502 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4401  19:05:22.557581 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4401  19:05:22.557799 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4401  19:05:22.558049 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4401  19:05:22.558281 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4401  19:05:22.558473 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4401  19:05:22.558663 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4401  19:05:22.558852 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4401  19:05:22.559038 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4401  19:05:22.559224 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4401  19:05:22.559409 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4401  19:05:22.559597 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4401  19:05:22.559781 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4401  19:05:22.559967 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4401  19:05:22.560153 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4401  19:05:22.560341 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4401  19:05:22.560527 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4401  19:05:22.560726 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4401  19:05:22.560915 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4401  19:05:22.561102 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4401  19:05:22.561287 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4401  19:05:22.561474 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4401  19:05:22.561673 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4401  19:05:22.561878 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4401  19:05:22.562366 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4401  19:05:22.562571 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4401  19:05:22.562749 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4401  19:05:22.562922 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4401  19:05:22.563093 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4401  19:05:22.563263 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4401  19:05:22.563434 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4401  19:05:22.563603 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4401  19:05:22.563776 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4401  19:05:22.563945 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4401  19:05:22.564114 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4401  19:05:22.564286 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4401  19:05:22.564460 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4401  19:05:22.564650 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
4401  19:05:22.565897 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4401  19:05:22.566136 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4401  19:05:22.566194 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4401  19:05:22.566244 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffded5d7c8) = 0
4401  19:05:22.566298 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffded5d7c8) = 0
4401  19:05:22.566335 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffded5d7c8) = 0
4402  19:05:22.567691 +++ exited with 0 +++
4401  19:05:22.568422 +++ exited with 2 +++
===== straceE.txt (cwd=/tmp, extqdsp, 无 shell) =====
4413  19:05:22.593880 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.594127 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.594366 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.595036 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.595623 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.595681 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.596335 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.596395 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.596984 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.597043 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.598137 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.598383 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.599450 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.600398 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.601657 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.602851 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.603934 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.610250 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4413  19:05:22.610502 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4413  19:05:22.610997 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4413  19:05:22.611571 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4413  19:05:22.612175 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4413  19:05:22.612671 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4413  19:05:22.613161 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4413  19:05:22.613566 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4413  19:05:22.614043 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4413  19:05:22.614359 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4413  19:05:22.614660 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4413  19:05:22.614961 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4413  19:05:22.615230 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4413  19:05:22.615567 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4413  19:05:22.615963 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4413  19:05:22.616346 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4413  19:05:22.616720 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4413  19:05:22.617139 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4413  19:05:22.617530 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4413  19:05:22.617891 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4413  19:05:22.618205 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4413  19:05:22.618515 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4413  19:05:22.618860 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4413  19:05:22.619173 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4413  19:05:22.619508 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4413  19:05:22.619822 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4413  19:05:22.620131 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4413  19:05:22.620438 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4413  19:05:22.620747 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4413  19:05:22.621059 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4413  19:05:22.622503 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4413  19:05:22.623240 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4413  19:05:22.623742 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4413  19:05:22.624227 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4413  19:05:22.624709 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4413  19:05:22.626210 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4413  19:05:22.627440 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4413  19:05:22.628422 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
4413  19:05:22.631232 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4413  19:05:22.631809 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4413  19:05:22.631889 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4413  19:05:22.631964 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d92a8) = 0
4413  19:05:22.632023 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d92a8) = 0
4413  19:05:22.632066 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d92a8) = 0
4413  19:05:22.633447 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.633641 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/charset.alias", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.633714 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/gconv/gconv-modules.cache", O_RDONLY|O_CLOEXEC) = 8
4413  19:05:22.634695 openat(AT_FDCWD, "/proc/cpuinfo", O_RDONLY) = 8
4413  19:05:22.635161 openat(AT_FDCWD, "/sys/devices/system/cpu/online", O_RDONLY|O_CLOEXEC) = 8
4413  19:05:22.635470 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.635603 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.636249 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4413  19:05:22.637812 openat(AT_FDCWD, "/sys/devices/soc0/soc_id", O_RDONLY) = 8
4413  19:05:22.638779 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4413  19:05:22.639167 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed6d1758) = 0
4413  19:05:22.641017 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4413  19:05:22.641508 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.641665 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.641850 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.641977 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642096 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642214 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642329 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642453 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642573 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642690 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642806 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.642926 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643046 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643162 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643278 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643392 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643509 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643629 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643749 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.643865 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4413  19:05:22.644410 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffed6d4970) = 18446744071562069504
4413  19:05:22.651810 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4415  19:05:22.657037 +++ exited with 0 +++
4413  19:05:22.676193 +++ exited with 1 +++
===== straceG.txt (setcore bypass) =====
4407  19:05:22.573220 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4407  19:05:22.573395 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.573497 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.573764 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.574012 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4407  19:05:22.574053 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.574317 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4407  19:05:22.574354 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.574590 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4407  19:05:22.574626 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.574913 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4407  19:05:22.574970 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.575243 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.575481 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.575735 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.576007 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.576273 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.578245 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4407  19:05:22.578313 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4407  19:05:22.578451 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4407  19:05:22.578621 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4407  19:05:22.578803 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4407  19:05:22.578937 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4407  19:05:22.579070 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4407  19:05:22.579202 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4407  19:05:22.579332 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4407  19:05:22.579461 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4407  19:05:22.579593 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4407  19:05:22.579722 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4407  19:05:22.579851 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4407  19:05:22.579980 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4407  19:05:22.580110 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4407  19:05:22.580240 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4407  19:05:22.580369 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4407  19:05:22.580508 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4407  19:05:22.580637 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4407  19:05:22.580765 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4407  19:05:22.580894 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4407  19:05:22.581022 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4407  19:05:22.581159 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4407  19:05:22.581288 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4407  19:05:22.581427 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4407  19:05:22.581560 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4407  19:05:22.581687 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4407  19:05:22.581980 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4407  19:05:22.582185 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4407  19:05:22.582369 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4407  19:05:22.582545 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4407  19:05:22.582719 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4407  19:05:22.582893 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4407  19:05:22.583064 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4407  19:05:22.583235 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4407  19:05:22.583408 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4407  19:05:22.583582 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4407  19:05:22.583781 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
4407  19:05:22.584916 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4407  19:05:22.585130 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4407  19:05:22.585187 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4407  19:05:22.585260 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffd024d7d8) = 0
4407  19:05:22.585322 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffd024d7d8) = 0
4407  19:05:22.585378 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffd024d7d8) = 0
4408  19:05:22.586730 +++ exited with 0 +++
4407  19:05:22.587361 +++ exited with 0 +++
===== straceH.txt (cwd=/tmp/fcdsp, extqdsp, 成功走 CDSP) =====
4460  19:06:02.486024 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.486807 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.487129 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.488032 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.488827 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.488909 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.489812 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.489899 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.490673 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.490757 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.491712 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.491859 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.492771 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.493561 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.494452 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.495292 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.496167 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.502825 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4460  19:06:02.502967 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4460  19:06:02.503366 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4460  19:06:02.503870 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4460  19:06:02.504405 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4460  19:06:02.504840 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4460  19:06:02.505250 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4460  19:06:02.505661 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4460  19:06:02.506146 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4460  19:06:02.506562 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4460  19:06:02.506976 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4460  19:06:02.507393 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4460  19:06:02.507800 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4460  19:06:02.508212 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4460  19:06:02.508630 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4460  19:06:02.509049 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4460  19:06:02.509466 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4460  19:06:02.509937 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4460  19:06:02.510376 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4460  19:06:02.510807 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4460  19:06:02.511235 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4460  19:06:02.511662 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4460  19:06:02.512138 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4460  19:06:02.512568 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4460  19:06:02.513037 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4460  19:06:02.513478 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4460  19:06:02.513948 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4460  19:06:02.514385 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4460  19:06:02.514820 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4460  19:06:02.515253 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4460  19:06:02.515688 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4460  19:06:02.516120 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4460  19:06:02.516566 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4460  19:06:02.517002 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4460  19:06:02.517435 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4460  19:06:02.517934 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4460  19:06:02.518389 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4460  19:06:02.518874 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
4460  19:06:02.521270 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4460  19:06:02.521851 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4460  19:06:02.522111 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4460  19:06:02.522357 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed33f848) = 0
4460  19:06:02.522509 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed33f848) = 0
4460  19:06:02.522613 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed33f848) = 0
4460  19:06:02.523960 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.524131 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/charset.alias", O_RDONLY) = -1 ENOENT (No such file or directory)
4460  19:06:02.524261 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/gconv/gconv-modules.cache", O_RDONLY|O_CLOEXEC) = 8
4460  19:06:02.524846 openat(AT_FDCWD, "/proc/cpuinfo", O_RDONLY) = 8
4460  19:06:02.525278 openat(AT_FDCWD, "/sys/devices/system/cpu/online", O_RDONLY|O_CLOEXEC) = 8
4460  19:06:02.525566 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.525689 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.526020 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4460  19:06:02.526612 openat(AT_FDCWD, "/sys/devices/soc0/soc_id", O_RDONLY) = 8
4460  19:06:02.527202 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4460  19:06:02.527421 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed337cf8) = 0
4460  19:06:02.528263 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4460  19:06:02.528495 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = 9
4460  19:06:02.528908 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffed33aee0) = 0
4460  19:06:02.530652 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffed33af10) = 0
4460  19:06:02.551333 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed337d38) = 0
4460  19:06:02.554951 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffed337d18) = 0
4460  19:06:02.555953 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffed33ee38) = 18446744071562069504
4460  19:06:02.556895 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffed33ee68 <unfinished ...>
4463  19:06:02.557043 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02d568) = 18446744071562069504
4463  19:06:02.558422 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02d5b8) = 0
4463  19:06:02.559216 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.559619 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.559944 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b418) = 0
4463  19:06:02.560356 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.560711 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 14
4463  19:06:02.561294 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.561604 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.561927 openat(AT_FDCWD, "/lib/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.562223 openat(AT_FDCWD, "/usr/lib/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.562734 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.563186 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.563378 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.563565 openat(AT_FDCWD, "/dsp/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.563748 openat(AT_FDCWD, "/dsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.563933 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.564116 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.564301 openat(AT_FDCWD, "libfastcvdsp_skel.so", O_RDONLY) = 14
4463  19:06:02.564840 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.565247 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 15
4463  19:06:02.565816 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.566007 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.566186 openat(AT_FDCWD, "/lib/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.566364 openat(AT_FDCWD, "/usr/lib/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4463  19:06:02.566723 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.567186 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbc02b480) = 0
4463  19:06:02.567613 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.568260 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.568611 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.569330 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.569711 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.570399 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.570788 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbc02b480) = 0
4463  19:06:02.571314 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.571803 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.572177 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.574746 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.576735 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.577670 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.578223 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.579249 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.579718 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.580393 ioctl(8, FASTRPC_IOCTL_MUNMAP, 0xffffbc02b550) = 0
4463  19:06:02.580851 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.581431 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.582044 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.582459 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.582695 openat(AT_FDCWD, "/dsp/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.582915 openat(AT_FDCWD, "/dsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.583139 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.583363 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.583590 openat(AT_FDCWD, "libfastcvadsp.so", O_RDONLY) = 14
4463  19:06:02.584415 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.584899 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbc02b480) = 0
4463  19:06:02.585317 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.586106 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.586531 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.587353 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.587770 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.588546 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.588987 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbc02b480) = 0
4463  19:06:02.589668 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.590285 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.590697 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.594228 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.596750 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.597853 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.598372 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.599519 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.600067 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.600810 ioctl(8, FASTRPC_IOCTL_MUNMAP, 0xffffbc02b550) = 0
4463  19:06:02.601306 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.601965 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.602465 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.602734 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.602992 openat(AT_FDCWD, "/dsp/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.603244 openat(AT_FDCWD, "/dsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.603529 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.603780 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4463  19:06:02.604032 openat(AT_FDCWD, "libdspCV_skel.so", O_RDONLY) = 14
4463  19:06:02.604549 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.605015 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbc02b480) = 0
4463  19:06:02.605480 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.606282 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.606758 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.607777 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.608255 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.609281 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.609843 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbc02b480) = 0
4463  19:06:02.610454 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.611529 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.612223 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.613518 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.614053 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbc02b670) = 0
4463  19:06:02.615114 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.615846 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.616376 ioctl(8, FASTRPC_IOCTL_MUNMAP, 0xffffbc02b550) = 0
4463  19:06:02.616851 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8) = 0
4463  19:06:02.617539 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbc02b3d8 <unfinished ...>
4460  19:06:02.622311 <... ioctl resumed>) = 0
4460  19:06:02.624329 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffed33f508) = 0
4460  19:06:02.625316 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffed33f4e8) = 0
4460  19:06:02.627830 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffed340f18) = 0
4460  19:06:02.628760 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffed3407d8) = 0
4460  19:06:02.630399 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffed3406e8 <unfinished ...>
4463  19:06:02.631051 <... ioctl resumed>) = 18446744071562069005
4460  19:06:02.631314 <... ioctl resumed>) = 0
4463  19:06:02.633170 +++ exited with 0 +++
4462  19:06:02.635201 +++ exited with 0 +++
4461  19:06:02.641484 +++ exited with 0 +++
4460  19:06:02.644529 +++ exited with 0 +++
===== straceI.txt (env=/tmp/fcdsp, extqdsp, 仅 env) =====
4448  19:05:41.123670 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.123896 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.124041 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.124389 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.124718 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.124767 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.125134 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.125182 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.125508 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.125554 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.125990 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.126072 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.126445 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.126776 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.127128 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.127495 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.127866 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.130467 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4448  19:05:41.130547 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4448  19:05:41.130738 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4448  19:05:41.130964 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4448  19:05:41.131191 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4448  19:05:41.131379 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4448  19:05:41.131564 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4448  19:05:41.131748 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4448  19:05:41.131929 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4448  19:05:41.132111 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4448  19:05:41.132296 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4448  19:05:41.132479 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4448  19:05:41.132661 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4448  19:05:41.132842 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4448  19:05:41.133023 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4448  19:05:41.133206 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4448  19:05:41.133390 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4448  19:05:41.133587 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4448  19:05:41.133794 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4448  19:05:41.133979 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4448  19:05:41.134163 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4448  19:05:41.134346 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4448  19:05:41.134542 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4448  19:05:41.134728 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4448  19:05:41.134920 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4448  19:05:41.135101 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4448  19:05:41.135282 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4448  19:05:41.135464 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4448  19:05:41.135646 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4448  19:05:41.135830 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4448  19:05:41.136011 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4448  19:05:41.136190 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4448  19:05:41.136373 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4448  19:05:41.136553 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4448  19:05:41.136734 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4448  19:05:41.136915 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4448  19:05:41.137097 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4448  19:05:41.137289 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 4
4448  19:05:41.138543 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4448  19:05:41.138767 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4448  19:05:41.138830 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4448  19:05:41.138885 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc627f7a8) = 0
4448  19:05:41.138945 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc627f7a8) = 0
4448  19:05:41.138984 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc627f7a8) = 0
4448  19:05:41.139578 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.139660 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/charset.alias", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.139715 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/gconv/gconv-modules.cache", O_RDONLY|O_CLOEXEC) = 8
4448  19:05:41.139973 openat(AT_FDCWD, "/proc/cpuinfo", O_RDONLY) = 8
4448  19:05:41.140159 openat(AT_FDCWD, "/sys/devices/system/cpu/online", O_RDONLY|O_CLOEXEC) = 8
4448  19:05:41.140277 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.140327 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.140455 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4448  19:05:41.140643 openat(AT_FDCWD, "/sys/devices/soc0/soc_id", O_RDONLY) = 8
4448  19:05:41.140886 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4448  19:05:41.140974 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffc6277c58) = 0
4448  19:05:41.141670 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4448  19:05:41.141821 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.141882 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.141932 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.141980 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142026 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142070 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142118 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142164 openat(AT_FDCWD, "fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142210 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142256 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142300 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142347 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142392 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142438 openat(AT_FDCWD, "/usr/lib/rfsa/adsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142484 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142528 openat(AT_FDCWD, "/usr/lib/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142572 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142618 openat(AT_FDCWD, "fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142664 openat(AT_FDCWD, "/vendor/dsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142708 openat(AT_FDCWD, "/vendor/dsp/cdsp/fastrpc_shell_unsigned", O_RDONLY) = -1 ENOENT (No such file or directory)
4448  19:05:41.142810 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffc627ae70) = 18446744071562069504
4448  19:05:41.146463 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4449  19:05:41.148231 +++ exited with 0 +++
4448  19:05:41.150672 +++ exited with 1 +++
===== straceK.txt (临时 yaml + cwd=/tmp, extqdsp, 成功走 CDSP) =====
4504  19:06:42.370258 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.370859 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.371332 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libfastcvopt.so.1", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.372617 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libfastcvdsp_stub.so.1", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.373785 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.373951 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libcdsprpc.so.1", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.375236 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libm.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.375402 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libm.so.6", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.376566 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/fastcv/libc.so.6", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.376730 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.378296 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/fastcv/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.378572 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libglib-2.0.so.0", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.379909 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libyaml-0.so.2", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.381099 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libbsd.so.0", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.382399 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libatomic.so.1", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.383681 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.384989 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libmd.so.0", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.393814 openat(AT_FDCWD, "/dev/dma_heap/system", O_RDONLY|O_CLOEXEC) = 3
4504  19:06:42.394065 openat(AT_FDCWD, "/sys/firmware/devicetree/base/model", O_RDONLY) = 4
4504  19:06:42.394783 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 4
4504  19:06:42.395645 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-imola.yaml", O_RDONLY) = 4
4504  19:06:42.396528 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-arduino-monza.yaml", O_RDONLY) = 4
4504  19:06:42.397307 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db410c.yaml", O_RDONLY) = 4
4504  19:06:42.398157 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-db820c.yaml", O_RDONLY) = 4
4504  19:06:42.398947 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-cqs-evk.yaml", O_RDONLY) = 4
4504  19:06:42.399728 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-eliza-mtp.yaml", O_RDONLY) = 4
4504  19:06:42.400506 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-glymur-crd.yaml", O_RDONLY) = 4
4504  19:06:42.401289 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hamoa-iot-evk.yaml", O_RDONLY) = 4
4504  19:06:42.402126 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-hawi-mtp.yaml", O_RDONLY) = 4
4504  19:06:42.402902 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq8275-evk.yaml", O_RDONLY) = 4
4504  19:06:42.403686 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-iq9075-evk.yaml", O_RDONLY) = 4
4504  19:06:42.404671 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-kaanapali-mtp.yaml", O_RDONLY) = 4
4504  19:06:42.405613 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-lemans-draco-evk.yaml", O_RDONLY) = 4
4504  19:06:42.406938 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-mahua-crd.yaml", O_RDONLY) = 4
4504  19:06:42.408263 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-maili-mtp.yaml", O_RDONLY) = 4
4504  19:06:42.409497 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-monaco-draco-evk.yaml", O_RDONLY) = 4
4504  19:06:42.410762 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-purwa-iot-evk.yaml", O_RDONLY) = 4
4504  19:06:42.412144 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcm6490-idp.yaml", O_RDONLY) = 4
4504  19:06:42.413068 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs615-ride.yaml", O_RDONLY) = 4
4504  19:06:42.414063 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-qcs8300-ride.yaml", O_RDONLY) = 4
4504  19:06:42.414995 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8775p-ride.yaml", O_RDONLY) = 4
4504  19:06:42.415975 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sa8797p-ride-embedded.yaml", O_RDONLY) = 4
4504  19:06:42.416909 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sdm845-hdk.yaml", O_RDONLY) = 4
4504  19:06:42.417878 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqm-evk.yaml", O_RDONLY) = 4
4504  19:06:42.418820 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-cqs-evk.yaml", O_RDONLY) = 4
4504  19:06:42.419751 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-shikra-iqs-evk.yaml", O_RDONLY) = 4
4504  19:06:42.420688 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-qualcomm-sm8750-mtp.yaml", O_RDONLY) = 4
4504  19:06:42.421616 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-quectel-pi-h1.yaml", O_RDONLY) = 4
4504  19:06:42.422458 openat(AT_FDCWD, "/etc/localtime", O_RDONLY|O_CLOEXEC) = 5
4504  19:06:42.426169 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-radxa-dragon-q6a.yaml", O_RDONLY) = 4
4504  19:06:42.427289 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-db845c.yaml", O_RDONLY) = 4
4504  19:06:42.428373 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb1.yaml", O_RDONLY) = 4
4504  19:06:42.429428 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb2.yaml", O_RDONLY) = 4
4504  19:06:42.430696 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb3gen2.yaml", O_RDONLY) = 4
4504  19:06:42.431893 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rb5.yaml", O_RDONLY) = 4
4504  19:06:42.432952 openat(AT_FDCWD, "/usr/share/hexagon-dsp/conf.d/hexagon-dsp-binaries-thundercomm-rubikpi3.yaml", O_RDONLY) = 4
4504  19:06:42.438670 openat(AT_FDCWD, "/dev", O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_DIRECTORY) = 8
4504  19:06:42.439656 openat(AT_FDCWD, "/dev/fastrpc-adsp-secure", O_RDONLY|O_NONBLOCK) = -1 ENOENT (No such file or directory)
4504  19:06:42.439931 openat(AT_FDCWD, "/dev/fastrpc-adsp", O_RDONLY|O_NONBLOCK) = 9
4504  19:06:42.440192 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe6886ca8) = 0
4504  19:06:42.440445 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe6886ca8) = 0
4504  19:06:42.440641 ioctl(9, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe6886ca8) = 0
4504  19:06:42.443820 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.444167 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/charset.alias", O_RDONLY) = -1 ENOENT (No such file or directory)
4504  19:06:42.444438 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/gconv/gconv-modules.cache", O_RDONLY|O_CLOEXEC) = 8
4504  19:06:42.445665 openat(AT_FDCWD, "/proc/cpuinfo", O_RDONLY) = 8
4504  19:06:42.446856 openat(AT_FDCWD, "/sys/devices/system/cpu/online", O_RDONLY|O_CLOEXEC) = 8
4504  19:06:42.447626 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.447894 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.448561 openat(AT_FDCWD, "/etc/test.conf", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4504  19:06:42.449671 openat(AT_FDCWD, "/sys/devices/soc0/soc_id", O_RDONLY) = 8
4504  19:06:42.451141 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4504  19:06:42.451676 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe687f158) = 0
4504  19:06:42.452966 openat(AT_FDCWD, "/dev/fastrpc-cdsp-secure", O_RDONLY|O_NONBLOCK) = 8
4504  19:06:42.453543 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/fastrpc_shell_unsigned_3", O_RDONLY) = 9
4504  19:06:42.454576 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffe6882340) = 0
4504  19:06:42.457722 ioctl(8, FASTRPC_IOCTL_INIT_CREATE, 0xffffe6882370) = 0
4504  19:06:42.481157 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe687f198) = 0
4504  19:06:42.489420 ioctl(8, FASTRPC_IOCTL_GET_DSP_INFO, 0xffffe687f178) = 0
4504  19:06:42.490460 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffe6886298) = 18446744071562069504
4504  19:06:42.491349 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffe68862c8 <unfinished ...>
4507  19:06:42.491583 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fd568) = 18446744071562069504
4507  19:06:42.492158 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fd5b8) = 0
4507  19:06:42.492484 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.492754 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.492962 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb418) = 0
4507  19:06:42.493194 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.493406 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 14
4507  19:06:42.493843 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.494105 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.494371 openat(AT_FDCWD, "/lib/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.494634 openat(AT_FDCWD, "/usr/lib/libapps_std_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.495005 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.495352 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.495508 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.495674 openat(AT_FDCWD, "/dsp/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.495838 openat(AT_FDCWD, "/dsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.496002 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.496158 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvdsp_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.496322 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvdsp_skel.so", O_RDONLY) = 14
4507  19:06:42.496539 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.496845 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 15
4507  19:06:42.497271 openat(AT_FDCWD, "/lib/aarch64-linux-gnu/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.497422 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.497587 openat(AT_FDCWD, "/lib/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.497769 openat(AT_FDCWD, "/usr/lib/libapps_mem_skel.so", O_RDONLY|O_CLOEXEC) = -1 ENOENT (No such file or directory)
4507  19:06:42.498036 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.498390 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbb3fb480) = 0
4507  19:06:42.498724 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.499207 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.499503 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.499994 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.500302 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.500795 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.501095 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbb3fb480) = 0
4507  19:06:42.501448 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.501869 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.502153 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.503095 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.504751 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.505263 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.505625 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.506200 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.506552 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.506945 ioctl(8, FASTRPC_IOCTL_MUNMAP, 0xffffbb3fb550) = 0
4507  19:06:42.507287 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.507666 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.507987 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.508188 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.508359 openat(AT_FDCWD, "/dsp/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.508527 openat(AT_FDCWD, "/dsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.508695 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.508861 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libfastcvadsp.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.509032 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libfastcvadsp.so", O_RDONLY) = 14
4507  19:06:42.509278 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.509575 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbb3fb480) = 0
4507  19:06:42.509861 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.510358 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.510653 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.511129 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.511450 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.511899 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.512193 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbb3fb480) = 0
4507  19:06:42.512583 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.512991 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.513282 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.514440 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.516599 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.517101 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.517462 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.518054 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.518410 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.518774 ioctl(8, FASTRPC_IOCTL_MUNMAP, 0xffffbb3fb550) = 0
4507  19:06:42.519341 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.519758 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.520085 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.520263 openat(AT_FDCWD, "/usr/lib/dsp/cdsp/cv/v68/KODIAK/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.520384 openat(AT_FDCWD, "/dsp/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.520502 openat(AT_FDCWD, "/dsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.520622 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/cdsp/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.520741 openat(AT_FDCWD, "/usr/share/hexagon-dsp/hexagon/v68/libdspCV_skel.so", O_RDONLY) = -1 ENOENT (No such file or directory)
4507  19:06:42.520861 openat(AT_FDCWD, "/usr/share/hexagon-dsp/qcm6490/Thundercomm/RB3gen2/dsp/cdsp/libdspCV_skel.so", O_RDONLY) = 14
4507  19:06:42.521116 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.521420 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbb3fb480) = 0
4507  19:06:42.521698 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.522200 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.522480 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.522929 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.523226 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.523645 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.523941 ioctl(8, FASTRPC_IOCTL_MMAP, 0xffffbb3fb480) = 0
4507  19:06:42.524230 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.524608 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.524893 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.525408 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.525756 ioctl(3, DMA_HEAP_IOCTL_ALLOC, 0xffffbb3fb670) = 0
4507  19:06:42.526195 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.526548 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.526862 ioctl(8, FASTRPC_IOCTL_MUNMAP, 0xffffbb3fb550) = 0
4507  19:06:42.527118 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8) = 0
4507  19:06:42.527490 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffbb3fb3d8 <unfinished ...>
4504  19:06:42.531663 <... ioctl resumed>) = 0
4504  19:06:42.533082 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffe6886968) = 0
4504  19:06:42.534279 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffe6886948) = 0
4504  19:06:42.536886 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffe6888378) = 0
4504  19:06:42.537777 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffe6887c38) = 0
4504  19:06:42.538780 ioctl(8, FASTRPC_IOCTL_INVOKE, 0xffffe6887b48 <unfinished ...>
4507  19:06:42.539047 <... ioctl resumed>) = 18446744071562069005
4504  19:06:42.539142 <... ioctl resumed>) = 0
4507  19:06:42.539923 +++ exited with 0 +++
4506  19:06:42.540832 +++ exited with 0 +++
4505  19:06:42.552961 +++ exited with 0 +++
4504  19:06:42.555847 +++ exited with 0 +++
```

### 8.10 最小 C 客户端源码（板端 /tmp/task7/fastcv_extcdsp_test.c）
```c
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <dlfcn.h>
#include <fastcv/fastcv.h>
#include <fastcv/fastcvExt.h>

#define W 16
#define H 8
#define SRC_STRIDE (W * 2)
#define DST_STRIDE W

static void *aligned_buf(size_t n)
{
    void *p = NULL;
    if (posix_memalign(&p, 128, n) != 0)
        return NULL;
    memset(p, 0, n);
    return p;
}

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "extcdsp";
    int mode_rc = -999;

    printf("FastCV test: mode=%s\n", mode);
    fflush(stdout);

    if (strcmp(mode, "extcdsp") == 0) {
        mode_rc = (int)fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP);
        printf("fcvSetOperationModeExt(FASTCV_OP_EXT_CDSP=%d) returned %d\n",
               (int)FASTCV_OP_EXT_CDSP, mode_rc);
    } else if (strcmp(mode, "extqdsp") == 0) {
        mode_rc = (int)fcvSetOperationModeExt(FASTCV_OP_EXT_QDSP);
        printf("fcvSetOperationModeExt(FASTCV_OP_EXT_QDSP=%d) returned %d\n",
               (int)FASTCV_OP_EXT_QDSP, mode_rc);
    } else if (strcmp(mode, "cpu") == 0) {
        mode_rc = fcvSetOperationMode(FASTCV_OP_CPU_PERFORMANCE);
        printf("fcvSetOperationMode(FASTCV_OP_CPU_PERFORMANCE=%d) returned %d\n",
               (int)FASTCV_OP_CPU_PERFORMANCE, mode_rc);
    } else if (strcmp(mode, "setcore") == 0) {
        typedef void (*set_core_fn)(int api, int core);
        set_core_fn fn = (set_core_fn)dlsym(RTLD_DEFAULT,
            "_Z23fcvSetFunctionApiToCore12FCV_API_enum12FCV_IMPL_ext");
        if (!fn) {
            printf("dlsym fcvSetFunctionApiToCore failed: %s\n", dlerror());
            mode_rc = -1;
        } else {
            fn((int)e_fcvDeinterleaveu8, (int)FCV_IMPL_Qdsp_ext);
            printf("fcvSetFunctionApiToCore(e_fcvDeinterleaveu8=%d, FCV_IMPL_Qdsp_ext=%d) called\n",
                   (int)e_fcvDeinterleaveu8, (int)FCV_IMPL_Qdsp_ext);
            mode_rc = FASTCV_SUCCESS;
        }
    } else {
        printf("unknown mode\n");
        return 64;
    }
    fflush(stdout);

    uint8_t *src = aligned_buf((size_t)SRC_STRIDE * H);
    uint8_t *dst0 = aligned_buf((size_t)DST_STRIDE * H);
    uint8_t *dst1 = aligned_buf((size_t)DST_STRIDE * H);
    if (!src || !dst0 || !dst1) {
        printf("allocation failed\n");
        return 70;
    }
    for (int i = 0; i < SRC_STRIDE * H; i++)
        src[i] = (uint8_t)((i * 7 + 3) & 0xff);

    printf("call fcvDeinterleaveu8(src,width=%d,height=%d,srcStride=%d,dstStride=%d)\n",
           W, H, SRC_STRIDE, DST_STRIDE);
    fflush(stdout);
    fcvDeinterleaveu8(src, W, H, SRC_STRIDE, dst0, DST_STRIDE, dst1, DST_STRIDE);

    int mismatches = 0;
    for (int r = 0; r < H; r++) {
        for (int c = 0; c < W; c++) {
            uint8_t exp0 = src[r * SRC_STRIDE + 2 * c];
            uint8_t exp1 = src[r * SRC_STRIDE + 2 * c + 1];
            if (dst0[r * DST_STRIDE + c] != exp0) mismatches++;
            if (dst1[r * DST_STRIDE + c] != exp1) mismatches++;
        }
    }
    printf("deinterleave mismatches=%d (dst0[0..7]=%u %u %u %u %u %u %u %u)\n",
           mismatches,
           dst0[0], dst0[1], dst0[2], dst0[3], dst0[4], dst0[5], dst0[6], dst0[7]);
    fcvCleanUp();
    free(src); free(dst0); free(dst1);

    if (mode_rc != FASTCV_SUCCESS) {
        printf("RESULT: MODE_FAIL rc=%d (FASTCV_SUCCESS=%d) mismatches=%d\n",
               mode_rc, (int)FASTCV_SUCCESS, mismatches);
        return 2;
    }
    if (mismatches != 0) {
        printf("RESULT: DATA_FAIL mismatches=%d\n", mismatches);
        return 1;
    }
    printf("RESULT: PASS\n");
    return 0;
}
```
