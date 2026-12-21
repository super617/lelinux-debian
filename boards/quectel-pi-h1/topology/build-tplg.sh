#!/bin/bash
# Build HDMI AudioReach topology from upstream linux-msm/audioreach-topology m4 sources.
# Usage: build-tplg.sh [audioreach-topology-dir] (default $AUDIOREACH_TOPOLOGY_DIR or /tmp/artopo)
set -eu

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="$(cd "$HERE/../../.." && pwd)"
UPSTREAM="${1:-${AUDIOREACH_TOPOLOGY_DIR:-/tmp/artopo}}"
OUT="$SDK/boards/quectel-pi-h1/rootfs/usr/lib/firmware/qcom/qcm6490/Quectel-Pi-H1-tplg.bin"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

m4 -I "$UPSTREAM" -I "$UPSTREAM/build" "$HERE/Quectel-Pi-H1.m4" > "$TMP/Quectel-Pi-H1.conf"
alsatplg -c "$TMP/Quectel-Pi-H1.conf" -o "$TMP/Quectel-Pi-H1-tplg.bin"
chmod 644 "$TMP/Quectel-Pi-H1-tplg.bin"
mv -f "$TMP/Quectel-Pi-H1-tplg.bin" "$OUT"
echo "built $OUT"
