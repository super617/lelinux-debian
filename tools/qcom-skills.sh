#!/usr/bin/env bash
# Make the Qualcomm agent skills available to the coding agents on this machine.
#
# Why this lives here instead of in the repo as files: the skills are a separate
# upstream project (qcom-linux-skills) and part of a fetched tree
# (qcom-deb-images/skills). Keeping them out of this repo but installing them
# from here means a fresh clone gets the same set on any machine, and
# `qcom-skills update` keeps following upstream afterwards.
#
# Pi reads skills from ~/.agents/skills (not ~/.claude, ~/.codex or ~/.cursor),
# and upstream's install.sh has no "pi" target, so those links are made here.
# Symlinks (not copies) are what makes an update instant: a pull changes the
# files every agent already points at.
#
#   ./tools/qcom-skills.sh install        clone + link (idempotent; fetch-upstream.sh runs this)
#   ./tools/qcom-skills.sh ensure         throttled check used at session start (quiet when current)
#   ./tools/qcom-skills.sh update         git pull --ff-only, relink, report what changed
#   ./tools/qcom-skills.sh status         HEAD vs origin, link health, drift
#   ./tools/qcom-skills.sh list           skills and whether pi sees them
#   ./tools/qcom-skills.sh exclude  [add|rm|ls] NAME   keep a skill out of the agents
#   ./tools/qcom-skills.sh extra    [add|rm|ls] DIR    link another skills directory too
#   ./tools/qcom-skills.sh autoupdate on|off|status    daily user timer running update
#
# Excluded skills stay on disk and are re-linked automatically if you remove the
# exclusion; the point is only that no agent advertises them to the model.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SDK="$(cd "$HERE/.." && pwd)"
REPO="https://github.com/qualcomm-linux/qcom-linux-skills"
BRANCH="main"
# The checkout lives inside THIS SDK (third_party/, gitignored) rather than in
# $HOME, so two users on one machine never share mutable state, and moving or
# deleting the SDK cannot leave a half-valid catalog behind. Only the agent
# symlinks (~/.agents/skills/...) are per-user, and they are repaired by install.
SRC="${QCOM_SKILLS_SRC:-$SDK/third_party/qcom-linux-skills}"
PI_DEST="${QCOM_SKILLS_PI_DEST:-$HOME/.agents/skills}"
OTHER_TARGETS="${QCOM_SKILLS_TARGETS-claude,codex,cursor}"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/qcom-skills"
CONF="${QCOM_SKILLS_CONF:-$CONF_DIR/exclude.conf}"
EXTRA_CONF="${QCOM_SKILLS_EXTRA_CONF:-$CONF_DIR/extra.conf}"
UNIT="qcom-skills-update"

# Why these three are excluded by default: their trigger phrases collide with
# this SDK's own build/flash skills, and their procedures write the whole disk
# (rawprogram-ufs.xml / patch0.xml, i.e. GPT) instead of only our two partitions.
DEFAULT_EXCLUDE="qcom-deb-build-image qcom-deb-flash-boot qcom-flash-qdl"

