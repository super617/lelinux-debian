# 04 — ext4 / btrfs 可选打包开关设计（`ROOTFS_FS`）

- 日期：2026-12-29
- 状态：**设计文档，未修改任何 SDK 源码/脚本**；未编译、未 debos、未烧录。
- 任务：回答“能否通过配置文件选择打包 ext4 还是 btrfs、两个文件系统并存可选”，给出可执行开关设计。
- 依据（已读）：
  - `log/2026-12-29-quectel-ota-btrfs/02-debian-sdk-boot-rootfs.md`
  - `log/2026-12-29-quectel-ota-btrfs/03-integration-plan.md`（Stage 1）
  - `boards/quectel-pi-h1/board.env`、`tools/make-flash-image.sh`、`tools/lib.sh`、
    `build-firmware.sh`、`debian/recipes/rootfs.yaml`、`debian/recipes/variant.yaml`（现状核对）
  - `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service`
    及其 `multi-user.target.wants/` 启用链接
  - `boards/quectel-pi-h1/flash/{fstab.extra,rawprogram0.xml,patch0.xml}`
  - `out/quectel-pi-h1/flash/rootfs/etc/initramfs-tools/initramfs.conf`（已构建产物）
  - `skills/{build,vendor-packaging,known-issues}/SKILL.md`
- 行号说明：本会话 `read` 工具不显示行号；文中行号是基于当前文件内容逐行核对（大文件结合 02 报告锚点），
  实施前请用 `grep -n`/`nl -ba` 复核。无法执行 shell 的实测项均明确标为“未确认/需实测”。

---

## 1. 结论先行

1. **可以**通过一个板级配置文件变量选择打包 ext4 或 btrfs：在
   `boards/quectel-pi-h1/board.env` 增加 `ROOTFS_FS=ext4|btrfs`（默认 `ext4`），
   不改共享脚本里的板名，符合仓库铁律。
2. **最小可行**只需一个开关 `ROOTFS_FS`，无需新增其它用户开关：
   - `ROOTFS_FS=ext4`（默认/未设置）保持现有行为：`mke2fs -d`、ext4 fstab、`resize2fs`。
   - `ROOTFS_FS=btrfs`：rootfs 条件安装 `btrfs-progs`、initramfs 强制带 `btrfs` 模块、
     `make-flash-image.sh` 用 `mkfs.btrfs --rootdir` 生成镜像、fstab 根改 btrfs、
     首启扩容服务按文件系统类型分支。
3. **两个文件系统可并存**：
   - 若先后在同一 `out/<board>/` 构建，`flash/system-small.img` 会被同名覆盖，不能并存；
   - 推荐利用现有 `OUT` 环境变量（无需新增开关）分目录并存：
     `OUT=out/quectel-pi-h1-ext4 ...` 与 `ROOTFS_FS=btrfs OUT=out/quectel-pi-h1-btrfs ...`；
     `rawprogram0.xml` 内部写死 `filename="system-small.img"`，因此保持文件名不变，
     靠目录隔离即可，每个目录各自 `qdl -i .` 烧录。
4. **同一 `rootfs.tar` 是否可同时用于两种镜像**：
   - `make-flash-image.sh` 本身只读 `rootfs.tar`，逻辑上可接受任一种；
   - 但设计上 `ext4` 默认**不多装** `btrfs-progs`、只有 btrfs 分支往 initramfs 加 btrfs 支持，
     因此 ext4 构建出的 `rootfs.tar` **不带** `btrfs-progs`，不能直接作为 btrfs 变体使用
     （grow 服务/`btrfs` 工具缺失；除非改用“无条件始终装 btrfs-progs”，本设计不采纳）。
   - 结论：默认按 `ROOTFS_FS` 各自构建 rootfs.tar；切换 `ROOTFS_FS` 会触发完整 rootfs 重建。
5. **本开关不涉及**：GPT/分区表修改、`rawprogram0.xml`/`patch0.xml` 修改、ESP/UKI 内容修改、
   UKI cmdline `root=/dev/disk/by-partlabel/system` 修改、子卷 `@system/@backup`、initramfs
   选卷 hook、`ota_run`/回滚服务、GUI。它们属于后续 Stage 2 OTA 任务。
6. 宿主机 `mkfs.btrfs --rootdir` 的可用性、版本与 `--subvol` 能力**本会话未实测**
   （仅有 `read` 工具，无 shell）；已给出只读探测命令，未确认前不得声称 btrfs 路径可构建。

---

## 2. 现状事实（代码/产物已读，不是推测）

| 事实 | 证据位置 |
|---|---|
| 根 fstab 行写死 ext4 + `errors=remount-ro` | `tools/make-flash-image.sh:51-57`（heredoc） |
| 镜像写死 `mke2fs -t ext4 -d "$R"`；`debugfs` 只适用于 ext4 | `tools/make-flash-image.sh:89-99` |
| `system-small.img` 名称被 vendor xml 引用 | `boards/quectel-pi-h1/flash/rawprogram0.xml`：`filename="system-small.img"`，`size_in_KB="8388608.0"`（8 GiB） |
| 镜像大小变量 `SYSTEM_GIB=8`；路径/ESP/UKI 名/cmdline 都在 board.env | `boards/quectel-pi-h1/board.env:56-69`（`ESP_UKI_NAME` 58、`CMDLINE` 61、`SYSTEM_GIB` 67、`FSTAB_EXTRA` 69） |
| `sdk_init()` 先 source `versions.env` 再 source `board.env`，`OUT` 默认 `$SDK/out/$BOARD` 但环境变量优先 | `tools/lib.sh:42-58`（头注释 5 行明确 “environment always wins”） |
| debos 参数通过 `-t` 模板变量传入（`suite/variant/kernelpackages/aptlocalrepo/snapshot`） | `build-firmware.sh:341-351`；`debian/recipes/rootfs.yaml:1-17` |
| rootfs 基础包列表只有 `dosfstools`、`e2fsprogs`，无 `btrfs-progs` | `debian/recipes/rootfs.yaml:409-418`（`e2fsprogs` 在 416） |
| initramfs 在收尾统一生成：`update-initramfs -c -k all` | `debian/recipes/rootfs.yaml:875-883`；`rootfs.yaml:1-17` 无相关变量 |
| 已构建镜像的 `initramfs.conf` 是 `MODULES=most`、`FSTYPE=auto` | `out/quectel-pi-h1/flash/rootfs/etc/initramfs-tools/initramfs.conf:19` 等 |
| 首启扩容服务写死 `resize2fs`，`ConditionPathExists=!/var/lib/.rootfs-grown`，由 `multi-user.target.wants/` 启用 | `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service:1-13`（`ExecStart` 在第 8 行）；启用链接同名于 `.../multi-user.target.wants/` |
| `persist` 分区仍为 ext4，fstab 追加文件不改 | `boards/quectel-pi-h1/flash/fstab.extra:1-3`（`PARTLABEL=persist /var/persist ext4 defaults,nofail 0 2`） |
| 现有产物无 btrfs 用户态工具，但内核模块目录有 `btrfs.ko` | 02 报告 §Q4/Q5 实测（`rootfs.tar` 内无 `btrfs-progs`；有 `btrfs.ko`） |
| 共享脚本/recipe 禁止出现板名；板级文件必须放 `boards/<board>/rootfs/` 经 vendor deb 安装 | `skills/vendor-packaging/SKILL.md`、AGENTS.md 铁律 |
| `board.env` 中 `VENDOR_VER=20`，vendor deb 版本 `VENDOR_VER+KDEBVER` | `boards/quectel-pi-h1/board.env:36-38`；`tools/build-vendor-debs.sh` |
| stamp 机制：`rootfs_stamp_hash()` 决定是否全量 debos；`images_hash()` 决定是否重建镜像 | `build-firmware.sh:120-127`、`:160-163` |
| 增量 rootfs 只对 local-repo deb 做 `apt-get install`，不会装新的 Debian 基础包 | `tools/update-rootfs.sh`（`KPKGS`/`apt-get install ... "${pinned[@]}"` 段） |
| `local-kernel.pref` 把 `linux-image-*` 等钉死 `-1`，OTA/本开关均不破坏它 | `debian/recipes/rootfs.yaml:148-155` |

