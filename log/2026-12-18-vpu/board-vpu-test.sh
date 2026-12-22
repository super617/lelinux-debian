#!/bin/bash
# VPU (qcom-iris V4L2 M2M) board proof script. Run only on the board assigned by lead.
# Usage: adb -s <serial> shell 'BOARD_OK=1 bash -s' < board-vpu-test.sh
set -u
[ "${BOARD_OK:-0}" = "1" ] || { echo "refusing: set BOARD_OK=1 only after lead GO" >&2; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="/tmp/vpu-test-$STAMP"
mkdir -p "$OUT"
T_CMD="${VPU_T_CMD:-20}"
T_ENCODE="${VPU_T_ENCODE:-180}"
T_DECODE="${VPU_T_DECODE:-180}"
T_FFMPEG="${VPU_T_FFMPEG:-180}"
T_V4L2="${VPU_T_V4L2:-120}"
say() { echo "### $*"; }
pack() { to 30 tar czf "/tmp/vpu-test-$STAMP.tgz" -C /tmp "vpu-test-$STAMP" 2>/dev/null || true; }
has_cmd() { command -v "$1" >/dev/null 2>&1; }
to() {
  local s="$1"; shift
  if has_cmd timeout; then timeout -k 5 "$s" "$@"; else "$@"; fi
}
elapsed() { awk -v a="${1:-0}" -v b="${2:-0}" 'BEGIN{printf "%.3f", b-a}'; }
calc_fps() { awk -v n="${1:-0}" -v d="${2:-0}" 'BEGIN{ if (n>0 && d>0) printf "%.1f", n/d; else print "n/a" }'; }

irq_total() {
  awk 'NR==1 { ncpu=NF; next }
       $NF=="iris" { s=0; for (i=2; i<=1+ncpu && i<=NF; i++) s+=$i; print s+0; found=1; exit }
       END { if (!found) print -1 }' /proc/interrupts 2>/dev/null || echo -1
}
irq_delta() {
  if [ "${1:--1}" -ge 0 ] 2>/dev/null && [ "${2:--1}" -ge 0 ] 2>/dev/null; then
    echo $(( $2 - $1 ))
  else
    echo -1
  fi
}
count_identity_chains() {
  local c
  c=$(grep -c 'GstIdentity:.*last-message = chain' "$1" 2>/dev/null || true)
  echo "${c:-0}"
}
ffmpeg_last_frames() {
  grep -aoE 'frame=[[:space:]]*[0-9]+' "$1" 2>/dev/null | tail -1 | grep -oE '[0-9]+' || true
}

SUMMARY="$OUT/SUMMARY.txt"
: >"$SUMMARY"
N_PASS=0; N_FAIL=0; N_UNV=0
record() {
  local st="$1" name="$2" detail="${3:-}"
  printf '%s\t%s\t%s\n' "$st" "$name" "$detail" >>"$SUMMARY"
  case "$st" in
    PASS) N_PASS=$((N_PASS+1)) ;;
    FAIL) N_FAIL=$((N_FAIL+1)) ;;
    UNVERIFIED) N_UNV=$((N_UNV+1)) ;;
  esac
  echo "$st $name: $detail"
}
record_opt() {
  printf 'INFO\t%s\t%s\n' "$1" "${2:-}" >>"$SUMMARY"
  echo "INFO $1: ${2:-}"
}

DMESG_OK=0
{
  say "date=$(date -Is) id=$(id 2>/dev/null)"
  to "$T_CMD" uname -r
  say "linux-image packages (dpkg, dynamic)"
  if has_cmd dpkg-query; then
    to "$T_CMD" dpkg-query -W -f='${Package} ${Version} ${Status}\n' 'linux-image-*' 2>/dev/null || true
  elif has_cmd dpkg; then
    to "$T_CMD" dpkg -l 'linux-image-*' 2>/dev/null | awk '/^ii|^un|^rc/ {print}' || true
  else
    echo "dpkg missing"
  fi
  say "lsmod"
  to "$T_CMD" lsmod 2>/dev/null | grep -E 'qcom_iris|venus|mdt_loader|ubwc_config' || true
  say "dev nodes"
  to "$T_CMD" ls -l /dev/video* /dev/media* 2>/dev/null || true
  say "sysfs video names"
  for f in /sys/class/video4linux/video*/name; do
    [ -r "$f" ] && echo "$(basename "$(dirname "$f")")=$(to "$T_CMD" cat "$f" 2>/dev/null)"
  done
  say "v4l2-ctl --list-devices"
  if has_cmd v4l2-ctl; then to "$T_CMD" v4l2-ctl --list-devices 2>&1 || true; else echo "v4l2-ctl missing"; fi
  say "dmesg iris/venus/video"
  to "$T_CMD" dmesg 2>/dev/null | grep -iE 'iris|venus|vpu|video-codec|videodev|ubwc' || true
} >"$OUT/01-inventory.txt" 2>&1
if has_cmd dmesg && to "$T_CMD" dmesg >"$OUT/dmesg-before.txt" 2>/dev/null; then
  DMESG_OK=1
