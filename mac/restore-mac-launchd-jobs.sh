#!/usr/bin/env bash
# Reverse mac/disable-mac-launchd-jobs.sh: re-load every plist listed in the
# most recent snapshot.

set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-${HOME}/.openclaw-migration-backup}"

if [[ ! -d "${BACKUP_DIR}" ]]; then
  echo "no backup dir at ${BACKUP_DIR} — nothing to restore." >&2
  exit 1
fi

latest="$(ls -1 "${BACKUP_DIR}"/launchd-disabled-*.txt 2>/dev/null | sort | tail -n 1 || true)"
if [[ -z "${latest}" ]]; then
  echo "no launchd-disabled-*.txt snapshots in ${BACKUP_DIR}." >&2
  exit 1
fi

echo "Restoring from ${latest}"
echo
loaded=0
missing=0
while IFS= read -r plist; do
  [[ -z "${plist}" || "${plist}" =~ ^# ]] && continue
  if [[ ! -f "${plist}" ]]; then
    echo "  [skip] ${plist}: file no longer exists"
    missing=$((missing+1))
    continue
  fi
  echo "  [load] $(basename "${plist}")"
  launchctl load "${plist}" 2>&1 | sed 's/^/    /' || true
  loaded=$((loaded+1))
done < "${latest}"

echo
echo "Done. loaded=${loaded} missing=${missing}"
