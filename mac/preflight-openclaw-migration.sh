#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
WORKSPACE_DIR="${OPENCLAW_WORKSPACE_DIR:-$STATE_DIR/workspace}"
SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"

failures=0

check() {
  local description="$1"
  shift
  if "$@"; then
    echo "[ok] ${description}"
  else
    echo "[fail] ${description}"
    failures=$((failures + 1))
  fi
}

echo "Mac-side migration preflight"
echo "  state: ${STATE_DIR}"
echo "  workspace: ${WORKSPACE_DIR}"
echo "  spark ssh target: ${SPARK_USER}@${SPARK_HOST}"
echo

check "OpenClaw CLI is available" command -v "${OPENCLAW_BIN}" >/dev/null 2>&1
check "OpenClaw state directory exists" test -d "${STATE_DIR}"
check "OpenClaw workspace exists" test -d "${WORKSPACE_DIR}"
check "SSH to Spark works in batch mode" ssh -o BatchMode=yes -o ConnectTimeout=5 "${SPARK_USER}@${SPARK_HOST}" true

if [[ ${failures} -ne 0 ]]; then
  echo
  echo "Preflight failed with ${failures} issue(s). Fix those before migration." >&2
  exit 1
fi

echo
echo "Preflight passed."
echo "Recommended next steps:"
echo "  ./mac/stop-openclaw-on-mac.sh"
echo "  ./mac/create-openclaw-transfer-bundle.sh"
