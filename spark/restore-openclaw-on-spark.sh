#!/usr/bin/env bash
set -euo pipefail

RESTORE_ROOT="${1:-$PWD}"
STATE_TARGET="${OPENCLAW_STATE_TARGET:-$HOME/.openclaw}"
WORKSPACE_TARGET="${OPENCLAW_WORKSPACE_TARGET:-$STATE_TARGET/workspace}"
OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"

STATE_SOURCE="${RESTORE_ROOT}/state"
WORKSPACE_SOURCE="${RESTORE_ROOT}/workspace"

if [[ ! -d "${STATE_SOURCE}" ]]; then
  echo "Missing state directory in restore bundle: ${STATE_SOURCE}" >&2
  exit 1
fi

mkdir -p "$(dirname "${STATE_TARGET}")"

if [[ -e "${STATE_TARGET}" ]]; then
  backup="${STATE_TARGET}.pre-migration.$(date +%Y%m%d-%H%M%S)"
  mv "${STATE_TARGET}" "${backup}"
  echo "Backed up existing state to ${backup}"
fi

cp -a "${STATE_SOURCE}" "${STATE_TARGET}"

if [[ -d "${WORKSPACE_SOURCE}" && "${WORKSPACE_SOURCE}" != "${STATE_SOURCE}/workspace" ]]; then
  mkdir -p "$(dirname "${WORKSPACE_TARGET}")"

  if [[ -e "${WORKSPACE_TARGET}" ]]; then
    workspace_backup="${WORKSPACE_TARGET}.pre-migration.$(date +%Y%m%d-%H%M%S)"
    mv "${WORKSPACE_TARGET}" "${workspace_backup}"
    echo "Backed up existing workspace to ${workspace_backup}"
  fi

  cp -a "${WORKSPACE_SOURCE}" "${WORKSPACE_TARGET}"
fi

echo "Running OpenClaw doctor"
"${OPENCLAW_BIN}" doctor || true

cat <<EOF
Restore complete.

Suggested next commands:
  ${OPENCLAW_BIN} status
  ${OPENCLAW_BIN} gateway status
  ${OPENCLAW_BIN} gateway

If this host should be your primary gateway, start the gateway here and then point the macOS app at this Spark using Remote over SSH.
EOF
