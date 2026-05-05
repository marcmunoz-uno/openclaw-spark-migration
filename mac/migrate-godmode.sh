#!/usr/bin/env bash
# Migrate the godmode service from Mac → Spark.
#
# Godmode is a separate API service at /Users/marcmunoz/godmode/. The MCP
# server SCRIPT lives in n8n-workflows (which is migrated by
# migrate-workloads-to-spark.sh), but the SERVICE host runs from ~/godmode/
# and has its own launchd (com.godmode-api.plist).

set -euo pipefail

SRC="${SRC:-${HOME}/godmode}"
SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
DST="${DST:-/home/mxrcmunoz/godmode}"

[[ -d "${SRC}" ]] || { echo "Godmode source missing at ${SRC}." >&2; exit 1; }

EXCLUDES=(
  "--exclude=.git"
  "--exclude=.venv"
  "--exclude=venv"
  "--exclude=__pycache__"
  "--exclude=*.pyc"
  "--exclude=logs"
  "--exclude=*.log"
  "--exclude=node_modules"
)

echo "Godmode migration plan:"
echo "  src: ${SRC}    ($(du -sh "${SRC}" 2>/dev/null | awk '{print $1}'))"
echo "  dst: ${SPARK_USER}@${SPARK_HOST}:${DST}"
echo "  excludes: venv/, logs, node_modules, __pycache__"
echo

read -rp "Proceed? [y/N] " a
[[ "${a}" =~ ^[yY] ]] || { echo "aborted."; exit 1; }

ssh "${SPARK_USER}@${SPARK_HOST}" "mkdir -p '${DST}'"

rsync -rlptDz --info=stats1 --no-owner --no-group "${EXCLUDES[@]}" \
  "${SRC}/" "${SPARK_USER}@${SPARK_HOST}:${DST}/"

echo
echo "✓ godmode copied. File count on Spark:"
ssh "${SPARK_USER}@${SPARK_HOST}" "find '${DST}' -type f | wc -l"

cat <<EOF

Next:
  - Recreate venv on Spark + install dependencies:
      ssh ${SPARK_USER}@${SPARK_HOST}
      cd ${DST}
      uv venv --python 3.12 && uv pip install -e . || uv pip install -r requirements.txt

  - Create the systemd --user service:
      bash spark/setup-mcp-server-services.sh

  - Verify the API endpoint godmode binds.
EOF
