# Yocto 侧 quectel-ota 完整机制拆解（只读调研）

- 调研对象：`/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/layers/meta-quectel/recipes-quectel/quectel-ota/`
- 日期：2026-12-29
- 性质：只读静态分析 + 引用配方自带测试文档；未编译、未烧录、未上板
- **引用约定**：本次调研工具（read）输出不带行号，因此证据以「`文件` + 函数/锚点 + 逐字片段」定位，不编造行号。文末给出 `grep -n` 命令，可在宿主机一次性补齐行号。
- **范围限制**：本会话无 shell/grep/ls，跨层（image / wic / fstab / sudoers / ln-i18n）引用无法在本层内穷举，已逐条标 `未确认` 并给出待执行 grep 清单。

---

## 1. 摘要（结论先行）

1. **不是 A/B 双分区**，而是**单 btrfs 分区（`/dev/sda3`）内的多子卷快照切换**：每次升级用 `btrfs subvolume snapshot <当前子卷> <新子卷>` 克隆一份根文件系统；`@backup` 是升级前安全网。
2. **启动选卷在 initramfs 完成**：`files/ota` 被装成 `/init.d/92-ota`（initramfs-framework 模块 `ota`），读 btrfs **top-level** 的 `/opt/current_vol` 决定挂哪个子卷；带一套**文件计数式 A/B 回退**（`boot_attempts` / `boot_fail_vol` / 阈值 3），由 rootfs 里 systemd `quectel-ota.service` 跑 `ota_run`（无参数）确认启动成功后清计数。
3. **升级失败回滚**靠子卷根下的 `/restore_flag`：升级脚本非 0 或中断即 reboot，initramfs 见 flag 直接挂 `@backup`；在 `@backup` 上运行的 `ota_run` 会删掉坏子卷、从 `@backup` 重建、恢复该子卷 `/opt` 里的内核备份并 reboot。
4. **内核升级只替换 ESP/`/efi` 上的单个 UKI**（`/efi/EFI/Linux/linux-qcm6490-idp.efi`），**不动 `/lib/modules`**，这是实测踩过的黑屏根因（vermagic 只认 release 段）。DTB 是否单独升级：**未确认**（UKI 内嵌 DTB，本组件无独立 DTB 路径）。
5. **主要移植耦合点**：硬编码 `/dev/sda3`、硬编码子卷名、initramfs-framework hook 机制、`/var/persist/fct_done_flag` 工厂标志、systemd `ConditionPathExists`、硬编码 UKI 文件名、自定义 i18n（ln-i18n）。**未发现** U-Boot 环境变量 / `fw_setenv` / opkg / rpm / mender 依赖。
6. **配方内存在跨文件命名不一致（需注意）**：`ota_run.sh` 默认 `WORK_SUBVOL=@V0`，initramfs `files/ota` 默认 `WORK_SUBVOL=@system`，而 `files/current_vol` 预置内容是 **`@V1`**（不是空文件）。详见 §5 与 §7。

---

## 2. 证据采集范围与限制

已通读（本层全部）：

| 文件 | 状态 |
|---|---|
| `README.md`（425 行） | 已全读 |
| `OTA-kernel-upgrade-test.md`（410 行） | 已全读 |
| `quectel-ota.bb` | 已全读 |
| `initramfs-framework_1.0.bbappend` | 已全读 |
| `initramfs-rootfs-image.bbappend` | 已全读 |
| `files/ota`（149 行） | 已全读 |
| `files/ota_run.sh`（1028 行） | 已全读 |
| `files/system_upgrade.sh` | 已全读 |
| `files/ota_kernel_install.sh` | 已全读 |
| `files/current_vol` | 已读：内容为 `@V1`（**非空**） |
| `files/quectel-ota.service` | 已全读 |
| `files/ota_gui.py`（1367 行） | 已全读（分 3 段） |
| `files/ota-gui.desktop` | 已全读 |
| `files/locale/en/LC_MESSAGES/quectel-ota-gui.mo` | 二进制 .mo，未展开；配方里被装到 `/usr/share/locale/en/LC_MESSAGES/quectel-ota-gui.mo` |

跨层尝试过但**不存在**的路径（据此不臆造）：
- `layers/meta-quectel/wic/quectel.wks` → ENOENT
- `layers/meta-quectel/recipes-core/images/quectel-image.bb` → ENOENT

已读的跨层文件：
- `layers/meta-quectel/conf/layer.conf`（确认 `BBFILES += recipes-*/*/*.bb{,append}`、`include conf/deb-track/versions.inc`、`include conf/quectel-os-dim.inc`；不涉及 OTA 布局）

**未确认清单**（无 grep/无镜像布局文件，交 lead 侧补）见 §9。

---

## 3. 架构总览

### 3.1 分区 / 子卷 / 挂载图（文本）

```
/dev/sda3  ── btrfs ──────────────────────────────────────────────────────────
  top-level (subvolid=5)
  │  运行期挂载点: /mnt/top            (ota_run.sh: mount_top)
  │  启动期挂载点: /mnt/top_root       (files/ota: mount -o subvolid=5)
  │
  ├── opt/                            ← top-level 上的共享元数据目录（跨子卷持久）
  │     ├── current_vol               (内容形如 @V2；预置 "@V1")
  │     ├── history_ver               (过渡标记，值为旧 WORK_SUBVOL)
  │     ├── boot_attempts             (A/B 启动尝试计数，rootfs 成功后删除)
  │     ├── boot_fail_vol             (已判死的子卷名，rootfs 成功后删除)
  │     └── boot_fail_threshold       (可选，默认 3)
  │
  ├── @V0   (ota_run.sh 的 WORK_SUBVOL 默认值) ── 内含一套完整 rootfs
  ├── @V1   (files/current_vol 预置值；测试文档中 init 后即为 @V1)
  ├── @system (initramfs files/ota 的 WORK_SUBVOL 默认值)
  ├── @V2, @V3 ... (历史版本，命名规则 ^@[a-zA-Z0-9._-]+$)
  └── @backup (升级前/手动备份的安全网子卷)

另一个视角：每个子卷内部也有 /opt（不同对象！）
  子卷内 /opt/
    ├── system_upgrade.sh             (升级脚本，升级 STEP3 执行)
    ├── kernel_upgrade/linux-qcm6490-idp.efi(.md5)   (待刷写内核暂存)
    ├── linux-qcm6490-idp.efi(.md5)   (该版本对应的内核备份，供 rollback 还原)
    └── ...
  ⚠ 同名 "/opt" 有两义：以 top-level 挂载点访问 → 共享元数据；
     在运行中的 rootfs 里访问 → 当前子卷内的 /opt。

ESP / EFI 分区（运行期挂载在 /efi；是否独立分区本层未证明：未确认）
  └── /efi/EFI/Linux/
        ├── linux-qcm6490-idp.efi            (当前启动的 UKI)
        ├── linux-qcm6490-idp-original.efi   (init 时保存的出厂内核紧急镜像)
        ├── linux-qcm6490-idp-original.efi.md5
        └── linux-qcm6490-idp.bk.efi         (restore 过程中的临时备份)
```