else
  rm -f "$OUT/dmesg-before.txt"
fi
pack

dmesg_new_vpu() {
  local out="$1"
  if [ "$DMESG_OK" != 1 ]; then : >"$out"; return 0; fi
  if ! to "$T_CMD" dmesg >"$out.full" 2>/dev/null; then : >"$out"; return 0; fi
  awk 'NR==FNR { old[$0]=1; next } !($0 in old)' "$OUT/dmesg-before.txt" "$out.full" >"$out"
  rm -f "$out.full"
}

for d in /dev/video*; do
  [ -c "$d" ] || continue
  n="${d##*/}"
  {
    say "== $d =="
    to "$T_CMD" v4l2-ctl -d "$d" --info 2>&1 || true
    say "-- list-formats-out"
    to "$T_CMD" v4l2-ctl -d "$d" --list-formats-out 2>&1 || true
    say "-- list-formats"
    to "$T_CMD" v4l2-ctl -d "$d" --list-formats 2>&1 || true
    say "-- all (first 80 lines)"
    to "$T_CMD" v4l2-ctl -d "$d" --all 2>&1 | head -80 || true
  } >"$OUT/02-$n.txt" 2>&1
done
pack

DEC=""; ENC=""
for f in /sys/class/video4linux/video*/name; do
  [ -r "$f" ] || continue
  n="$(to "$T_CMD" cat "$f" 2>/dev/null | tr '[:upper:]' '[:lower:]')"
  dev="/dev/$(basename "$(dirname "$f")")"
  [ -c "$dev" ] || continue
  case "$n" in
    *decoder*) DEC="$dev" ;;
    *encoder*) ENC="$dev" ;;
  esac
done
if [ -z "$DEC" ] && [ -z "$ENC" ] && has_cmd v4l2-ctl; then
  for d in /dev/video*; do
    [ -c "$d" ] || continue
    info="$(to "$T_CMD" v4l2-ctl -d "$d" --info 2>/dev/null || true)"
    lower="$(printf '%s' "$info" | tr '[:upper:]' '[:lower:]')"
    case "$lower" in
      *decoder*) [ -z "$DEC" ] && DEC="$d" ;;
      *encoder*) [ -z "$ENC" ] && ENC="$d" ;;
    esac
  done
fi
echo "DEC=$DEC ENC=$ENC" >"$OUT/04-nodes.txt"
if [ -n "$DEC" ] && [ -n "$ENC" ]; then
  record PASS nodes "decoder=$DEC encoder=$ENC"
elif [ -n "$DEC" ] || [ -n "$ENC" ]; then
  record UNVERIFIED nodes "only one qcom-iris node found dec=${DEC:-none} enc=${ENC:-none}"
else
  record UNVERIFIED nodes "no qcom-iris decoder/encoder node found"
fi

GST_LAUNCH=0; GST_INSPECT=0; FFMPEG=0; V4L2CTL=0
GST_ENC=0; GST_DEC=0; GST_PARSE=0
has_cmd gst-launch-1.0 && GST_LAUNCH=1
has_cmd gst-inspect-1.0 && GST_INSPECT=1
has_cmd ffmpeg && FFMPEG=1
has_cmd v4l2-ctl && V4L2CTL=1
{
  say "tools"
  command -v gst-launch-1.0 || echo "gst-launch-1.0 MISSING"
  command -v gst-inspect-1.0 || echo "gst-inspect-1.0 MISSING"
  command -v ffmpeg || echo "ffmpeg MISSING"
  command -v v4l2-ctl || echo "v4l2-ctl MISSING"
} >"$OUT/03-tools.txt" 2>&1
[ "$GST_LAUNCH" = 1 ] && record PASS tool:gst-launch present || record UNVERIFIED tool:gst-launch missing
[ "$GST_INSPECT" = 1 ] && record PASS tool:gst-inspect present || record UNVERIFIED tool:gst-inspect missing
[ "$V4L2CTL" = 1 ] && record PASS tool:v4l2-ctl present || record UNVERIFIED tool:v4l2-ctl missing
[ "$FFMPEG" = 1 ] && record PASS tool:ffmpeg present || record UNVERIFIED tool:ffmpeg missing

