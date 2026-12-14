#!/bin/bash
# Build the Quectel vendor driver recipes inside the LE/QLI 2.1 (kas) environment.
#
# Why this needs a wrapper: kas regenerates build/conf/bblayers.conf from its own
# YAML on every invocation, so a layer added with a separate
# `bitbake-layers add-layer` run is gone by the time you run bitbake. The layer
# must be added and the target built **inside one kas shell session**, which is
# what this script does.
#
# Declaring the layer in a kas YAML instead does not work here: meta-qcom's
# ci/*.yml use repo-relative `includes:`, which only resolve when kas is pointed
# at the meta-qcom repository itself.
#
# Usage: ./tools/yocto-build-driver.sh [target...]      default: both drivers
#        MACHINE_CONFIG=meta-qcom/ci/qcs6490-rb3gen2-core-kit.yml ./tools/...
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
SDK="$(cd "$TOOLS/.." && pwd)"
LAYER="$SDK/le2.1/meta-quectel"
WS="$SDK/le2.1/ws"
CFG="${MACHINE_CONFIG:-meta-qcom/ci/qcs6490-rb3gen2-core-kit.yml}"
TARGETS="${*:-yt6801 r8168}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ -d "$WS/meta-qcom" ] || die "缺 $WS/meta-qcom —— 先跑 ./fetch-upstream.sh"
[ -f "$LAYER/conf/layer.conf" ] || die "缺 $LAYER/conf/layer.conf（没有它 bitbake 不认这个 layer）"
command -v kas >/dev/null || die "缺 kas（pip install --user kas）"

export PATH="$HOME/.local/bin:$PATH"
say "targets: $TARGETS"
say "config : $CFG"
say "layer  : $LAYER"

cd "$WS"
kas shell "$CFG" -c "
  set -e
  bitbake-layers add-layer '$LAYER'
  bitbake $TARGETS
"
