#!/usr/bin/env bash
# Migrate the workload repos that the OpenClaw cron jobs reference but live
# OUTSIDE the .openclaw bundle. This is the "second migration" that completes
# the picture started by create-openclaw-transfer-bundle.sh.
#
# Inputs:
#   - Mac jobs.json (auto-discovered at $OPENCLAW_STATE_DIR/cron/jobs.json)
#   - SSH access to the Spark
#
# What it does:
#   1. Scan jobs.json for unique top-level /Users/marcmunoz/<dir>/ references
#      that are NOT inside .openclaw (those are already in the bundle).
#   2. For each Mac dir found, decide migration mechanism:
#        - If <dir>/.git/config has a github.com remote → recommend `gh repo clone`
#          on the Spark (cleaner than rsyncing .git).
#        - Else → rsync from Mac to Spark with sensible excludes.
#   3. Print a per-dir plan and ASK before doing each one (--yes to skip prompts).
#   4. Verify each landed on Spark, with file counts.
#
# This script does NOT modify the Mac side. Re-runnable; rsync is idempotent.

set -euo pipefail

STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
JOBS_JSON="${JOBS_JSON:-${STATE_DIR}/cron/jobs.json}"
SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
MAC_HOME_PREFIX="${MAC_HOME_PREFIX:-/Users/marcmunoz}"
SPARK_HOME_PREFIX="${SPARK_HOME_PREFIX:-/home/mxrcmunoz}"
ASSUME_YES="${ASSUME_YES:-no}"
DRY_RUN="${DRY_RUN:-no}"

# What to skip when rsyncing — keep big build/cache/log/local-state dirs out
RSYNC_EXCLUDES=(
  "--exclude=.git"
  "--exclude=.venv"
  "--exclude=venv"
  "--exclude=__pycache__"
  "--exclude=node_modules"
  "--exclude=.next"
  "--exclude=dist"
  "--exclude=build"
  "--exclude=*.log"        # log files balloon repos and don't need migrating
  "--exclude=chroma_db"    # local PersistentClient data — re-ingested via deploy-agent-memory-server.sh
  "--exclude=.DS_Store"
  "--exclude=*.pyc"
  "--exclude=99-data"
  "--exclude=runs"
)

usage() {
  cat <<EOF
Usage: $0 [--yes] [--dry-run] [--only <dir>]

  --yes       skip per-dir confirmation prompts
  --dry-run   show plan without rsyncing or cloning
  --only DIR  process only this single Mac path (e.g. /Users/marcmunoz/n8n-workflows)
EOF
  exit 1
}

ONLY=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) ASSUME_YES=yes; shift ;;
    --dry-run) DRY_RUN=yes; shift ;;
    --only) ONLY="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "unknown arg: $1"; usage ;;
  esac
done

[[ -f "${JOBS_JSON}" ]] || { echo "no jobs.json at ${JOBS_JSON}" >&2; exit 1; }

# Extract every unique top-level Mac dir referenced from jobs.json,
# excluding things already inside the .openclaw bundle.
#
# Use a temp file rather than process substitution + heredoc — that combo
# trips up macOS's default bash 3.2 with "ambiguous redirect" errors.
TMPFILE="$(mktemp -t openclaw-migration.XXXXXX)"
trap 'rm -f "${TMPFILE}"' EXIT

python3 - "${JOBS_JSON}" "${MAC_HOME_PREFIX}" > "${TMPFILE}" <<'PY'
import json, re, sys
jobs_path, mac_home = sys.argv[1:3]
text = open(jobs_path).read()
pat = re.compile(rf"{re.escape(mac_home)}/([A-Za-z0-9_.\\-]+)")
seen = set()
for m in pat.finditer(text):
    top = m.group(1)
    if top.startswith(".openclaw"):  # already in the migration bundle
        continue
    if top in {"Library", "Applications", ".cache", ".local", ".config"}:  # macOS internals
        continue
    full = f"{mac_home}/{top}"
    if full in seen:
        continue
    seen.add(full)
    print(full)
PY

TOP_DIRS=()
while IFS= read -r line; do
  [[ -n "${line}" ]] && TOP_DIRS+=("${line}")
done < "${TMPFILE}"

if [[ -n "${ONLY}" ]]; then
  TOP_DIRS=("${ONLY}")
fi