证据：
- `files/ota`：`TOP_DIR=/mnt/top_root` / `OTA_INFO_DIR=opt` / `WORK_SUBVOL=@system` / `BACKUP_SUBVOL=@backup`；`mount -t btrfs -o subvolid=5 /dev/sda3 $TOP_DIR`；`BOOT_ATTEMPTS_FILE="$OTA_INFO_DIR/boot_attempts"`、`BOOT_FAIL_VOL_FILE="$OTA_INFO_DIR/boot_fail_vol"`、`DEFAULT_BOOT_FAIL_THRESHOLD=3`；`WORK_SUBVOL=$(tr -d '\r\n' < "$TOP_DIR/$OTA_INFO_DIR/current_vol" ...)`；挂载 `mount -t btrfs -o subvol=$SUBVOL /dev/sda3 $ROOTFS_DIR`（`WORK_DIR=/mnt/def_root`、`BACKUP_DIR=/mnt/backup_root`）。
- `files/ota_run.sh` 头常量：`TOP_DIR=/mnt/top`、`OTA_INFO_DIR=opt`、`WORK_SUBVOL=@V0`、`BACKUP_SUBVOL=@backup`、`UPGRADE_SCRIPT=/opt/system_upgrade.sh`、`EFI_KERNEL="/efi/EFI/Linux/linux-qcm6490-idp.efi"`、`BACKUP_KERNEL="/opt/linux-qcm6490-idp.efi"`、`EFI_KERNEL_BK="/efi/EFI/Linux/linux-qcm6490-idp.bk.efi"`、`ORI_KERNEL="/efi/EFI/Linux/linux-qcm6490-idp-original.efi"`。
- `files/current_vol`：文件内容 `@V1`；配方 `quectel-ota.bb` `install -m 0644 ${S}/current_vol ${D}/opt/current_vol`。
- `README.md` §"Btrfs 子卷布局"（`@V0`/`@V1`/`@backup`/`opt/` + `current_vol`/`history_ver`/`linux-qcm6490-idp.efi*`）。

### 3.2 启动流程图（文本）

```
上电 → 固件 → UKI 启动 → initramfs (initramfs-framework)
        │
        ├─ 识别模块 ota (files/ota 装为 /init.d/92-ota)；ota_enabled() 恒返回 0
        ▼
   ota_run()  [files/ota]
        │  mount subvolid=5 /dev/sda3 → /mnt/top_root
        │  读 top-level/opt/current_vol → WORK_SUBVOL（缺文件则用默认 @system，AB_MODE=0）
        ▼
   子卷目录存在? ──否──→ 挂 top-level (降级运行，提示"SYSTEM WILL RUN IN ROOT FILE SYSTEM")
        │是
        ├─ $WORK_SUBVOL 内存在 /restore_flag ?
        │        └─是→ 挂 @backup (BACKUP_DIR=/mnt/backup_root)
        │
        └─否 (AB_MODE=1，current_vol 存在才走)：
               ├─ boot_fail_vol == WORK_SUBVOL ?
               │       └─是→ 直接挂 @backup（不再递增，避免重启环）
               ├─ boot_attempts >= THRESHOLD(默认3) ?
               │       └─是→ 写 boot_fail_vol=WORK_SUBVOL、boot_attempts=0 → 挂 @backup
               └─否→ attempts+1 写回 → 挂 WORK_SUBVOL
        │
        ▼  挂载失败 → ROOTFS_DIR=$TOP_DIR（top-level 降级）
   initramfs 后续 switch_root 到 ROOTFS_DIR（ROOTFS_DIR 如何被框架消费：未确认）
        │
        ▼
   rootfs 起来 → systemd 启动 quectel-ota.service
        │  ConditionPathExists=/var/persist/fct_done_flag
        │  After=local-fs.target, Type=oneshot, ExecStart=/usr/sbin/ota_run
        ▼
   ota_run (无参数) → main()
        ├─ btrfs filesystem resize max /
        ├─ 当前 root 是 @backup ? → yes: restore_from_backup (删 WORK_SUBVOL、@backup→WORK_SUBVOL 重建、恢复内核、boot_confirm、reboot)
        └─ 否则 check_subvol:
              ├─ WORK_SUBVOL 存在 → check_history_flag; boot_confirm → 删 boot_attempts 与 boot_fail_vol（"启动成功确认"）
              └─ 不存在 → 打印 "Skip init btrfs auto backup ,run ota_run init first"（不自动 init）
```

（注意：`ota_run` 顶层在 `main()` 之前会先检查 `FCT_FLAG="/var/persist/fct_done_flag"`，不存在直接 `exit 1`；且 `cur_subvol` 为空时 `return 0`，因此"启动确认"依赖 systemd 服务真正跑到 `main()`。）

### 3.3 升级时序图（文本）

