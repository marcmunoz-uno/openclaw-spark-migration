#!/usr/bin/env bash
# Disable the Mac autoskill 5am cron BEFORE migration so it can't fire
# while the openclaw state is in transit and write to a now-stale .openclaw.
#
# Saves what was removed to mac/.cron-backup/<timestamp> so the matching
# restore script can put it back on rollback.

set -euo pipefail

CRON_PATTERN="${CRON_PATTERN:-cron_daily_replay.sh}"
# Default backup OUTSIDE the repo so a stray `git add -A` can't push crontab
# snapshots (which may contain env vars or secrets). Override with BACKUP_DIR=
# if you want to put it elsewhere.
BACKUP_DIR="${BACKUP_DIR:-${HOME}/.openclaw-migration-backup}"
STAMP="$(date +%Y%m%d-%H%M%S)"

mkdir -p "${BACKUP_DIR}"

# Snapshot the entire current crontab (so restore is exact, not pattern-based).
if ! crontab -l > "${BACKUP_DIR}/crontab-${STAMP}.bak" 2>/dev/null; then
  echo "(no existing crontab — nothing to disable)"
  rm -f "${BACKUP_DIR}/crontab-${STAMP}.bak"
  exit 0
fi

# What lines match the pattern?
matches="$(grep -F "${CRON_PATTERN}" "${BACKUP_DIR}/crontab-${STAMP}.bak" || true)"

if [[ -z "${matches}" ]]; then
  echo "no crontab line matches '${CRON_PATTERN}' — nothing to disable."
  echo "(backup of current crontab still saved at ${BACKUP_DIR}/crontab-${STAMP}.bak)"
  exit 0
fi

echo "Disabling these crontab lines:"
echo "${matches}" | sed 's/^/  /'

# Filter out matching lines and reinstall
grep -vF "${CRON_PATTERN}" "${BACKUP_DIR}/crontab-${STAMP}.bak" | crontab -

echo
echo "Done. Verify:"
crontab -l 2>&1 | grep -F "${CRON_PATTERN}" && echo "  WARNING: still present" || echo "  ✓ removed"

echo
echo "Rollback after migration is finished (or aborted):"
echo "  ./mac/restore-mac-autoskill-cron.sh"
echo
echo "Or manually:"
echo "  crontab ${BACKUP_DIR}/crontab-${STAMP}.bak"
