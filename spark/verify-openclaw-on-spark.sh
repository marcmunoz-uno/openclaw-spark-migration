#!/usr/bin/env bash
set -euo pipefail

OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"
SPARK_HOSTNAME="$(hostname)"

echo "Spark-side OpenClaw verification on ${SPARK_HOSTNAME}"
echo

echo "Version"
"${OPENCLAW_BIN}" --version
echo

echo "Doctor"
"${OPENCLAW_BIN}" doctor || true
echo

echo "Status"
"${OPENCLAW_BIN}" status || true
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