```
用户: ota_run upgrade @Vn   (GUI: run_ota_stream("upgrade", "@Vn"))
  │  前置: fct_done_flag 存在；root 挂载为 btrfs subvol 且 == current_vol 指向的 WORK_SUBVOL
  │  校验: 名称 ^@[a-zA-Z0-9._-]+$；禁 @backup*；btrfs subvolume list 里不存在
  ▼
[STEP1] create_backup_snapshot
        ├─ check_history_flag: 若有 history_ver=H → 删 H 子卷 → snapshot @backup→H → 删 history_ver
        ├─ 备份 EFI 内核 md5 + copy_on_write 到子卷内 /opt/linux-qcm6490-idp.efi(.md5)
        ├─ 删除旧 @backup，snapshot $WORK_SUBVOL → @backup
[STEP2] touch /restore_flag   (写进当前子卷)
[STEP3] bash /opt/system_upgrade.sh
        ├─ 非 0 → [ERROR] reboot 回滚（initramfs 见 restore_flag → 挂 @backup）
        └─ 0 → echo @Vn > /version
[STEP4] 若 /opt/kernel_upgrade/linux-qcm6490-idp.efi(.md5) 存在且 md5sum -c 通过:
        ├─ copy_on_write → 子卷内 /opt/linux-qcm6490-idp.efi(.md5)
        ├─ rm /opt/kernel_upgrade/*
        └─ restore_kernel_from_subvol /  → dd 到 /efi/EFI/Linux/*.efi，MD5 校验，失败重试 3 次（先存 .bk）
[STEP5] top-level/opt/history_ver 写入旧 $WORK_SUBVOL
[STEP6] top-level/opt/current_vol 写入 @Vn   （原子 mv）
[STEP7] rm /restore_flag
[STEP8] snapshot $WORK_SUBVOL → @Vn          （新子卷）
[STEP9] 倒计时 5s → reboot -f
  ▼
重启 → initramfs 读 current_vol=@Vn，attempts+1，挂 @Vn → 正常进 userspace
  ▼
quectel-ota.service 跑 ota_run → main → 确认 WORK_SUBVOL 存在 → boot_confirm（清 boot_attempts/boot_fail_vol）
  │  （若 @Vn 起不来：3 次后 initramfs 判死并切 @backup；@backup 上 ota_run 自动 restore_from_backup）
```

失败/恢复分支证据（`files/ota_run.sh`）：
- `system_upgrade()`：`bash "$UPGRADE_SCRIPT"; ret=$?; if [ $ret -ne 0 ]; then ... reboot`。
- `on_interrupt()`（`trap on_interrupt INT TERM`）：`touch /restore_flag` → `sync` → `reboot`（Ctrl+C 也走回滚）。
- `restore_from_backup()` 两段式：在 WORK_SUBVOL 上仅 `touch /restore_flag; reboot`；在 `@backup` 上才 `btrfs subvolume delete $TOP_DIR/$WORK_SUBVOL` → `btrfs subvolume snapshot $TOP_DIR/$BACKUP_SUBVOL $TOP_DIR/$WORK_SUBVOL` → `restore_kernel_from_subvol /` → `boot_confirm` → `reboot`。
- `roll_back_to_subvol()`：`restore_kernel_from_subvol $TARGET_SUBVOL`（取目标子卷内 `/opt/linux-qcm6490-idp.efi(.md5)`）→ 写 `current_vol=@目标` → reboot；**不清 restore_flag / boot_attempts**（依赖下次启动 boot_confirm 清计数）。
- `restore_kernel_from_subvol()`：`md5sum` 校验 + `.bk` 备份 + `dd if=$SUBVOL_KERNEL of=$TMP_NEW bs=4M conv=fsync` + `mv` + 最多 3 次重试；失败返回 1。
- `copy_on_write()`：`cp -a --reflink=auto` 到 `.tmp.$$` → 源/目标 MD5 比对 → `mv`（btrfs reflink 时几乎瞬时）。

---

## 4. 逐文件职责

| 文件 | 安装位置 | 职责 |
|---|---|---|
| `quectel-ota.bb` | — | 打包全部脚本/服务/GUI/翻译；`inherit systemd`，`SYSTEMD_AUTO_ENABLE=enable`；`RDEPENDS=python3 bash ln-i18n`，`RRECOMMENDS=gtk+3 python3-pygobject python3-pycairo`；`PACKAGE_NO_LOCALE=1` + `FILES:${PN}-locale=""` 让英文 `.mo` 留在主包；`do_install` 里有一行 `sleep 10`（可疑，待清理/原因未确认） |
| `initramfs-framework_1.0.bbappend` | — | 把 `files/ota` 装成 `/init.d/92-ota`；定义新包 `initramfs-module-ota`（`RDEPENDS=${PN}-base`） |
| `initramfs-rootfs-image.bbappend` | — | `PACKAGE_INSTALL += "initramfs-module-ota"`（把 OTA hook 塞进 initramfs 镜像） |
| `files/ota` | `/init.d/92-ota` | initramfs 阶段选卷/挂载/回退计数/restore_flag 处理；导出 `ota_enabled()`（恒 0）与 `ota_run()` |
| `files/ota_run.sh` | `/usr/sbin/ota_run` | 运行期主 CLI：`init/backup/current/list/restore/upgrade/rollback/delete` + 无参数 `main()`（启动确认、历史整理、@backup 自动还原）；systemd 服务 ExecStart |
| `files/system_upgrade.sh` | `/opt/system_upgrade.sh`（子卷内） | 升级动作"模板"：`wait_for_network`、`sync_time`、`apt update && apt upgrade -y`；由 `bash` 执行 |
| `files/ota_kernel_install.sh` | `/usr/sbin/ota_kernel_install` | 内核暂存助手：`<efi>` → `/opt/kernel_upgrade/linux-qcm6490-idp.efi(.md5)` + `md5sum -c` 自检；`install-script <sh>` → 替换 `/opt/system_upgrade.sh`（备份为 `.bak.<时间戳>`） |
| `files/current_vol` | `/opt/current_vol` | 初始值为 `@V1`（**内容非空**），作为首次启动的选卷指示 |
| `files/quectel-ota.service` | `/lib/systemd/system/quectel-ota.service` | oneshot，`After=local-fs.target`，`ConditionPathExists=/var/persist/fct_done_flag`，`ExecStart=/usr/sbin/ota_run`，`WantedBy=multi-user.target` |
| `files/ota_gui.py` | `/usr/bin/quectel-ota-gui` | GTK3 GUI（TimeCapsule）：调 `ota_run` 各子命令 + `ota_kernel_install`；GUI 侧只读状态、不改子卷 |
| `files/ota-gui.desktop` / `ota-gui.svg` | `/usr/share/applications/`、`/usr/share/icons/hicolor/scalable/apps/` | 桌面入口 `Exec=/usr/bin/quectel-ota-gui` |
| `files/locale/en/LC_MESSAGES/quectel-ota-gui.mo` | `/usr/share/locale/en/LC_MESSAGES/quectel-ota-gui.mo` | 英文翻译（msgid 为中文原文；zh_CN 无需 mo） |

---

## 5. 六问逐条回答

