#!/bin/bash
# debos 容器入口（国内网络下 ghcr.io 的 debos 镜像拉不下来，用自己构建的 trixie 版）
#
# 用法:
#   ./run-debos.sh <debos 参数...>             # 在 $PWD 里跑 recipe
#   ART=<dir> ./run-debos.sh ...               # 指定产物目录（默认 /tmp/debos-artifacts）
set -e
IMAGE="${IMAGE:-debos-trixie:2}"
ART="${ART:-/tmp/debos-artifacts}"
mkdir -p "$ART"
# USE_NATIVE=1: 宿主机已具备 debos>=1.1.5 / mmdebstrap>=1.5.7 时直接跑，跳过容器
if [ "${USE_NATIVE:-0}" = "1" ]; then
  DB=$(command -v debos) || { echo "USE_NATIVE=1 但宿主机没有 debos（装 debos>=1.1.5）"; exit 1; }
  # 遇到过把 .deb 归档误当 debos 的情况（ar 魔数 '!<arch>'），必须挡在前面，
  # 否则报的是难以理解的 "syntax error near unexpected token"。
  magic=$(head -c4 "$DB" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  if [ "$magic" != "7f454c46" ]; then
    echo "[x] $DB 不是可执行文件（文件头 $magic）" >&2
    [ "$magic" = "213c6172" ] && echo "    看起来是个 .deb/ar 归档被当成了 debos。" >&2
    echo "    请重装 debos>=1.1.5，或改用容器模式（不设 USE_NATIVE=1）。" >&2
    exit 1
  fi
  echo "[*] native debos $("$DB" --version 2>/dev/null || echo '(version unknown)')"
  exec debos --disable-fakemachine --artifactdir "$ART" "$@"
fi

exec docker run --rm --privileged \
  -v "$ART:/artifacts" \
  -v "$PWD:/recipes" -w /recipes \
  -e http_proxy -e https_proxy \
  "$IMAGE" \
  debos --disable-fakemachine --artifactdir /artifacts "$@"
