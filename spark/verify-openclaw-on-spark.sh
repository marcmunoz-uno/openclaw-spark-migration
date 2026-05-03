#!/usr/bin/env bash
set -euo pipefail

OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"
SPARK_HOSTNAME="$(hostname)"

if [[ -n "${OPENCLAW_HOME:-}" ]]; then
  EXPECTED_STATE_DIR="${OPENCLAW_HOME%/}/.openclaw"
else
  EXPECTED_STATE_DIR="$HOME/.openclaw"
fi

EXPECTED_STATE_TARGET="${OPENCLAW_STATE_TARGET:-$EXPECTED_STATE_DIR}"
EXPECTED_WORKSPACE="${OPENCLAW_WORKSPACE_TARGET:-${EXPECTED_STATE_TARGET}/workspace}"

echo "Spark-side OpenClaw verification on ${SPARK_HOSTNAME}"
echo "  OPENCLAW_HOME:       ${OPENCLAW_HOME:-<unset>}"
echo "  expected state dir:  ${EXPECTED_STATE_TARGET}"
echo "  expected workspace:  ${EXPECTED_WORKSPACE}"
echo

echo "Version"
"${OPENCLAW_BIN}" --version
echo

echo "Workspace checks"
test -d "${EXPECTED_WORKSPACE}" && echo "[ok] workspace exists" || echo "[warn] workspace missing: ${EXPECTED_WORKSPACE}"
test ! -f "${EXPECTED_WORKSPACE%/}/BOOTSTRAP.md" && echo "[ok] BOOTSTRAP.md absent" || echo "[warn] BOOTSTRAP.md still present"
test -f "${EXPECTED_WORKSPACE%/}/IDENTITY.md" && echo "[ok] IDENTITY.md exists" || echo "[warn] IDENTITY.md missing"
test -f "${EXPECTED_WORKSPACE%/}/USER.md" && echo "[ok] USER.md exists" || echo "[warn] USER.md missing"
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

If the Spark gateway is healthy, repoint the macOS app to this host using Remote over SSH.
Suggested tunnel shape from the Mac:
  ssh -N -L 18789:127.0.0.1:18789 <spark-user>@<spark-host>

In the macOS app, use:
  Mode: Remote over SSH
  SSH target: <spark-user>@<spark-host>
EOF