### Q1 分区布局与文件系统

- **分区**：唯一硬编码 btrfs 设备 `/dev/sda3`（`files/ota`、`ota_run.sh` 的 `mount_top()`：`mount -t btrfs /dev/sda3 "$TOP_DIR"` 与 initramfs 的 `mount -t btrfs -o subvolid=5 /dev/sda3 $TOP_DIR`）。没有任何 PARTUUID/UUID 查找。
- **子卷**：`@V0`（ota_run 默认 WORK_SUBVOL）、`@system`（initramfs 默认 WORK_SUBVOL）、`@V1`（`files/current_vol` 预置值）、`@backup`（备份）、升级产生 `@Vn`（用户给名，如 `@V2`/`@V3`）；历史子卷由 `history_ver` 过渡生成（`check_history_flag`: snapshot `@backup` → `HISTORY_SUBVOL`）。
- **子卷创建**：`init_subvol_snapshot()`：`btrfs subvolume snapshot $TOP_DIR $TOP_DIR/$WORK_SUBVOL`（从 top-level 克隆整个根 → `@WORK_SUBVOL`）；必须先备份内核到 `/opt/linux-qcm6490-idp.efi` 和 `...-original.efi`（ESP）；完成后 reboot。
- **共享/持久**：btrfs **top-level 的 `/opt`**（`current_vol`、`history_ver`、`boot_attempts`、`boot_fail_vol`、`boot_fail_threshold`）跨子卷持久共享；子卷内部的 `/opt` 随子卷快照冻结（内核备份 `/opt/linux-qcm6490-idp.efi*`、`system_upgrade.sh`、`kernel_upgrade/`）。
- **fstab 挂载关系**：本层配方**没有** fstab；`/efi` 是否独立 ESP 分区、根挂载如何在 OS 侧写 fstab 或 cmdline → **未确认**（需查 image recipe / wic / base-files bbappend）。配方内可确认的挂载行为只有：
  - initramfs：`mount -t btrfs -o subvolid=5 /dev/sda3 /mnt/top_root`；再 `mount -t btrfs -o subvol=$SUBVOL /dev/sda3 /mnt/def_root|/mnt/backup_root`。
  - 运行期：`mount -t btrfs /dev/sda3 /mnt/top`（默认 subvolid=5）。
  - `main()` 第一步 `btrfs filesystem resize max /`（把分区扩到最大值）。
- **`/version`**：升级 STEP3 后 `echo $NEW_WORK_SUBVOL > /version`，测试文档用它做成功判据之一；写入方在 `ota_run.sh`，读取方本层未见（未确认）。

### Q2 运行期快照 / 升级流程（三脚本分工）

分工：
- `files/ota`：**只在 initramfs** 运行（选卷、回退计数、restore_flag 路由），不做快照/不做升级。
- `files/ota_run.sh`：**事务编排者**。负责前置校验、`@backup` 快照、`restore_flag` 生死标记、执行升级脚本、内核刷写、`history_ver`/`current_vol` 原子更新、新子卷快照、重启；也负责 rollback/restore/delete/list 与启动确认。
- `files/system_upgrade.sh`：**可替换的载荷**（默认示范 `apt update && apt upgrade -y`）；不参与快照与回滚逻辑。

升级细节（均见 §3.3 时序）：
- **快照生成**：`btrfs subvolume snapshot $TOP_DIR/$WORK_SUBVOL $TOP_DIR/$BACKUP_SUBVOL`（升级前 / 手动 `backup`）；升级后的新根：`btrfs subvolume snapshot $TOP_DIR/$WORK_SUBVOL $TOP_DIR/$NEW_WORK_SUBVOL`。
- **升级包应用**：没有专属"整包"格式；载荷就是 `system_upgrade.sh`（自由脚本；GUI 可换成用户脚本并经 `ota_kernel_install install-script` 写入 `/opt/system_upgrade.sh`）+ 可选的内核暂存 `/opt/kernel_upgrade/linux-qcm6490-idp.efi(.md5)`。
- **校验**：文件名白名单；`@backup` 禁用；`btrfs subvolume list` 查重；内核 `md5sum -c`；`copy_on_write` 源/目标 MD5；`restore_kernel_from_subvol` MD5 三重比对（源 md5 文件 vs 写 `.new` 后 vs `mv` 后）+ 最多 3 次重试。
- **失败回滚**：`/restore_flag`（升级脚本非 0、用户 Ctrl+C/`trap on_interrupt`、升级中掉电也会留下 flag）→ initramfs 挂 `@backup` → 在 `@backup` 上 `main()` 检测 `cur == "/@backup"` 调 `restore_from_backup()`：删坏 `$WORK_SUBVOL`、`@backup` 快照回 `$WORK_SUBVOL`、`restore_kernel_from_subvol /`（读新重建子卷的 `/opt/linux-qcm6490-idp.efi(.md5)`）、`boot_confirm`、reboot。
- **成功/失败标记**：
  - `restore_flag`（子卷根）：STEP2 写入、STEP3 失败保持（并 reboot）、STEP7 成功删除；启动时若存在 → 走 `@backup`。
  - `boot_attempts`（top-level/opt）：initramfs 每次决定启动 `WORK_SUBVOL` 时 `+1`；rootfs `ota_run` 无参 `main()` 成功后 `boot_confirm()` 删除（"boot count" 是**文件计数**，不是 bootloader/内核参数计数）。
  - `boot_fail_vol`（top-level/opt）：`attempts >= THRESHOLD(3)` 后写为 `WORK_SUBVOL`，此后 initramfs 直接起 `@backup` 且不再递增；`boot_confirm()` 删除。
  - `history_ver`（top-level/opt）：STEP5 写入旧 `WORK_SUBVOL`；下一次 `check_history_flag`（升级备份前或启动 `main()` 中）把 `@backup` 快照成该名字的历史子卷再清标记。
  - `current_vol`（top-level/opt）：STEP6/rollback 时原子 `mv` 更新。
- **其它**：`main()` 首行 `btrfs filesystem resize max /`；`ota_run init` 仅允许在非子卷（top-level root）时执行，已在子卷则打印 "already inited"；本版**不自动 init**（`main` 里打印 "Skip init btrfs auto backup ,run ota_run init first"）。

### Q3 启动期选卷 / 回滚逻辑

