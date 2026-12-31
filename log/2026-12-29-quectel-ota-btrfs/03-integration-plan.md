# 03 — quectel-ota（btrfs 子卷快照 OTA）整合到 QCS6490 LE2.1 Debian SDK：可行性结论与最小可行方案草案

- 日期：2026-12-29
- 性质：只读调研后的**设计草案，未实施**；未修改任何 SDK 文件，未编译、未 debos、未烧录。
- 依据：
  - `log/2026-12-29-quectel-ota-btrfs/01-yocto-ota-mechanism.md`（下文简称 01）
  - `log/2026-12-29-quectel-ota-btrfs/02-debian-sdk-boot-rootfs.md`（下文简称 02）
  - 复核过的仓库文件：`boards/quectel-pi-h1/board.env`、`tools/make-flash-image.sh`、`tools/make-uki.sh`、`debian/recipes/rootfs.yaml`、`boards/quectel-pi-h1/rootfs/.../quectel-pi-h1-grow-rootfs.service`、`boards/quectel-pi-h1/flash/fstab.extra`、`skills/{build,rootfs-update,vendor-packaging,known-issues}/SKILL.md`
- 结论总览：**机制可行，可以整合**，推荐路径是“**单 `system` 分区改 btrfs + 子卷快照 + Debian initramfs-tools 选卷 + systemd 启动确认/回滚 + 预构建 UKI + 本地 deb 载荷**”，不触碰 GPT、不碰签名启动链、不改 `local-kernel.pref` 的防 QLI 内核语义。但必须重写 Yocto 的 initramfs hook、设备/路径硬编码、子卷命名、工厂标志依赖和打包方式，且所有 btrfs 启动相关行为在本 UFS/UKI 平台**尚未实测**（见 §5）。

---

## 1. 分层结论

### 1.1 能直接搬（搬机制/思路/资产，不搬 Yocto 包装）

| 资产/机制 | 可用性 | 说明与依据 |
|---|---|---|
| 单 `system` 分区内 btrfs 子卷快照（非物理 A/B） | 直接可搬 | 02 已确认 `system` 分区在板上约 114 GiB、镜像仅占 8 GiB，不改 GPT 即可做子卷；容量不是问题 |
| 事务骨架：升级前 `@backup` 快照 → 子卷内升级 → 原子切指针 → 重启确认 | 直接可搬（流程） | 01 §3.3 的 STEP1~STEP9 语义；具体脚本需重写，见 1.2 |
| `restore_flag` 失败回滚 + `@backup` 启动后重建目标子卷 | 直接可搬（机制） | 01 `files/ota`、`ota_run.sh restore_from_backup()` 的语义；这是 Yocto OTA 最值得保留的部分 |
| 文件计数式启动失败检测（`boot_attempts`、`boot_fail_vol`、阈值 3） | 直接可搬（思路） | 不依赖 U-Boot 环境变量/`fw_setenv`（01 已证实无此依赖），Debian 侧无 bootloader 冲突 |
| `current_vol` 指针切换选卷，而不是改 UKI cmdline | 直接可搬（思路） | Debian 的 UKI cmdline 目前只含 `root=/dev/disk/by-partlabel/system`，不改 cmdline 就能切子卷，比改 UKI 更轻 |
| UKI 单文件原子替换模式（写临时文件、校验、备份当前、替换） | 直接可搬（模式） | 但 ESP 挂载点/文件名/备份位置需改，见 §2 对照表 |
| `ota_run` 子命令接口语义（`current/list/init/backup/upgrade/rollback/restore/delete` + 无参启动确认） | 可直接沿用接口契约 | GUI 与 systemd 的边界清晰；实现需按 Debian 重写路径/依赖 |
| 主机侧 UKI 预构建与校验能力 | 直接可搬 | `tools/make-uki.sh` 已验证 arm64 PE (`0xaa64`) 与 `.dtb` 段校验（`skills/build/SKILL.md` Pitfall 2/4）；OTA 载荷复用此产物 |
| GUI 的功能模型（调用 `ota_run` 子命令、进度文本解析） | 思路可搬 | `ota_gui.py` 代码不能原样搬，见 §2 对照表 |

### 1.2 需改写才能用的组件

| 组件 | 改动原因 | 改写方向 |
|---|---|---|
| `files/ota`（initramfs 选卷） | Yocto 的 `initramfs-framework`（`/init.d/92-ota` + `ota_enabled/ota_run` + `ROOTFS_DIR`）在 Debian 不存在；Debian 是 `initramfs-tools` | 改成 `initramfs-tools` 的 `hooks/` + `scripts/local-top/`（或等价挂载前脚本），按 Debian initramfs 机制选子卷并挂载；具体变量机制需实测（见 §3 Stage 2） |
| `ota_run.sh`（1028 行） | 硬编码 `/dev/sda3`、`/efi/...`、`/opt/...`、`@V0`/`@system`/`@V1` 命名漂移、`fct_done_flag` 强门禁、每次启动 `btrfs resize max`、死代码、`sleep 10` 打包 | 重写为 Debian 版 `/usr/sbin/ota_run`：设备用 `PARTLABEL=system`；元数据放 top-level `/ota-meta/`；每子卷 UKI 备份放子卷内 `/var/lib/quectel-ota/`；UKI 名与 ESP 挂载点从 `/etc/default/quectel-ota` 读取；去掉 `fct_done_flag`；原子写 + `sync`；POSIX/busybox 兼容 |
| `system_upgrade.sh` | Yocto 默认 `wait_for_network` + `apt update && apt upgrade`；Debian 本地内核/vendor/kmod deb 不在板上 apt 源（02 已证实 local-repo 仅构建期 bind mount），且内核被 `local-kernel.pref` 锁死 | 改为“OTA 载荷”模型：预构建 UKI + 本地 deb 集合（linux-image/vendor/kmod）+ 清单校验；在新子卷 chroot 内 `dpkg -i`；可选固定升级 hook；去掉联网死等与任意脚本替换 |
| `boot_attempts` 启动确认服务 | Yocto `quectel-ota.service` 有 `ConditionPathExists=/var/persist/fct_done_flag`，Debian 无此工厂门禁；Yocto 的 `ota_run` 顶层也因该文件缺失 `exit 1`（01 §6 风险 4） | Debian 用无条件 `quectel-ota-boot.service`（oneshot，`After=local-fs.target`）执行 `ota_run boot-confirm`；把工厂门禁从启动确认路径彻底移除 |
| `tools/make-flash-image.sh` + `boards/quectel-pi-h1/flash` | 镜像写死 ext4（fstab + `mke2fs` + 构建生成方式）；btrfs 根需 `mkfs.btrfs` 且需 `@system` 子卷（见下） | fstab 根类型改 `btrfs` 并移除 `errors=remount-ro`（btrfs 不适用，需实测确认）；`mke2fs -d` 改为 btrfs 镜像生成；`@system` 子卷采用首启初始化（见 §3 Stage 1/2） |
| `quectel-pi-h1-grow-rootfs.service` | 当前 `ExecStart=-/usr/sbin/resize2fs /dev/disk/by-partlabel/system` 是 ext4 专用 | 改为 `btrfs filesystem resize max /`（`btrfs` 路径以 `dpkg -L btrfs-progs` 实测为准），保留 `/var/lib/.rootfs-grown` 一次性标记；不再把它塞进每次 boot-confirm |
| `debian/recipes/rootfs.yaml` | 当前 rootfs 不含 `btrfs-progs`/`mkfs.btrfs`（02 Q4/Q5 已实测）；`tar tf` 仅有 `btrfs.ko`、udev rules | 在基础 apt 包列表加入 `btrfs-progs`（Debian trixie 源；pinned 由 snapshot 源提供）；是否需在 initramfs 显式加入 `btrfs` 模块需 Stage 0 实测后决定（缺失时加 `/etc/initramfs-tools/modules` 或 hook `manual_add_modules btrfs`） |
| `ota_gui.py` | 依赖自定义 `ln-i18n`、`/usr/share/ln-i18n`、`/efi`、硬编码 `ota_kernel_install` 与子卷名；`pkexec`/sudoers 提权未在 Debian 侧验证 | 改标准 `gettext`；改 `ota_run` 子命令；去掉任意脚本替换能力；用 polkit action（或受控 sudoers）提权；仅作薄 UI |
| 打包方式 | Yocto `.bb`/`bbappend`/`systemd` 类/`PACKAGE_NO_LOCALE`/`RDEPENDS` 不适用 | 全部板级文件走 `boards/quectel-pi-h1/rootfs/` → `build-vendor-debs.sh` 的 vendor deb（`skills/vendor-packaging` 唯一通道）；需要独立依赖时再拆 `boards/<board>/sources/` 源 deb |

### 1.3 与 Debian SDK 架构冲突 / 不建议直接照搬的部分

| 项 | 冲突点 | 结论 |
|---|---|---|
| 改 GPT 做物理 A/B 双 rootfs 分区 | 违反 SDK“只写 `efi`+`system`、不改 GPT/签名链”铁律（02 §3/Q6、`skills/flash`）；vendor GPT 不在仓库、总容量/剩余空间未确认 | **不做**，见 §4 |
| Yocto `initramfs-framework` 集成（`initramfs-framework_1.0.bbappend`、`initramfs-rootfs-image.bbappend`、`initramfs-module-ota`） | Debian 无 `initramfs-framework`，镜像生成在 `rootfs.yaml` 末尾的 `update-initramfs -c -k all` | 废弃，改 Debian `initramfs-tools` hook |
| `/dev/sda3` 硬编码 | Debian 启动链用 `PARTLABEL=system`；UFS 设备枚举不保证固定为 `sda3` | 改为 `/dev/disk/by-partlabel/system`（配置化，脚本内等待 udev 符号链接） |
| 子卷命名漂移（`@V0`/`@system`/预置 `@V1`） | 01 §5/§6 已指出：三处不一致，理论会落 top-level；Yocto 文档自身也自相矛盾 | 移植前强制统一，本草案统一为 `@system`（初始）、`@backup`、升级目标 `@vN` 并拒绝非法名 |
| `/opt` 双义（top-level `/opt` vs 子卷内 `/opt`） | 01 §3.1 已警示；容易在脚本里读错对象 | 本草案分离：top-level 元数据 `/ota-meta/`；子卷内状态 `/var/lib/quectel-ota/`；不在 `/opt` 放 OTA 状态 |
| `/var/persist/fct_done_flag` 强依赖 | Debian 侧其存在性/语义未确认（02 未覆盖）；若照搬会导致 `boot_confirm` 永不执行，3 次后误回退 `@backup` | **去掉启动确认路径上的该门禁**；如未来工厂流程需要，只作为 GUI 层可选的软限制，不阻塞启动确认 |
| “只换 UKI、不换 `/lib/modules`”的机制 | Yocto 实测踩坑：改 release 后黑屏，`modprobe msm_display` 找不到模块（01 Q4、`OTA-kernel-upgrade-test.md` §12） | 本草案把 **新子卷（含新 `/lib/modules` 和新 vmlinuz）+ 同源预构建 UKI** 成对切换，禁止单换 UKI |
| `ota_kernel_install.sh install-script <sh>` 任意替换升级脚本 | 01 已指出其“sudoers 白名单”本层不存在；任意脚本提权面过大 | 不在 Debian 版保留；载荷仅允许固定格式（清单 + deb + UKI），不执行载荷自带任意脚本 |
| 每次启动 `btrfs filesystem resize max /` | Yocto `main()` 每次启动都有写副作用（01 §6 风险 3） | 移到一次性 grow 服务/首次 init，不放在每次 boot-confirm |
| `quectel-ota.bb` 的 `sleep 10`、`PACKAGE_NO_LOCALE` 等 | Yocto 打包残留；`sleep 10` 原因未确认（01 §7 未确认项 9） | 不搬 |
| `ln-i18n` 自定义 i18n | Debian 侧无此框架（02 未确认其存在；Yocto 配方自带依赖） | 换标准 gettext（`gettext` + `/usr/share/locale/.../LC_MESSAGES/*.mo`） |

