#!/usr/bin/env bash
# Unload the macOS launchd jobs that auto-restart OpenClaw and its supporting
# services on boot/login. Without this, the Mac would auto-restart these the
# moment you reboot, defeating the cutover.
#
# Snapshots which plists were loaded so the matching restore script can put
# them back exactly.
#
# These are USER LaunchAgents (not system LaunchDaemons) so no sudo needed.

set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-${HOME}/.openclaw-migration-backup}"
mkdir -p "${BACKUP_DIR}"
STAMP="$(date +%Y%m%d-%H%M%S)"
LOG="${BACKUP_DIR}/launchd-disabled-${STAMP}.txt"

# Plists to unload. Match by exact basename — never touch Google/system plists.
LAUNCHD_TARGETS=(
  "ai.openclaw.gateway"
  "ai.hermes.gateway"
  "com.agent-memory-server"
  "com.agent-memory-watcher"
  "com.godmode-api"
  "com.marcmunoz.ngrok-mcp"
)

LAUNCH_DIR="${HOME}/Library/LaunchAgents"

echo "Unloading openclaw-related launchd jobs"
echo "Snapshot: ${LOG}"
echo

unloaded=0
missing=0
echo "# launchd jobs unloaded ${STAMP}" > "${LOG}"
for label in "${LAUNCHD_TARGETS[@]}"; do
  plist="${LAUNCH_DIR}/${label}.plist"
  if [[ ! -f "${plist}" ]]; then
    echo "  [skip] ${label}: plist missing"
    missing=$((missing+1))
    continue
  fi
  # Only record if it was actually loaded — list -l returns 0 if loaded
  if launchctl list "${label}" >/dev/null 2>&1; then
    echo "  [unload] ${label}"
    launchctl unload "${plist}" 2>&1 | sed 's/^/    /' || true
    echo "${plist}" >> "${LOG}"
    unloaded=$((unloaded+1))
  else
    echo "  [already-unloaded] ${label}"
  fi
done

cat <<EOF

Done. unloaded=${unloaded} missing=${missing}

Snapshot at ${LOG} lists every plist that was actually unloaded.
Re-enable them all with:
  ./mac/restore-mac-launchd-jobs.sh
EOF
