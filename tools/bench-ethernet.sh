#!/bin/bash
# Benchmark the board's Ethernet port with iperf3.
#
# IMPORTANT: the result is only meaningful if the path between the host and the
# board is wired gigabit end to end. If the host reaches the board over Wi-Fi,
# or any switch in between is 100BASE-TX, you will measure ~95 Mbit/s and mistake
# it for a driver problem. Check both ends first:
#
#   adb shell 'ethtool eth0 | grep -E "Speed|Duplex"'   # board side
#   ethtool <host-iface> | grep -E "Speed|Duplex"        # host side
#   ip route get <board-ip>                             # must NOT be a wlan iface
#
# Usage:
#   ./tools/bench-ethernet.sh [board-ip]
#
# Env:
#   IPERF   path to a host iperf3 (default: iperf3 from PATH)
#   DUR     seconds per test (default: 10)
#   PORT    base port (default: 5201)
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
HERE="$(cd "$TOOLS/.." && pwd)"

IPERF="${IPERF:-iperf3}"
DUR="${DUR:-10}"
PORT="${PORT:-5201}"
BOARD_IP="${1:-}"

say() { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

command -v "$IPERF" >/dev/null || die "缺 $IPERF"
command -v adb >/dev/null || die "缺 adb"
adb shell true 2>/dev/null || die "adb 连不上板子"

[ -n "$BOARD_IP" ] || BOARD_IP=$(adb shell 'ip -4 -br addr show eth0' 2>/dev/null | tr -d '\r' | awk '{print $3}' | cut -d/ -f1)
[ -n "$BOARD_IP" ] || die "拿不到板子 eth0 的 IP，请手工传入"

HOST_IP=$(ip route get "$BOARD_IP" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}')
HOST_IF=$(ip route get "$BOARD_IP" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')
[ -n "$HOST_IP" ] || die "找不到到 $BOARD_IP 的源地址"

say "board=$BOARD_IP  host=$HOST_IP via $HOST_IF  dur=${DUR}s"

# ---- 链路检查：这是最容易被误判成"驱动慢"的地方 ----
echo "--- link check ---"
BS=$(adb shell 'ethtool eth0 2>/dev/null | awk -F: "/Speed/{print \$2}"' 2>/dev/null | tr -d ' \r')
echo "board eth0 : ${BS:-unknown}"
case "$HOST_IF" in
  wl*|wlan*) echo "host iface : $HOST_IF (WIRELESS)"; echo "  !! results are limited by Wi-Fi, not by the NIC"; WIRELESS=1 ;;
  *) echo "host iface : $HOST_IF  speed=$(cat /sys/class/net/$HOST_IF/speed 2>/dev/null || echo '?')Mb/s"; WIRELESS=0 ;;
esac
echo

# ---- iperf3 on the board (fetched from Debian, needs libiperf + libsctp) ----
if ! adb shell '[ -x /data/local/tmp/iperf3 ]' 2>/dev/null; then
  say "板子上没有 iperf3，安装中（从 Debian trixie arm64 取）"
  T=$(mktemp -d); cd "$T"
  for u in \
    https://deb.debian.org/debian/pool/main/i/iperf3/iperf3_3.22-7_arm64.deb \
    https://deb.debian.org/debian/pool/main/i/iperf3/libiperf0_3.22-7_arm64.deb \
    https://deb.debian.org/debian/pool/main/l/lksctp-tools/libsctp1_1.0.21+dfsg-2_arm64.deb
  do
    curl -fsSLO "$u" || die "下载失败: $u"
  done
  for d in *.deb; do dpkg-deb -x "$d" x; done
  adb push x/usr/bin/iperf3 /data/local/tmp/iperf3 >/dev/null
  adb push x/usr/lib/aarch64-linux-gnu/libiperf.so.0.0.0 /data/local/tmp/libiperf.so.0 >/dev/null
  adb push x/usr/lib/aarch64-linux-gnu/libsctp.so.1.0.21 /data/local/tmp/libsctp.so.1 >/dev/null
  adb shell 'chmod +x /data/local/tmp/iperf3'
  cd "$HERE"; rm -rf "$T"
fi
BOARD_CMD='cd /data/local/tmp && LD_LIBRARY_PATH=/data/local/tmp ./iperf3'

run() {  # run <label> <srv:host|board> <args...>
  local label="$1" side="$2"; shift 2
  echo "=== $label"
  if [ "$side" = host ]; then
    "$IPERF" -s -p "$PORT" -1 >/tmp/bench-srv.log 2>&1 &
    local pid=$!; sleep 1
    adb shell "$BOARD_CMD -c $HOST_IP -p $PORT $*" 2>&1 | tr -d '\r' | tail -5
    wait $pid 2>/dev/null || true
  else
    adb shell "$BOARD_CMD -s -p $PORT -1 >/dev/null 2>&1 &" >/dev/null 2>&1
    sleep 2
    "$IPERF" -c "$BOARD_IP" -p "$PORT" "$@" 2>&1 | tail -5
    adb shell 'pkill -f "iperf3 -s" 2>/dev/null' || true
  fi
  echo
}

run "TCP   board -> host"  host  -t "$DUR"
PORT=$((PORT+1)); run "TCP   host -> board"  board -t "$DUR"
PORT=$((PORT+1)); run "TCP   4 streams -> host" host -t "$DUR" -P 4
PORT=$((PORT+1)); run "TCP   bidirectional" host -t "$DUR" --bidir
PORT=$((PORT+1)); run "UDP   500M -> host"  host -t "$DUR" -u -b 500M

echo "--- board eth0 counters (errs/drop must stay 0) ---"
adb shell 'grep eth0 /proc/net/dev' | tr -d '\r'
echo
if [ "${WIRELESS:-0}" = "1" ]; then
  echo "Result is NOT a NIC measurement: the host reaches the board over Wi-Fi."
  echo "Connect both ends with a wire (board eth0 <-> host NIC, same L2 segment,"
  echo "no 100Mb switch in between) and re-run."
fi
