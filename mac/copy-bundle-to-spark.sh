#!/usr/bin/env bash
set -euo pipefail

SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
REMOTE_DIR="${REMOTE_DIR:-$HOME/openclaw-migration}"
OPENCLAW_BUNDLE="${OPENCLAW_BUNDLE:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESTORE_SCRIPT="${SCRIPT_DIR}/../spark/restore-openclaw-on-spark.sh"
REWRITE_SCRIPT="${SCRIPT_DIR}/../spark/rewrite-mac-paths.sh"
VERIFY_SCRIPT="${SCRIPT_DIR}/../spark/verify-openclaw-on-spark.sh"
START_SCRIPT="${SCRIPT_DIR}/../spark/start-spark-gateway.sh"
FIXUPS_SCRIPT="${SCRIPT_DIR}/../spark/post-migration-fixups.sh"
VALIDATE_SCRIPT="${SCRIPT_DIR}/../spark/validate-payloads.sh"
DEPLOY_AMS_SCRIPT="${SCRIPT_DIR}/../spark/deploy-agent-memory-server.sh"

if [[ -z "${OPENCLAW_BUNDLE}" ]]; then
  latest_bundle="$(find "$PWD/out" -maxdepth 1 -type f -name 'openclaw-transfer-*.tgz' | sort | tail -n 1 || true)"
  OPENCLAW_BUNDLE="${latest_bundle}"
fi

if [[ -z "${OPENCLAW_BUNDLE}" || ! -f "${OPENCLAW_BUNDLE}" ]]; then
  echo "Bundle not found. Set OPENCLAW_BUNDLE or create one first." >&2
  exit 1
fi

# Compute sha256 on the Mac side BEFORE upload
src_hash=$(shasum -a 256 "${OPENCLAW_BUNDLE}" | cut -d' ' -f1)
src_size=$(wc -c < "${OPENCLAW_BUNDLE}" | tr -d ' ')
echo "Bundle:"
echo "  ${OPENCLAW_BUNDLE}"
echo "  size:   ${src_size} bytes"
echo "  sha256: ${src_hash}"
echo

echo "Preparing remote folder ${REMOTE_DIR} on ${SPARK_USER}@${SPARK_HOST}"
ssh "${SPARK_USER}@${SPARK_HOST}" "mkdir -p '${REMOTE_DIR}'"

echo "Copying bundle to Spark"
scp -p -q "${OPENCLAW_BUNDLE}" "${SPARK_USER}@${SPARK_HOST}:${REMOTE_DIR}/"

echo "Verifying sha256 on Spark"
bundle_name="$(basename "${OPENCLAW_BUNDLE}")"
dst_hash=$(ssh "${SPARK_USER}@${SPARK_HOST}" "sha256sum '${REMOTE_DIR}/${bundle_name}' | cut -d' ' -f1")
if [[ "${src_hash}" != "${dst_hash}" ]]; then
  echo "  ✗ HASH MISMATCH (src=${src_hash}, dst=${dst_hash})" >&2
  echo "    Bundle was corrupted in transit. Re-run." >&2
  exit 1
fi
echo "  ✓ sha256 match"

echo "Copying companion scripts (restore, rewrite-paths, verify, start, fixups, validate, deploy-agent-memory)"
for script in "${RESTORE_SCRIPT}" "${REWRITE_SCRIPT}" "${VERIFY_SCRIPT}" "${START_SCRIPT}" "${FIXUPS_SCRIPT}" "${VALIDATE_SCRIPT}" "${DEPLOY_AMS_SCRIPT}"; do
  if [[ -f "${script}" ]]; then
    scp -p -q "${script}" "${SPARK_USER}@${SPARK_HOST}:${REMOTE_DIR}/"
  fi
done
ssh "${SPARK_USER}@${SPARK_HOST}" "chmod +x ${REMOTE_DIR}/*.sh"

cat <<EOF

Bundle + scripts staged at:
  ${SPARK_USER}@${SPARK_HOST}:${REMOTE_DIR}/

Next, on the Spark:
  ssh ${SPARK_USER}@${SPARK_HOST}
  cd ${REMOTE_DIR}
  tar -xzf ${bundle_name}
  cd ${bundle_name%.tgz}
  bash ../restore-openclaw-on-spark.sh
  bash ../rewrite-mac-paths.sh
  bash ../post-migration-fixups.sh         # venvs, symlinks, ownership, TZ
  bash ../validate-payloads.sh             # green/yellow/red per cron job
  bash ../verify-openclaw-on-spark.sh
  bash ../start-spark-gateway.sh           # GUARDED start
EOF
