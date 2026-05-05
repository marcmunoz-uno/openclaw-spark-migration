#!/usr/bin/env bash
# Restore the Mac crontab from the most recent disable-mac-autoskill-cron.sh backup.

set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.cron-backup}"

if [[ ! -d "${BACKUP_DIR}" ]]; then
  echo "no backup dir at ${BACKUP_DIR} — nothing to restore." >&2
  exit 1
fi

latest="$(ls -1 "${BACKUP_DIR}"/crontab-*.bak 2>/dev/null | sort | tail -n 1 || true)"

if [[ -z "${latest}" ]]; then
  echo "no crontab-*.bak files in ${BACKUP_DIR} — nothing to restore." >&2
  exit 1
fi

echo "Restoring crontab from ${latest}"
crontab "${latest}"

echo
echo "Now installed:"
crontab -l 2>&1 | head