if [[ ${#TOP_DIRS[@]} -eq 0 ]]; then
  echo "No external workloads referenced by jobs.json. Nothing to migrate."
  exit 0
fi

echo "Workloads to migrate (Mac → Spark):"
echo
for mac_dir in "${TOP_DIRS[@]}"; do
  if [[ ! -e "${mac_dir}" ]]; then
    echo "  [skip] ${mac_dir} — referenced but does NOT exist on the Mac"
    continue
  fi
  spark_dir="${mac_dir/#${MAC_HOME_PREFIX}/${SPARK_HOME_PREFIX}}"
  remote=""
  if [[ -f "${mac_dir}/.git/config" ]]; then
    remote=$(git -C "${mac_dir}" remote get-url origin 2>/dev/null || true)
  fi
  size=$(du -sh "${mac_dir}" 2>/dev/null | awk '{print $1}')
  if [[ -n "${remote}" && "${remote}" =~ github\.com ]]; then
    method="gh repo clone (${remote##*/})"
  else
    method="rsync (${size})"
  fi
  printf "  %-55s → %-50s   [%s]\n" "${mac_dir}" "${spark_dir}" "${method}"
done

echo
[[ "${DRY_RUN}" == "yes" ]] && { echo "(dry-run — exiting)"; exit 0; }

confirm() {
  local prompt="$1"
  [[ "${ASSUME_YES}" == "yes" ]] && return 0
  read -rp "${prompt} [y/N] " a
  [[ "${a}" =~ ^[yY] ]]
}

ssh_run() {
  ssh -o BatchMode=yes "${SPARK_USER}@${SPARK_HOST}" "$@"
}

migrate_via_git() {
  local mac_dir="$1" spark_dir="$2" remote="$3"
  echo "  → cloning ${remote} into ${spark_dir} on Spark"
  ssh_run "
    if [ -d '${spark_dir}/.git' ]; then
      cd '${spark_dir}' && git remote get-url origin
      echo '  (already a clone — pulling instead)'
      cd '${spark_dir}' && git pull --ff-only 2>&1 | tail -3
    else
      mkdir -p \$(dirname '${spark_dir}')
      git clone '${remote}' '${spark_dir}'
    fi
  "
}

migrate_via_rsync() {
  local mac_dir="$1" spark_dir="$2"
  echo "  → rsync ${mac_dir} → ${SPARK_USER}@${SPARK_HOST}:${spark_dir}"
  ssh_run "mkdir -p \$(dirname '${spark_dir}')"
  # --no-owner --no-group: Mac uid 501 → would land as wrong owner on Spark.
  # rsync uses the SSH login user (mxrcmunoz, uid 1000) by default, which is correct.
  # -a = archive but we override owner/group preservation.
  rsync -rlptDz --info=stats1 --no-owner --no-group "${RSYNC_EXCLUDES[@]}" \
    "${mac_dir}/" "${SPARK_USER}@${SPARK_HOST}:${spark_dir}/"
}

migrated=0
skipped=0
failed=0

for mac_dir in "${TOP_DIRS[@]}"; do
  echo
  echo "=== ${mac_dir} ==="
  [[ -e "${mac_dir}" ]] || { echo "  Mac dir missing — skipping."; skipped=$((skipped+1)); continue; }
  spark_dir="${mac_dir/#${MAC_HOME_PREFIX}/${SPARK_HOME_PREFIX}}"

  remote=""
  if [[ -f "${mac_dir}/.git/config" ]]; then
    remote=$(git -C "${mac_dir}" remote get-url origin 2>/dev/null || true)
  fi

  if confirm "Migrate ${mac_dir}?"; then
    if [[ -n "${remote}" && "${remote}" =~ github\.com ]]; then
      if migrate_via_git "${mac_dir}" "${spark_dir}" "${remote}"; then
        migrated=$((migrated+1))
      else
        echo "  ✗ git migration failed (deploy key missing for this repo on Spark?)"
        if confirm "Fall back to rsync?"; then
          migrate_via_rsync "${mac_dir}" "${spark_dir}" && migrated=$((migrated+1)) || failed=$((failed+1))
        else
          failed=$((failed+1))
        fi
      fi
    else
      migrate_via_rsync "${mac_dir}" "${spark_dir}" && migrated=$((migrated+1)) || failed=$((failed+1))
    fi

    # Verify
    count=$(ssh_run "find '${spark_dir}' -type f 2>/dev/null | wc -l" || echo 0)
    echo "  ✓ Spark now has ${count} files in ${spark_dir}"
  else
    echo "  (skipped)"
    skipped=$((skipped+1))
  fi
done

echo
echo "Done. migrated=${migrated} skipped=${skipped} failed=${failed}"
echo
if [[ ${failed} -gt 0 ]]; then
  echo "Some migrations failed. Re-run with --only <dir> after fixing the cause." >&2
  exit 1
fi
echo "Next step on Spark: re-run path verification — broken-paths report should now be empty (or much shorter):"
echo "  ssh ${SPARK_USER}@${SPARK_HOST}"
echo "  bash ~/openclaw-migration/rewrite-mac-paths.sh   # regenerates the report"