- **hook 机制**：`initramfs-framework_1.0.bbappend` 把 `files/ota` 装到 `${D}/init.d/92-ota`，并声明包 `initramfs-module-ota`（`RDEPENDS=${PN}-base`）；`initramfs-rootfs-image.bbappend` 把该包加入 `PACKAGE_INSTALL`。脚本按 initramfs-framework 约定定义 `ota_enabled()`（恒 `return 0`）和 `ota_run()`（框架以模块名 `ota` 调用）。`92-` 是模块序号（在 rootfs 切换前执行；framework 具体消费 `ROOTFS_DIR` 的位置在本仓库**未确认**）。
- **决策依据（全部是 btrfs top-level 上的文件）**：
  1. `/opt/current_vol` 存在 → `WORK_SUBVOL=该值`、`AB_MODE=1`；不存在 → 用默认 `@system`、`AB_MODE=0`（不做回退计数）。
  2. `$WORK_SUBVOL/restore_flag` 存在 → 挂 `@backup`。
  3. 否则若 `AB_MODE=1`：`boot_fail_vol == WORK_SUBVOL` → 挂 `@backup`；`attempts >= threshold` → 写 `boot_fail_vol` + 清零 attempts → 挂 `@backup`；否则 attempts+1 写回（`.tmp` + `mv` + `sync`）→ 挂 `WORK_SUBVOL`。
  4. 目标子卷目录不存在 → 挂 top-level 降级；子卷挂载失败 → 退回 top-level。
- **A/B 还是快照恢复**：**两者叠加**。正常选卷是"子卷名指针切换"（A/B 式：`current_vol` 在 `@V0/@V1/@Vn` 间切），失败时有两条路：
  - `restore_flag`（升级中断/脚本失败）→ 启动 `@backup` → rootfs 侧 `restore_from_backup()` 把 `@backup` 克隆回 `$WORK_SUBVOL`（快照恢复）。
  - 连续 3 次起不到 userspace（无 restore_flag 也可能，例如新子卷内核坏）→ `boot_fail_vol` 判死 → 启动 `@backup` → 同上 `restore_from_backup()` 自动重建。
- **谁在何时写标记**：
  - `restore_flag`：`ota_run` 的 `system_upgrade()` STEP2 写、STEP7 删；`restore_from_backup()` 第一阶段写；`on_interrupt()` 写。**initramfs 自己只读不写**（脚本里只注释 `#set restore_flag to BACKUP_SUBVOL`，未实现）。
  - `boot_attempts` / `boot_fail_vol`：initramfs `ota_run()` 写/递增；rootfs `ota_run` 的 `boot_confirm()` 删。
  - `current_vol`：`ota_run` `system_upgrade()` STEP6、`roll_back_to_subvol()` 写；配方预置一份 `@V1`。
  - `history_ver`：`ota_run` `system_upgrade()` STEP5 写；`check_history_flag()` 删。
- **握手时序**：initramfs 递增 → rootfs systemd `quectel-ota.service`（`After=local-fs.target`，`ConditionPathExists=/var/persist/fct_done_flag`）跑 `ota_run` → `main()` 确认子卷存在 → `boot_confirm()` 清 `boot_attempts`/`boot_fail_vol`。若 `fct_done_flag` 缺失，服务被 Condition 跳过，计数不会清零（→ 3 次后落 `@backup`）。

### Q4 内核 / 模块 / DTB 升级

- **`ota_kernel_install.sh` 做什么**：
  - `<efi>` 模式：`cp -af` 到 `/opt/kernel_upgrade/linux-qcm6490-idp.efi`（固定名）、`chmod 644`、`md5sum` 生成 `<md5>  linux-qcm6490-idp.efi` 格式的 `.md5`、`sync`、`md5sum -c` 自检；小于 1MB 只 warn。
  - `install-script <sh>`：备份原 `/opt/system_upgrade.sh` 为 `.bak.<时间戳>`，覆盖并 `chmod 755`。
  - 注释自称 "sudoers 白名单内的单一命令，最小提权面"，但本层未提供 sudoers 文件 → **未确认**（GUI 实际用 `pkexec`）。
- **内核放哪**：升级后放到 **ESP 上的 `/efi/EFI/Linux/linux-qcm6490-idp.efi`**（单一 UKI，覆盖式）；每个子卷在 `/opt/linux-qcm6490-idp.efi`(+`.md5`) 保留自己对应的内核备份（供 rollback/restore 还原）；init 时另存 `/efi/EFI/Linux/linux-qcm6490-idp-original.efi`(+`.md5`)；restore 过程临时用 `linux-qcm6490-idp.bk.efi`。**内核不在 btrfs 子卷里实际启动**，只作备份副本存在子卷 `/opt`。
- **与 rootfs 版本一致性 / 回滚**：
  - 正向一致：升级 STEP4 把新内核写入 ESP 之前/同时更新了当前子卷 `/opt` 的备份，STEP8 再把当前子卷快照成新子卷 → 新子卷与 ESP 内核配对；
  - 回滚一致：`roll_back_to_subvol @Vn` 调 `restore_kernel_from_subvol @Vn`，从目标子卷 `/opt` 取它与 rootfs 同期的内核备份刷回 ESP；`restore_from_backup` 同理从 `@backup`（即重建后的工作子卷）取备份；
  - 缺口：**模块 / `/lib/modules` 不随 OTA 升级**，只随子卷（即 `apt`/升级脚本）更新；DTB 无独立升级路径（如 UKI 内嵌则随 UKI 变，未独立验证）。
