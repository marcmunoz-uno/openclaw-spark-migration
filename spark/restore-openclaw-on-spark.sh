#!/usr/bin/env bash
set -euo pipefail

RESTORE_ROOT="${1:-$PWD}"

# Spark-side OpenClaw lives at a wrapper script that may not be on PATH.
# Try common locations in order: explicit override → Desktop wrapper → PATH lookup.
if [[ -n "${OPENCLAW_BIN:-}" ]]; then
  : # honor caller's override
elif [[ -x /home/mxrcmunoz/Desktop/bin/openclaw ]]; then
  OPENCLAW_BIN="/home/mxrcmunoz/Desktop/bin/openclaw"
elif command -v openclaw >/dev/null 2>&1; then
  OPENCLAW_BIN="openclaw"
else
  echo "Could not find openclaw on this Spark." >&2
  echo "Tried: \$OPENCLAW_BIN, /home/mxrcmunoz/Desktop/bin/openclaw, and \$PATH." >&2
  echo "Set OPENCLAW_BIN=/path/to/openclaw and rerun." >&2
  exit 1
fi

if [[ -n "${OPENCLAW_HOME:-}" ]]; then
  DEFAULT_STATE_TARGET="${OPENCLAW_HOME%/}/.openclaw"
else
  DEFAULT_STATE_TARGET="$HOME/.openclaw"
fi

STATE_TARGET="${OPENCLAW_STATE_TARGET:-$DEFAULT_STATE_TARGET}"
WORKSPACE_TARGET="${OPENCLAW_WORKSPACE_TARGET:-$STATE_TARGET/workspace}"

STATE_SOURCE="${RESTORE_ROOT}/state"
WORKSPACE_SOURCE="${RESTORE_ROOT}/workspace"

if [[ ! -d "${STATE_SOURCE}" ]]; then
  echo "Missing state directory in restore bundle: ${STATE_SOURCE}" >&2
  exit 1
fi

cat <<EOF
Restore plan:
  OPENCLAW_BIN:     ${OPENCLAW_BIN}
  OPENCLAW_HOME:    ${OPENCLAW_HOME:-<unset>}
  state target:     ${STATE_TARGET}
  workspace target: ${WORKSPACE_TARGET}
  restore source:   ${RESTORE_ROOT}
EOF

# NEW: stop any running gateway BEFORE we clobber its state.
echo
echo "Stopping any running Spark openclaw gateway (best effort)..."
"${OPENCLAW_BIN}" gateway stop 2>/dev/null || true
# Belt-and-suspenders: kill any straggler openclaw processes that own the gateway port
sleep 1
if pgrep -f "openclaw" >/dev/null 2>&1; then
  echo "  (some openclaw processes still alive — leaving them; they'll pick up new state on next gateway start)"
fi

mkdir -p "$(dirname "${STATE_TARGET}")"

if [[ -e "${STATE_TARGET}" ]]; then
  backup="${STATE_TARGET}.pre-migration.$(date +%Y%m%d-%H%M%S)"
  mv "${STATE_TARGET}" "${backup}"
  echo "Backed up existing state to ${backup}"
fi

cp -a "${STATE_SOURCE}" "${STATE_TARGET}"

if [[ -d "${WORKSPACE_SOURCE}" && "${WORKSPACE_SOURCE}" != "${STATE_SOURCE}/workspace" ]]; then
  mkdir -p "$(dirname "${WORKSPACE_TARGET}")"
  if [[ -e "${WORKSPACE_TARGET}" ]]; then
    workspace_backup="${WORKSPACE_TARGET}.pre-migration.$(date +%Y%m%d-%H%M%S)"
    mv "${WORKSPACE_TARGET}" "${workspace_backup}"
    echo "Backed up existing workspace to ${workspace_backup}"
  fi
  cp -a "${WORKSPACE_SOURCE}" "${WORKSPACE_TARGET}"
fi

if [[ -f "${WORKSPACE_TARGET%/}/BOOTSTRAP.md" ]]; then
  echo "Removing inherited BOOTSTRAP.md from restored workspace"
  rm -f "${WORKSPACE_TARGET%/}/BOOTSTRAP.md"
fi

echo
echo "Running OpenClaw doctor"
"${OPENCLAW_BIN}" doctor || true

cat <<EOF

Restore complete. Next steps (REQUIRED before starting the gateway):

  1. Rewrite Mac paths inside the restored config — without this, every cron
     job that references /Users/marcmunoz/... will fail on the Spark.

       bash ${RESTORE_ROOT%/}/../rewrite-mac-paths.sh
         (pass STATE_TARGET=${STATE_TARGET} if it's not the default)

  2. Review broken-paths-report-*.txt inside ${STATE_TARGET}/. Any path it lists
     points to a workload that exists ONLY on the Mac. Migrate those workloads
     before the matching cron jobs will succeed.

  3. ${OPENCLAW_BIN} status
  4. ${OPENCLAW_BIN} gateway status
  5. ${OPENCLAW_BIN} gateway     # or the LAN launcher: /home/mxrcmunoz/Desktop/bin/ocgw-lan

After the Spark gateway is healthy, point the macOS app at it via Remote over SSH.
EOF
