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
exec docker run --rm --privileged \
  -v "$ART:/artifacts" \
  -v "$PWD:/recipes" -w /recipes \
  -e http_proxy -e https_proxy \
  "$IMAGE" \
  debos --disable-fakemachine --artifactdir /artifacts "$@"
