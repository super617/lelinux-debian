#!/bin/bash
# Read-only repository gate: syntax, skill index, shared-code scan, personal paths, README index.
# Usage: tools/check-all.sh   (exit 1 on any FAIL; WARN does not fail)
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)" || exit 2
cd "$ROOT" || exit 2
shopt -s nullglob

PASS_N=0; WARN_N=0; FAIL_N=0
pass() { echo "PASS: $*"; PASS_N=$((PASS_N + 1)); }
warn() { echo "WARN: $*"; WARN_N=$((WARN_N + 1)); }
fail() { echo "FAIL: $*"; FAIL_N=$((FAIL_N + 1)); }
note() { echo "  $*"; }

echo "== 1. shell syntax (bash -n) =="
mapfile -t SHELLS < <(
  find . \( -path ./.git -o -path ./out -o -path ./le2.1 \
         -o -path ./debian/qcom-deb-images -o -path ./third_party \
         -o -path ./backup -o -path ./backup-now -o -path ./quectel_build \
         -o -name '.debos-*' \) -prune -o -type f -name '*.sh' -print \
    | LC_ALL=C sort
)
bad=0
for f in "${SHELLS[@]}"; do
  if ! err=$(bash -n "$f" 2>&1); then
    echo "FAIL: bash -n $f: $err"
    bad=$((bad + 1))
  fi
done
if [ "$bad" -eq 0 ]; then
  pass "bash -n (${#SHELLS[@]} scripts)"
else
  fail "bash -n ($bad of ${#SHELLS[@]} scripts failed)"
fi

echo "== 2. skill index (tools/check-skills.sh) =="
if sk_out=$(bash "$ROOT/tools/check-skills.sh" 2>&1); then
  printf '%s\n' "$sk_out" | sed 's/^/  /'
  pass "tools/check-skills.sh"
else
  printf '%s\n' "$sk_out" | sed 's/^/  /'
  fail "tools/check-skills.sh"
fi

echo "== 3. shared-code hardcoded scan =="
PATTERN='quectel-pi-h1|qcs6490|qcm6490|lt9611|lontium|wcd9370|yt6801|pm8350c|a600000'
SCAN_FILES=(build-firmware.sh versions.env tools/*.sh debian/recipes/*.yaml)
scan_fail=0; scan_warn=0; scan_allow=0
for f in "${SCAN_FILES[@]}"; do
  [ "$f" = "tools/check-all.sh" ] && continue
  [ -f "$f" ] || continue
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    # Allowlist: SoC-scoped diagnostic tool, not on the build-firmware.sh path.
    if [ "$f" = "tools/ramparse.sh" ]; then
      scan_allow=$((scan_allow + 1))
      continue
    fi
    debt=""
    case "$f" in
      tools/get-bootaa64.sh)
        printf '%s' "$hit" | grep -Eiq 'quectel-pi-h1|qcm6490' && debt="known-issues B1/A2" ;;
      debian/recipes/rootfs.yaml)
        printf '%s' "$hit" | grep -Eiq 'lt9611|lontium' && debt="known-issues B5/A1" ;;
      tools/lib.sh|tools/build-kmods.sh)
        printf '%s' "$hit" | grep -Eiq 'qcs6490-kmod' && debt="known-issues A5" ;;
    esac
    if [ -n "$debt" ]; then
      echo "WARN: shared-code scan: $f:$hit [$debt]"
      scan_warn=$((scan_warn + 1))
    else
      echo "FAIL: shared-code scan: $f:$hit"
      scan_fail=$((scan_fail + 1))
    fi
  done < <(grep -nEi "$PATTERN" "$f" 2>/dev/null || true)
done
if [ "$scan_fail" -gt 0 ]; then
  fail "shared-code scan ($scan_fail failures, $scan_warn known-debt, $scan_allow allowlisted)"
elif [ "$scan_warn" -gt 0 ]; then
  warn "shared-code scan (0 failures, $scan_warn known-debt, $scan_allow allowlisted)"
else
  pass "shared-code scan (0 hits, $scan_allow allowlisted)"
fi

echo "== 4. personal absolute path scan =="
path_fail=0; path_warn=0
while IFS= read -r hit; do
  [ -n "$hit" ] || continue
  file=${hit%%:*}
  case "$file" in
    docs/board/factory-baseline-MANIFEST.txt|skills/atci-factory-debug/SKILL.md)
      # Known debt outside this task's owned files (B6 / board runtime path).
      echo "WARN: personal path: $hit [known debt, not owned by P3]"
      path_warn=$((path_warn + 1))
      ;;
    *)
      echo "FAIL: personal path: $hit"
      path_fail=$((path_fail + 1))
      ;;
  esac
done < <(grep -rn '/home/' skills docs README.md AGENTS.md 2>/dev/null || true)
if [ "$path_fail" -gt 0 ]; then
  fail "personal path scan ($path_fail failures, $path_warn known-debt)"
elif [ "$path_warn" -gt 0 ]; then
  warn "personal path scan (0 failures, $path_warn known-debt)"
else
  pass "personal path scan (0 hits)"
fi

echo "== 5. root README skill table completeness =="
missing=0
for f in skills/*/SKILL.md; do
  d=$(basename "$(dirname "$f")")
  n=$(awk '/^name:/{print $2; exit}' "$f")
  n=${n:-$d}
  if ! grep -q "skills/$n/SKILL.md" README.md; then
    echo "FAIL: README.md missing skill $n"
    missing=$((missing + 1))
  fi
  if ! grep -q "$n/SKILL.md" skills/README.md; then
    echo "FAIL: skills/README.md missing skill $n"
    missing=$((missing + 1))
  fi
done
if [ "$missing" -eq 0 ]; then
  pass "README skill index (all skills listed)"
else
  fail "README skill index ($missing missing entries)"
fi

echo "== Summary =="
echo "PASS=$PASS_N WARN=$WARN_N FAIL=$FAIL_N"
[ "$FAIL_N" -eq 0 ]