say()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
skip() { printf '  [skip] %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
ok()   { printf '  [ok]   %s\n' "$*"; }

have() { command -v "$1" >/dev/null 2>&1; }

ensure_conf() {
  mkdir -p "$CONF_DIR"
  if [ ! -f "$CONF" ]; then
    {
      echo "# qcom-linux-skills kept out of agents: qcom-skills exclude add|rm NAME"
      echo "# They stay on disk; 'qcom-skills exclude rm' un-hides them."
      for n in $DEFAULT_EXCLUDE; do echo "$n"; done
    } >"$CONF"
  fi
  [ -f "$EXTRA_CONF" ] || {
    echo "# Extra skill directories linked alongside the git catalog" >"$EXTRA_CONF"
    echo "# qcom-skills extra add <dir>   (one absolute path per line)" >>"$EXTRA_CONF"
  }
}

excluded() {
  [ -f "$CONF" ] || return 1
  # No grep -q here: it exits on first match and the SIGPIPE it sends upstream
  # would become this function's status under `set -o pipefail`.
  sed 's/#.*//' "$CONF" | tr -s '[:space:]' '\n' | grep -x -- "$1" >/dev/null
}

# Every directory that can contain skill dirs, primary catalog first. First
# definition of a name wins, which is how a local override beats the catalog.
# The SDK's own fetched qcom-deb-images/skills is picked up automatically so a
# fresh clone needs no `extra add` step, but only once fetch-upstream.sh has run.
sources() {
  echo "$SRC/skills"
  local d seen=" $SRC/skills "
  if [ -f "$EXTRA_CONF" ]; then
    while read -r d; do
      [ -n "$d" ] || continue
      case "$seen" in *" $d "*) continue ;; esac
      seen="$seen $d "
      if [ -d "$d" ]; then echo "$d"; else warn "extra 目录不存在，跳过: $d" >&2; fi
    done <<EOF
$(sed 's/#.*//' "$EXTRA_CONF" | sed 's/[[:space:]]*$//;s/^[[:space:]]*//' | grep -v '^$')
EOF
  fi
  d="$SDK/debian/qcom-deb-images/skills"
  if [ -d "$d" ]; then case "$seen" in *" $d "*) ;; *) echo "$d" ;; esac; fi
}

# "<name>\t<dir>" for each distinct skill, first source wins. Pure bash on
# purpose: piping through `awk ... exit` closes the pipe early, and with
# `set -o pipefail` that SIGPIPE becomes the function's exit status.
skill_dirs() {
  local s n seen=""
  for s in $(sources); do
    for n in "$s"/*/; do
      n="$(basename "${n%/}")"
      case " $seen " in *" $n "*) continue ;; esac
      seen="$seen $n"
      printf '%s\t%s\n' "$n" "${s%/}/$n"
    done
  done
}

catalog() {
  local s n seen=""
  for s in $(sources); do
    for n in "$s"/*/; do
      n="$(basename "${n%/}")"
      case " $seen " in *" $n "*) continue ;; esac
      seen="$seen $n"
      echo "$n"
    done
  done
}

skill_path() {
  local want="$1" s n seen=""
  for s in $(sources); do
    for n in "$s"/*/; do
      n="$(basename "${n%/}")"
      case " $seen " in *" $n "*) continue ;; esac
      seen="$seen $n"
      if [ "$n" = "$want" ]; then echo "${s%/}/$n"; return 0; fi
    done
  done
  return 1
}

visible_catalog(){ local n; for n in $(catalog); do excluded "$n" || echo "$n"; done; }
primary_only()   { local n; for n in $(catalog); do if [ -d "$SRC/skills/$n" ]; then echo "$n"; fi; done; }

ensure_src() {
  have git || die "缺 git（sudo apt install git）"
  ensure_conf
  [ -d "$SRC/.git" ] && return 0
  [ -e "$SRC" ] && die "$SRC 存在但不是 git 仓库 —— 先移走它（rm -rf '$SRC'）再重跑"
  say "cloning $REPO -> $SRC"
  mkdir -p "$(dirname "$SRC")"
  git clone --quiet --branch "$BRANCH" "$REPO" "$SRC"
}

link_one() {
  local name="$1" dir="$2" target
  target="$(skill_path "$name")"
  if [ -z "$target" ]; then warn "$name: 找不到源目录，跳过"; return 0; fi
  if [ ! -f "$target/SKILL.md" ]; then warn "$name: 缺 SKILL.md，跳过"; return 0; fi
  if [ -L "$dir/$name" ]; then
    [ "$(readlink "$dir/$name")" = "$target" ] && return 0
    rm "$dir/$name"; ok "$name: 修复旧链接 -> ${dir/#$HOME/~}"
  elif [ -e "$dir/$name" ]; then
    skip "$name: $dir/$name 已存在且不是本脚本的链接，不覆盖"; return 0
  fi
  ln -s "$target" "$dir/$name"
  ok "$name -> $target"
}

# Symlinks keep the catalog live; real dirs and foreign symlinks are untouched.
link_pi() {
  [ -d "$SRC/skills" ] || die "$SRC/skills 不存在"
  mkdir -p "$PI_DEST"
  local n=0 dropped=0 name target
  for name in $(catalog); do
    target="$(skill_path "$name")"
    if excluded "$name"; then
      if [ -L "$PI_DEST/$name" ] && [ "$(readlink "$PI_DEST/$name")" = "$target" ]; then
        rm "$PI_DEST/$name"; ok "$name: 取消链接（excluded）"; dropped=$((dropped + 1))
      fi
      continue
    fi
    link_one "$name" "$PI_DEST"
    if [ -L "$PI_DEST/$name" ]; then n=$((n + 1)); fi
  done
  if [ "$dropped" -gt 0 ]; then
    say "pi: $n 个可见，本次取消链接 $dropped 个（excluded） -> $PI_DEST"
  else
    say "pi: $n 个可见 -> $PI_DEST"
  fi
}

# Drop links that dangle (source gone), are excluded now, or were renamed
# upstream, so `update` never leaves stale entries behind.
prune_pi() {
  local l name removed=0
  for l in "$PI_DEST"/*; do
    [ -L "$l" ] || continue
    name="$(basename "$l")"
    case "$(readlink "$l")" in */skills/"$name") ;; *) continue ;; esac
    if [ ! -e "$l" ]; then rm "$l"; ok "移除失效链接 $name"; removed=$((removed + 1))
    elif excluded "$name"; then rm "$l"; ok "移除已排除 $name"; removed=$((removed + 1))
    elif [ -z "$(skill_path "$name")" ]; then rm "$l"; ok "移除已消失的 $name"; removed=$((removed + 1)); fi
  done
  if [ "$removed" -eq 0 ]; then skip "无失效/已排除链接需清理"; fi
  return 0
}