---

## 3. 配置项设计

### 3.1 唯一新增开关：`ROOTFS_FS`

- 配置位置：`boards/quectel-pi-h1/board.env`（板级事实）。
- 合法值：`ext4`（默认，未设置等价于 ext4）、`btrfs`；其他值在 `tools/lib.sh` 的
  `sdk_init()` 里 fail-fast 退出。
- 支持环境变量覆盖（便于不改文件做一次 btrfs 试验，同时与 `OUT` 配合并存）：
  `ROOTFS_FS="${ROOTFS_FS:-ext4}"`。
- 不需要新增其它用户级开关：
  - `SYSTEM_GIB`、`RAWPORGRAM`、`CMDLINE`、`ESP_UKI_NAME`、`FSTAB_EXTRA` 保持不变；
  - `OUT` 已有环境变量语义，天然可用于双文件系统产物分目录；
  - 不引入 `SUBVOL_LAYOUT` 等开关（`@system/@backup` 属于 Stage 2 OTA）。

### 3.2 变量如何传递

1. `board.env` 定义 `ROOTFS_FS` → `sdk_init()` source 后所有 `tools/*.sh` 都能直接读到
   （`make-flash-image.sh`、`make-uki.sh` 等均 `. tools/lib.sh; sdk_init`）。
2. `build-firmware.sh` 将值以 debos 模板变量传入：
   `-t "rootfsfs:$ROOTFS_FS"`（仿照现有 `-t "aptlocalrepo:$APTLOCALREPO"` /
   `-t "snapshot:$SNAPSHOT"`）。
3. `debian/recipes/rootfs.yaml` 顶部用
   `{{- $rootfsfs := or .rootfsfs "ext4" }}` 取默认值，仅在 `$rootfsfs == "btrfs"` 时
   条件加包/加 initramfs 配置。
4. `make-flash-image.sh` 通过 `sdk_init` 直接得到 `ROOTFS_FS`，无需从 build 脚本额外传参；
   但在 fakeroot 子 bash 中需要显式作为位置参数传入（见 §4.4）。

### 3.3 哈希/stamp 联动（必须）

- `build-firmware.sh` 的 `rootfs_stamp_hash()`（`:120-127`）加入
  `printf 'rootfs_fs=%s\n' "$ROOTFS_FS"`：
  切换 FS 后 rootfs 包集合（`btrfs-progs`、initramfs btrfs）不同，必须强制完整 debos，
  不能落入 `tools/update-rootfs.sh` 增量路径（它不会安装新的 Debian 基础包）。
- `images_hash()`（`:160-163`）加入字面量 `"rootfs_fs=$ROOTFS_FS"`：
  即使通过环境变量覆盖、`board.env` 文件本身未变，也要让镜像重建。
- 首次落地该改动会使已有 ext4 stamp 失配一次，触发一次完整 rootfs 重建（预期成本，
  必须在提交说明/日志中记录，不算回归）。

---

## 4. 逐文件改动点（文件:行号 + 建议片段；本轮均未实施）

> 行号基于当前工作树；`debian/recipes/rootfs.yaml` 与
> `build-firmware.sh` 的锚点与报告 02 对齐。

### 4.1 `boards/quectel-pi-h1/board.env`（约 :63-69）

现状：`SYSTEM_GIB=8` 在 67 行，紧接着 `FSTAB_EXTRA` 在 69 行；无文件系统选择项。

建议在 67 行 `SYSTEM_GIB=8` 之后插入：

```sh
# Root filesystem for the system partition image: ext4 (default) or btrfs.
# Can be overridden from the environment; btrfs needs host btrfs-progs and
# pulls btrfs-progs into the rootfs.
ROOTFS_FS="${ROOTFS_FS:-ext4}"
```

同时实现到该 commit 时把 `VENDOR_VER=20`（:38）升到 `21`（新增 board rootfs
脚本会改变 vendor deb 内容，避免 `repo_put` 同版本覆盖风险/S1）。

### 4.2 `tools/lib.sh`（`sdk_init()`，约 :42-58；文件头注释 :5-8）

- 头注释 “After sdk_init the following are set” 补：`ROOTFS_FS`（来自 board.env）。
- `sdk_init()` 末尾、`export SDK ...` 处增加校验与导出：

```sh
    case "${ROOTFS_FS:-ext4}" in
        ext4|btrfs) ;;
        *) die "ROOTFS_FS must be ext4 or btrfs (got '${ROOTFS_FS:-}')" ;;
    esac
    ROOTFS_FS="${ROOTFS_FS:-ext4}"
    export ROOTFS_FS
```

注意放在 source `board.env` 之后。

### 4.3 `build-firmware.sh`（:120-127、:160-163、:341-351；banner 约 :40-48）