- **`OTA-kernel-upgrade-test.md` 实测结论**：
  - 已验证（文档 §11 测试记录，2026-08-06，含 compat 内核 `(ota@test1)`/`(ota@test2)`）：
    - `ota_run init` → `@V1` 成功（subvolid 256）；`ota_run backup` → `@backup` 成功；
    - `upgrade @V2` + 新内核：日志顺序 `[STEP 4] Update kernel...` → `EFI kernel restore SUCCESS` → `[STEP 6] current_vol updated` → `[STEP 9] Upgrade Finished`；重启后 `ota_run current`=`/@V2`（subvolid 259）、EFI md5 已变、`/version`=`@V2`、`/restore_flag` 消失、`boot_attempts` 清理；
    - `history_ver` 机制：旧 `@V1` 从 `@backup` 重建为历史版本 → 成功；
    - `rollback @V2`：内核回滚 + 屏幕恢复；compat 内核 `upgrade @V4` 后 `/proc/version`=`... (ota@test1) ...`、release 仍 `6.6.116-debug`、`/sys/class/drm` 有 `card0`；
    - 判据方法：`/proc/version` 的 `(ota@testX)`、`mount | grep " on / "` 的 `subvol=`、`md5sum` 对比、`ls /sys/class/drm/`。
  - 失败/风险（文档 §12 + FAQ）：
    - **版本号方式改 release（如 `6.6.116-otatest1`）→ 黑屏**：OTA 只换 UKI 不换 `/lib/modules`，`modprobe msm_display` 报 `Module msm_display not found in directory /lib/modules/6.6.116-otatest1` → 无 DRM card；已用 `rollback` 恢复；判据 `modinfo msm_display.ko | grep vermagic` 只含 `6.6.116-debug`；
    - 设备无外网时默认 `system_upgrade.sh` 的 `wait_for_network` 死等（需换 no-op 脚本）；
    - adb 上 `nohup`/`setsid` 后台跑 `ota_run upgrade` 会被 adbd 杀（需前台）；
    - 内核检测必须同时有 `.efi` 与同名 `.md5`，且 `.md5` 名字必须固定 `linux-qcm6490-idp.efi.md5`；
    - `uname -a` 不显示 `(ota@testX)`，必须 `cat /proc/version`；
    - 文档标注"升级中掉电可能导致系统损坏"（靠 `@backup` 兜底，但 `@backup` 本身被覆盖前无第二份备份——`history_ver` 是其缓解）。
  - 文档内**自相矛盾点**：§3 写 "`ota_run init` → 创建 @V1 快照"，而代码 `ota_run.sh` `WORK_SUBVOL=@V0`（且 `git` 当前 `files/current_vol`=`@V1`，README 写 init 创建 `@V0`）。说明 Yocto 侧脚本与本目录 git 快照存在版本漂移，**移植前必须以当前 Debian SDK 实际部署版本为准并消除命名冲突**。

### Q5 依赖

- **运行期 shell/工具（ota_run.sh + files/ota + ota_kernel_install.sh）**：
  - POSIX sh（`#!/bin/sh`）+ `bash`（`system_upgrade.sh` 用 `bash "$UPGRADE_SCRIPT"` 执行）；
  - `btrfs-progs`：`btrfs subvolume snapshot/delete/list/show`、`btrfs filesystem sync`、`btrfs filesystem resize`；
  - util-linux：`mount`、`umount`、`mountpoint`；coreutils：`md5sum`、`stat`、`sync`、`dd`、`cp`、`mv`、`rm`、`echo`、`sleep`、`date`；文本处理：`grep`、`sed`、`awk`、`tr`、`basename`、`dirname`；`tar`/`rsync` **未使用**。
  - 内核/固件侧：`/usr/sbin/ota_run` 的 `reboot()` 用 `command reboot -f`；`system_upgrade.sh` 用 `ping`、`apt`（`apt update/upgrade`）、可选 `timedatectl`/`ntpdate`/`ntpd`。**未发现 opkg/rpm/fw_setenv/U-Boot 工具**。
  - 系统管理器：systemd（`inherit systemd`、`SYSTEMD_SERVICE`、`SYSTEMD_AUTO_ENABLE`、`systemd_unitdir`、oneshot + `ConditionPathExists`）。
  - initramfs：Yocto `initramfs-framework`（模块约定 `/init.d/NN-<name>` + `<name>_enabled`/`_run`，变量 `ROOTFS_DIR`；`initramfs-rootfs-image` 镜像通过 `PACKAGE_INSTALL` 加包）。
  - i18n：`ln-i18n`（python 包，路径 `/usr/share/ln-i18n`，`ln_i18n.setup("quectel-ota-gui")`，`RDEPENDS`）；`gettext` `.mo`。
  - 工厂标志：`/var/persist/fct_done_flag`（与 AT/ATCI 产测流程相关）。
- **GUI（`ota_gui.py`）**：
  - 依赖：python3、GTK3（`gi` → `Gtk 3.0` / `Pango 1.0` / `GdkPixbuf 2.0`）、`pkexec`（polkit，需 setuid 位，缺失时报 127 并提供 `sudo chmod u+s /usr/bin/pkexec` 修复提示）、`sudo`（仅用于打印修复命令）、`md5sum`、`mount`、`/usr/share/ln-i18n`；日志文件 `/tmp/quectel_ota_gui_logs/quectel_ota_gui_<ts>.log`。
  - 外部调用入口：`OTA_RUN="/usr/sbin/ota_run"`；`elevation_cmd()`：root 直跑，否则 `pkexec` 前缀；`run_ota()`/`run_ota_stream()` 走子命令 `current`/`list`/`init`/`backup`/`upgrade <@Vn>`/`rollback <@Vn>`/`restore`/`delete <@Vn>`；`/usr/sbin/ota_kernel_install <efi>`（放入内核）与 `ota_kernel_install install-script <sh>`（替换升级脚本）；`subprocess` 调 `mount` 解析当前 subvol；`upgrade_reached_success(out)` 以 `[STEP 4]`..`[STEP 9]` 进度标记判成功（因为 reboot 会杀掉子进程导致 rc 为信号负值）；`--newvol` 正则校验与 `@backup` 禁止；UI 文案称 `init` 创建 `@V0` 快照。

### Q6 与平台 / 启动链耦合点（移植到 Debian SDK 需替换，逐条）