# claude/codex/cursor belong to upstream's installer, but it links the excluded
# ones too, so hand it an explicit list. Skills from `extra` dirs are not in its
# catalog at all and are linked here directly.
link_others() {
  [ -n "$OTHER_TARGETS" ] || return 0
  local dir name list=""
  list="$(primary_only | while read -r n; do excluded "$n" || echo "$n"; done | tr '\n' ',' | sed 's/,$//')"
  if [ -x "$SRC/install.sh" ]; then
    say "其它 agent: $OTHER_TARGETS（上游 install.sh 装 $(echo "$list" | tr ',' '\n' | grep -c .) 个主目录 skill）"
    "$SRC/install.sh" --targets "$OTHER_TARGETS" --skills "$list" >/dev/null 2>&1 \
      || warn "install.sh 返回非零，claude/codex/cursor 可能未完全修复"
  else
    skip "上游没有可执行的 install.sh"
  fi
  local d
  for name in $(echo "$OTHER_TARGETS" | tr ',' ' '); do
    case "$name" in
      claude) d="$HOME/.claude/skills" ;;
      codex)  d="$HOME/.codex/skills" ;;
      cursor) d="$HOME/.cursor/skills" ;;
      *) warn "未知 target: $name"; continue ;;
    esac
    mkdir -p "$d"
    for name in $(visible_catalog); do
      case "$(skill_path "$name")" in "$SRC"/skills/*) continue ;; esac
      link_one "$name" "$d"
    done
    for name in $(catalog); do
      excluded "$name" || continue
      [ -L "$d/$name" ] || continue
      # Match any clone (ours, or a stale one such as a deleted /tmp checkout),
      # not just $SRC, otherwise an old link survives the exclusion forever.
      case "$(readlink "$d/$name")" in
        */skills/"$name") rm "$d/$name"; ok "${d/#$HOME/~}/$name: 取消链接（excluded）" ;;
      esac
    done
  done
}

skills_at() { git -C "$SRC" ls-tree --name-only "$1" skills/ 2>/dev/null | sed 's|^skills/||'; }

cmd_install() {
  ensure_src
  say "source: $SRC @ $(git -C "$SRC" describe --tags --always 2>/dev/null || git -C "$SRC" rev-parse --short HEAD)"
  local x
  for x in $(sources | tail -n +2); do say "extra : $x"; done
  say "excluded: $(sed 's/#.*//' "$CONF" | tr -s '[:space:]' ' ' | sed 's/^ *//;s/ *$//')"
  link_pi
  prune_pi
  link_others
  cmd_status
  echo
  say "在 pi 里跑 /reload（或重开会话）让改动生效"
}