1. `rootfs_stamp_hash()`（:120-127）内增加：

```sh
    printf 'rootfs_fs=%s\n' "$ROOTFS_FS"
```

2. `images_hash()`（:160-163）的 `inputs_hash` 加入：

```sh
    "rootfs_fs=$ROOTFS_FS"
```

3. `DEBOS_ARGS`（:341-346）加入：

```sh
    -t "rootfsfs:$ROOTFS_FS"
```

4. （可选但建议）banner 打印 `rootfs fs = $ROOTFS_FS`，便于日志确认。

### 4.4 `tools/make-flash-image.sh`（:2、:36、:41-43、:51-57、:89-99）

1. 文件头第 2 行注释 “ext4 + FAT” 改为 “ext4/btrfs + FAT”。
2. `:36` 之后增加宿主工具检查（仅 btrfs 需要）：

```bash
if [ "${ROOTFS_FS:-ext4}" = "btrfs" ]; then
    command -v mkfs.btrfs >/dev/null || die "ROOTFS_FS=btrfs needs mkfs.btrfs (apt install btrfs-progs)"
fi
```

3. `:41-43` 把 `ROOTFS_FS` 传入 fakeroot 子脚本：

```bash
fakeroot -- bash -s "$ROOTFS_TAR" "$WORK" "$SYSTEM_GIB" "$FSTAB_EXTRA_FILE" "${ROOTFS_FS:-ext4}" <<'FAKE'
set -e
TAR="$1"; WORK="$2"; GIB="$3"; FSTAB_EXTRA_FILE="${4:-}"; ROOTFS_FS="${5:-ext4}"
R="$WORK/rootfs"
```

4. `:51-57` fstab heredoc 改成按 `$ROOTFS_FS` 生成（ext4 行保持原样；btrfs 去掉
   ext4 专用选项并把 pass 设为 0）：

```bash
if [ "$ROOTFS_FS" = "btrfs" ]; then
  ROOT_FSTYPE=btrfs
  ROOT_FSOPTS="rw,noatime"
  ROOT_PASS=0
else
  ROOT_FSTYPE=ext4
  ROOT_FSOPTS="rw,errors=remount-ro"
  ROOT_PASS=1
fi
cat > "$R/etc/fstab" <<EOF
# <file>                                    <dir>     <type>  <options>                                                            <dump> <pass>
/dev/disk/by-partlabel/system               /         $ROOT_FSTYPE    $ROOT_FSOPTS                                                 0      $ROOT_PASS
# nofail on the ESP: the board UEFI has already loaded the UKI, and a failed
# vfat mount here breaks systemd-remount-fs and drops to emergency mode.
PARTLABEL=efi                               /boot/efi vfat    umask=0077,fmask=0177,dmask=0077,shortname=mixed,nofail,noauto      0      0
EOF
```

注意：原先 `<<'EOF'` 必须改为不带引号的 `<<EOF` 才能展开变量；`fstab.extra`
追加（`:61-68`）保持不变（`persist` 仍是 ext4）。

5. `:89-99` 镜像生成改为分支（ext4 原样保留，btrfs 用非特权 `--rootdir`）：

```bash
echo "[*] building system.img (${GIB}GiB, $ROOTFS_FS)"
IMG="$WORK/system-small.img"
rm -f "$IMG"
truncate -s "${GIB}G" "$IMG"
if [ "$ROOTFS_FS" = "btrfs" ]; then
  # --rootdir fills the image without a privileged loop mount (verify btrfs-progs supports it).
  mkfs.btrfs -f -L system --rootdir "$R" "$IMG"
  [ "$(blkid -s TYPE -o value "$IMG")" = btrfs ] || die "system img is not btrfs"
  [ "$(blkid -s LABEL -o value "$IMG")" = system ] || die "system img label is not system"
  btrfs check --readonly "$IMG" >/dev/null
  echo "[*] btrfs image built; ownership must be verified on board (stat /usr/bin/sudo)"
else
  mke2fs -q -F -t ext4 -b 4096 -L system -d "$R" \
         -E lazy_itable_init=1,lazy_journal_init=1 "$IMG"

  echo "[*] checking file owners inside the image (must be root:root, not 1000)"
  debugfs -R "stat /etc/passwd" "$IMG" 2>/dev/null | grep -i "user:" | head -1
  debugfs -R "stat /usr/bin/sudo" "$IMG" 2>/dev/null | grep -iE "user:|mode:" | head -2
fi
```

（`blkid`/`btrfs check --readonly` 为宿主工具；若宿主机没有 `blkid` 可用 `file` 替代判定。
btrfs 分支不跑 `debugfs`，属主校验方法见 §8 未验证项。）

6. `:100` 之后 `efi.img`、`rawprogram0.xml` 逻辑完全不变（不需要修改 02 报告 §3 的
   ESP/UKI/分区写盘约定）。

### 4.5 `debian/recipes/rootfs.yaml`（:17、:409-418、:875-883）

1. 顶部模板变量（:17 之后或 `$snapshot` 附近 :15-17）增加：

```yaml
{{- $rootfsfs := or .rootfsfs "ext4" }}
```

2. 基础包列表（`:409-418`，当前 `dosfstools` 在 414、`e2fsprogs` 在 416）在
   `e2fsprogs` 之后加条件项：

```yaml
      - e2fsprogs
{{- if eq $rootfsfs "btrfs" }}
      # btrfs root: mkfs/fsck/resize tools inside the image
      - btrfs-progs
{{- end }}
      # defaults to "systemd-sysv"; perhaps not needed
      - init
```

3. 在 `Generate the initramfs for all installed kernels`（`:875-883`）之前增加仅
   btrfs 生效的 initramfs 模块保障（`update-initramfs` 生成时读取
   `/etc/initramfs-tools/modules`）：

```yaml
{{- if eq $rootfsfs "btrfs" }}
  - action: run
    description: Include btrfs in the initramfs
    chroot: true
    command: |
      set -eux
      mkdir -p /etc/initramfs-tools
      printf 'btrfs\n' >>/etc/initramfs-tools/modules
{{- end }}
```

（若实施前实测 `MODULES=most` 已稳定包含 btrfs 模块与 `fsck.btrfs`，此动作仍可保留
用于显式保障；`ext4` 变体不执行，满足“ext4 不多装”。）

4. 其余不改：`local-kernel.pref`（`:148-155`）、`aptlocalrepo`、`apt-snapshot-toggle`、
   本地 deb 安装流程、`pack` 输出 `rootfs.tar`（`:938-940`）均保持现状。

