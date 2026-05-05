#!/usr/bin/env bash
set -euo pipefail

# Spark-side OpenClaw lives at a wrapper script that may not be on PATH.
if [[ -n "${OPENCLAW_BIN:-}" ]]; then
  :
elif [[ -x /home/mxrcmunoz/Desktop/bin/openclaw ]]; then
  OPENCLAW_BIN="/home/mxrcmunoz/Desktop/bin/openclaw"
elif command -v openclaw >/dev/null 2>&1; then
  OPENCLAW_BIN="openclaw"
else
  echo "Could not find openclaw on this Spark." >&2
  exit 1
fi

SPARK_HOSTNAME="$(hostname)"

if [[ -n "${OPENCLAW_HOME:-}" ]]; then
  EXPECTED_STATE_DIR="${OPENCLAW_HOME%/}/.openclaw"
else
  EXPECTED_STATE_DIR="$HOME/.openclaw"
fi

EXPECTED_STATE_TARGET="${OPENCLAW_STATE_TARGET:-$EXPECTED_STATE_DIR}"
EXPECTED_WORKSPACE="${OPENCLAW_WORKSPACE_TARGET:-${EXPECTED_STATE_TARGET}/workspace}"

echo "Spark-side OpenClaw verification on ${SPARK_HOSTNAME}"
echo "  OPENCLAW_BIN:        ${OPENCLAW_BIN}"
echo "  OPENCLAW_HOME:       ${OPENCLAW_HOME:-<unset>}"
echo "  expected state dir:  ${EXPECTED_STATE_TARGET}"
echo "  expected workspace:  ${EXPECTED_WORKSPACE}"
echo

echo "Version"
"${OPENCLAW_BIN}" --version
echo

echo "Workspace checks"
test -d "${EXPECTED_WORKSPACE}" && echo "[ok]   workspace exists" || echo "[warn] workspace missing: ${EXPECTED_WORKSPACE}"
test ! -f "${EXPECTED_WORKSPACE%/}/BOOTSTRAP.md" && echo "[ok]   BOOTSTRAP.md absent" || echo "[warn] BOOTSTRAP.md still present"
test -f "${EXPECTED_WORKSPACE%/}/IDENTITY.md" && echo "[ok]   IDENTITY.md exists" || echo "[warn] IDENTITY.md missing"
test -f "${EXPECTED_WORKSPACE%/}/USER.md" && echo "[ok]   USER.md exists" || echo "[warn] USER.md missing"
echo

# NEW: check for residual Mac paths in restored configs (rewrite step missed something?)
echo "Mac-path leak check"
leaks=$(find "${EXPECTED_STATE_TARGET}" -type f -name "*.json" -exec grep -l "/Users/marcmunoz" {} \; 2>/dev/null | head -5)
if [[ -z "${leaks}" ]]; then
  echo "[ok]   no JSON files in state still reference /Users/marcmunoz"
else
  echo "[warn] still found Mac paths in:"
  printf '%s\n' "${leaks}" | sed 's/^/         /'
  echo "         Re-run: bash spark/rewrite-mac-paths.sh"
fi

# NEW: surface the broken-paths report if it exists
report=$(find "${EXPECTED_STATE_TARGET}" -maxdepth 1 -name "broken-paths-report-*.txt" 2>/dev/null | sort | tail -1)
if [[ -n "${report}" ]]; then
  broken_count=$(grep -c "^/home/mxrcmunoz" "${report}" || echo "0")
  if [[ "${broken_count}" -gt 0 ]]; then
    echo "[warn] ${broken_count} workload paths referenced by configs do not exist on this Spark"
    echo "         see: ${report}"
  else
    echo "[ok]   broken-paths report shows zero missing workloads"
  fi
else
  echo "[warn] no broken-paths-report-*.txt found — did you run rewrite-mac-paths.sh?"
fi
echo

echo "Doctor"
"${OPENCLAW_BIN}" doctor || true
echo

echo "Status"
"${OPENCLAW_BIN}" status --all || true
echo

echo "Gateway status"
"${OPENCLAW_BIN}" gateway status || true
echo

cat <<EOF
Verification finished.

If the Spark gateway is healthy:
  - on the Mac, point the openclaw client at this Spark via Remote over SSH:
      ssh -N -L 18789:127.0.0.1:18789 ${USER:-mxrcmunoz}@${SPARK_HOSTNAME}
  - or use the gateway LAN launcher on the Spark:
      /home/mxrcmunoz/Desktop/bin/ocgw-lan
  - and connect from the Mac to ws://192.168.1.139:18789

If the broken-paths report was non-empty, those workloads still need migrating
before their cron jobs will succeed. See ${EXPECTED_STATE_TARGET}/broken-paths-report-*.txt.
EOF