# Called at agent session start. Deliberately terse and throttled: doing a `git
# fetch` on every startup would add seconds for nothing, so a stamp file limits
# it to once per QCOM_SKILLS_CHECK_INTERVAL (default 6h). Prints one line only
# when something actually happened, so the caller can stay silent otherwise.
cmd_ensure() {
  ensure_conf
  local stamp="$CONF_DIR/last-check" interval="${QCOM_SKILLS_CHECK_INTERVAL:-21600}" now last before after out
  now="$(date +%s)"
  last="$(cat "$stamp" 2>/dev/null || echo 0)"
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  if [ -d "$SRC/.git" ] && [ $((now - last)) -lt "$interval" ]; then
    return 0
  fi
  if [ ! -d "$SRC/.git" ]; then
    if ! out="$(cmd_install 2>&1)"; then
      echo "qcom-skills: 安装失败 — $(echo "$out" | tail -1)"
      return 1
    fi
    echo "qcom-skills: 已安装 $(visible_catalog | wc -l) 个 skill（首次，新开一个会话才能看到）"
  else
    before="$(git -C "$SRC" rev-parse --short HEAD)"
    if ! out="$(cmd_update 2>&1)"; then
      echo "qcom-skills: 更新失败 — $(echo "$out" | tail -1)"
      return 1
    fi
    after="$(git -C "$SRC" rev-parse --short HEAD)"
    if [ "$before" != "$after" ]; then
      local nchg
      nchg="$(echo "$out" | grep -o '改动涉及的 skill: [0-9]*' | grep -o '[0-9]*$' | head -1)"
      case "$nchg" in ''|0) echo "qcom-skills: 已更新 $before -> $after（无 skill 内容变化）" ;;
        *) echo "qcom-skills: 已更新 $before -> $after，$nchg 个 skill 有变化（新开一个会话才生效）" ;;
      esac
    fi
  fi
  mkdir -p "$CONF_DIR"
  echo "$(date +%s)" >"$stamp"
  return 0
}

cmd_update() {
  ensure_src
  local before after behind added removed n name
  before="$(git -C "$SRC" rev-parse HEAD)"
  if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
    die "$SRC 有本地改动，拒绝 pull（git -C '$SRC' checkout -- . 后再试）"
  fi
  say "fetching $BRANCH"
  git -C "$SRC" fetch --quiet origin "$BRANCH"
  behind="$(git -C "$SRC" rev-list --count "HEAD..origin/$BRANCH")"
  if [ "$behind" -eq 0 ]; then
    say "已是最新 ($(git -C "$SRC" rev-parse --short HEAD))"
  else
    git -C "$SRC" merge --ff-only --quiet "origin/$BRANCH"
    after="$(git -C "$SRC" rev-parse HEAD)"
    say "$(git -C "$SRC" rev-parse --short "$before") -> $(git -C "$SRC" rev-parse --short "$after") ($behind commits)"
    added="$(comm -13 <(skills_at "$before" | sort) <(skills_at "$after" | sort))"
    removed="$(comm -23 <(skills_at "$before" | sort) <(skills_at "$after" | sort))"
    n="$(git -C "$SRC" diff --name-only "$before..$after" -- skills | awk -F/ 'NF>1{print $2}' | sort -u | wc -l)"
    echo "  改动涉及的 skill: $n 个"
    [ -n "$removed" ] && warn "上游删除了: $(echo "$removed" | tr '\n' ' ')"
    if [ -n "$added" ]; then
      echo "  上游新增:"
      for name in $added; do
        if excluded "$name"; then echo "    $name （在 exclude 名单里，不挂）"
        else echo "    $name （自动挂上）"; fi
      done
    fi
  fi
  link_pi
  prune_pi
  link_others
  echo
  say "在 pi 里跑 /reload（或重开会话）让更新生效"
}

count_other() {
  local d="$1" c=0 name
  for name in $(visible_catalog); do
    [ -L "$d/$name" ] && [ -e "$d/$name" ] && c=$((c + 1))
  done
  echo "$c"
}