---

## 2. 逐条对照表（Yocto quectel-ota 组件 → Debian SDK 对应/替代/结论）

| 主题 / Yocto 组件 | Yocto 现状（01 证据） | Debian SDK 现状（02 证据） | Debian 侧对应/替代方案 | 结论 |
|---|---|---|---|---|
| **btrfs 根与子卷布局** | `/dev/sda3` 单 btrfs 分区；top-level 存 `/opt/current_vol` 等共享元数据；子卷 `@V0`/`@system`/`@V1`/`@backup`/`@Vn`；子卷内 `/opt` 放内核备份与升级脚本 | 单 `system` 分区 ext4（`make-flash-image.sh:90-96` 初始 8 GiB，板上 114G）；无 btrfs 用户态，仅内核含 `btrfs.ko`；无任何子卷/snapshot 逻辑 | 保持单 `system` 分区，改 btrfs；top-level `/ota-meta/{current_vol,boot_attempts,boot_fail_vol}`；子卷 `@system`、`@backup`、按需 `@vN`；子卷内 `/var/lib/quectel-ota/` 存该版本 UKI 备份；不改 GPT | **可行，需改**：设备名、元数据路径、命名统一、首启初始化与镜像生成方式 |
| **initramfs 选卷 hook** | `initramfs-framework_1.0.bbappend` 把 `files/ota` 装成 `/init.d/92-ota`；定义 `ota_enabled/ota_run`；`initramfs-rootfs-image.bbappend` 把 `initramfs-module-ota` 加入 `PACKAGE_INSTALL`；靠 `ROOTFS_DIR` 被框架消费 | `initramfs-tools` 生成的独立 initrd（`rootfs.yaml` 末尾 `update-initramfs -c -k all`）；`/usr/share/initramfs-tools/scripts/local` 的 `mountroot()/local_mount_root` 按 cmdline `root=` 挂载；无自定义 hook | 改写为 `initramfs-tools` 机制：`etc/initramfs-tools/hooks/quectel-ota`（带 `btrfs` 模块与脚本入 initramfs） + `etc/initramfs-tools/scripts/local-top/quectel-ota`（选子卷、递增 `boot_attempts`、处理 `restore_flag`、设置/预挂选中的子卷）。具体是设置 `ROOTFLAGS=subvol=...` 还是 local-top 直接挂到 `${rootmnt}` 并在 stock `local` 中复用，**需按 Debian trixie initramfs-tools 源码实测确定**（列 Stage 0/2 验收）。不改 UKI cmdline（仍 `root=/dev/disk/by-partlabel/system`） | **必须改写**；Yocto `bbappend` 全部废弃 |
| **`current_vol`** | 文件位于 btrfs top-level `/opt/current_vol`；预置内容 `@V1`；`ota_run.sh` STEP6 原子写入新子卷名；initramfs 读取 | Debian 无此机制；cmdline 固定 `root=/dev/disk/by-partlabel/system` | 保留“top-level 文件指针”模型，路径改为 `/ota-meta/current_vol`；初始镜像不预置（首启 `ota-init` 创建 `@system` 后写入 `@system`）；写入做 `.tmp` + `sync` + `mv`；非法/缺失时安全回退到 top-level（首次）或 `@backup`/`@system`（后续） | **机制直接搬，路径与初值改写** |
| **`@backup` / `restore_flag`** | 升级前 `btrfs subvolume snapshot current @backup`；升级脚本 STEP2 在**当前子卷根**写 `/restore_flag`，STEP7 成功删除；失败/中断/掉电留下 flag → initramfs 改挂 `@backup`；在 `@backup` 上 `restore_from_backup()` 删坏子卷、由 `@backup` 快照回目标、恢复内核、reboot | 无对应机制；已有 btrfs 内核模块但无工具/逻辑 | 保留机制：`@backup` = 升级前快照；`/restore_flag` 仍放子卷根；initramfs 发现目标子卷有 flag 则切 `@backup`；`@backup` 启动后由启动服务/手动命令重建目标子卷并还原 UKI。**前提**：`@backup` 必须包含该版本对应的 UKI 备份（本草案存子卷内 `/var/lib/quectel-ota/current.efi`），否则 restore 无法回滚 UKI | **保留，需适配路径/UKI 备份位置与命名** |
| **`boot_attempts` / `quectel-ota.service`** | initramfs 每次启动正常子卷时写 `opt/boot_attempts` 递增；`main()` 启动成功后 `boot_confirm()` 删除 attempts/fail；达到阈值（默认 3）写 `boot_fail_vol` 并改挂 `@backup`；`quectel-ota.service` 为 oneshot，`After=local-fs.target`，`ConditionPathExists=/var/persist/fct_done_flag`，`ExecStart=/usr/sbin/ota_run`；`ota_run` 顶层也因 flag 缺失 `exit 1` | 无类似服务；现有只有 `quectel-pi-h1-grow-rootfs.service`（oneshot + `ConditionPathExists=!/var/lib/.rootfs-grown`） | 保留“文件计数 + 阈值 + 确认清理”模型；新服务 `quectel-ota-boot.service`：oneshot，`After=local-fs.target`，**去掉 `fct_done_flag` 条件**，`ExecStart=/usr/sbin/ota_run boot-confirm`；正常子卷 → 清 `boot_attempts`/`boot_fail_vol`；若当前根是 `@backup` → 执行 `restore_from_backup` 后 reboot。注意“阈值只在确实进入 initramfs 选卷时递增”，所以系统卡死在 initramfs 之前不会自动计数（Yocto 同样限制） | **模型直接搬，服务条件/路径改写** |
| **`system_upgrade.sh` 与 apt/dpkg** | `/opt/system_upgrade.sh` 可替换脚本；默认 `wait_for_network` + `apt update && apt upgrade -y`；`ota_run` 用 `bash` 执行并按返回码决定回滚；`ota_kernel_install install-script` 可换脚本 | Debian 板上 apt 源只有 Debian + QLI 镜像；本地内核/vendor/kmod deb 只在构建期 `out/<board>/local-repo`，板上不可见（02 Q3/Q5）；内核/headers/libc 被 `local-kernel.pref` 锁死 `Pin-Priority: -1`；无 rootfs OTA 框架 | 最小可行：**OTA 载荷 = 清单 + 本地 deb 集合（linux-image、vendor、kmod）+ 预构建 UKI**；在新子卷 chroot 内 `dpkg -i`（或 `apt-get install ./...` 视依赖，需实测）并运行 `update-initramfs -c -k $KVER`；不执行载荷内任意脚本；可选固定升级 hook 留作后续；流式进度标记保留以兼容 GUI/日志；去掉无网络死等 | **必须改写为 Debian 载荷模型**；默认 `system_upgrade.sh` 不搬 |
| **UKI 替换与 `ESP_UKI_NAME` / EFI `noauto`** | 硬编码 `/efi/EFI/Linux/linux-qcm6490-idp.efi`；升级时 `dd` 写入并保留 `-original.efi`/`.bk.efi`；ESP 运行期已可访问 | `ESP_UKI_NAME=linux-qcm6490-idp.efi`（`board.env:58`），构建输出 `UKI_NAME=linux-quectel-pi-h1.efi`，`make-flash-image.sh` 放入 ESP `/EFI/Linux/$ESP_UKI_NAME`；fstab 中 `/boot/efi` 为 `vfat ...,nofail,noauto`（02 §2、§7 未确认运行期是否已挂载）；UKI 内嵌 kernel+initrd+DTB+cmdline | `ota_run` 写 ESP 前按需 `mount -t vfat PARTLABEL=efi /boot/efi`（`noauto` 保留），写完卸载；文件名读 `/etc/default/quectel-ota` 的 `ESP_UKI_NAME`（数值须与 `board.env` 同步，加构建校验或文档约束）；UKI 采用**主机预构建**（`make-uki.sh` 已校验 `0xaa64` 与 `.dtb` 段），写入流程：临时 `.new` → `sha256/md5` 校验 → 保存当前 UKI 到当前/目标子卷 `/var/lib/quectel-ota/current.efi(.md5)` → `sync` → `mv` 覆盖 → 校验；ESP 内只临时多占一份 UKI，避免 512 MiB ESP 同时存 `-original`/`.bk` 导致空间不足（Stage 0 先确认 UKI 大小与 ESP 余量） | **模型可搬，路径/挂载/空间策略改写**；`make-uki.sh` 不需大改 |
| **OTA GUI / i18n / pkexec** | `ota_gui.py`（GTK3）调 `/usr/sbin/ota_run` 子命令与 `ota_kernel_install`；用 `ln-i18n`（`/usr/share/ln-i18n`）+ `.mo`；`pkexec` 提权并提示 setuid 修复；桌面入口 + svg；`msgs` 中文 msgid、英文 `.mo` | Debian 无 `ln-i18n`（未确认存在）；桌面 variant 有 GTK 栈（需 Stage 0/4 确认）、`pkexec`/polkit 是否安装未确认；无 `/usr/share/ln-i18n` | 重写为薄 GUI：`gettext` 标准 i18n（英文 `.mo` 可复用 Yocto 二进制或 `msgfmt` 重生成，zh_CN 用 msgid）；`ota_run` 子命令化，去掉 `ota_kernel_install` 任意脚本；提权改 polkit action（`/usr/share/polkit-1/actions/...policy`，`pkexec /usr/sbin/ota_run ...`），无 polkit agent 时降级受控 sudoers（需实测）；依赖缺失时 GUI 缺席但不影响 console/systemd OTA | **功能模型可用，代码重写/i18n 替换/提权方案需实测** |
| **`fct_done_flag`** | `quectel-ota.service` 的 `ConditionPathExists=/var/persist/fct_done_flag`；`ota_run.sh` 顶层缺失即 `exit 1`；缺失时 `boot_confirm` 永不跑（01 §6 风险 4） | Debian 侧该文件是否存在、工厂态流程是否使用未在 02 确认；`skills/atci-factory-debug` 存在说明 Debian 有 AT/ATCI 工厂能力，但不等于必须有此 OTA 门禁 | **不搬该强依赖**：启动确认服务无条件运行（保证 attempts 可清理）；如未来需与工厂流程联动，只在 GUI 层或显式配置项做可选禁用，且不影响 `boot-confirm`/回滚握手 | **冲突，禁止照搬** |
| **grow-rootfs / resize2fs vs btrfs resize** | `ota_run main()` 每次启动执行 `btrfs filesystem resize max /`；`ota_run init` 有独立初始化 | `quectel-pi-h1-grow-rootfs.service` 首启调用 `resize2fs /dev/disk/by-partlabel/system`，标记 `/var/lib/.rootfs-grown`；ext4 镜像 8 GiB → 板上分区 ~114G | 改成一次性 `btrfs filesystem resize max /`（或确认挂载自动扩展后再决定是否保留服务；**需实测** `df -h /` 是否自动扩到 114G）；保留 `.rootfs-grown` 幂等标记；不要在每次 boot-confirm 里做 resize。注意 btrfs 路径与 `btrfs-progs` 安装位置以 `dpkg -L` 实测为准 | **改写**：ext4 服务替换为 btrfs 一次性 resize |
| **rolling/pinned 与 `local-kernel.pref`** | Yocto 无对应概念（01 未见 local-kernel 锁；升级脚本直接 `apt update && apt upgrade`） | `DEBIAN_MODE=rolling`（默认，live Debian+QLI 源）/`pinned`（snapshot 源 + `apt-snapshot-toggle`）；`/etc/apt/preferences.d/local-kernel.pref` 把所有 `linux-image-*`/`linux-headers-*`/`linux-libc-dev` 在 Qualcomm 源上 `Pin-Priority: -1`；pinned 与 pin 行为**从未在硬件复验**（`skills/rootfs-update` §7、`known-issues` §5） | 保留 `local-kernel.pref` 与现有源策略不动；OTA 升级用**显式本地 deb + `dpkg -i`**（新子卷内），不依赖板上 apt 源升级内核，因此不受 pin 阻挡也不会拉到 QLI 内核；rolling/pinned 只影响“是否额外做用户态 apt 升级”这一可选步骤；pinned 模式下 OTA 的基础路径（本地 deb + UKI）应离线可用，可选 apt 步骤需 `apt-snapshot-toggle` 状态说明（未验证） | **保留现状约束；OTA 载荷绕开 pin，不破坏 pin 语义** |

