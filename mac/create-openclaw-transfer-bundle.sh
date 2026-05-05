#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
WORKSPACE_DIR="${OPENCLAW_WORKSPACE_DIR:-$STATE_DIR/workspace}"
OUTPUT_DIR="${OUTPUT_DIR:-$PWD/out}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BUNDLE_ROOT="openclaw-transfer-${STAMP}"
BUNDLE_DIR="${OUTPUT_DIR}/${BUNDLE_ROOT}"
ARCHIVE_PATH="${OUTPUT_DIR}/${BUNDLE_ROOT}.tgz"

if [[ ! -d "${STATE_DIR}" ]]; then
  echo "State directory not found: ${STATE_DIR}" >&2
  exit 1
fi

mkdir -p "${BUNDLE_DIR}"

echo "Creating transfer bundle from:"
echo "  state: ${STATE_DIR}"
echo "  workspace: ${WORKSPACE_DIR}"

cp -a "${STATE_DIR}" "${BUNDLE_DIR}/state"

if [[ -d "${WORKSPACE_DIR}" ]]; then
  cp -a "${WORKSPACE_DIR}" "${BUNDLE_DIR}/workspace"
else
  echo "Workspace not found, continuing without workspace copy: ${WORKSPACE_DIR}"
fi

cat > "${BUNDLE_DIR}/MANIFEST.txt" <<EOF
created_at=${STAMP}
state_dir=${STATE_DIR}
workspace_dir=${WORKSPACE_DIR}
hostname=$(hostname)
EOF

tar -czf "${ARCHIVE_PATH}" -C "${OUTPUT_DIR}" "${BUNDLE_ROOT}"
rm -rf "${BUNDLE_DIR}"

echo "Created bundle:"
echo "  ${ARCHIVE_PATH}"
echo
echo "Next:"
echo "  OPENCLAW_BUNDLE='${ARCHIVE_PATH}' ./mac/copy-bundle-to-spark.sh"
