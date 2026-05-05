#!/usr/bin/env bash
# Guarded gateway start. Runs on the Spark.
#
# Refuses to start the gateway until:
#   1. State dir is present at the expected path
#   2. No JSON in the state dir still references /Users/marcmunoz (path rewrite was done)
#   3. broken-paths-report-*.txt exists (rewrite-mac-paths.sh was actually run)
#   4. (warning, not block) zero broken paths in the report — workloads migrated
#
# Pass --force to bypass guards 2-4 (guard 1 is always enforced).

set -euo pipefail

# Spark openclaw discovery
if [[ -n "${OPENCLAW_BIN:-}" ]]; then
  :
elif [[ -x /home/mxrcmunoz/Desktop/bin/openclaw ]]; then
  OPENCLAW_BIN="/home/mxrcmunoz/Desktop/bin/openclaw"
elif command -v openclaw >/dev/null 2>&1; then
  OPENCLAW_BIN="openclaw"
else
  echo "Could not find openclaw on this Spark. Set OPENCLAW_BIN=/path/to/openclaw." >&2
  exit 1
fi

if [[ -n "${OPENCLAW_HOME:-}" ]]; then
  STATE_TARGET="${OPENCLAW_STATE_TARGET:-${OPENCLAW_HOME%/}/.openclaw}"
else
  STATE_TARGET="${OPENCLAW_STATE_TARGET:-$HOME/.openclaw}"
fi

# LAN gateway launcher used in your setup; falls back to plain `openclaw gateway`
LAN_LAUNCHER="${LAN_LAUNCHER:-/home/mxrcmunoz/Desktop/bin/ocgw-lan}"
USE_LAN="${USE_LAN:-yes}"

FORCE="${1:-}"

require() {
  local label="$1"; shift
  if "$@"; then
    echo "[ok]   ${label}"
  else
    echo "[fail] ${label}"
    if [[ "${FORCE}" != "--force" ]]; then
      echo
      echo "Refusing to start the gateway. Re-run with --force to override (NOT recommended)." >&2
      exit 1
    else
      echo "        (--force given, continuing anyway)"
    fi
  fi
}

echo "Pre-start guards"
echo "  state target: ${STATE_TARGET}"
echo "  openclaw bin: ${OPENCLAW_BIN}"
echo

# Guard 1 (always enforced)
if [[ ! -d "${STATE_TARGET}" ]]; then
  echo "[fail] state directory does not exist at ${STATE_TARGET}" >&2
  exit 1
fi
echo "[ok]   state directory present"

# Guard 2 — Mac-path leak check
leaks=$(find "${STATE_TARGET}" -type f -name "*.json" -exec grep -l "/Users/marcmunoz" {} \; 2>/dev/null | head -3)
require "no JSON leaks /Users/marcmunoz paths" test -z "${leaks}"
[[ -n "${leaks}" ]] && printf '         (leaks in: %s)\n' "${leaks}" | head -5

# Guard 3 — rewrite report exists (proves rewrite-mac-paths.sh was run)
report=$(find "${STATE_TARGET}" -maxdepth 1 -name "broken-paths-report-*.txt" 2>/dev/null | sort | tail -1)
require "broken-paths report exists (rewrite-mac-paths.sh was run)" test -n "${report}"

# Guard 4 — broken paths count is zero (workloads were migrated)
if [[ -n "${report}" ]]; then
  broken_count=$(grep -c "^/home/mxrcmunoz" "${report}" 2>/dev/null || echo 0)
  if [[ "${broken_count}" -gt 0 ]]; then
    echo "[warn] ${broken_count} workload paths still missing on this Spark"
    echo "         see: ${report}"
    echo "         migrate them via: mac/migrate-workloads-to-spark.sh"
    if [[ "${FORCE}" != "--force" ]]; then
      echo
      read -rp "Start the gateway anyway? [y/N] " a
      [[ "${a}" =~ ^[yY] ]] || { echo "aborted."; exit 1; }
    fi
  else
    echo "[ok]   broken-paths report shows zero missing workloads"
  fi
fi

echo
echo "All guards green. Stopping any prior gateway instance..."
"${OPENCLAW_BIN}" gateway stop 2>/dev/null || true
sleep 1

echo
echo "Starting Spark gateway..."
if [[ "${USE_LAN}" == "yes" && -x "${LAN_LAUNCHER}" ]]; then
  echo "  using LAN launcher: ${LAN_LAUNCHER}"
  setsid "${LAN_LAUNCHER}" </dev/null >/tmp/spark-gateway.log 2>&1 &
  disown 2>/dev/null || true
else
  echo "  using: ${OPENCLAW_BIN} gateway"
  setsid "${OPENCLAW_BIN}" gateway </dev/null >/tmp/spark-gateway.log 2>&1 &
  disown 2>/dev/null || true
fi

sleep 3
echo
echo "Status:"
"${OPENCLAW_BIN}" gateway status 2>&1 | head -10 || true
echo
echo "Log: tail -f /tmp/spark-gateway.log"
echo
echo "From the Mac, connect with:"
echo "  ws://192.168.1.139:18789"
echo "  Token: read from ${STATE_TARGET}/openclaw.json on this Spark"