---

## 3. 分阶段最小可行方案

总原则（每阶段独立可验收、可回退、单变量验证）：
- 板级资源一律走 `boards/quectel-pi-h1/rootfs/` → `build-vendor-debs.sh` 的 vendor deb，**禁止**手工 `cp` 进 rootfs 或按文件叠 debos overlay（`skills/vendor-packaging`）。
- 共享脚本/recipe 不写 board 名；板级事实进 `boards/quectel-pi-h1/board.env` 或 `boards/quectel-pi-h1/rootfs/etc/default/quectel-ota`（后者与 `board.env` 的重复值加同步检查/文档约束）。
- 每阶段落地提交时按规则在提交里同步 `VENDOR_VER`（板上 apt 不替换同版本包，需重新构建/重刷或 `dpkg -i`；见 `skills/build` §5b）。
- 所有“未实测”假设在该阶段首先用最小实验验证，不通过就回退再改方案（`~/.pi/agent/AGENTS.md` 小步规矩）。

---

### Stage 0 — 前置校验（只读，不改任何文件）

**目标**：把 01/02 中标为“未确认”的关键事实在宿主机与板子上补齐；任一关键项不满足则停止后续阶段，不进入实现。

**改动文件清单**
- 无（只读命令 + 把原始输出记录到 `log/2026-12-29-quectel-ota-btrfs/` 下的证据文件；若写 README 证据见 Stage 4）。

**实施要点（待执行命令清单）**
- 宿主机：
  - `command -v btrfs mkfs.btrfs lsinitramfs fakeroot ukify`；`btrfs --version` / `mkfs.btrfs --version`，确认支持 `--rootdir`（`mkfs.btrfs --help | grep -i rootdir`，trixie btrfs-progs 预期支持，未确认）。
  - `ls -lh out/quectel-pi-h1/*.efi out/quectel-pi-h1/flash/{efi.img,system-small.img}`：记录 UKI 实际大小，判断 ESP 512 MiB 容纳“当前 UKI + 临时 `.new` + 备份”的空间策略。
  - `tar tf out/quectel-pi-h1/rootfs.tar | grep -E 'btrfs|initramfs-tools/scripts/local$|/etc/initramfs-tools/(modules|initramfs.conf)$|systemd-ukify|pkexec|polkit'` 与 `tar xOf ...` 查看 `initramfs.conf` 的 `MODULES`、`/usr/share/initramfs-tools/scripts/local` 对 `ROOTFLAGS`/`mountroot` 的处理方式（为 Stage 2 方案定案）。
  - `tar xOf out/quectel-pi-h1/rootfs.tar ./var/lib/dpkg/status | grep -E '^Package: (btrfs-progs|initramfs-tools|systemd-ukify|pkexec|polkit|python3-gi|gir1.2-gtk-3.0)'`：确认依赖现状（GUI/提权相关包名以 trixie 实测为准）。
  - 检查 `out/quectel-pi-h1/flash/rootfs/etc/fstab` 当前内容（`noauto` ESP、ext4 root）与 `out/.../local-repo/*.deb` 名称/版本。
- 板上（adb 或串口；只读或非破坏性探测）：
  - `lsblk -o NAME,PARTLABEL,FSTYPE,SIZE,MOUNTPOINTS`、`findmnt / /boot/efi`、`cat /proc/mounts`、`cat /proc/cmdline`、`df -h / /boot/efi`、`ls -lh /boot/efi/EFI/Linux/`、`ls -l /dev/disk/by-partlabel/`。
  - 若存在 `sgdisk`/`gdisk`：`sudo sgdisk -p /dev/sda`（记录 GPT 精确分区与未分配空间，只读；对应 02 未确认项）。`sudo fdisk -l` 亦可。
  - `ls /lib/modules/$(uname -r)/kernel/fs/btrfs/`；`sudo modprobe btrfs && lsmod | grep btrfs`（验证 UFS 上可加载/已加载）。
  - 检查 `/boot/efi` 是否已挂载、ESP 剩余空间、`/boot/efi/EFI/Linux` 是否有 `-original`/`.bk` 文件；`mount -t vfat PARTLABEL=efi /mnt/test-esp` 仅可选（改 `/boot/efi` 的只读测试也可，注意不写）。
  - 检查当前 rootfs 里的 `update-initramfs`、`/etc/initramfs-tools/`、`/var/lib/.rootfs-grown`、`systemctl status quectel-pi-h1-grow-rootfs`、`command -v pkexec`、`test -e /var/persist/fct_done_flag; echo $?`。
  - 验证已有恢复通道：确认 EDL 可进入（或至少确认 `qdl` 与旧镜像产物齐全）；确认旧 efi+system 镜像可回滚。

**验证命令 / 判据**
- 以上输出全部记录；判定条件：
  1. `mkfs.btrfs --rootdir` 可用（或明确改用其他镜像生成方案）；
  2. initramfs-tools 允许在挂载前决定子卷（`ROOTFLAGS` 或可覆盖 `mountroot` 的具体机制已确认）；
  3. 内核/镜像里有 `btrfs`（至少 `btrfs.ko` + 能放进 initramfs）；
  4. ESP 剩余空间能容纳“新 UKI 临时文件 + 当前 UKI”（否则先 redesign UKI 备份策略）；
  5. 目标板可通过 EDL 恢复（回退前提）。
- 任一失败项输出明确“未确认/需实测”，不带着未知项进入 Stage 1。

**回退方式**
- 无改动，无回退动作。

**风险**
- 板上探针若误写（如 mount 写操作、modprobe 之外动设备）可能影响当前系统；命令保持只读，避免 `mkfs`、写 ESP、改 fstab。
- 板子可能无法连接（02/skill 提到 adb 需要数据线、板子偶尔离线/EDL）；无板上数据时只能静态推断，**不得**把静态推断当已实测。

---

### Stage 1 — 单 `system` 分区改 btrfs（top-level 先跑通，尚无子卷切换）

**目标**：不改 GPT，把镜像的 `system` 文件系统从 ext4 改为 btrfs，并让板子稳定启动到 btrfs 根；验证 btrfs resize、权限/setuid、显示/基础功能无回归。先不引入 initramfs 选卷与回滚，降低变量。

**改动文件清单**
- `tools/make-flash-image.sh`
  - fstab 根行：`/dev/disk/by-partlabel/system / ext4 rw,errors=remount-ro 0 1` → `btrfs rw 0 0`（是否完全去掉 `errors=remount-ro` 按 Stage 0/btrfs 实测；加 `noatime` 可选）。
  - `system-small.img` 生成：`truncate -s "${GIB}G"` + `mkfs.btrfs -f -L system --rootdir "$R" "$IMG"`（代替 `mke2fs ... -d`）；保留镜像名 `system-small.img` 与 `rawprogram0.xml` 不变；保留同一 fakeroot 会话（`Pitfall 3` 的所有权/setuid 要求）。
  - 增加宿主机依赖检查：`command -v mkfs.btrfs`（提示安装 `btrfs-progs`）；`skills/build/SKILL.md` 的 host packages 补充 `btrfs-progs`（文档改动可随本阶段提交）。
  - 注：本阶段 `mkfs.btrfs --rootdir` 把 rootfs 放在 **top-level**（subvolid 5）；`@system` 子卷留到 Stage 2 首启创建（见 Stage 2 说明；不在构建期用特权 loop mount 破坏 fakeroot 流程）。
- `debian/recipes/rootfs.yaml`
  - 在基础 apt 包列表中加入 `btrfs-progs`（和现有 `dosfstools`/`e2fsprogs` 同区）。
- `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/modules`（若 Stage 0 证明 `MODULES=most` 未自动包含 btrfs 才加）
  - 内容加 `btrfs`（或改用 hook `manual_add_modules btrfs`，以 Stage 0 结果定）。
- `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service`
  - `ExecStart=-/usr/sbin/resize2fs /dev/disk/by-partlabel/system` → `ExecStart=-/usr/bin/btrfs filesystem resize max /`（实际 `btrfs` 路径按 `dpkg -L btrfs-progs` 实测调整；保留 `ConditionPathExists=!/var/lib/.rootfs-grown`、`ExecStartPost=/usr/bin/touch /var/lib/.rootfs-grown`、`RemainAfterExit=yes`）。
- `boards/quectel-pi-h1/board.env`
  - 本阶段若 vendor deb 有改动才 bump `VENDOR_VER`；`SYSTEM_GIB`、`RAWPROGRAM`、`CMDLINE`、`ESP_UKI_NAME` 保持不变。
- 可选文档：`skills/build/SKILL.md`（host 依赖 `btrfs-progs`）。

**实施要点**
- 不改 UKI 生成逻辑；`make-uki.sh` 的 cmdline 仍 `root=/dev/disk/by-partlabel/system`，btrfs 根通过文件系统类型自动识别挂载（blkid）。
- `persist` 仍为 ext4，`fstab.extra` 不动；`e2fsprogs` 仍保留（不要误删）。
- 确认 `rawprogram0.xml` 未变（仍只写 `efi` + `system`，GPT/签名链不碰；`patch0.xml` 仍 no-op）。
- 首启迁移到 `@system` 子卷不在本阶段做：先验证“btrfs top-level 可启动 + 可 resize + 权限正确”。

**验证命令 / 判据**
- 宿主机（重建后）：
  - `./build-firmware.sh quectel-pi-h1`（或按阶段强制重建；耗时高需安排）。
  - `file out/quectel-pi-h1/flash/system-small.img` 或 `btrfs inspect-internal dump-super out/quectel-pi-h1/flash/system-small.img | head`：应为 btrfs 且大小 8 GiB。
  - `grep '/dev/disk/by-partlabel/system' out/quectel-pi-h1/flash/rootfs/etc/fstab`：类型 `btrfs`、passno 0。
  - `tar xOf out/quectel-pi-h1/rootfs.tar ./var/lib/dpkg/status | grep -A3 '^Package: btrfs-progs'`：`Status: ... installed`。
  - 解出 initrd 检查模块（如 `tar xOf out/quectel-pi-h1/rootfs.tar ./boot/initrd.img-$KVER > /tmp/initrd.img && lsinitramfs /tmp/initrd.img | grep -E 'btrfs'`）：含 btrfs 模块/工具（若 `lsinitramfs` 不可用，用 Stage 0 确认的等价检查）。
  - `dpkg-deb -c out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_*.deb | grep -E 'grow-rootfs|initramfs'`：权限/属主 root/root。