if [ "$GST_INSPECT" = 1 ]; then
  for e in v4l2h264enc v4l2h264dec h264parse; do
    to "$T_CMD" gst-inspect-1.0 "$e" >"$OUT/gst-inspect-$e.txt" 2>&1
    rc=$?
    if [ "$rc" -eq 0 ]; then
      case "$e" in
        v4l2h264enc) GST_ENC=1 ;;
        v4l2h264dec) GST_DEC=1 ;;
        h264parse) GST_PARSE=1 ;;
      esac
      record PASS "gst-element:$e" present
    else
      record UNVERIFIED "gst-element:$e" "missing (gst-inspect rc=$rc)"
    fi
  done
else
  record UNVERIFIED gst-element:v4l2h264enc "gst-inspect-1.0 missing"
  record UNVERIFIED gst-element:v4l2h264dec "gst-inspect-1.0 missing"
  record UNVERIFIED gst-element:h264parse "gst-inspect-1.0 missing"
fi
pack

GST_ENC_FILE=""
if [ "$GST_LAUNCH" = 1 ] && [ "$GST_ENC" = 1 ] && [ "$GST_PARSE" = 1 ] && [ -n "$ENC" ]; then
  W="$OUT/gst"; mkdir -p "$W"
  LOG="$W/encode.log"
  DM="$W/dmesg-after-encode.txt"
  irq0=$(irq_total)
  t0=$(date +%s.%N)
  to "$T_ENCODE" gst-launch-1.0 -v -e \
    videotestsrc num-buffers=300 \
    ! video/x-raw,format=NV12,width=1280,height=720,framerate=30/1 \
    ! v4l2h264enc \
    ! h264parse \
    ! identity silent=false \
    ! filesink location="$W/enc.h264" >"$LOG" 2>&1
  rc=$?
  t1=$(date +%s.%N)
  irq1=$(irq_total)
  el=$(elapsed "$t0" "$t1")
  enc_frames=$(count_identity_chains "$LOG")
  enc_size=$(to "$T_CMD" stat -c %s "$W/enc.h264" 2>/dev/null || echo 0)
  enc_irq=$(irq_delta "$irq0" "$irq1")
  dmesg_new_vpu "$DM"
  errs="$(grep -iE 'iris|venus|vpu|video-codec|firmware.*(fail|error)|auth and reset failed' "$DM" 2>/dev/null || true)"
  {
    say "gst encode: 300 source buffers, 1280x720 NV12 -> H264"
    echo "RC=$rc TIMEOUT_SEC=$T_ENCODE ELAPSED=$el"
    echo "ENCODED_FRAMES=$enc_frames (identity chain count) ENCODED_SIZE=$enc_size"
    echo "IRIS_IRQ_BEFORE=$irq0 IRIS_IRQ_AFTER=$irq1 IRIS_IRQ_DELTA=$enc_irq"
    say "new dmesg lines (vpu match)"
    cat "$DM" 2>/dev/null || true
    say "new dmesg vpu errors"
    echo "${errs:-none}"
  } >"$OUT/05-encode.txt" 2>&1
  cat "$LOG" >>"$OUT/05-encode.txt" 2>/dev/null
  if [ "$rc" -ne 0 ]; then
    record FAIL gst-encode "rc=$rc timeout=${T_ENCODE}s elapsed=${el}s frames=$enc_frames size=$enc_size"
  elif [ "$enc_size" -le 10240 ] 2>/dev/null; then
    record FAIL gst-encode "output too small size=$enc_size frames=$enc_frames rc=$rc"
  elif [ "$enc_frames" -eq 0 ] 2>/dev/null; then
    record UNVERIFIED gst-encode "rc=0 size=$enc_size but identity frame count parsed 0; inspect 05-encode.txt"
  elif [ "$enc_frames" -lt 299 ] 2>/dev/null; then
    record FAIL gst-encode "incomplete encode frames=$enc_frames/300 size=$enc_size"
  elif [ "$enc_irq" -le 0 ] 2>/dev/null; then
    record FAIL gst-encode "frames=$enc_frames size=$enc_size but iris IRQ delta=$enc_irq (before=$irq0 after=$irq1)"
  elif [ "$DMESG_OK" != 1 ]; then
    record UNVERIFIED gst-encode "frames=$enc_frames size=$enc_size irq_delta=$enc_irq but dmesg unreadable"
  elif [ -n "$errs" ]; then
    record FAIL gst-encode "frames=$enc_frames size=$enc_size irq_delta=$enc_irq but dmesg new vpu errors: $errs"
  else
    record PASS gst-encode "frames=$enc_frames size=$enc_size elapsed=${el}s irq_delta=$enc_irq"
  fi
  [ -s "$W/enc.h264" ] && GST_ENC_FILE="$W/enc.h264"
