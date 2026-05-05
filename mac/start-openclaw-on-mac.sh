#!/usr/bin/env bash
set -euo pipefail

OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"

echo "Starting OpenClaw gateway on this Mac"
"${OPENCLAW_BIN}" gateway start || "${OPENCLAW_BIN}" gateway