- 板上（按 `skills/flash` 用 qdl 刷 `efi` + `system`；注意刷 `system` 会覆盖旧根）：
  - `findmnt -no FSTYPE /` → `btrfs`；`findmnt -no OPTIONS /`、`cat /proc/mounts | grep ' / '`；
  - `df -h /` / `btrfs filesystem usage /` → 扩容到 ~114G（若未自动扩，确认 grow-rootfs 服务执行成功：`systemctl status quectel-pi-h1-grow-rootfs`，`ls -l /var/lib/.rootfs-grown`）；
  - `stat -c '%U:%G %a' /usr/bin/sudo` → `root:root 4755`（验证 fakeroot+mkfs.btrfs 所有权/setuid）；
  - `ls /sys/class/drm/` 有 `card0-HDMI-A-1`（显示无回归）；`systemctl --failed` 无新增失败；`dmesg | grep -iE 'btrfs|EXT4-fs'`；
  - 连续重启两次稳定进入登录；`id`/`df`/`apt-cache policy btrfs-progs` 正常；
  - 明确判据：任何一次启动进入 emergency/无法挂载根/权限变 1000 即判失败，不能进入 Stage 2。

**回退方式**
- `git checkout -- tools/make-flash-image.sh debian/recipes/rootfs.yaml boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service boards/quectel-pi-h1/board.env skills/build/SKILL.md`（并删除新增的 `boards/quectel-pi-h1/rootfs/etc/initramfs-tools/modules` 若存在）。
- 重新构建 ext4 旧镜像并 EDL 刷回 `efi` + `system`（刷前保留旧镜像产物到临时目录或靠重新构建）；`persist` 不动。
- 若板子无法启动：进 EDL 刷旧 `efi.img` + `system-small.img`（不要刷 `patch*.xml`）。

**风险**
- `mkfs.btrfs --rootdir` 在 fakeroot 下可能丢失属主/setuid（需实测；若丢，需改用其他镜像生成方式，例如容器内特权 loop mount——但会改动构建流程，需单独立项评估）；先保留 `stat /usr/bin/sudo` 判据。
- initramfs 未含 btrfs 模块/工具 → 启动时找不到根，只能 EDL 恢复。
- fstab 根选项（`errors=remount-ro`、passno）不被 btrfs 接受 → 挂载失败。
- btrfs 在该 UFS/GPT/UKI 平台从未验证（02 §7）；UFS 驱动对 btrfs 的 I/O 特性需上板后观察（dmesg/稳定性）。
- 构建宿主未装 `btrfs-progs` 会直接失败；需补 host 依赖。
- 刷 `system-small.img`（8 GiB）覆盖板上 114 GiB 分区内的文件系统会被截断回 8 GiB 起始格式，然后靠 resize 扩回——与现有 ext4 流程相同，但仍需验证 resize 在 btrfs 上成功。
- 本阶段改动回退后需要重刷两个分区；确保 EDL/固件可用。

---

### Stage 2 — initramfs 选卷与回滚服务（子卷布局 + `@backup` + 失败回退 + 启动确认；暂不做包升级）

**目标**：完成最小可用的启动/回滚闭环：首次把 top-level 根转成 `@system` 子卷；initramfs 读 `current_vol` 选子卷；`restore_flag`/启动失败阈值切 `@backup`；systemd 启动确认清理计数；`ota_run` 提供 `init/current/list/backup/restore/rollback/boot-confirm`；验证注入失败可自动恢复。**升级载荷（Stage 3）尚未接入**，`upgrade` 可先返回“未实现”。

**改动文件清单（均放 `boards/quectel-pi-h1/rootfs/`，由 vendor deb 安装）**
- `etc/default/quectel-ota`：配置（板级事实，需与 `board.env` 一致性校验/文档约束）：
  - `SYS_PARTLABEL=system`、`ESP_PARTLABEL=efi`、`ESP_MOUNT=/boot/efi`、`ESP_UKI_NAME=linux-qcm6490-idp.efi`（与 `board.env:ESP_UKI_NAME` 对应）、`OTA_META_DIR=ota-meta`、`TOP_MOUNT=/mnt/ota-top`、`INIT_SUBVOL=@system`、`BACKUP_SUBVOL=@backup`、`BOOT_FAIL_THRESHOLD=3`、`STATE_DIR=/var/lib/quectel-ota`。
- `usr/sbin/ota_run`（重写，`#!/bin/sh`；需要 bash 的地方显式 `#!/bin/bash`；busybox 兼容子命令）：
  - CLI：`current` / `list` / `init` / `backup` / `restore` / `rollback <vol>` / `delete <vol>` / `boot-confirm` /（`upgrade` 暂留占位）；
  - 统一子卷名校验 `^@[A-Za-z0-9._-]+$`，禁 `@backup` 作为升级目标；所有元数据原子写（`.tmp.$$` → `sync` → `mv`）；`mount_top()` 挂 top-level 到 `$TOP_MOUNT`（`mount -t btrfs -o subvolid=5 /dev/disk/by-partlabel/system ...`）；不在每次调用里 `btrfs resize max`。
- `usr/lib/quectel-ota/ota-initramfs`（或直接由 hook 安装到 initramfs 的 `/usr/lib/quectel-ota/ota-initramfs`）：initramfs 选卷实现主体（可被 `local-top` 调用）。
- `etc/initramfs-tools/hooks/quectel-ota`（可执行）：
  - `manual_add_modules btrfs`（依赖解析模块；若 Stage 0 确认 initramfs.conf `MODULES=most` 已自动含则仍保留显式更稳）；
  - `copy_exec /usr/lib/quectel-ota/ota-initramfs /usr/lib/quectel-ota/ota-initramfs`；
  - 需要时把 `findmnt`/`mount` 等可用命令带进 initramfs（busybox 优先；缺什么补什么，以 Stage 0/2 实测为准）。
- `etc/initramfs-tools/scripts/local-top/quectel-ota`（可执行）：
  - 在 stock `/scripts/local` 的 `mountroot()` 前执行；等待 `/dev/disk/by-partlabel/$SYS_PARTLABEL`（udev/rootwait 时序需实测，用有限重试 + 超时避免死等）；
  - 读取/更新 top-level `/ota-meta/`，按下列算法决定最终挂载子卷；将选择结果交给 stock local（首选：设置 initramfs-tools 的 `ROOTFLAGS`/rootflags 变量为 `subvol=<target>`；若实测该机制不可用，则退回在脚本内提前把目标子卷挂到 `${rootmnt}` 并由 stock local 复用——**以 Stage 0 对 trixie initramfs-tools 源码的结论定案**）；
  - 挂载完/返回前卸载临时 top-level 挂载，避免 `run-init`/switch_root 前残留 busy mount。
  - 算法（伪码）：
    ```
    dev=/dev/disk/by-partlabel/$SYS_PARTLABEL
    mount -t btrfs -o subvolid=5 "$dev" "$TOP"
    vol=$(trim < "$TOP/ota-meta/current_vol" 2>/dev/null) || vol=""
    if [ -z "$vol" ] || ! valid_name "$vol"; then
        # 首次 btrfs top-level 镜像：不干预，让 stock local 挂 top-level
        umount "$TOP"; exit 0
    fi
    # 目标有效性/回退决策
    if [ -f "$TOP/$vol/restore_flag" ] || \
       { [ -f "$TOP/ota-meta/boot_fail_vol" ] && [ "$(trim < "$TOP/ota-meta/boot_fail_vol")" = "$vol" ]; }; then
        target="$BACKUP_SUBVOL"
    elif attempts >= threshold; then
        write boot_fail_vol=$vol; write boot_attempts=0; target="$BACKUP_SUBVOL"
    elif [ -d "$TOP/$vol" ]; then
        write boot_attempts=$((attempts+1)); target="$vol"
    else
        # current_vol 指向不存在的子卷：尝试 @backup，再尝试 @system，再退回 top-level/shell
        target=...
    fi
    # 若 target 不存在（如首次无 @backup）：按安全顺序回退并打印 kmsg 日志
    umount "$TOP"   # 或先挂 target 再卸载；以 initramfs 挂载语义实测为准
    mount -t btrfs -o subvol="$target" "$dev" "${rootmnt}"   # 或设置 ROOTFLAGS 由 local 挂
    ```
  - `boot_attempts`/`current_vol` 写入用 top-level 读写挂载 + 原子写 + `sync`；注意 `restore_flag` 检查必须针对 `$TOP/$vol/restore_flag`（子卷根），不是 top-level 元数据目录。
- `etc/systemd/system/quectel-ota-boot.service`（oneshot）：
  - `After=local-fs.target`、`Before=shutdown.target`；`ExecStart=/usr/sbin/ota_run boot-confirm`；`RemainAfterExit=yes`；**不用 `ConditionPathExists=/var/persist/fct_done_flag`**；启用 symlink `etc/systemd/system/multi-user.target.wants/quectel-ota-boot.service`（相对软链，按 `skills/vendor-packaging` 的 `multi-user.target.wants` 相对链接惯例）。
  - `boot-confirm` 逻辑：判断当前根子卷（`/proc/mounts` 中 `subvol=/...` 或 `btrfs inspect-internal rootid /` 等，需实测精确判断法）：
    - 若当前根是 `@system` 或 `@vN`（正常）：删除 top-level `boot_attempts`、`boot_fail_vol`（以及历史遗留的当前子卷 `/restore_flag` 不应存在），记录启动成功日志；
    - 若当前根是 `@backup`：执行 `restore_from_backup`（读 `ota-meta/current_vol` 得目标名字，校验名字合法且非 `@backup`；若目标存在则 `btrfs subvolume delete`；`btrfs subvolume snapshot @backup -> target`；从 `@backup` 内 `STATE_DIR/current.efi(.md5)` 还原 UKI 到 ESP；清理 `restore_flag`/`boot_fail_vol`/`boot_attempts`；写 `current_vol=target`；`sync`；`reboot`）；
    - 若当前根是 top-level（首次未 init）：交给 `quectel-ota-init.service`（或这里触发），不要误删/误切。
  - 确认时机边界：`After=local-fs.target` 表示“systemd 起了且本地文件系统挂好”即算启动成功，不包含图形/网络健康检查；该简化需在文档明确（Yocto 同级别）。
- `etc/systemd/system/quectel-ota-init.service`（oneshot，首启转换）：
  - 条件：根为 btrfs top-level（`rootid=5`；检测方式以实测为准）且 top-level `ota-meta/current_vol` 不存在；用一次性标记防重复（如 `/ota-meta/init.lock`/失败不写 current_vol）；
  - 动作：挂 top-level 到临时点 → 尝试 `btrfs subvolume snapshot <top> <top>/@system`（若 btrfs 拒绝 top-level 快照，回退方案：创建 `@system` 子卷 + 挂载后 `cp -a --reflink=auto` 拷贝（需排除虚拟文件系统 / 在单用户或受控条件下执行；具体以 Stage 0/2 实测定））→ 删除 `@system` 内被快照带进去的 `ota-meta` 目录（只影响该子卷副本，确保 rootfs 内不出现此元数据目录）→ 若 ESP 可挂载，复制当前 ESP UKI 到 `@system` 的 `STATE_DIR/current.efi` + md5 → 写 `ota-meta/current_vol=@system` → 创建初始 `@backup` 快照（`btrfs subvolume snapshot @system @backup`）→ `sync` → `reboot`；
  - 幂等/安全：任何一步失败不写 `current_vol`，下次仍从 top-level 启动（可重试/人工介入），禁止无限重启循环。
- `etc/systemd/system/multi-user.target.wants/quectel-ota-init.service`（相对软链）。
- 可能需要的辅助：`initial` UKI 备份路径、`usr/lib/quectel-ota/` 公共 shell 函数库（避免 `ota_run` 与 initramfs 脚本重复解析配置；注意 initramfs 无法访问 rootfs 脚本，配置需在 hook 中带入或以常量生成）。
- `boards/quectel-pi-h1/board.env`：bump `VENDOR_VER`（land 本阶段提交时）。