else
  record UNVERIFIED gst-encode "missing one of gst-launch-1.0/v4l2h264enc/h264parse/encoder node"
fi
pack

if [ "$GST_LAUNCH" = 1 ] && [ "$GST_DEC" = 1 ] && [ "$GST_PARSE" = 1 ] && [ -n "$DEC" ] && [ -n "$GST_ENC_FILE" ]; then
  W="$OUT/gst"
  LOG="$W/decode.log"
  DM="$W/dmesg-after-decode.txt"
  irq0=$(irq_total)
  t0=$(date +%s.%N)
  to "$T_DECODE" gst-launch-1.0 -v -e filesrc location="$GST_ENC_FILE" \
    ! h264parse \
    ! v4l2h264dec \
    ! video/x-raw,format=NV12 \
    ! identity silent=false \
    ! fakesink sync=false >"$LOG" 2>&1
  rc=$?
  t1=$(date +%s.%N)
  irq1=$(irq_total)
  el=$(elapsed "$t0" "$t1")
  dec_frames=$(count_identity_chains "$LOG")
  dec_irq=$(irq_delta "$irq0" "$irq1")
  fps=$(calc_fps "$dec_frames" "$el")
  dmesg_new_vpu "$DM"
  errs="$(grep -iE 'iris|venus|vpu|video-codec|firmware.*(fail|error)|auth and reset failed' "$DM" 2>/dev/null || true)"
  {
    say "gst decode: $GST_ENC_FILE -> NV12 fakesink (sync=false)"
    echo "RC=$rc TIMEOUT_SEC=$T_DECODE ELAPSED=$el"
    echo "DECODED_FRAMES=$dec_frames (identity chain count) FPS=$fps"
    echo "IRIS_IRQ_BEFORE=$irq0 IRIS_IRQ_AFTER=$irq1 IRIS_IRQ_DELTA=$dec_irq"
    say "new dmesg lines (vpu match)"
    cat "$DM" 2>/dev/null || true
    say "new dmesg vpu errors"
    echo "${errs:-none}"
  } >"$OUT/06-decode.txt" 2>&1
  cat "$LOG" >>"$OUT/06-decode.txt" 2>/dev/null
  if [ "$rc" -ne 0 ]; then
    record FAIL gst-decode "rc=$rc timeout=${T_DECODE}s elapsed=${el}s frames=$dec_frames fps=$fps"
  elif [ "$dec_frames" -lt 299 ] 2>/dev/null; then
    record FAIL gst-decode "decoded frames=$dec_frames/300 elapsed=${el}s fps=$fps"
  elif [ "$dec_irq" -le 0 ] 2>/dev/null; then
    record FAIL gst-decode "frames=$dec_frames fps=$fps but iris IRQ delta=$dec_irq (before=$irq0 after=$irq1)"
  elif awk -v f="$fps" 'BEGIN{exit !(f=="n/a" || f+0 < 30)}'; then
    record FAIL gst-decode "frames=$dec_frames elapsed=${el}s fps=$fps < 30"
  elif [ "$DMESG_OK" != 1 ]; then
    record UNVERIFIED gst-decode "frames=$dec_frames elapsed=${el}s fps=$fps irq_delta=$dec_irq but dmesg unreadable"
  elif [ -n "$errs" ]; then
    record FAIL gst-decode "frames=$dec_frames fps=$fps irq_delta=$dec_irq but dmesg new vpu errors: $errs"
  else
    record PASS gst-decode "frames=$dec_frames elapsed=${el}s fps=$fps irq_delta=$dec_irq"
  fi
else
  record UNVERIFIED gst-decode "missing gst-launch-1.0/v4l2h264dec/h264parse/decoder node/encoded input"
fi
pack