### 4.6 首启 grow 服务（`boards/quectel-pi-h1/rootfs/`，走 vendor deb）

**方案对比（两选一，推荐方案 B）：**

| 方案 | 做法 | 优点 | 缺点 |
|---|---|---|---|
| A 构建期选择 | `build-vendor-debs.sh` 按 `ROOTFS_FS` 只安装 ext4 或 btrfs 版 unit（或两套 unit + wants 链接条件选择） | ext4 rootfs 内容完全不变；unit 直接写对应命令 | 需改共享打包脚本引入 `ROOTFS_FS` 分支，vendor deb 随 FS 变化且要保证 `vendor_hash` 含 FS；两套 unit 容易漏链接；与“包集合只在 rootfs 变化”分离不干净 |
| **B 运行时判断（推荐）** | 保留一个 unit，`ExecStart` 调板内小脚本，脚本按当前 `/` 文件系统类型分支 | 一份 vendor deb 同时适用 ext4/btrfs；不改共享打包逻辑；符合板级文件走 `boards/<board>/rootfs/`、共享脚本无板名；扩展 FS 只改脚本 | 板上运行期依赖 `btrfs` 命令（btrfs 变体已安装 `btrfs-progs`）；多一层 shell 包装 |

**推荐方案 B 的改动：**

- 修改 `boards/quectel-pi-h1/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service:8`：

```ini
ExecStart=-/usr/sbin/quectel-pi-h1-grow-rootfs
```

  其余 `After=local-fs.target`、`ConditionPathExists=!/var/lib/.rootfs-grown`、
  `ExecStartPost=/usr/bin/touch /var/lib/.rootfs-grown`、`RemainAfterExit=yes`、
  `WantedBy=multi-user.target` 与 `multi-user.target.wants/` 相对软链保持不变。

- 新增可执行板级脚本 `boards/quectel-pi-h1/rootfs/usr/sbin/quectel-pi-h1-grow-rootfs`
  （由 `tools/build-vendor-debs.sh` 的 `cp -a boards/<board>/rootfs/. "$STAGE/"` 原样
  进入 vendor deb，需 `git` 记 100755）：

```sh
#!/bin/sh
# Grow the root filesystem once; rootfs type is detected at runtime.
set -e
fstype=$(findmnt -n -o FSTYPE / 2>/dev/null || awk '$2=="/"{print $3; exit}' /proc/mounts)
case "$fstype" in
    ext4)  exec resize2fs /dev/disk/by-partlabel/system ;;
    btrfs) exec btrfs filesystem resize max / ;;
    *) echo "quectel-pi-h1-grow-rootfs: unsupported root fs: $fstype" >&2; exit 1 ;;
esac
```

说明：`findmnt` 属 util-linux，rootfs 已有；若担心缺失，fallback 用 `/proc/mounts` 的 awk。
`ExecStart=` 前缀 `-` 沿用现有“失败不阻塞启动”语义（btrfs resize 失败会在 journal 打印，
但服务不会把系统拖入 emergency；是否需要改为严格失败可按验收结果再决定，属风险项）。

### 4.7 `tools/update-rootfs.sh`（安装完 local-repo 包后、校验内核段落附近）

增量路径不会安装新的 Debian 基础包，增加 btrfs 保护断言，避免误用 ext4 tar：

```sh
if [ "${ROOTFS_FS:-ext4}" = "btrfs" ]; then
    chroot "$R" dpkg-query -W -f='${Status}' btrfs-progs 2>/dev/null \
        | grep -q 'install ok installed' \
        || die "ROOTFS_FS=btrfs but btrfs-progs is missing in rootfs.tar; use FORCE_ROOTFS=1"
fi
```

（正常情况下 `rootfs_stamp_hash()` 含 `rootfs_fs` 会在切换时强制完整 debos，这里只是
独立运行 `update-rootfs.sh` 时的 fail-fast。）

### 4.8 文档同步（实施时）

- `skills/build/SKILL.md`：
  - §4 Host packages 的 `sudo apt install -y docker.io qdl adb fakeroot ...` 补上
    `btrfs-progs`（仅 btrfs 构建需要，但建议直接列为通用宿主依赖以简化）；
  - §5 Available knobs 补充 `ROOTFS_FS=ext4|btrfs`（默认 `ext4`）与并存方式
    `OUT=out/<board>-<fs>`；
  - 不要写板名进共享 `tools/`。
- 可选：在 `log/` 本文件记录变更验证结果（后续实现者追加）。
- 无需修改 `skills/known-issues/SKILL.md`（除非后续验证发现新缺陷再登记）。

### 4.9 明确不改的文件

- `tools/make-uki.sh`：cmdline/kernel/initrd/DTB 打包逻辑对 flat btrfs 根通用。
- `boards/quectel-pi-h1/flash/rawprogram0.xml`、`patch0.xml`：
  `rawprogram0.xml` 固定 `filename="system-small.img"` 与 8 GiB 分区写入；
  保持路径/文件名，不改 GPT。
- `boards/quectel-pi-h1/flash/fstab.extra`：`persist` 仍 ext4。
- `boards/quectel-pi-h1/board.env` 的 `CMDLINE`/`ESP_UKI_NAME`/`UKI_NAME`：
  flat btrfs 根由 initramfs 自动识别 fstype，`root=/dev/disk/by-partlabel/system` 不变。
- 内核配置/DTS/驱动/kmod/vendor firmware/`versions.env`：btrfs 模块已随现有内核构建。
- `debian/recipes/variant.yaml`：与本开关无关。

---

## 5. 打包分支逐项差异

### 5.1 镜像生成方案对比