| # | 耦合点 | 证据锚点 | Debian SDK 侧注意 |
|---|---|---|---|
| 1 | **initramfs-framework hook**：`/init.d/92-ota` + `<module>_enabled`/`_run` + `ROOTFS_DIR` + `initramfs-module-ota` 包 + `initramfs-rootfs-image` 的 `PACKAGE_INSTALL` | `initramfs-framework_1.0.bbappend`、`initramfs-rootfs-image.bbappend`、`files/ota` | Debian 需 initramfs-tools hook 或自定义 initramfs；`ROOTFS_DIR` 消费点在 initramfs-framework，本仓库未确认 |
| 2 | **设备名硬编码 `/dev/sda3`**（top-level 挂载、子卷挂载、oresize 前置都在此设备上） | `files/ota`、`ota_run.sh` `mount_top()`/`main()` | 改 PARTUUID/UUID 或 board.env 变量 |
| 3 | **子卷命名与预置值不一致**：`@V0`(ota_run)/`@system`(initramfs)/`@V1`(current_vol)/`@backup` | `ota_run.sh` 头常量、`files/ota` 头、`files/current_vol` | 移植前统一命名，避免首次启动子卷不存在落 top-level |
| 4 | **btrfs 根 + 子卷布局**：根必须是 btrfs、top-level 可挂载、`/opt` 两义（top-level vs 子卷内） | `ota_run.sh`、`files/ota`、README | Debian 需 btrfs 根分区与 top-level 约定；当前 Debian SDK 分区/文件系统**未确认** |
| 5 | **ESP 路径与 UKI 文件名硬编码**：`/efi/EFI/Linux/linux-qcm6490-idp.efi`（+`-original.efi`、`.bk.efi`）、`/efi` 需已挂载且可写 | `ota_run.sh` 头常量、`restore_kernel_from_subvol()` | Debian SDK 的 `tools/make-uki.sh` 产出名/ESP 挂载点/板名（qcm6490-idp）需对齐或抽成变量 |
| 6 | **UKI 与 `/lib/modules` 不联动**：只换 ESP UKI，模块留在子卷，vermagic 只认 release | `OTA-kernel-upgrade-test.md` §1/§12；`ota_run.sh` 只写 EFI 路径 | 移植要么保持 release 不变（compat），要么把 modules 升级并入升级脚本/新子卷 |
| 7 | **systemd 服务与 `ConditionPathExists=/var/persist/fct_done_flag`**：oneshot、`After=local-fs.target`、`ExecStart=/usr/sbin/ota_run` | `files/quectel-ota.service`、`quectel-ota.bb` | Debian systemd 同构可复用；但 fct 标志机耦合 AT/ATCI 工厂流程 |
| 8 | **工厂标志 `/var/persist/fct_done_flag`**：缺失时 `ota_run` 直接 exit 1 且服务被跳过 → `boot_confirm` 永不执行 | `ota_run.sh` 顶层、`quectel-ota.service` | Debian 需定义等价就绪判据或去掉强依赖（否则计数/回滚握手失效） |
| 9 | **i18n 自定义框架 `ln-i18n`**：`sys.path.insert(0,"/usr/share/ln-i18n")`、`ln_i18n.setup()`；OE locale 拆包需 `PACKAGE_NO_LOCALE=1` + `FILES:${PN}-locale=""` | `quectel-ota.bb`、`ota_gui.py` 头部 | Debian 侧需装 `ln-i18n`（或改标准 gettext）；`.mo` 走 `/usr/share/locale/...` |
| 10 | **GUI 提权模型**：`pkexec`（需 setuid，否则 127）+ 注释里的 sudoers 白名单（未提供） | `ota_gui.py` `elevation_cmd()`/`_pkexec_suid_ok()`；`ota_kernel_install.sh` 头注释 | Debian polkit 配置/权限需验证；sudoers 文件**未确认**是否存在于别层 |
| 11 | **打包/安装路径与 OE 特性**：`${systemd_unitdir}`、`${datadir}`、`SYSTEMD_AUTO_ENABLE`、`FILES:${PN} += "/"`、`RPROVIDES`、`do_install` 的 `sleep 10` | `quectel-ota.bb` | Debian 需换 deb 打包（rules / data.tar 布局），`/opt` 与 `/usr/sbin` 权限一致（0755/0644） |
| 12 | **升级载荷接口**：`/opt/system_upgrade.sh`（`bash` 执行，约定返回码）+ `/opt/kernel_upgrade/linux-qcm6490-idp.efi(.md5)` + `/opt/linux-qcm6490-idp.efi(.md5)` | `ota_run.sh` `system_upgrade()`、`ota_kernel_install.sh` | Debian 若继续用 apt，需决定升级写到新子卷还是原地；并保留 md5/返回码契约 |
| 13 | **无 bootloader/U-Boot env 依赖**：选卷完全由 initramfs 读 btrfs 文件完成；未发现 `fw_setenv`/U-Boot env 读写 | 全部文件 grep 级通读未见 | 移植更容易：不需要改 U-Boot；只需保证 initramfs 逻辑与分区可挂载 |
| 14 | **历史版本 `history_ver` 语义**：`@backup` 快照成旧版本名；删旧子卷前必须先重建 | `ota_run.sh` `check_history_flag()`、`system_upgrade()` STEP5 | 移植要保持 `check_history_flag` 调用时机（备份前 + 启动时） |

---

## 6. `files/ota` 与 `ota_run.sh` 行为差异 / 风险清单（供移植决策）

1. **子卷默认名三处不一致**（`@V0` / `@system` / 预置 `@V1`）——若预置 `current_vol=@V1` 但首次 `init` 创建的是 `@V0`，则重启后 initramfs 找不到 `@V1` → 落 top-level；同时 `ota_run init` 校验"当前是否在子卷"只看 `mount` 里 `subvol=/`，照样会创建 `@V0`。该不一致属于**静态可见风险**，真机是否复现未实测（未确认）。
2. `check_subvol()` 里 `umount_top` 在 `return` 之后（死代码），实际由调用方/后续 `mount_top` 处理；对结果无影响但显示脚本粗糙。
3. `main()` 里 `btrfs filesystem resize max /` 具有写副作用：`ota_run` 无参服务启动每次都会执行。
4. `ota_run` 顶层 `exit 1` 当 `fct_done_flag` 缺失；同时 `quectel-ota.service` 有 `ConditionPathExists` 跳过 → 两条路径叠加导致 `boot_confirm` 永不发生（工厂未完成设备的回退预算持续消耗）。
5. `system_upgrade()` 步骤顺序：STEP6 写 `current_vol` 在 STEP8 创建新子卷之前；若 STEP8 snapshot 失败或掉电，`current_vol` 指向不存在的 `@Vn` → initramfs 降级 top-level（非 @backup）；同时 `restore_flag` 已在 STEP7 删除。属**事务断点**，需评估（静态分析，未实测）。
6. `restore_from_backup()` 在 `@backup` 上运行时 `restore_kernel_from_subvol /` 读取的是 `@backup`（当前运行根）的 `/opt/linux-qcm6490-idp.efi`——即备份子卷里的内核备份，逻辑自洽；但若 `@backup/opt/...` 缺失（例如某次从更老/手工子卷来的备份）会失败并返回 1，`ota_run` 仍在 `@backup` 上，需要人工介入（未实测）。
7. `rollback` 不校验目标子卷是否与当前内核 release 兼容（文档已给出黑屏教训）；也不清除 `restore_flag`（若上一个升级留下 flag，rollback 后 initramfs 仍会因 flag 走 `@backup`——**潜在交互风险，未实测**）。
8. `quectel-ota.bb` `do_install` 有 `sleep 10`（无害但奇怪，原因未确认；可能为规避并行/时间戳问题）。
9. `ota_run.sh` `check_subvol()` 打印 "no action needed" 后 `return 0` 前有 `umount_top` 不可达；`mount_top()` 依赖 `mountpoint -q` 判断——在 Debian rootfs 里 `mountpoint` 来自 util-linux，若精简根缺该命令会误挂/失败（依赖项需显式）。
10. 未找到 `@backup` 之外的第二层冗余（`history_ver` 仅保留上一版）；升级脚本失败前 `@backup` 已被新备份覆盖——即"回滚"回的是**升级前一刻**的状态（设计如此），不是更早历史。