if [ "$FFMPEG" = 1 ]; then
  W="$OUT/ffmpeg"; mkdir -p "$W"
  ENC_LOG="$W/encoders.txt"; DEC_LOG="$W/decoders.txt"
  to "$T_CMD" ffmpeg -hide_banner -encoders >"$ENC_LOG" 2>&1 || true
  to "$T_CMD" ffmpeg -hide_banner -decoders >"$DEC_LOG" 2>&1 || true
  FF_ENC_FILE=""
  if grep -q h264_v4l2m2m "$ENC_LOG"; then
    LOG="$W/encode.log"
    DM="$W/dmesg-after-encode.txt"
    irq0=$(irq_total)
    t0=$(date +%s.%N)
    to "$T_FFMPEG" ffmpeg -hide_banner -nostdin -y -f lavfi \
      -i testsrc2=size=1280x720:rate=30 -frames:v 300 \
      -pix_fmt nv12 -c:v h264_v4l2m2m -b:v 4M "$W/enc_ff.h264" >"$LOG" 2>&1
    rc=$?
    t1=$(date +%s.%N)
    irq1=$(irq_total)
    el=$(elapsed "$t0" "$t1")
    ff_frames=$(ffmpeg_last_frames "$LOG")
    ff_size=$(to "$T_CMD" stat -c %s "$W/enc_ff.h264" 2>/dev/null || echo 0)
    ff_irq=$(irq_delta "$irq0" "$irq1")
    dmesg_new_vpu "$DM"
    errs="$(grep -iE 'iris|venus|vpu|video-codec|firmware.*(fail|error)|auth and reset failed' "$DM" 2>/dev/null || true)"
    {
      say "ffmpeg encode h264_v4l2m2m 300 frames 1280x720"
      echo "RC=$rc TIMEOUT_SEC=$T_FFMPEG ELAPSED=$el FRAMES=${ff_frames:-unknown} SIZE=$ff_size"
      echo "IRIS_IRQ_BEFORE=$irq0 IRIS_IRQ_AFTER=$irq1 IRIS_IRQ_DELTA=$ff_irq"
      say "new dmesg vpu errors"; echo "${errs:-none}"
      cat "$LOG"
    } >"$OUT/07-ffmpeg-encode.txt" 2>&1
    if [ "$rc" -ne 0 ]; then
      record FAIL ffmpeg-encode "rc=$rc timeout=${T_FFMPEG}s elapsed=${el}s frames=${ff_frames:-unknown} size=$ff_size"
    elif [ -z "$ff_frames" ]; then
      record UNVERIFIED ffmpeg-encode "rc=0 elapsed=${el}s size=$ff_size but frame= not found in log"
    elif [ "$ff_frames" -lt 299 ] 2>/dev/null; then
      record FAIL ffmpeg-encode "encoded frames=$ff_frames/300 size=$ff_size"
    elif [ "$ff_size" -le 10240 ] 2>/dev/null; then
      record FAIL ffmpeg-encode "frames=$ff_frames output too small size=$ff_size"
    elif [ "$DMESG_OK" != 1 ]; then
      record UNVERIFIED ffmpeg-encode "frames=$ff_frames size=$ff_size irq_delta=$ff_irq but dmesg unreadable"
    elif [ -n "$errs" ]; then
      record FAIL ffmpeg-encode "frames=$ff_frames size=$ff_size but dmesg new vpu errors: $errs"
    else
      record PASS ffmpeg-encode "frames=$ff_frames size=$ff_size elapsed=${el}s irq_delta=$ff_irq"
    fi
    [ -s "$W/enc_ff.h264" ] && FF_ENC_FILE="$W/enc_ff.h264"
  else
    record UNVERIFIED ffmpeg-encode "h264_v4l2m2m encoder absent in ffmpeg"
  fi
  if grep -q h264_v4l2m2m "$DEC_LOG" && [ -n "$FF_ENC_FILE" ]; then
    LOG="$W/decode.log"
    DM="$W/dmesg-after-decode.txt"
    irq0=$(irq_total)
    t0=$(date +%s.%N)
    to "$T_FFMPEG" ffmpeg -hide_banner -nostdin -benchmark -vcodec h264_v4l2m2m \
      -i "$FF_ENC_FILE" -f null - >"$LOG" 2>&1
    rc=$?
    t1=$(date +%s.%N)
    irq1=$(irq_total)
    el=$(elapsed "$t0" "$t1")
    ff_frames=$(ffmpeg_last_frames "$LOG")
    ff_irq=$(irq_delta "$irq0" "$irq1")
    fps=$(calc_fps "${ff_frames:-0}" "$el")
    dmesg_new_vpu "$DM"
    errs="$(grep -iE 'iris|venus|vpu|video-codec|firmware.*(fail|error)|auth and reset failed' "$DM" 2>/dev/null || true)"
    {
      say "ffmpeg decode h264_v4l2m2m -benchmark -f null"
      echo "RC=$rc TIMEOUT_SEC=$T_FFMPEG ELAPSED=$el FRAMES=${ff_frames:-unknown} FPS_CALC=$fps"
      echo "IRIS_IRQ_BEFORE=$irq0 IRIS_IRQ_AFTER=$irq1 IRIS_IRQ_DELTA=$ff_irq"
      say "new dmesg vpu errors"; echo "${errs:-none}"
      cat "$LOG"
    } >"$OUT/07-ffmpeg-decode.txt" 2>&1
    if [ "$rc" -ne 0 ]; then
      record FAIL ffmpeg-decode "rc=$rc timeout=${T_FFMPEG}s elapsed=${el}s frames=${ff_frames:-unknown}"
    elif [ -z "$ff_frames" ]; then
      record UNVERIFIED ffmpeg-decode "rc=0 elapsed=${el}s but frame= not found in log"
    elif [ "$ff_frames" -lt 299 ] 2>/dev/null; then
      record FAIL ffmpeg-decode "decoded frames=$ff_frames/300 elapsed=${el}s fps=$fps"
    elif [ "$ff_irq" -le 0 ] 2>/dev/null; then
      record FAIL ffmpeg-decode "frames=$ff_frames fps=$fps but iris IRQ delta=$ff_irq"
    elif [ "$DMESG_OK" != 1 ]; then
      record UNVERIFIED ffmpeg-decode "frames=$ff_frames elapsed=${el}s fps=$fps irq_delta=$ff_irq but dmesg unreadable"
    elif [ -n "$errs" ]; then
      record FAIL ffmpeg-decode "frames=$ff_frames fps=$fps but dmesg new vpu errors: $errs"
    else
      record PASS ffmpeg-decode "frames=$ff_frames elapsed=${el}s fps=$fps irq_delta=$ff_irq"
    fi
  else
    record UNVERIFIED ffmpeg-decode "h264_v4l2m2m decoder absent or no encoded input"
  fi
