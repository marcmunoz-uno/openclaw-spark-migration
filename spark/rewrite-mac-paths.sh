#!/usr/bin/env bash
# Rewrite hardcoded macOS paths in the restored OpenClaw state so jobs/configs
# resolve on the Spark.
#
# Two substitutions, in this order (specific → general):
#   /Users/marcmunoz/.openclaw                  → ${OPENCLAW_STATE_TARGET}
#   /Users/marcmunoz/                           → /home/mxrcmunoz/
#
# Generates a "broken-paths-report.txt" next to the state dir listing every
# path referenced by a JSON config that does NOT exist on the Spark, so you
# know what workloads still need to be migrated separately.
#
# Conservative behaviour: ONLY rewrites JSON files (jobs.json, agents/*.json,
# flows/*.json, etc.) — does not touch logs, markdown, or python source.
# If you want to extend the scope, edit FILE_GLOBS below.

set -euo pipefail

if [[ -n "${OPENCLAW_HOME:-}" ]]; then
  DEFAULT_STATE_TARGET="${OPENCLAW_HOME%/}/.openclaw"
else
  DEFAULT_STATE_TARGET="$HOME/.openclaw"
fi

STATE_TARGET="${1:-${OPENCLAW_STATE_TARGET:-$DEFAULT_STATE_TARGET}}"
MAC_PREFIX_OPENCLAW="${MAC_PREFIX_OPENCLAW:-/Users/marcmunoz/.openclaw}"
MAC_PREFIX_HOME="${MAC_PREFIX_HOME:-/Users/marcmunoz/}"
SPARK_PREFIX_HOME="${SPARK_PREFIX_HOME:-/home/mxrcmunoz/}"

if [[ ! -d "${STATE_TARGET}" ]]; then
  echo "State target not found: ${STATE_TARGET}" >&2
  exit 1
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="${STATE_TARGET}.path-rewrite-backup.${STAMP}"
REPORT="${STATE_TARGET}/broken-paths-report-${STAMP}.txt"

echo "Path rewrite plan:"
echo "  state target:           ${STATE_TARGET}"
echo "  mac openclaw prefix:    ${MAC_PREFIX_OPENCLAW} → ${STATE_TARGET}"
echo "  mac home prefix:        ${MAC_PREFIX_HOME} → ${SPARK_PREFIX_HOME}"
echo "  pre-rewrite backup:     ${BACKUP_DIR}"
echo

# Create a backup of the entire state dir before we touch it
cp -a "${STATE_TARGET}" "${BACKUP_DIR}"
echo "Backed up current state to ${BACKUP_DIR}"

# Find every JSON file that contains a Mac path
FILE_GLOBS=("*.json")
matched_files=()
while IFS= read -r f; do
  matched_files+=("$f")
done < <(find "${STATE_TARGET}" -type f \( -name "*.json" \) -exec grep -l "/Users/marcmunoz" {} \; 2>/dev/null)

if [[ ${#matched_files[@]} -eq 0 ]]; then
  echo "No JSON files contain '/Users/marcmunoz' — nothing to rewrite."
  exit 0
fi

echo "Rewriting ${#matched_files[@]} JSON files with Mac paths..."
for f in "${matched_files[@]}"; do
  # Order matters: rewrite specific (.openclaw) BEFORE general (home)
  python3 - "$f" "${MAC_PREFIX_OPENCLAW}" "${STATE_TARGET}" "${MAC_PREFIX_HOME}" "${SPARK_PREFIX_HOME}" <<'PY'
import json, sys
path, mac_oc, spark_oc, mac_home, spark_home = sys.argv[1:6]
with open(path) as fh:
    text = fh.read()
new = text.replace(mac_oc, spark_oc).replace(mac_home, spark_home)
if new != text:
    with open(path, 'w') as fh:
        fh.write(new)
    print(f"  rewrote: {path}")
PY
done

# Generate broken-paths report — every /home/mxrcmunoz/... reference that
# doesn't exist on the Spark filesystem
echo
echo "Scanning for broken path references..."
{
  echo "# Broken path references in restored OpenClaw state"
  echo "# Generated $(date -Iseconds) by rewrite-mac-paths.sh"
  echo "# These paths are referenced by configs/jobs but don't exist on this Spark."
  echo "# You'll need to migrate the workloads they point to before those jobs can run."
  echo
  python3 - "${STATE_TARGET}" <<'PY'
import json, os, re, sys, pathlib
root = sys.argv[1]
seen_broken = set()
for p in pathlib.Path(root).rglob("*.json"):
    try:
        text = p.read_text(errors="replace")
    except Exception:
        continue
    # crude path extraction: anything looking like /home/mxrcmunoz/...
    for m in re.finditer(r"/home/mxrcmunoz/[A-Za-z0-9_./\\-]+", text):
        path = m.group(0).rstrip("/.,);")
        if path in seen_broken or os.path.exists(path):
            continue
        seen_broken.add(path)
        print(f"{path}\n  referenced in {p.relative_to(root)}\n")
PY
} > "${REPORT}"

if [[ -s "${REPORT}" ]]; then
  broken_count=$(grep -c "^/home/mxrcmunoz" "${REPORT}" || true)
  echo
  echo "Wrote broken-paths report: ${REPORT}"
  echo "  ${broken_count} unique paths reference filesystem locations that do NOT exist on this Spark."
  echo "  Review the report and migrate those workloads before re-enabling the matching jobs."
else
  echo
  echo "✓ No broken /home/mxrcmunoz/* references — every referenced path exists on the Spark."
fi

echo
echo "Done. To revert: rm -rf ${STATE_TARGET} && mv ${BACKUP_DIR} ${STATE_TARGET}"
