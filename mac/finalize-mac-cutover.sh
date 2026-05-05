#!/usr/bin/env bash
# Permanent cutover: Spark becomes authoritative, Mac becomes thin client only.
#
# Three reversible actions:
#   1. Stop and disable any Mac-side OpenClaw gateway
#   2. Move ~/.openclaw → ~/.openclaw.archived.<ts>  (NOT deleted)
#   3. Remove cron lines that target the now-archived Mac state
#
# Reversal: ./mac/undo-mac-cutover.sh

set -euo pipefail

STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"
ARCHIVE_DIR="${STATE_DIR}.archived.$(date +%Y%m%d-%H%M%S)"
# Default backup OUTSIDE the repo so a stray `git add -A` can't push crontab
# snapshots (which may contain env vars or secrets).
BACKUP_DIR="${BACKUP_DIR:-${HOME}/.openclaw-migration-backup}"
ASSUME_YES="${ASSUME_YES:-no}"
ARCHIVE_MARKER="${HOME}/.openclaw-cutover-marker"

CRON_PATTERNS_TO_REMOVE=(
  "cron_daily_replay.sh"
  "openclaw cron"
  "${HOME}/.openclaw"
  "$HOME/.openclaw"
)

[[ "${1:-}" == "--yes" ]] && ASSUME_YES=yes

confirm() {
  [[ "${ASSUME_YES}" == "yes" ]] && return 0
  read -rp "$1 [y/N] " a
  [[ "${a}" =~ ^[yY] ]]
}

cat <<EOF
Permanent Mac → Spark cutover plan:

  1. Stop the Mac gateway (best-effort).
  2. Archive ${STATE_DIR} → ${ARCHIVE_DIR}
     (NOT deleted — restorable via undo-mac-cutover.sh)
  3. Snapshot crontab and remove any lines matching:
       $(printf '       %s\n' "${CRON_PATTERNS_TO_REMOVE[@]}")

After this:
  - The Mac no longer runs OpenClaw locally.
  - Any client app on the Mac must connect remotely to ws://192.168.1.139:18789.
  - To revert: ./mac/undo-mac-cutover.sh

EOF
confirm "Proceed?" || { echo "aborted."; exit 1; }

# 1. Stop gateway (best-effort)
echo
echo "→ stopping Mac OpenClaw gateway"
"${OPENCLAW_BIN}" gateway stop 2>/dev/null || echo "  (no running gateway, or stop returned non-zero — continuing)"

# 2. Archive state
if [[ -d "${STATE_DIR}" ]]; then
  echo
  echo "→ archiving ${STATE_DIR} → ${ARCHIVE_DIR}"
  mv "${STATE_DIR}" "${ARCHIVE_DIR}"
else
  echo
  echo "→ ${STATE_DIR} does not exist; nothing to archive"
fi

# 3. Crontab snapshot + filter
mkdir -p "${BACKUP_DIR}"
STAMP="$(date +%Y%m%d-%H%M%S)"
SNAPSHOT="${BACKUP_DIR}/crontab-finalize-${STAMP}.bak"
if crontab -l > "${SNAPSHOT}" 2>/dev/null; then
  filter_cmd="cat ${SNAPSHOT}"
  for pat in "${CRON_PATTERNS_TO_REMOVE[@]}"; do
    filter_cmd="${filter_cmd} | grep -vF '${pat}'"
  done
  echo
  echo "→ removing matching crontab lines (snapshot: ${SNAPSHOT})"
  eval "${filter_cmd}" | crontab -
  diff "${SNAPSHOT}" <(crontab -l 2>/dev/null || true) | head -20 || true
else
  echo
  echo "→ no existing crontab to filter"
fi

# Marker so undo can find what to revert
cat > "${ARCHIVE_MARKER}" <<EOF
archive_dir=${ARCHIVE_DIR}
crontab_snapshot=${SNAPSHOT}
finalized_at=$(date -Iseconds)
EOF

cat <<EOF

Cutover complete.

  Archived state:  ${ARCHIVE_DIR}
  Crontab backup:  ${SNAPSHOT}
  Marker file:     ${ARCHIVE_MARKER}

The Mac is now a remote client of the Spark. To use OpenClaw from this Mac,
connect to the Spark gateway:
  ws://192.168.1.139:18789

To revert this cutover:
  ./mac/undo-mac-cutover.sh
EOF
