#!/usr/bin/env bash
# Reverse mac/finalize-mac-cutover.sh:
#   - Move the archived state back to ~/.openclaw
#   - Restore the crontab snapshot
#   - Remove the cutover marker
#
# Reads the marker file written by finalize-mac-cutover.sh to know what to revert.

set -euo pipefail

ARCHIVE_MARKER="${HOME}/.openclaw-cutover-marker"
STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"

if [[ ! -f "${ARCHIVE_MARKER}" ]]; then
  echo "No cutover marker at ${ARCHIVE_MARKER}." >&2
  echo "Either the cutover was never finalized, or the marker has been deleted." >&2
  echo "You can still restore manually:" >&2
  echo "  mv <archived-state> ${STATE_DIR}" >&2
  echo "  crontab <crontab-backup>" >&2
  exit 1
fi

# Parse marker
ARCHIVE_DIR="$(grep '^archive_dir=' "${ARCHIVE_MARKER}" | cut -d= -f2-)"
CRON_SNAPSHOT="$(grep '^crontab_snapshot=' "${ARCHIVE_MARKER}" | cut -d= -f2-)"

cat <<EOF
Undo plan:
  Restore state:    ${ARCHIVE_DIR} → ${STATE_DIR}
  Restore crontab:  ${CRON_SNAPSHOT}
EOF

read -rp "Proceed? [y/N] " a
[[ "${a}" =~ ^[yY] ]] || { echo "aborted."; exit 1; }

# Restore state
if [[ -e "${STATE_DIR}" ]]; then
  echo
  echo "→ ${STATE_DIR} already exists — moving aside to ${STATE_DIR}.undo-collision.$(date +%Y%m%d-%H%M%S)"
  mv "${STATE_DIR}" "${STATE_DIR}.undo-collision.$(date +%Y%m%d-%H%M%S)"
fi

if [[ -d "${ARCHIVE_DIR}" ]]; then
  echo "→ moving ${ARCHIVE_DIR} → ${STATE_DIR}"
  mv "${ARCHIVE_DIR}" "${STATE_DIR}"
else
  echo "[warn] archive dir missing: ${ARCHIVE_DIR}" >&2
fi

# Restore crontab
if [[ -f "${CRON_SNAPSHOT}" ]]; then
  echo "→ restoring crontab from ${CRON_SNAPSHOT}"
  crontab "${CRON_SNAPSHOT}"
else
  echo "[warn] crontab snapshot missing: ${CRON_SNAPSHOT}" >&2
fi

rm -f "${ARCHIVE_MARKER}"

echo
echo "Cutover undone. Mac OpenClaw state is back at ${STATE_DIR}."
echo "If you want the Mac gateway running again:"
echo "  ./mac/start-openclaw-on-mac.sh"
