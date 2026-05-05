#!/usr/bin/env bash
# Stop OpenClaw on the Mac thoroughly enough that bundling captures a quiesced
# state. Kills not just the gateway but any openclaw-spawned process that
# might still hold SQLite locks or be mid-write.

set -euo pipefail

OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"
QUIESCE_SECS="${QUIESCE_SECS:-5}"

echo "1. Asking gateway to stop"
if "${OPENCLAW_BIN}" gateway stop 2>&1; then
  echo "   gateway stop returned ok"
else
  echo "   (gateway stop returned non-zero — it may already have been down)"
fi

echo
echo "2. Looking for stragglers (openclaw, openclaw-tui, anything spawned by openclaw)"
# while-read instead of mapfile (mapfile is bash 4+; macOS ships bash 3.2)
pids=()
while IFS= read -r p; do
  [[ -n "${p}" ]] && pids+=("${p}")
done < <(pgrep -f "openclaw" 2>/dev/null | grep -v "$$" || true)

if [[ ${#pids[@]} -eq 0 ]]; then
  echo "   none found"
else
  echo "   found ${#pids[@]} process(es): ${pids[*]}"
  echo "   sending SIGTERM"
  kill -TERM "${pids[@]}" 2>/dev/null || true
  sleep 2
  # Anything still alive after SIGTERM gets SIGKILL
  for pid in "${pids[@]}"; do
    if kill -0 "${pid}" 2>/dev/null; then
      echo "   pid ${pid} still alive — SIGKILL"
      kill -KILL "${pid}" 2>/dev/null || true
    fi
  done
fi

echo
echo "3. Quiesce ${QUIESCE_SECS}s for SQLite fsync, log flush, etc."
sleep "${QUIESCE_SECS}"

echo
echo "4. Final check — anything still running?"
if pgrep -f "openclaw" | grep -v "$$" >/dev/null 2>&1; then
  echo "   WARNING: openclaw processes still alive:"
  pgrep -af "openclaw" | grep -v "$$" || true
  echo "   bundling will proceed but state may be inconsistent." >&2
else
  echo "   ✓ clean — safe to bundle"
fi