cmd_status() {
  echo "source : $SRC"
  if [ ! -d "$SRC/.git" ]; then warn "未安装（先跑: qcom-skills install）"; return 0; fi
  echo "HEAD   : $(git -C "$SRC" describe --tags --always 2>/dev/null) ($(git -C "$SRC" log -1 --format='%cs' | cut -c1-10))"
  if git -C "$SRC" rev-parse --verify -q "origin/$BRANCH" >/dev/null; then
    local behind; behind="$(git -C "$SRC" rev-list --count "HEAD..origin/$BRANCH")"
    [ "$behind" -eq 0 ] && echo "upstream: 最新" || warn "upstream: 落后 $behind 个 commit（跑 qcom-skills update）"
  else
    warn "upstream: 还没 fetch 过"
  fi
  [ -n "$(git -C "$SRC" status --porcelain)" ] && warn "工作区有本地改动，update 会被拒绝"
  local total vis linked=0 missing=0 dangling=0 name x
  total="$(catalog | wc -l)"; vis="$(visible_catalog | wc -l)"
  for name in $(visible_catalog); do
    if [ -L "$PI_DEST/$name" ] && [ -e "$PI_DEST/$name" ]; then linked=$((linked + 1))
    elif [ -L "$PI_DEST/$name" ]; then dangling=$((dangling + 1))
    else missing=$((missing + 1)); fi
  done
  echo "skills : 全部 $total | 排除 $(($total - vis)) | pi 可见 $linked/$vis | 未链接 $missing | 死链 $dangling"
  x="$(sources | tail -n +2 | wc -l)"
  [ "$x" -gt 0 ] && for name in $(sources | tail -n +2); do echo "extra  : $name"; done
  echo "exclude: $(sed 's/#.*//' "$CONF" | tr -s '[:space:]' ' ' | sed 's/^ *//;s/ *$//')"
  [ -d "$HOME/.claude/skills" ] && echo "claude : $(count_other "$HOME/.claude/skills")/$vis 链接就绪"
  [ -d "$HOME/.codex/skills" ]  && echo "codex  : $(count_other "$HOME/.codex/skills")/$vis 链接就绪"
  [ -d "$HOME/.cursor/skills" ] && echo "cursor : $(count_other "$HOME/.cursor/skills")/$vis 链接就绪"
  local stale
  stale="$(find "$HOME/.claude/skills" "$HOME/.codex/skills" "$HOME/.cursor/skills" -maxdepth 1 -name 'qcom-*' ! -exec test -e {} \; -print 2>/dev/null || true)"
  [ -n "$stale" ] && warn "仍有死链: $(echo "$stale" | xargs -r -n1 basename | tr '\n' ' ')"
  return 0
}

cmd_list() {
  [ -d "$SRC/skills" ] || die "未安装（先跑: qcom-skills install）"
  local name desc mark src
  for name in $(catalog); do
    src="$(skill_path "$name")"
    if excluded "$name"; then mark="ex"
    elif [ -L "$PI_DEST/$name" ] && [ -e "$PI_DEST/$name" ]; then mark="pi"
    else mark="--"; fi
    desc="$(awk '/^description:/ {
        line = $0; sub(/^description:[ ]*/, "", line)
        if (line != ">-" && line != ">" && line != "") { print line; exit }
        getline; sub(/^[ ]+/, ""); print; exit
      }' "$src/SKILL.md" 2>/dev/null)"
    printf '  [%s] %-32s %.62s\n' "$mark" "$name" "$desc"
  done
  echo "  [pi]=可见  [ex]=exclude 名单  [--]=未链接    源: $SRC/skills$([ -s "$EXTRA_CONF" ] && echo ' + extras')"
}

cmd_exclude() {
  local action="${1:-ls}"
  case "$action" in
    ls|"") cat "$CONF" ;;
    add)
      [ -n "${2:-}" ] || die "用法: qcom-skills exclude add <name>"
      excluded "$2" && { skip "$2 已在名单里"; return 0; }
      echo "$2" >>"$CONF"; ok "已排除 $2"
      say "跑 qcom-skills install 让改动生效（会取消链接）" ;;
    rm|del)
      [ -n "${2:-}" ] || die "用法: qcom-skills exclude rm <name>"
      grep -qx -- "$2" "$CONF" || { skip "$2 不在名单里"; return 0; }
      grep -vx -- "$2" "$CONF" >"$CONF.tmp" && mv "$CONF.tmp" "$CONF"
      ok "已取消排除 $2"
      say "跑 qcom-skills install 让改动生效（会重新链接）" ;;
    *) die "用法: qcom-skills exclude [ls|add|rm] [name]" ;;
  esac
}