**实施要点**
- `destroy @backup` 的安全性：升级前重建 `@backup` 会覆盖旧备份（01 §6 风险 10）；Stage 2 先保留简单语义并提供 `ota_run backup` 手动刷新；`@backup` 默认保留初始/上次升级前状态。
- `ota_run init` 在 Debian 侧作为 `quectel-ota-init` 的 CLI 等价物；`ota_run backup` 刷新 `@backup`（删旧后快照当前子卷）；`ota_run rollback @system` 等只做子卷/UKI 切换测试（UKI 备份路径先用当前子卷 `STATE_DIR/current.efi`）。
- 日志/可观测性：initramfs 阶段可用 `/dev/kmsg` 打印选中子卷/回退原因（不留在热路径/不影响性能）；rootfs 侧 `journalctl -u quectel-ota-*`。
- 不要修改 UKI cmdline；不需要 `fw_setenv`/U-Boot。
- `findmnt`/`mountpoint` 等工具在 initramfs 中可能不存在：脚本尽量用 `/proc/mounts` + busybox 基础命令；Stage 2 必须验证。

**验证命令 / 判据**
- 宿主机：
  - `sh -n boards/quectel-pi-h1/rootfs/usr/sbin/ota_run boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota/ota-initramfs`；
  - `dpkg-deb -c out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_*.deb`：看到 hook/local-top/systemd unit/相对 wants 软链，权限 root/root 且 hook 可执行；
  - 重建 rootfs 后解出 initrd 检查：`tar xOf out/quectel-pi-h1/rootfs.tar ./boot/initrd.img-$KVER > /tmp/initrd.img && lsinitramfs /tmp/initrd.img | grep -E 'quectel-ota|btrfs|local-top'`（工具名/路径按 Stage0 结果调整）：必须包含 `btrfs.ko*`、hook/选卷脚本、`/scripts/local-top/quectel-ota`；
  - `tar tf out/quectel-pi-h1/rootfs.tar | grep -E 'quectel-ota-(boot|init)\.service|default/quectel-ota'`。
- 板上（刷 `efi` + `system` 后）：
  1. 首次启动（top-level）：`findmnt -no FSTYPE /` = btrfs、`findmnt -no OPTIONS /` 无 `subvol=/@`（top-level）；`journalctl -u quectel-ota-init` 成功创建 `@system` 并自动重启；若 `quectel-ota-init` 失败：检查 `ota_run` 状态/日志，仍能登录 top-level，不进入循环。
  2. 第二次启动：`sudo ota_run current` → `/@system`；`findmnt -no OPTIONS /` 含 `subvol=/@system`；`sudo btrfs subvolume list /`（或 `ota_run list`）显示 `@system`、`@backup`；`ls /mnt/ota-top/ota-meta/` 仅元数据（首启后若 `/mnt/ota-top` 未挂，通过 `ota_run list` 验证）；rootfs 内不存在 `/ota-meta` 目录（`ls /ota-meta` 应为空/不存在）；
  3. 启动确认：重启后 `ls /mnt/ota-top/ota-meta/boot_attempts` 不存在（或 `ota_run` 查看），`systemctl status quectel-ota-boot` 为成功；`systemctl --failed` 干净；
  4. 失败注入 A（`restore_flag`）：先 `sudo ota_run backup`；`sudo ota_run` 或手工创建 `@vtest` 快照（可用 `btrfs subvolume snapshot /@system <top>/@vtest` 经挂载 top-level 或 `ota_run` 提供测试命令），在 `@vtest/restore_flag` 放文件，写 `ota-meta/current_vol=@vtest`，重启：initramfs 应挂 `@backup`；`quectel-ota-boot` 检测当前根 `@backup` 后重建 `@vtest` 并还原 UKI、清 flag、写回 `current_vol=@vtest`、再次重启；最终 `ota_run current` 为 `/@vtest`，`/restore_flag` 不存在，`ls /sys/class/drm` 正常；
  5. 失败注入 B（阈值）：创建 `@vtest` 快照后删掉其中 `/sbin/init`（只破坏 `@vtest`，不碰 `@system`/`@backup`），设 `current_vol=@vtest`，连续重启：每轮 `boot_attempts` 递增，达到 3 后 initramfs 改挂 `@backup` 并由 boot 服务恢复/重启；最终回到可用子卷（日志中可见 3 次失败记录）；若恢复失败，仍能通过 EDL 刷回；
  6. 手动回滚：`sudo ota_run rollback @system`（先验证 `@system` 内 UKI 备份存在）→ 重启后 `ota_run current` = `/@system`，ESP UKI md5 与恢复源一致；
  7. 以上每一步都同步验证显示（`/sys/class/drm` 有 `card0-HDMI-A-1`）、`systemctl --failed`、根可读写；判据不通过即停，不进入 Stage 3。

**回退方式**
- 删除新增 `boards/quectel-pi-h1/rootfs/` 下的 `etc/default/quectel-ota`、`usr/sbin/ota_run`、`usr/lib/quectel-ota/*`、`etc/initramfs-tools/hooks/quectel-ota`、`etc/initramfs-tools/scripts/local-top/quectel-ota`、`systemd` 新 unit 及 wants 软链（`git checkout`/删除未跟踪文件谨慎确认），恢复 `VENDOR_VER`。
- 重建并 EDL 刷回 Stage 1 的 btrfs 镜像（或 Stage 0 前旧 ext4 镜像，若 Stage 1 也是新建的；刷前保留旧 `efi.img`/`system-small.img`）。
- 板上若卡在 `@backup` 或 initramfs shell：可 EDL 刷回镜像；不要尝试改 GPT。

**风险**
- **最大不确定性**：Debian `initramfs-tools` 中设置子卷挂载的具体机制（`ROOTFLAGS` 变量覆盖 vs local-top 提前挂载）；Stage 2 一开始必须用最小 initramfs 实验确认，失败即停并调整设计。
- initramfs 中 udev/`by-partlabel` 符号链接出现时机、busybox 命令可用性、top-level 挂载/卸载与 `switch_root` 的兼容性均未实测。
- `btrfs subvolume snapshot` 对 top-level（rootid 5）是否被允许未实测（Yocto 代码按可快照编写但未复现）；回退方案（创建 `@system` + 拷贝）涉及 live root 拷贝一致性风险，可能需单用户/initramfs 内完成。
- 在 initramfs 中对 top-level 做 rw 写（`boot_attempts`）并在掉电时原子性：COW 文件系统仍应做 `.tmp`+`sync`+`mv`，但崩溃窗口仍可能丢计数；无法验证所有掉电点。
- 启动失败回退依赖“系统至少能进入 initramfs”；UKI/内核在 initramfs 之前损坏（Stage 3 风险）时此回退链条失效。
- `boot-confirm` 在 `local-fs.target` 即确认，可能把“本地文件系统挂好但关键服务起不来”判为成功；如需更强健康判据（如 graphical/关键 unit），留待后续，当前明确为已知限制。
- 自动重启循环/首启 init 失败保护需仔细做（`init` 失败不能写指针、不能反复 reboot）；否则板子进入重启环需 EDL。
- `@backup` 被刷新后无第二份历史备份（与 Yocto 相同限制）；MVP 不做 `history_ver` 自动整理（简化，旧版本子卷需手工 `delete`）。

---

### Stage 3 — 基于 dpkg/apt 的升级流程与内核/UKI/模块一致性

**目标**：实现可用、可回滚的 OTA 事务：从升级载荷安装新内核/模块/vendor/kmod 与预构建 UKI 到新子卷，保证 **UKI / vmlinuz / `/lib/modules` 同一版本在同一子卷**，切换 `current_vol`，失败自动回退 `@backup`；覆盖同内核与**变更内核 release** 两种场景；明确 rolling/pinned 与 `local-kernel.pref` 的边界。

**改动文件清单**
- `boards/quectel-pi-h1/rootfs/usr/sbin/ota_run`：增加 `upgrade <@vN> --payload <tar|dir>`、`rollback <@vN>` 完整实现、`boot-confirm` 中 `restore_from_backup` 的 UKI 恢复、`list/delete` 完善；保留进度标记（如 `[STEP n] ...`，供 GUI 解析）。
- `boards/quectel-pi-h1/rootfs/usr/lib/quectel-ota/*`：必要时拆分函数库（挂载/ESP/UKI 校验/子卷事务）。
- `boards/quectel-pi-h1/rootfs/etc/default/quectel-ota`：增加载荷/状态相关默认值（如 `OS_RELEASE_UKI`/校验要求、`UPGRADE_BOOT_DELAY` 等，按实现需要）。
- `tools/build-ota-payload.sh`（新建，board-agnostic）：
  - usage：`tools/build-ota-payload.sh <board> [--out <path>]`；
  - 读取 `out/<board>/local-repo` 的 deb（至少 `linux-image-*.deb`、`$VENDOR_PKG_*.deb`、`kmod-*`；是否含 headers 按需）+ 当前 `out/<board>/$UKI_NAME`（由既有 `tools/make-uki.sh` 生成并已验证 AA64/`.dtb`）+ `board.env` 的 `KVER/KDEBVER/ESP_UKI_NAME/DTB` 等；
  - 生成 `manifest`（含 `KVER`、`KDEBVER`、`VENDOR_VER`、`BUILD_ID`、`ESP_UKI_NAME`、各文件 `sha256`）并打包 `payload-<vol>.tar`；脚本不硬编码 board 名，目录与值从 `board.env`/`out/<board>` 推导；
  - 对 `linux-image` deb 与 UKI 中 kernel 来源做一致性检查（至少版本字段、`vmlinuz` 校验；更强可校验 UKI 内嵌 vmlinuz/initrd 与本地文件 hash，需确认 ukify 产物可解析性——标未确认）。
- 可选：`skills/build/SKILL.md` 或新 `skills/ota/SKILL.md` 记录载荷构建方式（待验收后）；`skills/rootfs-update` 保持“板上 apt 不能升级本地 deb/内核”的既有事实描述，OTA 另有通道。
- `boards/quectel-pi-h1/board.env`：bump `VENDOR_VER`；不改 `local-kernel.pref` 生成逻辑（`debian/recipes/rootfs.yaml` 保持原样，除非 Stage 0 证明需要为 btrfs/OTA 加基础包——Stage 1 已加 `btrfs-progs`）。
- 注意：**不**新增 `boards/<board>/sources` 源 deb（除非 Stage 4 需要独立依赖）；先使用 vendor deb 通道。

**实施要点（升级事务，建议顺序）**
1. 前置校验（`ota_run upgrade` 开始前）：
   - 当前根必须是 `current_vol` 指向的合法子卷（不是 top-level、不是 `@backup`）；若不是则拒绝或先引导修复；
   - 目标名 `^@[A-Za-z0-9._-]+$`，不能是 `@backup`、不能是当前/已存在子卷（或明确首次策略）；`btrfs subvolume list` 查重；
   - 载荷解包到临时目录：校验 `manifest` 全部 `sha256`；确认 `linux-image` deb 的 `KVER/KDEBVER` 与 manifest/UKI 记录一致；确认 ESP 可挂载且有足够空间；确认磁盘可用空间（`btrfs filesystem usage /`）足够容纳新子卷 + 包安装（CoW 共享但新文件需空间；~114G 预期充足，仍需实测校验）；
   - 对比 `/etc/buildinfo`；若 pinned 模式且启用可选 apt 步骤，则明确 `apt-snapshot-toggle` 状态/网络要求（MVP 默认不联网、只装载荷）。