| 方案 | 是否需特权 | 说明 | 结论 |
|---|---|---|---|
| ext4：`mke2fs -t ext4 -d "$R"`（现状） | 否（fakeroot 内） | 已在用；`mke2fs -d` 把目录树写进镜像，保留 root:root/setuid | 保持 |
| **btrfs：`mkfs.btrfs --rootdir/-r "$R" -L system "$IMG"`** | **否（fakeroot 内，理论）** | 一次从目录树生成 btrfs 镜像，无需 loop 挂载；需宿主机 `btrfs-progs` 支持该选项；**未实测** | **推荐（flat top-level 根）** |
| btrfs：先 `mkfs.btrfs` 再 `mount -o loop` + `cp -a/rsync` | **是**（真实 root/容器 privileged/loop device） | 当前 `make-flash-image.sh` 在宿主机 fakeroot 非 root 运行，需引入 root/Docker privileged 或改构建入口，破坏“无需 root 组装镜像”的前提，复杂度与时延高 | 不推荐（仅作 `--rootdir` 不可用时的备选，需单独立项） |
| btrfs：构建期用 `mkfs.btrfs --subvol` 等建命名子卷 | 未确认 | 本会话无法实测 `mkfs.btrfs --help`；是否支持 `--subvol`/子卷布局未确认。即使不支持，Stage 2 计划已定为首启 `ota-init` 创建 `@system`（见 03 Stage 2） | 不属于本开关；flat top-level 即可，子卷留 Stage 2 |
| btrfs：首启再初始化子卷 | 否 | 只解决 `@system/@backup`，不能解决“首次如何把完整 rootfs 写入 btrfs 镜像”；本开关仍需要 `--rootdir` 生成初始镜像 | 与上一条配合，属 Stage 2 |

### 5.2 fstab 根项

| `ROOTFS_FS` | 根行 | 说明 |
|---|---|---|
| `ext4`（默认） | `/dev/disk/by-partlabel/system / ext4 rw,errors=remount-ro 0 1` | 与现状逐字一致 |
| `btrfs` | `/dev/disk/by-partlabel/system / btrfs rw,noatime 0 0` | btrfs 不适用 `errors=remount-ro`；fsck pass 必须 0；`noatime` 减少写入（是否加 `compress=zstd` 不在最小开关内，留后续评估） |

`/boot/efi` 行（`vfat ...,nofail,noauto`）与 `/var/persist`（`fstab.extra`，ext4）不变。
btrfs 挂载选项在 systemd-remount-fs 下是否完全接受 `rw,noatime` 需上板实测；先按最小
合法选项设计。

### 5.3 包列表与 initramfs

- **`btrfs-progs`**：只在 `ROOTFS_FS=btrfs` 时通过 `rootfs.yaml` 条件包安装；ext4 不安装。
  来源：Debian trixie 源（pinned 时由 snapshot 源提供；pinned 本身未上板验证，记为风险）。
  btrfs 镜像仍保留 `e2fsprogs`/`dosfstools`（`persist` 分区仍 ext4，`fsck.fat` 仍需要）。
- **initramfs**：`out/.../initramfs.conf` 现为 `MODULES=most`，`FSTYPE=auto`（实测产物）；
  `btrfs` 是内核模块（现有 `rootfs.tar` 中存在
  `/usr/lib/modules/7.2.0-qcom-next-20260826/kernel/fs/btrfs/btrfs.ko`，02 报告实测；
  非内置）。因此 btrfs 根启动前必须确保 initramfs 带 `btrfs` 模块；设计在 btrfs 分支
  显式写 `/etc/initramfs-tools/modules` 的 `btrfs` 作为保障，并要求构建后
  `lsinitramfs` 检查模块与 `fsck.btrfs`（若 `checkfs` 需要）。
- **属于 Stage 2 而非本开关**：initramfs 选卷 hook（`scripts/local-top/quectel-ota`）、
  `hooks/quectel-ota` 带 btrfs 之外的自定义脚本、`@system`/`@backup` 子卷、UKI 备份等。
  本开关只保证“btrfs 根可挂载”的通用支持。

### 5.4 grow 服务与内核

- grow 服务：采用 §4.6 方案 B（板内脚本运行时判断 fstype）。
  ext4 行为等价 `resize2fs /dev/disk/by-partlabel/system`；btrfs 用
  `btrfs filesystem resize max /`，保留 `/var/lib/.rootfs-grown` 一次性标记与
  systemd unit 路径/软链不变。`btrfs` 命令路径不写死，由 `PATH` 解析
  （`btrfs-progs` 安装位置以板上 `command -v btrfs`/`dpkg -L btrfs-progs` 复核）。
- 内核：无需改内核配置/DTS/补丁；现有 7.2 内核已把 btrfs 编成模块（`btrfs.ko` 证据）。
  不改 `local-kernel.pref`，本开关不影响内核版本/UKI。btrfs 模块是否能被 initramfs
  `MODULES=most` 自动纳入未实测 → 用条件写入 + `lsinitramfs` 验收。

---

## 6. 两文件系统并存、切换成本与回退

### 6.1 产物命名与防混淆

- `rawprogram0.xml` 写死 `filename="system-small.img"` 和 `efi.img`，因此 **不改镜像文件名**；
  否则需要同时生成/改写 rawprogram xml，风险大。
- 推荐并存方式：使用现有 `OUT` 环境变量分目录：

```bash
# ext4（默认）
OUT=out/quectel-pi-h1-ext4 ./build-firmware.sh quectel-pi-h1
# btrfs
ROOTFS_FS=btrfs OUT=out/quectel-pi-h1-btrfs ./build-firmware.sh quectel-pi-h1
```

  每个 `OUT` 有自己的 `local-repo/`、`rootfs.tar`、`stamps/`、`flash/{efi.img,system-small.img,rawprogram0.xml}`，
  qdl 在各目录内执行 `qdl -s ufs -i . "$FIREHOSE" rawprogram0.xml` 即可；不会混淆。
  `efi.img` 理论上两目录相同（UKI 相同，若 rootfs 未改内核），但各自保留便于成对烧录。
- 若坚持同一 `out/<board>/` 先后构建：`system-small.img`/`rootfs.tar` 被后一次覆盖，
  无法并存，且仅看文件名无法判断 FS 类型；必须用 `blkid` 或外部记录区分。因此不推荐。

### 6.2 同一 `rootfs.tar` 是否可同时用两种镜像

- 脚本机制上：`make-flash-image.sh` 只依赖 `rootfs.tar` 目录树 + `ROOTFS_FS`，同一个含
  `btrfs-progs` 的 tar 理论上能被两个分支分别打成 ext4/btrfs 镜像。
- 按本任务要求“`btrfs` 变体加 `btrfs-progs`；`ext4` 不多装”，默认 ext4 rootfs.tar
  **不含** btrfs-progs/initramfs btrfs 保障，所以 **不能** 直接给 btrfs 分支用；
  本设计让两个变体各自构建 rootfs.tar（切换会触发完整 debos 重建）。
- 如果未来确实需要“一次 rootfs.tar 打两种镜像”，只能选择始终在 rootfs 安装
  `btrfs-progs` 并始终保证 initramfs 含 btrfs（牺牲 ext4 精简性）；本次不采纳。

