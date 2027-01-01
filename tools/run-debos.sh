#!/bin/bash
# debos container entry point (the public debos image is unavailable here,
# so use the locally built trixie image from tools/lib.sh:DEBOS_IMAGE).
#
# Usage:
#   ./tools/run-debos.sh <debos args...>        run a recipe in $PWD
#   ART=<dir> ./tools/run-debos.sh ...          artifact directory (default /tmp/debos-artifacts)
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$TOOLS/lib.sh"

ART="${ART:-/tmp/debos-artifacts}"
mkdir -p "$ART"
# USE_NATIVE=1: host already has debos>=1.1.5 / mmdebstrap>=1.5.7; skip the container
if [ "${USE_NATIVE:-0}" = "1" ]; then
  DB=$(command -v debos) || { echo "USE_NATIVE=1 but debos is not installed (need debos>=1.1.5)"; exit 1; }
  # Guard against a .deb archive being mistaken for debos (ar magic '!<arch>'),
  # otherwise the failure is an obscure shell syntax error.
  magic=$(head -c4 "$DB" 2>/dev/null | od -An -tx1 | tr -d ' \n')
  if [ "$magic" != "7f454c46" ]; then
    echo "[x] $DB is not an executable (header $magic)" >&2
    [ "$magic" = "213c6172" ] && echo "    it looks like a .deb/ar archive was used as debos." >&2
    echo "    install debos>=1.1.5, or use container mode (do not set USE_NATIVE=1)." >&2
    exit 1
  fi
  echo "[*] native debos $("$DB" --version 2>/dev/null || echo '(version unknown)')"
  exec debos --disable-fakemachine --artifactdir "$ART" "$@"
fi

exec docker run --rm --privileged \
  -v "$ART:/artifacts" \
  -v "$PWD:/recipes" -w /recipes \
  -e http_proxy -e https_proxy \
  "$DEBOS_IMAGE" \
  debos --disable-fakemachine --artifactdir /artifacts "$@"
