#!/usr/bin/env bash
set -euo pipefail

OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"

echo "Stopping OpenClaw gateway on this Mac"
if "${OPENCLAW_BIN}" gateway stop; then
  echo "Gateway stop command completed."
else
  echo "Gateway stop returned non-zero. Check your local OpenClaw service state." >&2
  exit 1
fi

echo "Current status:"
"${OPENCLAW_BIN}" gateway status || true
