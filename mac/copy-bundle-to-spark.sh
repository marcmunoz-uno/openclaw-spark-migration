#!/usr/bin/env bash
set -euo pipefail

SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
REMOTE_DIR="${REMOTE_DIR:-$HOME/openclaw-migration}"
OPENCLAW_BUNDLE="${OPENCLAW_BUNDLE:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESTORE_SCRIPT="${SCRIPT_DIR}/../spark/restore-openclaw-on-spark.sh"

if [[ -z "${OPENCLAW_BUNDLE}" ]]; then
  latest_bundle="$(find "$PWD/out" -maxdepth 1 -type f -name 'openclaw-transfer-*.tgz' | sort | tail -n 1 || true)"
  OPENCLAW_BUNDLE="${latest_bundle}"
fi

if [[ -z "${OPENCLAW_BUNDLE}" || ! -f "${OPENCLAW_BUNDLE}" ]]; then
  echo "Bundle not found. Set OPENCLAW_BUNDLE or create one first." >&2
  exit 1
fi

echo "Preparing remote folder ${REMOTE_DIR} on ${SPARK_USER}@${SPARK_HOST}"
ssh "${SPARK_USER}@${SPARK_HOST}" "mkdir -p '${REMOTE_DIR}'"

echo "Copying bundle to Spark"
scp "${OPENCLAW_BUNDLE}" "${SPARK_USER}@${SPARK_HOST}:${REMOTE_DIR}/"
scp "${RESTORE_SCRIPT}" "${SPARK_USER}@${SPARK_HOST}:${REMOTE_DIR}/"

bundle_name="$(basename "${OPENCLAW_BUNDLE}")"

cat <<EOF
Bundle copied:
  ${SPARK_USER}@${SPARK_HOST}:${REMOTE_DIR}/${bundle_name}

SSH to the Spark and run:
  ssh ${SPARK_USER}@${SPARK_HOST}
  cd ${REMOTE_DIR}
  tar -xzf ${bundle_name}
  cd ${bundle_name%.tgz}
  bash ../restore-openclaw-on-spark.sh
EOF