2. 保障当前可回滚：
   - 确认当前子卷内 `STATE_DIR/current.efi(.md5)` 存在且与 ESP 当前 UKI 一致（`md5sum` 比对）；若不存在（例如首次升级前未保存），从 ESP 复制并写 md5 到当前子卷 `STATE_DIR/`；
   - 处理/清理旧 `@backup`（如已存在，按策略删除后重建）→ `btrfs subvolume snapshot <当前> @backup`；`sync`；
   - 在当前子卷根 `touch /restore_flag`（若中途失败/掉电，下一次 initramfs 会走 `@backup`；成功切换前删除）；注意：若先 touch flag 再快照目标子卷会把 flag 带进目标；本设计用“快照 `@backup` → 快照 `@vN` → 再 touch 当前子卷 flag”，或快照后确保 `@vN/restore_flag` 不存在（按实际顺序在实现里固定并测试）：
     - 推荐顺序：`snapshot current -> @backup` → `snapshot current -> @vN` → 在**当前子卷** `touch /restore_flag` → 在 `@vN` 内做升级；这样 `@backup`/`@vN` 初始都不带 flag；若掉电在切换 `current_vol` 之前，下次 initramfs 看到当前子卷（旧 root）有 flag → 走 `@backup` 恢复；若在删除旧子卷/切换后掉电，需保证不误恢复（见下）。
3. 在 `@vN` 内应用升级：
   - 挂载 `@vN`（通过 top-level 或临时挂载点）并对 `/dev`、`/proc`、`/sys` 等做 chroot 所需 bind 挂载（仅 chroot 期间，结束/失败时清理；若 `dpkg` postinst 需要更多挂载按实测补）；
   - `chroot` 内按顺序 `dpkg -i`：`linux-image-*.deb`（触发 initramfs 生成/工具依赖，失败要捕获）→ `$VENDOR_PKG` → kmod debs；或一次性 `dpkg -i /payload/debs/*.deb` 以让 dpkg 同时看到包间依赖；验证 `dpkg --audit`/`dpkg -l` 状态；依赖板上没有的外部依赖时明确报错（MVP 不带网络包解析，依赖应已存在于 rootfs；本项目 kmod/vendor 只依赖 `linux-image-$KVER (= $KDEBVER)`，需确认新版本依赖被一起装）；
   - 确认 `update-initramfs -c -k $NEW_KVER` 产物存在于 `@vN/boot/initrd.img-$NEW_KVER`（linux-image postinst 可能已生成；若被抑制或未触发，需要在 chroot 内显式运行；先检查 Debian `linux-image` 包的触发器行为，未确认需实测）；
   - 把载荷 UKI 写入 `@vN/STATE_DIR/current.efi` + `.md5`（作为该版本回滚备份）；验证 `@vN/lib/modules/$NEW_KVER/` 与新内核 deb 一致、`vmlinuz-$NEW_KVER` 存在；验证 `@vN` 内 initramfs **已包含**我们的 OTA hook 与 btrfs 支持（chroot 内 `lsinitramfs` 或检查文件——板上可能无 `lsinitramfs`，可用 `zstd`/`gzip` 解压 `initrd` 粗略查文件名，具体方式 Stage 3 定；重要：新 initrd 必须能再次选卷，否则升级后卡死）；
   - 可选用户态升级（非 MVP 必需）：固定 hook 或 `--apt-upgrade` 标志下 `chroot @vN apt-get update && apt-get upgrade -y`；rolling 走 live 源、pinned 走当前 snapshot 源状态；记录 `buildinfo`；无网络/失败时按事务失败处理。**不**执行载荷自带的任意 `system_upgrade.sh`；不搬 `wait_for_network` 死等。
4. 更新 ESP UKI（事务最后的外设写入点）：
   - 挂载 ESP（`/boot/efi` 当前 `noauto`，若未挂载则 `mount -t vfat PARTLABEL=efi /boot/efi`）；
   - 记录 ESP 当前 UKI 备份（ESP 只放临时 `.new` + `.bk` 或只用 `.new`；考虑 512MiB 空间，优先不在 ESP 保留多份历史，历史 UKI 留在各子卷 `STATE_DIR/`）；
   - 写 `/boot/efi/EFI/Linux/$ESP_UKI_NAME.new` → `sync` → `sha256/md5` 校验 → 原子 `mv` 覆盖`$ESP_UKI_NAME` → 再次校验；失败则恢复旧 UKI（若有 `.bk` 或从当前子卷备份），删除 `@vN`，清 `restore_flag`，**不写 current_vol**，保持旧根启动；
   - 可选校验：PE machine `aa64` 与 `.dtb` 段在设备侧检查（板上需 python/shell 能力，预计预构建主机已校验，设备侧做 md5/长度即可；未确认设备侧工具）。
5. 切换与清理：
   - 更新 `@vN/version` 或 `/var/lib/quectel-ota/version`（可选；Yocto 有 `/version` 但 Debian 无读取方，作为元数据保留）；
   - 原子写 top-level `/ota-meta/current_vol=@vN`（`.tmp`→`sync`→`mv`）；
   - 删除当前（旧）子卷根 `/restore_flag`；`sync`；
   - 记录成功日志；可选择延时/立即 `reboot`（与 GUI 进度兼容：打印 STEP 标记后退出/reboot；先让 CLI 正常返回，`--reboot` 选项或提示手动 `reboot`，避免测试时被强制重启；Yocto 文档提到 adb 后台会被杀，升级需前台执行，Debian 侧同理提示用串口/adb 前台）；
   - 415 注意：`restore_from_backup()` 在新 boot 服务里运行时恢复 `@backup` 的 UKI；`rollback` 从目标子卷 `STATE_DIR/current.efi` 恢复 UKI 并写 `current_vol`；清理 `restore_flag`/`boot_attempts` 的归属要与 initramfs 决策一致。
6. 内核/模块/UKI 一致性设计（针对 Yocto 黑屏根因）：
   - 绝不在旧根上只换 UKI；所有升级都先建新子卷、在新子卷内装 new kernel deb（含 `/lib/modules/$NEW_KVER` 与 `vmlinuz`）、生成/确认新 initrd、再写与同一构建对应的 UKI；切换后新根与 UKI 同源；
   - UKI 由主机 `tools/make-uki.sh` 从新 rootfs 构建（含新 DTB），保证 PE `aa64` 与 `.dtb`；manifest 绑定 `KVER`/`KDEBVER`/UKI hash；
   - 回滚时从目标（旧）子卷 `STATE_DIR/current.efi` 恢复旧 UKI，与旧子卷 `/lib/modules` 配对；若缺失则在回滚前拒绝并提示人工修复（避免 Yocto `restore_kernel_from_subvol` 缺失路径失败仍停在 `@backup` 的情况）。
7. rolling/pinned 与 `local-kernel.pref`：
   - 保留 `/etc/apt/preferences.d/local-kernel.pref` 不改；OTA 安装本地 deb 用 `dpkg -i`（新子卷内），不受 pin 限制也不从 QLI 拉内核；
   - 校验升级后 `apt-cache policy linux-image-*` 仍显示 QLI 源 `-1`；新内核版本与 `dpkg -l` 一致；
   - pinned 镜像的 snapshot 源/toggle 不动；MVP 载荷离线升级不依赖网络，可选 apt 步骤仅在用户明确开启时访问源（网络失败按失败回滚，**不在 pinned 场景下静默切 rolling**）；pinned 行为标注未硬件验证。

**验证命令 / 判据**
- 宿主机：
  - 构建后 `tools/build-ota-payload.sh quectel-pi-h1 --out out/quectel-pi-h1/ota/payload-@v2.tar`；
  - `tar tf out/quectel-pi-h1/ota/payload-@v2.tar` 应含 `manifest`、`debs/linux-image-*.deb`、`debs/quectel-pi-h1-vendor_*.deb`、`debs/quectel-pi-h1-kmod-*.deb`、`uki/linux-quectel-pi-h1.efi`；
  - `manifest` 中 `KVER/KDEBVER/ESP_UKI_NAME` 与 `out/quectel-pi-h1/local-repo`、`board.env` 一致；`sha256sum` 复核全部通过；`sh -n ota_run`。
- 板上（测试板；升级前先保存旧镜像/确认 EDL 可用）：
  - 同内核（仅用户态/同 KVER 重打包）成功路径：把 payload 推到板上（如串口/adb），前台执行 `sudo ota_run upgrade @v2 --payload /tmp/payload-@v2.tar`；观察 STEP 日志无失败；`sudo ota_run current` 立刻返回 `/@v2`（或按阶段先 `sudo ota_run list`）；`sudo reboot`；
  - 启动后：`findmnt -no OPTIONS /` 含 `subvol=/@v2`；`sudo ota_run current` = `/@v2`；`cat /proc/version`、`uname -r` 与预期内核一致；`ls /lib/modules/$(uname -r)` 存在；`modinfo -F vermagic /lib/modules/$(uname -r)/kernel/drivers/gpu/drm/msm/msm.ko` 等关键模块前缀等于 `uname -r`；`ls /sys/class/drm/` 有 `card0-HDMI-A-1`（显示正常）；`systemctl --failed` 干净；`ls /mnt/ota-top/ota-meta/` 无 `boot_attempts`/`restore_flag`；`md5sum /boot/efi/EFI/Linux/$ESP_UKI_NAME` 与 payload/UKI 记录一致（按需先挂载 `/boot/efi`）；`dpkg -l linux-image-* quectel-pi-h1-vendor quectel-pi-h1-kmod-*` 为新版本；`apt-cache policy linux-image-$(uname -r)` 仍见 QLI `-1`；
  - **内核变更测试（必做）**：按 `skills/kernel-build` 修改内核 patch/config 或 bump `BOARD_KERNEL_REV`/使 `KVER` 变化，完整构建 rootfs/UKI、`tools/build-ota-payload.sh` 产出新载荷，按上一条升级；判据：`uname -r` = 新版本、`/lib/modules` = 新版本、关键模块 `modinfo -F vermagic` = 新版本、`ls /sys/class/drm` 有 card0（复现 Yocto 黑屏场景并确认不再复现）；随后 `sudo ota_run rollback @system` → 重启后 `uname -r` 与 `/lib/modules` 回到旧版本、ESP UKI md5 回到旧值、显示正常；
  - 失败/回滚测试：
    - 载荷篡改/缺 deb/`sha256` 不符：`ota_run upgrade` 在前置校验失败，不建/不切子卷、旧根不变、`current_vol` 不变、`/restore_flag` 不存在，重启仍在旧根；
    - 升级中途强制失败（例如在 `@vN` 安装阶段注入错误/`kill -9`/断电模拟至多可安全操作范围）：重启动后 initramfs 因当前子卷 `/restore_flag` 走 `@backup`，启动服务执行 `restore_from_backup` 并回到旧版本；若失败停在 `@backup`，保留日志并可通过 EDL 恢复；
    - 回滚 CLI：`sudo ota_run rollback @system` 校验 UKI 源、写回、重启后根/内核/UKI 一致；
  - pinned/rolling 判定（静态）：`grep '^SNAPSHOT' /etc/buildinfo`、`apt-cache policy`、OTA 离线路径在 pinned 镜像上不依赖网络（**pinned 实机未验证，标记未确认**）。

**回退方式**
- 代码回退：`git checkout --` 修改的 board rootfs 文件/`tools/build-ota-payload.sh`；恢复 `VENDOR_VER`；重建并重刷旧镜像；已升级的板子用 `sudo ota_run rollback <旧子卷>` 或 EDL 刷回旧 `efi` + `system`。
- 事务回退：`@backup` + `restore_flag` 自动恢复；UKI 失败时从子卷 `STATE_DIR/current.efi` 或 `.bk` 恢复；最坏 EDL 刷旧镜像（不改 GPT）。
- 不经 `ota_run` 支持的旧板：走现有 EDL 全量刷 `efi`+`system`。