### 6.3 切换需重跑哪些阶段（stamp 行为）

切换 `ROOTFS_FS`（无论改 `board.env` 还是环境变量覆盖）：

| 阶段 | 是否重跑 | 原因 |
|---|---|---|
| 1 kernel deb | 否（stamp 命中则跳过） | 内核输入未变 |
| 2 kmod debs | 否 | 依赖 kernel stamp/kmod 输入未变 |
| 3 vendor deb | 首次新增 board rootfs 脚本/改 VENDOR_VER 时重建；之后切换 FS 不再变（运行时判断方案） | `vendor_hash` 含 `boards/<board>/rootfs`；方案 B 不让 vendor deb 依赖 FS |
| 4 source debs | 否 | 未变 |
| 5 rootfs（完整 debos） | **是** | `rootfs_stamp_hash()` 加入 `rootfs_fs`；包集合变化 |
| 6 initramfs（在 debos 内） | 是（随完整 rootfs） | 条件写 btrfs 模块 |
| 7 UKI + flash 镜像 | **是** | `images_hash()` 加入 `rootfs_fs`；`make-flash-image.sh` 分支产物变化 |

- 同一 `OUT` 来回切换 = 每次完整 debos rootfs（成本高，约全量 rootfs 阶段耗时；
  具体分钟数依机器/缓存而定，未在本会话实测），所以并存建议用 §6.1 的独立 `OUT`。
- 若只改 `make-flash-image.sh` 而不改 OS 包（例如手工用同一 `rootfs.tar` 试两个 FS），
  仅 `make-flash-image.sh` 需要重跑（前提 rootfs.tar 兼容，见 6.2）。

### 6.4 回退方式

1. 开关回退：`ROOTFS_FS=ext4`（或删掉 board.env 行）；因 stamp 含 `rootfs_fs`，
   自动触发 ext4 rootfs + 镜像重建。先备份旧 `OUT` 目录即可无损切回。
2. 单次产物回退：EDL 刷回旧的 ext4 `efi.img` + `system-small.img`（只在 EDL 9008 用
   `qdl -s ufs -i <旧out>/flash <firehose> rawprogram0.xml`，不刷 `patch*.xml`/GPT）；
   `persist` 分区不动，`/var/persist` 保留。
3. 板上已刷 btrfs 但无法启动：进 EDL 刷回 ext4 旧镜像（btrfs 镜像写入同一 `system`
   分区，不改变 GPT/分区边界）；若 EDL 不可用按 `skills/flash` 排障。
4. 不再需要某变体：删除其独立 `OUT` 目录即可；共享源码通过 `git checkout -- <file>`
   回退。无 GPT 修改，故无不可逆风险。

---

## 7. 配置矩阵与验收命令

### 7.1 配置矩阵

| 配置 | rootfs 包/initramfs | fstab 根行 | 镜像生成 | grow 行为 | 产物识别 |
|---|---|---|---|---|---|
| 未设置 / `ROOTFS_FS=ext4`（默认） | 原样（无 `btrfs-progs`，不改 initramfs） | `ext4 rw,errors=remount-ro 0 1` | `mke2fs -d`（ext4） | `resize2fs` | `blkid -s TYPE`=`ext4`，LABEL=`system`；`file` 为 ext4 |
| `ROOTFS_FS=btrfs` | 加 `btrfs-progs`；`/etc/initramfs-tools/modules` 加 `btrfs` | `btrfs rw,noatime 0 0` | `mkfs.btrfs --rootdir -L system` | `btrfs filesystem resize max /` | `blkid -s TYPE`=`btrfs`，LABEL=`system`；`file` 为 BTRFS |
| 非法值（如 `xfs`） | — | — | — | — | `sdk_init` 直接 `die`（fail-fast） |

### 7.2 宿主机构建与产物验收命令（设计；未执行）

```bash
cd /home/igni/Downloads/debian/QCS6490-LE2.1-Debian-SDK

# 0) 先做宿主只读探测（本会话无 shell，未实测）
command -v mkfs.btrfs btrfs blkid lsinitramfs
mkfs.btrfs --version
mkfs.btrfs --help 2>&1 | grep -iE 'rootdir|subvol|shrink|byte-limit'
btrfs --version
# 判定：若 --help 无 --rootdir/-r，则 §5.1 推荐方案不成立，需回退到备选方案并重新设计

# 1) 开关/语法检查
bash -n tools/make-flash-image.sh tools/lib.sh build-firmware.sh tools/update-rootfs.sh
ROOTFS_FS=ext4  STAMPS_ONLY=1 ./build-firmware.sh quectel-pi-h1
ROOTFS_FS=btrfs STAMPS_ONLY=1 ./build-firmware.sh quectel-pi-h1
# 预期：两者 rootfs-pkgs/images 哈希不同；btrfs 首次为 stale
ROOTFS_FS=xfs STAMPS_ONLY=1 ./build-firmware.sh quectel-pi-h1   # 预期 die，非 0 退出

# 2) 默认 ext4 回归（可用既有 out 或独立目录）
ROOTFS_FS=ext4 OUT=out/quectel-pi-h1-ext4 ./build-firmware.sh quectel-pi-h1
blkid -s TYPE  -o value out/quectel-pi-h1-ext4/flash/system-small.img  # ext4
blkid -s LABEL -o value out/quectel-pi-h1-ext4/flash/system-small.img  # system
file out/quectel-pi-h1-ext4/flash/system-small.img                    # ext4 filesystem
grep 'by-partlabel/system' out/quectel-pi-h1-ext4/flash/rootfs/etc/fstab
#   expect: /dev/disk/by-partlabel/system / ext4 rw,errors=remount-ro 0 1
grep -nE 'resize2fs|quectel-pi-h1-grow-rootfs' \
  out/quectel-pi-h1-ext4/flash/rootfs/etc/systemd/system/quectel-pi-h1-grow-rootfs.service
#   expect: ExecStart=-/usr/sbin/quectel-pi-h1-grow-rootfs（wrapper 内容按 IF 分支为 resize2fs）
tar xOf out/quectel-pi-h1-ext4/rootfs.tar ./var/lib/dpkg/status \
  | grep -E '^Package: btrfs-progs$' && echo 'unexpected btrfs-progs in ext4' || echo 'ext4 clean'

# 3) btrfs 构建（需宿主 btrfs-progs）
ROOTFS_FS=btrfs OUT=out/quectel-pi-h1-btrfs ./build-firmware.sh quectel-pi-h1
blkid -s TYPE  -o value out/quectel-pi-h1-btrfs/flash/system-small.img  # btrfs
blkid -s LABEL -o value out/quectel-pi-h1-btrfs/flash/system-small.img  # system
file out/quectel-pi-h1-btrfs/flash/system-small.img                     # BTRFS filesystem
btrfs check --readonly out/quectel-pi-h1-btrfs/flash/system-small.img   # rc 0（需宿主机 btrfs-progs）
grep 'by-partlabel/system' out/quectel-pi-h1-btrfs/flash/rootfs/etc/fstab
#   expect: /dev/disk/by-partlabel/system / btrfs rw,noatime 0 0
#   （不得出现 errors=remount-ro）
tar xOf out/quectel-pi-h1-btrfs/rootfs.tar ./var/lib/dpkg/status \
  | grep -A2 '^Package: btrfs-progs$'                                  # Status: install ok installed
# initramfs 含 btrfs（提取 initrd 后检查；$KVER 取实际版本）
tar xOf out/quectel-pi-h1-btrfs/rootfs.tar ./boot/initrd.img-7.2.0-qcom-next-20260826 \
  > /tmp/initrd-btrfs.img
lsinitramfs /tmp/initrd-btrfs.img | grep -iE 'btrfs|fsck\.btrfs'       # 至少 btrfs 模块
# grow unit/vendor deb 权限与内容
dpkg-deb -c out/quectel-pi-h1-btrfs/local-repo/quectel-pi-h1-vendor_*.deb \
  | grep -E 'quectel-pi-h1-grow-rootfs|initramfs'
# 预期脚本属主 root/root 且 mode 755
# 两变体互不覆盖
ls -l out/quectel-pi-h1-{ext4,btrfs}/flash/system-small.img
```