---

## 7. 已验证 / 未验证事实

**已实测（二手，来自 `OTA-kernel-upgrade-test.md` §11，2026-08-06，作者 Igni.Li / Hermes Agent）**：
- `ota_run init → @V1`、`backup → @backup`、`upgrade @V2 + 新内核` 全流程、重启后子卷/EFI md5/`/version`/`restore_flag`/`boot_attempts`、`history_ver`、`rollback @V2`、compat 内核 `(ota@test1)` 保持 release、屏幕正常、版本号方式导致黑屏并回滚。
- 上述均以该文档记录为据，本次调研**未复现**。

**静态源码事实（本次已阅读确认，非实测）**：§3~§6 中所有引用代码锚点的行为、依赖清单、路径/文件名、服务条件、钩子安装方式、命名不一致、事务顺序风险。

**未确认（明确未拿到证据，不推测）**：
1. 分区/wic 布局：`/dev/sda3` 对应哪个分区定义、`/efi` 是否独立 ESP 及挂载方式、`/` 的 fstab 项、btrfs 创建参数（`mkfs.btrfs` subvol 布局由谁做、`@V0/@V1/@system` 谁在镜像构建时预创建）。
2. `ROOTFS_DIR` 在 initramfs-framework 中如何被后续模块消费（framework 源码不在本 recipe）。
3. `ln-i18n` 在 Debian 侧是否存在、`/usr/share/ln-i18n` 安装方式。
4. sudoers 白名单文件是否存在于其它 layer（`ota_kernel_install.sh` 注释提到但本层无）。
5. `/version` 的读取方（仅看到写入）。
6. Debian SDK 当前根文件系统类型/分区是否已是 btrfs（本任务仅调研 Yocto 侧）。
7. `current_vol=@V1` 与 `ota_run init` 创建 `@V0` 不一致在真机上的实际表现（理论会落 top-level，未实测）。
8. `rollback` 后残留 `restore_flag` 时的真实交互（静态推导，未实测）。
9. `do_install` 中 `sleep 10` 的原因。

---

## 8. 复现/补行号命令（建议 lead 在宿主机执行）

```bash
OTA=/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/layers/meta-quectel/recipes-quectel/quectel-ota
# 关键锚点行号
grep -nE 'WORK_SUBVOL=|BACKUP_SUBVOL=|TOP_DIR=|mount_top\(\)|boot_confirm\(\)|main\(\)|system_upgrade\(\)|restore_from_backup\(\)|restore_kernel_from_subvol\(\)|roll_back_to_subvol\(\)|check_history_flag\(\)|on_interrupt\(\)|FCT_FLAG=|boot_attempts|boot_fail_vol|current_vol|history_ver|restore_flag|btrfs subvolume|EFI_KERNEL=' "$OTA/files/ota_run.sh"
grep -nE 'ota_enabled|ota_run\(\)|WORK_SUBVOL=|BACKUP_SUBVOL=|SUBVOL=|ROOTFS_DIR|boot_attempts|boot_fail_vol|restore_flag|current_vol|mount -t btrfs' "$OTA/files/ota"
grep -nE 'SYSTEMD|RDEPENDS|RRECOMMENDS|PACKAGE_NO_LOCALE|install |sleep' "$OTA/quectel-ota.bb"
grep -nE 'PACKAGE_INSTALL|init.d|PACKAGES|RDEPENDS|FILES' "$OTA/initramfs-framework_1.0.bbappend" "$OTA/initramfs-rootfs-image.bbappend"

# 跨层引用（本会话无 grep，需 lead 执行）
L=/home/igni/Downloads/debian/1.7-QuecPi-QCLinux-BL01/layers
grep -rnE 'quectel-ota|ota_run|system_upgrade|current_vol|ota_kernel_install|initramfs-module-ota|fct_done_flag' "$L"
grep -rnE 'btrfs|subvol|@V0|@V1|@system|@backup' "$L" --include='*.bb' --include='*.bbappend' --include='*.wks' --include='*.conf' --include='*.sh' --include='*.service'
grep -rnE 'sda3|/efi|EFI/Linux|linux-qcm6490-idp' "$L" --include='*.bb' --include='*.bbappend' --include='*.wks' --include='*.conf' --include='*.sh'
grep -rnE 'ln-i18n|ln_i18n' "$L"
grep -rnE 'ota_kernel_install|sudoers|pkexec' "$L"
find "$L" -name '*.wks' -o -name '*image*.bb*' -o -name '*fstab*' | sort
```

---

## 9. 结论（移植视角，事实级）

- 机制本体是一套 **initramfs 选卷 + btrfs 子卷快照 + 文件标记回滚 + ESP 单 UKI 替换**，对 U-Boot/分区表没有依赖，理论可移植到 Debian SDK；需要重写的是 **initramfs 集成方式、设备/路径硬编码、子卷命名统一、工厂标志依赖、打包方式、i18n 依赖**。
- 最大的硬伤不是脚本能力，而是 **`@V0/@V1/@system` 命名漂移** 与 **UKI 与 `/lib/modules` 不联动** 这两个设计/维护问题；二者都已在源码/测试文档中有直接证据。
- 分区创建（`@V0/@backup` 初始存在 who/when）、`ROOTFS_DIR` 消费、`ln-i18n`、sudoers 属跨层未知项，需 lead 用 §8 命令补齐。