**风险**
- **UKI 在 initramfs 之前失败（内核 panic/PE 无效/ESP 写坏）无法由本方案自动恢复**：板载 UEFI 固定加载单一 `$ESP_UKI_NAME`，没有第二槽/loader 回退；只能靠 EDL 刷回或恢复 ESP 备份。必须靠主机预校验（`make-uki.sh` 已有 AA64/`.dtb` 校验）+ 写入前校验/备份降低，但风险不可避免（对应 Yocto 文档“升级中掉电可能损坏”）。这是最大残余风险，必须写入文档和测试流程（先同内核升级验证，再变更内核）。
- ESP 512 MiB 空间：UKI 实际大小未确认（Stage 0 需量）；临时 `.new` + 当前 UKI 可能吃紧，若不够需改为直接覆盖+子卷备份策略并单独实测断电；`noauto` 下挂载失败/权限失败会导致升级中止（应中止不切指针）。
- chroot 内 `dpkg`/`update-initramfs` 触发器/服务在板上能否正常执行未实测；`/dev`/`/proc`/`/sys`/`/run` 绑定挂载与清理不当会失败或污染。
- 新子卷初始化 UKI 备份/`@backup` 策略与 `restore_from_backup` 的交互复杂（多次升级、掉电窗口、`@vN` 遗留子卷），需在 Stage 3 做故障注入并整理状态机；MVP 不做 `history_ver` 自动整理会累积旧子卷占用空间。
- `dpkg -i` 不做依赖解析；载荷若缺依赖或版本冲突会失败（应回滚而非半装）。若使用 `apt-get install ./*.deb` 则可能联网/触发源解析，需按用例验证。
- 板上滚动源下用户态 apt 升级会造成结果不可复现；MVP 建议以载荷安装为主，用户态 apt 升级标为可选且未完全验证。
- adb 后台执行会被杀（Yocto 实测）；Debian 需串口/adb 前台执行升级，GUI 启动也需保持会话；断电/断连按失败回滚测试覆盖。
- `local-kernel.pref` 与 `apt` 防御语义未在板上复验（`skills/rootfs-update` §7）；本方案用 `dpkg -i` 绕过 pin，需实测确认不会意外替换/升级 QLI 内核或破坏依赖。
- pinned 镜像的 snapshot 源与 `apt-snapshot-toggle` 在 OTA chroot 下的行为未验证。

---

### Stage 4 — GUI 与打包（可选桌面层；系统级 OTA 在 Stage 3 已可用）

**目标**：把 Stage 2/3 的 CLI 包装为可交付的 Debian 用户态 GUI 与稳定打包；完成 i18n/提权/桌面入口；整理文档与验收证据。

**改动文件清单**
- `boards/quectel-pi-h1/rootfs/usr/bin/quectel-ota-gui`（从 Yocto `ota_gui.py` 改写：GTK3、调用 `/usr/sbin/ota_run` 子命令、移除 `ota_kernel_install` 与任意脚本替换；路径/子卷名读取 `/etc/default/quectel-ota`；日志目录保留 `/tmp/quectel_ota_gui_logs`；进度解析适配 Stage 3 的 STEP 标记）。
- `boards/quectel-pi-h1/rootfs/usr/share/applications/quectel-ota-gui.desktop`（`Exec=/usr/bin/quectel-ota-gui`，`Icon=quectel-ota-gui`）。
- `boards/quectel-pi-h1/rootfs/usr/share/icons/hicolor/scalable/apps/quectel-ota-gui.svg`。
- `boards/quectel-pi-h1/rootfs/usr/share/locale/en/LC_MESSAGES/quectel-ota-gui.mo`（复用 Yocto 二进制 `.mo` 或由源码重新 `msgfmt`；zh_CN 使用 msgid；若无源码则以 Yocto 文件为准并做加载验证）。
- `boards/quectel-pi-h1/rootfs/usr/share/polkit-1/actions/com.quectel.ota.policy`（允许活动本地会话用户通过 `pkexec /usr/sbin/ota_run ...` 执行白名单操作；若 Stage 0/4 证明无 polkit agent，再评估 `/etc/sudoers.d/quectel-ota` 受控白名单作为替代，并明确风险）。
- 视 Stage 0 结果修改 `debian/recipes/variant.yaml`（gnome/desktop variant 确认 `python3-gi`、GTK3、polkit/pkexec 依赖存在；console/minimal 不强制装 GUI 依赖，保证脚本/systemd 仍可用）。
- `boards/quectel-pi-h1/rootfs/etc/default/quectel-ota`：与 `board.env` 的 `ESP_UKI_NAME` 等值同步（可加构建期/验收脚本比对，或文档约束并验收 grep）。
- `boards/quectel-pi-h1/board.env`：bump `VENDOR_VER`。
- 文档/证据（验收后）：`skills/ota/SKILL.md`（按 `skills/skill-authoring` 规范，含实测与未验证项）、`skills/build/SKILL.md` 的 host 依赖补 `btrfs-progs`（如未在 Stage 1 做）、`log/2026-12-29-quectel-ota-btrfs/README.txt`（记录命令、原始输出、未验证项、复现方式）。

**实施要点**
- i18n：`gettext` 标准 API（`gettext.bindtextdomain("quectel-ota-gui", "/usr/share/locale")`、`_ = gettext.gettext`），不依赖 `/usr/share/ln-i18n`；验证英文/中文环境加载；`.mo` 不匹配时回退 msgid。
- 提权面最小化：GUI 只调用 `current/list/backup/upgrade/rollback/restore` 等固定子命令；不允许任意脚本、不允许载荷自写权限字段；`pkexec` 只允许 `ota_run` 特定路径/参数（polkit 规则/包装脚本约束参数，验证非 root 用户无法越权，如无法精细限制参数则用内部固定命令包装器）；权限文件 root:root 0644。
- 打包：所有文件走 `boards/quectel-pi-h1/rootfs/` → vendor deb；检查可执行位、属主 root:root、相对 systemd wants 软链保留（`skills/vendor-packaging` §6）；不再保留 `ota_kernel_install`、`/opt/system_upgrade.sh` 替换通道；`system_upgrade.sh` 仅作概念不再安装到 `/opt`。
- `fct_done_flag`：系统级 `quectel-ota-boot.service` 已去门禁；如工厂流程需要，可在 GUI 中提示/临时禁用升级按钮（不阻塞框启动确认）；具体是否实现由需求决定。
- 桌面入口：`/usr/share/applications` + 图标路径符合 Debian hicolor；GNOME/桌面 variant 测试启动；console 镜像不包含 GTK 依赖也能正常 OTA（仅无 GUI）。
- 文档收尾：把本阶段实测事实和未验证项写进 `log/.../README.txt` 与 skill；清理临时的调试打印/测试脚本（按 AGENTS 规则，不删有用调试打印但删除改硬件状态/临时的实验探针）。

**验证命令 / 判据**
- 宿主机：
  - `python3 -m py_compile boards/quectel-pi-h1/rootfs/usr/bin/quectel-ota-gui`；
  - `grep -R "ln-i18n\|ln_i18n\|ota_kernel_install\|/usr/share/ln-i18n" boards/quectel-pi-h1/rootfs/` 无输出（确认已替换/移除）；
  - `dpkg-deb -c out/quectel-pi-h1/local-repo/quectel-pi-h1-vendor_*.deb | grep -E 'quectel-ota-gui|polkit|locale|applications|icons'`：路径/属主/执行位正确（`-rwxr-xr-x` 对可执行脚本/二进制，root/root）；
  - `dpkg-deb -I .../quectel-pi-h1-vendor_*.deb | grep -E 'Depends|Version'`：依赖/版本符合约定（vendor deb 原有 `Depends: linux-image-$KVER (= $KDEBVER)` 保留；若 GUI 依赖需显式说明，按 `skills/vendor-packaging` 决定是否拆包）；
  - 清理检查：`git diff` 逐行审阅，确认无 builder 临时文件、无 `sleep 10`、无不相关改动；`skills/vendor-packaging` §6 的 `dpkg-deb -c | grep -v root/root` 无输出。
- 板上（完整新镜像闪后验收）：
  - 干净重建 + 刷 `efi` + `system`，走完 Stage 1-3 基本链路；`systemctl --failed` 干净、显示/串口/网络/持久分区正常；
  - `dpkg -l btrfs-progs quectel-pi-h1-vendor` 正常，`command -v btrfs`/`mkfs.btrfs` 存在；`ls /etc/initramfs-tools/scripts/local-top/quectel-ota`；
  - 以 `debian` 桌面用户登录：桌面菜单出现 OTA GUI；`pkexec /usr/sbin/ota_run current` 按策略提示/成功；GUI 中 `current`/`list`/`backup` 正常展示；从 GUI 用测试 payload 执行升级/重启/回滚正常，日志落在 `/tmp/quectel_ota_gui_logs/`；`LANG=en_US.UTF-8` 与 `LANG=zh_CN.UTF-8` 字符串显示正常；
  - 普通用户不能直接写 ESP/子卷/top-level（无 `pkexec`/提权时 `ota_run` 权限拒绝）；polkit 规则不授予任意命令执行；
  - console variant 回归：无 GTK/GUI 时 `systemctl`/`ota_run`/启动回滚仍正常（GUI 脚本不因缺依赖影响系统服务）；
  - 最终验收证据写入 `log/2026-12-29-quectel-ota-btrfs/README.txt`，列出已实测与仍“未验证/未确认”项，并更新 skill。

**回退方式**
- 删除/还原新增 GUI、desktop、icon、locale、polkit/sudoers 文件及 `variant.yaml` 改动；`git checkout --` 修改文件；恢复 `VENDOR_VER` 并重建镜像；板子若已升级用 `ota_run rollback` 或 EDL 刷回旧镜像。系统级 OTA 不依赖 GUI，回退 GUI 不影响 Stage 1-3 能力。

**风险**
- Debian 桌面会话中 polkit agent/active session 行为、`pkexec` 是否安装/可用未实测；polkit 规则过宽会扩大提权面，过窄会导致 GUI 弹不出认证；需实测并保持最小权限。
- GTK/`python3-gi`/polkit 等包名与 variant 包含关系未确认（可能只存在于 gnome variant）；console 镜像不能因缺 GUI 依赖报错。
- 复用的英文 `.mo` 二进制与改后的 Python msgid 集合可能不一致（Yocto GUI 原文若被改动，`msgid` 必须保持或重生成 `.mo`）；`.mo` 二进制入库需确认许可/来源可提交（来自 Yocto 配方树，需核对 license 与是否允许直接复制到本仓库）。
- GUI 解析进度/步骤文本脆弱（依赖日志字符串）；升级期间 GUI 被关闭/断电仍需靠 CLI 事务+回滚兜底。
- vendor deb 承载所有板级文件使包体积/职责变大；若后续拆分源 deb 需遵守 `skills/vendor-packaging` 与 kernel 依赖规则。
- 所有 OTA 载荷目前无签名校验（仅完整性 hash）；若需要防篡改/来源认证，需另立项（未在本草案范围）。

---

## 4. 不建议的备选方案及理由

### 4.1 改 GPT 做真 A/B 双 rootfs 分区（`system_a`/`system_b`/`esp_b` 等）

**结论：不做。**
理由（依据 01/02、`skills/flash/SKILL.md`）：
- 违反 SDK 铁律：当前 `tools/make-flash-image.sh` 只写 `efi` + `system`，`rawprogram0.xml` 只有这两条；`patch0.xml` 为 no-op，绝不重写 GPT 与签名启动链。
- vendor GPT/分区表不在仓库（`boards/quectel-pi-h1/flash/rawprogram0.xml` 只写两个分区，`debian/qcom-deb-images/rawprogram-ufs.xml` 仅占位），UFS 总容量/剩余空间**未确认**（02 Q6）；贸然改 GPT 需 vendor `patch*.xml`，可能擦写 `persist`（工厂 MAC/校准）与签名分区，且一旦 GPT 损坏只能靠 vendor recovery 全盘恢复（含 6 个 LUN），风险极高。
- 板载 UEFI 固定加载单 ESP 单文件名 `ESP_UKI_NAME=linux-qcm6490-idp.efi`（`board.env:58`，02 Q2）；物理 A/B 还要求启动选择（UEFI loader/变量或双 ESP + loader 配置），本平台无已验证的 U-Boot env/loader 切换机制，复杂度远超单分区子卷方案。
- 单 `system` 分区在板上已 ~114 GiB（实测 02 Q1），btrfs 子卷快照/回滚在容量上完全足够，无需破坏 GPT 获得 A/B。