### 7.3 上板验收命令（后续烧录后执行；本任务不执行）

```bash
# 烧录（分别进入 EDL；在各自 OUT 目录内执行，不改 GPT）
# cd out/quectel-pi-h1-btrfs/flash && sudo qdl -s ufs -i . <FIREHOSE> rawprogram0.xml

# ext4 默认回归
findmnt -n -o FSTYPE /          # ext4
findmnt -n -o OPTIONS /         # 含 rw,errors=remount-ro
df -h /                         # ~114G（分区大小，grow-rootfs 已执行）
ls -l /var/lib/.rootfs-grown    # 存在
systemctl is-active quectel-pi-h1-grow-rootfs || true
# 基础回归：ls /sys/class/drm/ 有 card0 / HDMI；eth0、adb、桌面/GIS 正常

# btrfs 变体
findmnt -n -o FSTYPE,OPTIONS /  # btrfs,rw,noatime
df -h /                         # expected ~114G（btrfs resize 成功）
btrfs filesystem usage /        # 确认设备大小/space
ls -l /var/lib/.rootfs-grown    # 存在
systemctl status quectel-pi-h1-grow-rootfs   # 无失败（或 journalctl -u 查看）
systemctl --failed              # 无新增失败单元
stat -c '%U:%G %a' /usr/bin/sudo            # root:root 4755（关键：fakeroot 保权）
stat -c '%U:%G %a' /etc/passwd              # root:root 644
btrfs subvolume list /          # 本阶段 expect 为空（扁平 top-level；Stage 2 才有 @system）
dmesg | grep -iE 'btrfs|EXT4-fs' # 无错误/警告（可留作证据）
# 连续重启两次均正常进登录/桌面；显示/网络/adb 无回归
```

验收硬判据（任一不满足则 btrfs 设计不能合并/不能声称支持）：
- 宿主机 `mkfs.btrfs --rootdir` 可用且产物能被 `blkid`/`btrfs check` 识别；
- btrfs 镜像能进 initramfs 并挂载根（不 panic/不落 emergency）；
- 权限/setuid 保持 root:root（`/usr/bin/sudo` = 4755）；
- 首启扩容成功（`df -h /` 接近分区 114G），且 ext4 默认构建无回归；
- 若任一失败：按 §6.4 刷回旧 ext4 镜像并回退改动。

---

## 8. 风险与未验证项（区分实测事实 vs 推测/未确认）

### 8.1 已实测/已确认事实（来自本仓库产物或 02 报告）

- `system-small.img` 名称和 8 GiB 大小被 `rawprogram0.xml` 引用；`efi.img`/`system-small.img`
  的 GPT 写入约定不变（SDK 只写这两个分区，不改 GPT）。
- 现有 rootfs 没有 `btrfs-progs`/`mkfs.btrfs`/`btrfs`；内核模块目录有 `btrfs.ko`（模块，非内置）。
- `make-flash-image.sh` 用 fakeroot 且 `mke2fs -d`；`debugfs` 只适用于 ext4。
- `initramfs.conf` 为 `MODULES=most`、`FSTYPE=auto`；initramfs 在 rootfs 构建末尾生成。
- `sdk_init` 环境变量优先；debos 参数经 `-t` 传入；`rootfs_stamp_hash()`/`images_hash()`
  当前不含 `ROOTFS_FS`（因此必须按 §3.3 修改，否则切换不会触发正确重建）。
- `skills/vendor-packaging`：板级文件只能放 `boards/<board>/rootfs/` 走 vendor deb；
  共享脚本/recipe 不得写板名；`VENDOR_VER` 变更需在同一提交 bump（S1 防同版本覆盖）。
- `local-kernel.pref` 与 `DEBIAN_MODE=pinned` 现有逻辑；本开关不改变内核 pin。

### 8.2 本会话未实测/需实测项（不得当成已验证）

1. **宿主机 btrfs-progs 版本与 `--help`**：本会话仅有 `read`，无法执行
   `mkfs.btrfs --version/--help`。`--rootdir/-r` 是否存在、是否支持 `--subvol`
   （本设计不做 `--subvol`）均标 **未确认/需实测**；先跑 §7.2 第 0 步。
2. **`mkfs.btrfs --rootdir` 在 fakeroot 下保权**：能否保持 `root:root`、`/usr/bin/sudo`
   4755、xattrs/ACL（rootfs 解包本身未用 xattr 选项，但权限/setuid 必须验）。
   若不能保持：需改为容器内特权 loop mount 或温和后处理，会改变构建前提，需重新设计/立
   项（本报告 §5.1 已列备选及代价）。