cmd_extra() {
  local action="${1:-ls}" d
  case "$action" in
    ls|"") cat "$EXTRA_CONF" ;;
    add)
      [ -n "${2:-}" ] || die "用法: qcom-skills extra add <绝对路径>"
      d="$(cd "$2" 2>/dev/null && pwd)" || die "目录不存在: $2"
      [ -d "$d" ] || die "目录不存在: $2"
      ls "$d"/*/SKILL.md >/dev/null 2>&1 || die "$d 下没有 <name>/SKILL.md"
      grep -qx -- "$d" "$EXTRA_CONF" && { skip "$d 已在列表里"; return 0; }
      echo "$d" >>"$EXTRA_CONF"; ok "已加入 extra: $d"
      say "跑 qcom-skills install 让改动生效" ;;
    rm|del)
      [ -n "${2:-}" ] || die "用法: qcom-skills extra rm <目录>"
      d="$(cd "$2" 2>/dev/null && pwd || echo "$2")"
      grep -qx -- "$d" "$EXTRA_CONF" || { skip "$d 不在列表里"; return 0; }
      grep -vx -- "$d" "$EXTRA_CONF" >"$EXTRA_CONF.tmp" && mv "$EXTRA_CONF.tmp" "$EXTRA_CONF"
      ok "已移除 extra: $d"
      say "跑 qcom-skills install 让改动生效（会清理死链）" ;;
    *) die "用法: qcom-skills extra [ls|add|rm] [dir]" ;;
  esac
}

cmd_autoupdate() {
  local action="${1:-status}"
  case "$action" in
    on)
      have systemctl || die "没有 systemctl，改用 cron: 0 6 * * * $0 update"
      mkdir -p "$HOME/.config/systemd/user"
      cat >"$HOME/.config/systemd/user/$UNIT.service" <<EOF
[Unit]
Description=Update qcom-linux-skills catalog

[Service]
Type=oneshot
ExecStart=$(readlink -f "$0") update
EOF
      cat >"$HOME/.config/systemd/user/$UNIT.timer" <<EOF
[Unit]
Description=Daily qcom-linux-skills update

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
      systemctl --user daemon-reload
      systemctl --user enable --now "$UNIT.timer"
      say "已启用 $UNIT.timer（每天一次，随机延迟 1h）"
      systemctl --user list-timers "$UNIT.timer" --no-pager | sed 's/^/  /' ;;
    off)
      systemctl --user disable --now "$UNIT.timer" 2>/dev/null || true
      rm -f "$HOME/.config/systemd/user/$UNIT.timer" "$HOME/.config/systemd/user/$UNIT.service"
      systemctl --user daemon-reload 2>/dev/null || true
      say "已停用自动更新" ;;
    status|"")
      if have systemctl && systemctl --user is-enabled "$UNIT.timer" >/dev/null 2>&1; then
        systemctl --user list-timers "$UNIT.timer" --no-pager | sed 's/^/  /'
      else
        skip "自动更新未启用（qcom-skills autoupdate on）"
      fi ;;
    *) die "用法: qcom-skills autoupdate [on|off|status]" ;;
  esac
}

ensure_conf
case "${1:-status}" in
  install)    cmd_install ;;
  ensure)     cmd_ensure ;;
  update)     cmd_update ;;
  status)     cmd_status ;;
  list)       cmd_list ;;
  exclude)    shift; cmd_exclude "${1:-ls}" "${2:-}" ;;
  extra)      shift; cmd_extra "${1:-ls}" "${2:-}" ;;
  autoupdate) shift; cmd_autoupdate "${1:-status}" ;;
  -h|--help|help) sed -n '13,24p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "用法: qcom-skills [install|ensure|update|status|list|exclude|extra|autoupdate]" ;;
esac
