#!/usr/bin/env bash
# Migrate the hermes service from Mac → Spark.
#
# Hermes is a separate gateway at /Users/marcmunoz/.hermes/ that OpenClaw's
# mcporter references via http://127.0.0.1:8642/v1. It has its own launchd
# (ai.hermes.gateway.plist) on the Mac. After migration, the Spark needs:
#   - the .hermes/ source rsynced (excluding venv/logs)
#   - a fresh venv with uv
#   - a systemd --user service to run it (created by spark/setup-mcp-server-services.sh)

set -euo pipefail

SRC="${SRC:-${HOME}/.hermes}"
SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
DST="${DST:-/home/mxrcmunoz/.hermes}"

[[ -d "${SRC}" ]] || { echo "Hermes source missing at ${SRC}." >&2; exit 1; }

EXCLUDES=(
  "--exclude=.git"
  "--exclude=.venv"
  "--exclude=venv"
  "--exclude=__pycache__"
  "--exclude=*.pyc"
  "--exclude=logs"
  "--exclude=*.log"
)

echo "Hermes migration plan:"
echo "  src: ${SRC}    ($(du -sh "${SRC}" 2>/dev/null | awk '{print $1}'))"
echo "  dst: ${SPARK_USER}@${SPARK_HOST}:${DST}"
echo "  excludes: venv/, logs, __pycache__"
echo

read -rp "Proceed? [y/N] " a
[[ "${a}" =~ ^[yY] ]] || { echo "aborted."; exit 1; }

ssh "${SPARK_USER}@${SPARK_HOST}" "mkdir -p '${DST}'"

rsync -rlptDz --info=stats1 --no-owner --no-group "${EXCLUDES[@]}" \
  "${SRC}/" "${SPARK_USER}@${SPARK_HOST}:${DST}/"

echo
echo "✓ hermes copied. File count on Spark:"
ssh "${SPARK_USER}@${SPARK_HOST}" "find '${DST}' -type f | wc -l"

cat <<EOF

Next:
  - Recreate the venv on Spark and install requirements (handled by
    spark/post-migration-fixups.sh if it runs against ${DST}, or do manually:)

      ssh ${SPARK_USER}@${SPARK_HOST}
      cd ${DST}
      uv venv --python 3.12
      uv pip install -r requirements.txt   # or: uv pip install -e .

  - Then create the systemd --user service via:
      bash spark/setup-mcp-server-services.sh

  - Verify the http://127.0.0.1:8642/v1 endpoint comes up.
EOF