3. **8 GiB btrfs 镜像容量**：gnome rootfs + btrfs 元数据 DUP 是否 ENOSPC 未实测；
   若不足，候选处置（需实测选定，不擅自改）：提高 `SYSTEM_GIB` 并同步评估 vendor
   `rawprogram0.xml` 的 `size_in_KB`/sector（改 xml 风险高）、或 `mkfs.btrfs -m single`
   （降低元数据冗余）；均未确认。
4. **initramfs btrfs 引导**：`MODULES=most` 是否自动含 `btrfs.ko`/`fsck.btrfs` 未验；
   设计已显式条件写 `/etc/initramfs-tools/modules`，仍需构建后 `lsinitramfs` 与上板验证；
   `initramfs-tools` 的 `checkfs` 对 btrfs（`fsck.btrfs` 缺失/存在）行为未实测。
5. **UFS 上 btrfs 稳定性/性能与挂载时序**：7.2 内核 + UFS + btrfs + 当前 UKI/initramfs
   启动链从未验证；需上板连续重启、dmesg、`df`、`btrfs filesystem usage` 验证。若
   UFS 驱动/IO 特性导致问题，需记录并回退 ext4 默认。
6. **fstab 选项实测**：`btrfs rw,noatime 0 0` 与 systemd-remount-fs 兼容性、是否
   `noatime` 生效/需要其他选项（如 `compress`）未实测；`errors=remount-ro` 已确认只适用
   ext4，不应写入 btrfs fstab。
7. **btrfs 自动/手动扩容**：btrfs 挂载时是否已自动扩到 114G、`btrfs filesystem resize max /`
   在已挂载根上的执行结果与幂等性、`/var/lib/.rootfs-grown` 标记时机（`ExecStart=-` 会
   掩盖失败但 `ExecStartPost` 仍 touch）未实测；`btrfs` 可执行路径以板上 `command -v`
   为准。
8. **btrfs 属主校验替代**：`debugfs` 不适用 btrfs；本设计仅在板上用
   `stat /usr/bin/sudo` 验收，无宿主机离线属主检查方案（若需更强，候选为特权 loop mount
   或 btrfs inspect 工具，未确认）。
9. **btrfs-progs 在 Debian trixie/rolling/pinned 的可用性与依赖**：未在宿主机确认包
   版本/大小/依赖；pinned 模式本身从未上板验证（`known-issues §5`）；`btrfs-progs` 会
   给 console/gnome 两变体增加包体积（未测量）。
10. **镜像/U盘写入一致性**：qdl 写 8 GiB btrfs 镜像到 system 分区是否与 ext4 完全等价
    （寻址/尾部/镜像大小）未实测；由于文件名、大小、rawprogram xml 均不变，沿用现有流程，
    但需以实际上板为准。
11. **Stage 2 衔接**：本设计保持 flat top-level btrfs 根；03 报告 Stage 2 计划首启创建
    `@system` 子卷（`btrfs subvolume snapshot` 对 top-level 是否允许等仍为未确认），
    因此本开关不承诺具备 OTA 回滚能力；只有本开关+Stage 2 都验证通过才有子卷 OTA。
12. **同一 rootfs.tar 双用**：因 ext4 不装 `btrfs-progs`，本设计不允许默认同一 tar
    同时服务两种 FS；若后续决定共用需改变包策略并重新验证，当前标为设计外。
13. **首次落地的 stamp 一次性重建**：新增 `rootfs_fs` 哈希会使现有 ext4 构建的
    rootfs.stamp/images 失配一次，导致一次完整 debos 重建；这是预期行为，但不是“功能
    回归”，需在实施日志记录实际耗时。
14. **`btrfs check --readonly`/`blkid` 宿主命令可用性**：宿主机可能未装 btrfs-progs/blkid；
    需按 §7.2 第 0 步确认，缺失时补宿主依赖或改用等效只读校验（如 `file` 仅作粗检）。

---

## 9. Stage 边界（避免与 03 OTA 混淆）

| 项 | 本开关（04） | Stage 2/3 OTA（03） |
|---|---|---|
| `ROOTFS_FS` 配置与 stamp | ✅ | 沿用 |
| ext4/btrfs 镜像生成、fstab | ✅ | 沿用 |
| `btrfs-progs` 条件包、initramfs btrfs 模块 | ✅ | 沿用（选卷 hook 需要 btrfs 已在 initrd） |
| grow 服务适配 ext4/btrfs | ✅（运行时分支） | 无需重复 |
| 内核/UKI/cmdline/GPT/rawprogram | ❌ 不改 | UKI 替换在 Stage 3 |
| `@system/@backup` 子卷、initramfs 选卷、`ota_run`、回滚/boot-confirm、GUI | ❌ 不做 | ✅ 后续阶段 |

---

## 10. 结论

- 用一个 `ROOTFS_FS=ext4|btrfs`（默认 `ext4`）板级变量即可实现可配置打包；共享脚本只读
  `board.env`/环境变量并按变量分支，不引入板名；ext4 默认路径完全保留。
- 双文件系统并存推荐使用现有 `OUT=out/<board>-<fs>` 分目录，保持 `system-small.img`
  文件名与 `rawprogram0.xml` 不变；切换 FS 需完整 debos rootfs + 镜像重建（stamp 保证）。
- btrfs 非特权镜像生成高度依赖宿主机 `mkfs.btrfs --rootdir` 与 fakeroot 保权能力；这两项
  以及 initramfs btrfs 引导、UFS 稳定性目前均未实测，必须在实现前用 Stage 0/§7 的验收
  命令闭环，不能提前宣称 btrfs 已支持。

---

## 附：Lead 宿主机补测（2026-12-31，只读命令）

- `which mkfs.btrfs btrfs` → `/usr/sbin/mkfs.btrfs`, `/usr/bin/btrfs` 均存在
- `mkfs.btrfs --version` → `mkfs.btrfs, part of btrfs-progs v5.16.2`（dpkg: btrfs-progs 5.16.2-1 amd64）
- `mkfs.btrfs --help | grep -E "rootdir|subvol|shrink"` → 有 `-r|--rootdir DIR`、`--shrink`，**无 `--subvol`**；因此构建期只能用 flat top-level 的 `mkfs.btrfs --rootdir` 生成初始镜像，命名子卷（@system/@backup）留到 Stage 2 首启初始化（与本报告 §5.1 一致）。
- 未验证：fakeroot 下 `mkfs.btrfs --rootdir` 是否保留 root:root 属主/setuid、镜像容量/大小、initramfs 是否自动包含 btrfs.ko、UFS 上 btrfs 启动稳定性。