fi
pack

if [ "$V4L2CTL" = 1 ] && [ -n "$ENC" ]; then
  W="$OUT/v4l2ctl"; mkdir -p "$W"
  {
    say "v4l2-ctl M2M encode smoke (command syntax plausible, not board-validated)"
    to "$T_CMD" dd if=/dev/zero of="$W/raw.nv12" bs=$((1280*720*3/2)) count=30 2>/dev/null
    to "$T_V4L2" v4l2-ctl -d "$ENC" \
      --set-fmt-video-out=width=1280,height=720,pixelformat=NV12 \
      --set-fmt-video=width=1280,height=720,pixelformat=H264 \
      --stream-out-mmap=4 --stream-from="$W/raw.nv12" \
      --stream-mmap=4 --stream-to="$W/enc_v4l2.h264" --stream-count=30 2>&1
    echo "V4L2CTL_RC=$?"
    to "$T_CMD" stat -c %s "$W/enc_v4l2.h264" 2>/dev/null || true
  } >"$OUT/08-v4l2ctl.txt" 2>&1
  record_opt v4l2ctl-smoke "optional smoke; see 08-v4l2ctl.txt"
fi
pack

if [ "$N_FAIL" -gt 0 ]; then
  RESULT=FAIL; rc=1
elif [ "$N_UNV" -gt 0 ]; then
  RESULT=UNVERIFIED; rc=2
else
  RESULT=PASS; rc=0
fi
printf 'RESULT=%s PASS=%d FAIL=%d UNVERIFIED=%d EXIT=%d\n' "$RESULT" "$N_PASS" "$N_FAIL" "$N_UNV" "$rc" >>"$SUMMARY"
say "results in $OUT"
say "summary"
cat "$SUMMARY"
pack
echo "RESULT=$RESULT PASS=$N_PASS FAIL=$N_FAIL UNVERIFIED=$N_UNV ARCHIVE=/tmp/vpu-test-$STAMP.tgz EXIT=$rc"
exit "$rc"
