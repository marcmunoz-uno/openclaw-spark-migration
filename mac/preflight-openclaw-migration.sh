#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
WORKSPACE_DIR="${OPENCLAW_WORKSPACE_DIR:-$STATE_DIR/workspace}"
SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
OPENCLAW_BIN="${OPENCLAW_BIN:-openclaw}"

# Spark-side OpenClaw is often installed in a non-PATH location (e.g. the
# wrapper script at ~/Desktop/bin/openclaw). Let the caller override or auto-fall-back.
SPARK_OPENCLAW_BIN="${SPARK_OPENCLAW_BIN:-/home/mxrcmunoz/Desktop/bin/openclaw}"

# What patterns in the Mac crontab should be auto-disabled before migration?
# These are LIVE jobs that would write to .openclaw mid-transfer.
CRON_FREEZE_PATTERNS=(
  "cron_daily_replay.sh"
  "openclaw cron"
)

failures=0
warnings=0

check() {
  local description="$1"; shift
  if "$@"; then
    echo "[ok]   ${description}"
  else
    echo "[fail] ${description}"
    failures=$((failures + 1))
  fi
}

warn_check() {
  local description="$1"; shift
  if "$@"; then
    echo "[ok]   ${description}"
  else
    echo "[warn] ${description}"
    warnings=$((warnings + 1))
  fi
}

echo "Mac-side migration preflight"
echo "  Mac state:        ${STATE_DIR}"
echo "  Mac workspace:    ${WORKSPACE_DIR}"
echo "  Spark ssh target: ${SPARK_USER}@${SPARK_HOST}"
echo "  Spark openclaw:   ${SPARK_OPENCLAW_BIN}"
echo

check "Mac OpenClaw CLI is available" command -v "${OPENCLAW_BIN}" >/dev/null 2>&1
check "Mac OpenClaw state directory exists" test -d "${STATE_DIR}"
check "Mac OpenClaw workspace exists" test -d "${WORKSPACE_DIR}"
check "SSH to Spark works in batch mode" ssh -o BatchMode=yes -o ConnectTimeout=5 "${SPARK_USER}@${SPARK_HOST}" true

# NEW: verify Spark has openclaw runnable (most common gap when README says
# 'OpenClaw already installed on Spark' but it's actually a non-PATH wrapper)
if ssh -o BatchMode=yes -o ConnectTimeout=5 "${SPARK_USER}@${SPARK_HOST}" \
     "[ -x ${SPARK_OPENCLAW_BIN} ] || command -v openclaw >/dev/null 2>&1" 2>/dev/null; then
  echo "[ok]   Spark has an openclaw executable"
else
  echo "[fail] Spark openclaw not found at ${SPARK_OPENCLAW_BIN} and not on PATH"
  echo "       set SPARK_OPENCLAW_BIN=/path/to/openclaw and rerun"
  failures=$((failures + 1))
fi

# NEW: warn (not fail) if known live cron jobs are still scheduled — they
# could fire mid-migration and corrupt state on the Mac
echo
echo "Live-cron freeze check:"
crontab_text="$(crontab -l 2>/dev/null || true)"
freeze_hits=0
for pat in "${CRON_FREEZE_PATTERNS[@]}"; do
  if printf '%s\n' "${crontab_text}" | grep -qF "${pat}"; then
    echo "  [warn] Mac crontab still has live job matching '${pat}'"
    freeze_hits=$((freeze_hits + 1))
  fi
done

if [[ ${freeze_hits} -gt 0 ]]; then
  warnings=$((warnings + freeze_hits))
  echo
  echo "  Recommended: disable these BEFORE bundling so they can't fire mid-transfer."
  echo "    ./mac/disable-mac-autoskill-cron.sh"
  echo "  After migration is verified on the Spark, restore (or leave off if Spark is now authoritative):"
  echo "    ./mac/restore-mac-autoskill-cron.sh"
else
  echo "  ✓ no live jobs matching freeze patterns"
fi

# NEW: detect prior migration attempts on the Spark — if state was already
# migrated, blindly re-running could overwrite fresh Spark-side changes
echo
echo "Spark prior-migration check:"
prior=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "${SPARK_USER}@${SPARK_HOST}" \
        "ls -d ~/.openclaw.migrated.* ~/Desktop/openclaw-home.pre-migration* 2>/dev/null | head" 2>/dev/null || true)
if [[ -n "${prior}" ]]; then
  echo "  [warn] Spark already has prior-migration artifacts:"
  printf '%s\n' "${prior}" | sed 's/^/    /'
  echo "  Decide whether the Spark state currently has changes worth preserving"
  echo "  before re-running this migration."
  warnings=$((warnings + 1))
else
  echo "  ✓ no prior migration artifacts on Spark"
fi

echo
echo "Result:"
echo "  failures: ${failures}"
echo "  warnings: ${warnings}"

if [[ ${failures} -ne 0 ]]; then
  echo
  echo "Preflight FAILED with ${failures} hard issue(s). Fix those before migration." >&2
  exit 1
fi

echo
echo "Preflight passed."
echo "Recommended next steps:"
echo "  1. ./mac/disable-mac-autoskill-cron.sh"
echo "  2. ./mac/stop-openclaw-on-mac.sh"
echo "  3. ./mac/create-openclaw-transfer-bundle.sh"
echo "  4. ./mac/copy-bundle-to-spark.sh"
echo "  5. ssh ${SPARK_USER}@${SPARK_HOST}"
echo "     bash ../restore-openclaw-on-spark.sh"
echo "     bash ../rewrite-mac-paths.sh        # NEW — rewrites Mac paths inside restored configs"
echo "     bash ../verify-openclaw-on-spark.sh"