### 4.2 直接搬 Yocto `ota_run.sh` / `files/ota`（只改路径符号链接/硬编码简单替换）

**结论：不做。** 理由：
- `files/ota` 依赖 `initramfs-framework` 的 `/init.d/92-ota` + `ota_enabled/ota_run` + `ROOTFS_DIR` 契约，Debian `initramfs-tools` 不存在该框架，直接放一份不会被执行（或行为不可控）。
- `/dev/sda3`、`/efi/EFI/Linux/linux-qcm6490-idp.efi`、`/opt/...` 硬编码与 Debian 的 `PARTLABEL=system`、`/boot/efi`（且 fstab `noauto`）、`/ota-meta` 冲突；UFS 设备名不保证 `sda3`。
- 子卷命名三处漂移（`@V0`/`@system`/`@V1`），直接搬会把首次启动落到 top-level（01 §5/§6）。
- `ota_run.sh` 顶层和 `quectel-ota.service` 强依赖 `/var/persist/fct_done_flag`；Debian 无此门禁证据，照搬会导致启动确认永不执行、3 次后错误切 `@backup`（01 §6 风险 4）。
- 只换 UKI 不换 `/lib/modules` 已被 Yocto 实测证明会黑屏（改内核 release 后 `modprobe msm_display` 找不到模块）；直接搬还会保留 `ota_kernel_install install-script` 任意脚本替换面（且其宣称的 sudoers 白名单未确认存在），安全与稳定性都不可接受。
- 还带 `sleep 10`、死代码、每次启动 `btrfs resize max`、`ln-i18n` 依赖、Yocto 打包/服务条件等维护债，移植成本高于重写薄脚本。

### 4.3 其他顺带不建议的做法（补充）

- **原地 `apt upgrade` 不做快照/回滚**：无法回到升级前状态，运行中的 systemd/库可能被替换，内核被 pin 也升不了；与 OTA 回滚目标冲突。
- **只替换 UKI、不换子卷内 `/lib/modules`**：即 Yocto 黑屏根因；本方案坚决避免。
- **在单个 top-level 上用 `btrfs subvolume snapshot` 后再原地修改当前根**：破坏运行中根与回滚边界；所有升级必须在独立新子卷内完成后再切指针。

---

## 5. 风险与未验证项（区分已实测事实 / 推测）

### 5.1 已实测事实（来自现有报告/仓库实测，不是本草案新测）

| 事实 | 证据 |
|---|---|
| 当前 Debian 镜像：单 `system` ext4 8 GiB 镜像（`mke2fs -t ext4 -d`），单 ESP 512 MiB FAT32，只写 `efi`+`system`，不写 GPT/patch，persist 只读挂载 | 02 §1-§3、`tools/make-flash-image.sh`、`rawprogram0.xml`、`skills/flash/SKILL.md` |
| 板上 `system` 分区实际 df 约 114G、可用约 103G，ext4 首启 `resize2fs` 扩容；`grow-rootfs` 服务仅 expand fs 不改 GPT | 02 Q1、`log/2026-12-30-camx-v4l2-in-driver/verify-evidence.txt:91` |
| 当前 rootfs 无 `btrfs-progs`/`mkfs.btrfs`/`btrfs`，仅有内核 `btrfs.ko`、头文件、udev rules、swcatalog 图标 | 02 Q4/Q5、`rootfs.tar` 检查 |
| UKI 由 `tools/make-uki.sh` 用 arm64 stub 生成，含 vmlinuz+initrd+board DTB（`.dtb` 段）+ cmdline，并校验 PE `0xaa64`；cmdline `root=/dev/disk/by-partlabel/system`；ESP 文件名 `ESP_UKI_NAME=linux-qcm6490-idp.efi`；fstab `/boot/efi` 为 `noauto` | 02 Q2、`tools/make-uki.sh`、`board.env:56-61`、`make-flash-image.sh` |
| rootfs 由 debos `aptlocalrepo` 构建，本地 repo 仅构建期 bind mount、板上不可见；`local-kernel.pref` 对 QLI 的 `linux-image-*`/`headers`/`libc` `Pin-Priority: -1`；内核/本地 deb 不能靠板上 `apt upgrade` 升级 | 02 Q3/Q5、`skills/rootfs-update`、`debian/recipes/rootfs.yaml` |
| 仓库无任何现成 btrfs/A-B/snapshot/rollback/OTA 框架；恢复只有 EDL 重刷或 vendor recovery | 02 Q4、`skills/flash/SKILL.md` |
| Yocto 侧测试文档记录：init/@V1、backup、upgrade @V2、rollback、`history_ver` 流程曾跑通；改内核 release 只换 UKI 不换 modules 导致黑屏并回滚；adb 后台执行被杀；无外网时 `wait_for_network` 死等 | 01 §3/§5/Q4/§7（**二手记录，未在 Debian 侧复现**） |
| Yocto 源码静态观察到命名漂移（`@V0`/`@system`/`@V1`）、`fct_done_flag` 双重门禁、`@backup` 被覆盖前无第二备份、`history_ver` 机制、`sleep 10` | 01 §3/§6 |
| `DEBIAN_MODE=pinned` 从未在硬件验证；`local-kernel.pref` 与 `apt-snapshot-toggle` 的新行为在板上未复验 | `skills/rootfs-update` §7、`skills/known-issues` §5 |
| 当前镜像体系有 gtkl/桌面 variant 区分；`documented pitfalls`（fakeroot 所有权、x64 stub 重启环、DTB、console 顺序）已实测 | `skills/build/SKILL.md`、`skills/known-issues` |

### 5.2 未确认 / 需实测 / 推测（实施前必须按 Stage 0 或阶段内验证，不得当结论）

| 项 | 当前状态 | 验证归属/方式 |
|---|---|---|
| fakeroot 下 `mkfs.btrfs --rootdir` 是否保留 root:root 所有权与 setuid（`/usr/bin/sudo` 4755） | 未确认/需实测 | Stage 1：上板 `stat`/`ls -l`；失败即换镜像生成策略 |
| 本机宿主机 `btrfs-progs` 版本是否支持 `--rootdir` | 未确认 | Stage 0：`mkfs.btrfs --version/--help` |
| Debian trixie `initramfs-tools` 在 `local-top` 中决定子卷的正确机制（`ROOTFLAGS` 设置是否被 stock `local` 采纳；或提前挂载后 stock local 是否复用） | 未确认/需实测 | Stage 0 读 `/usr/share/initramfs-tools/scripts/local`，Stage 2 最小 initramfs 实测 |
| initramfs 是否自动包含 `btrfs` 模块/所需工具（`MODULES=most` 默认行为） | 未确认 | Stage 0 `initramfs.conf`/`lsinitramfs`；缺则加模块/hook |
| `btrfs` 在 UFS + GPT + 当前 UKI 启动链上能否稳定启动 | 未验证（无任何历史实验数据） | Stage 1 实机 |
| btrfs 挂载是否自动扩展到 114G，还是必须 `btrfs filesystem resize max /`；`btrfs` 二进制在 Debian 的确切路径 | 未确认/需实测 | Stage 1：`df -h /`、`dpkg -L btrfs-progs` |
| btrfs 是否接受 fstab 的 `errors=remount-ro`、正确 passno/选项 | 推测需移除；需实测 | Stage 1 fstab 实验 |
| `btrfs subvolume snapshot` 对 top-level（rootid 5）是否允许；不允许时 `@system` 首次拷贝方案的可执行性/`cp --reflink` 在 UFS 上效果 | 未确认/需实测（Yocto 代码按 top-level 可快照写，但未在 Debian/本板复现） | Stage 2 首启 init 实验 |
| 当前板子 ESP 中 UKI 实际大小与 512 MiB 空间是否足够“当前 UKI + 临时 `.new` + 备份” | 未确认（02 未给 UKI 大小；需 `ls -lh out/.../*.efi` 与板上 `/boot/efi` 检查） | Stage 0 |
| `/boot/efi` 为 `noauto` 时 `ota_run` 主动 `mount -t vfat PARTLABEL=efi /boot/efi` 在板上成功/可写；ESP 挂载点目录是否存在 | 未确认（02 §7 明列未验证） | Stage 0/3 实测 |
| 板上 `update-initramfs` / `dpkg` triggers 在 chroot 新子卷内能否成功；需要哪些 bind 挂载；新 initrd 是否带 OTA hook/btrfs | 未确认 | Stage 3 实测 |
| 板上是否有 `pkexec`/polkit agent、GTK/python 依赖是否在目标 variant；包名与权限行为 | 未确认 | Stage 0/4 实测 |
| `/var/persist/fct_done_flag` 在 Debian 板上的存在性与工厂流程用途 | 未确认 | Stage 0 检查；本方案不依赖它 |
| `local-kernel.pref` 与 `apt-snapshot-toggle` 在板上实际效果（pin 未复验） | 未确认（文档明确未验证） | Stage 0/3 `apt-cache policy` 复核 |
| 仓库外是否有 `sgdisk`/GPT 完整分区表、UFS 总容量与未分配空间 | 未确认 | Stage 0 板端只读探测；不影响不改 GPT 的方案 |
| Yocto 的 `current_vol=@V1` 与 `init` 创建 `@V0` 冲突真机表现（理论落 top-level） | 未实测 | 本方案通过统一命名规避，不复现该组合 |
| 只在 initramfs 之前损坏 UKI（内核 panic/PE 错）能否被板载 UEFI 任何机制回退 | **推测不能**（固定单文件名加载，未见 fallback 机制），需实测/文档明示 | Stage 3 风险验证（需可恢复环境；不要破坏唯一测试板） |
| 切换 `current_vol` 后 UKI 与 rootfs 不匹配时的实际表现（若未来支撑签名/异常路径） | 推测会导致黑屏/模块不可用（Yocto 二手教训），本方案用同源构建+manifest 校验规避，但未实测 | Stage 3 内核变更测试覆盖正常路径；失败路径靠人工/EDL |
| 板上对 `linux-image` deb 的 postinst 是否自动触发 `update-initramfs`，以及是否可被 OTA 环境抑制/接管 | 未确认 | Stage 3 chroot 实测 |
| 可选用户态 `apt upgrade` 在 rolling/pinned 镜像及 chroot 下的行为/复现性 | 未验证（尤其 pinned） | 不纳入 MVP；后续若启用需单独验证 |
| OTA 载荷签名/防篡改需求 | 当前设计仅有 sha256 完整性，无签名；是否要求签名需产品确认 | 未实现项 |
| `@backup` 之外的冗余/历史版本清理策略（`history_ver` 简化后旧子卷增长） | 设计选择，需容量/策略确认 | Stage 2/3 验收时明确并记录 |

---

### 附：最小可行里程碑裁剪建议

1. **先做 Stage 0 + Stage 1**：只验证“单分区 btrfs 根能在这块板子上启动并扩容”，失败则整体方案重新评估，不投入后续脚本。
2. **再做 Stage 2**：拿到可验证的 initramfs 选卷/失败回退闭环（这是整个方案风险最集中的部分）。
3. **Stage 3 是交付核心**：用同源 UKI+新子卷模拟一次“内核变更升级 + 回滚”，把 Yocto 黑屏教训变成验收用例；先同内核载荷验证，再升内核。
4. **Stage 4 GUI 可后置/可选**：系统级 CLI+systemd 已提供完整 OTA；GUI 只是交互层，不阻塞核心能力验收。
