#!/usr/bin/env bash
# Transfer dotenv-style secret files from Mac to Spark over SSH.
#
# Default: copies ~/.openclaw/.env if it exists.
# Pass additional paths via SECRET_FILES="path1 path2 ..." env var.
#
# Conservative behavior:
#   - chmod 600 on Spark side
#   - Each transferred file is hashed (sha256) for receipt verification
#   - Values are NEVER printed (only KEY names + lengths)
#   - Existing Spark file backed up to <file>.bak.<ts> before overwrite

set -euo pipefail

SPARK_HOST="${SPARK_HOST:-spark-ce3d.local}"
SPARK_USER="${SPARK_USER:-mxrcmunoz}"
MAC_HOME="${MAC_HOME:-/Users/marcmunoz}"
SPARK_HOME="${SPARK_HOME:-/home/mxrcmunoz}"

# Default set: openclaw env. Add more via SECRET_FILES env.
DEFAULT_FILES=(
  "${HOME}/.openclaw/.env"
  "${HOME}/Developer/browser-harness/.env"
)
SECRET_FILES_ENV="${SECRET_FILES:-}"

if [[ -n "${SECRET_FILES_ENV}" ]]; then
  read -r -a EXTRAS <<<"${SECRET_FILES_ENV}"
  FILES=("${DEFAULT_FILES[@]}" "${EXTRAS[@]}")
else
  FILES=("${DEFAULT_FILES[@]}")
fi

echo "Secret transfer plan (Mac → ${SPARK_USER}@${SPARK_HOST}):"
echo
existing=()
for f in "${FILES[@]}"; do
  if [[ -f "$f" ]]; then
    existing+=("$f")
    # Show only key NAMES, not values
    keys=$(grep -E '^[A-Z_][A-Z0-9_]*=' "$f" 2>/dev/null | cut -d= -f1 | tr '\n' ' ' || true)
    size=$(wc -c < "$f" | tr -d ' ')
    echo "  ${f}  (${size}B, keys: ${keys:-<none>})"
  else
    echo "  ${f}  (not present — skipping)"
  fi
done

if [[ ${#existing[@]} -eq 0 ]]; then
  echo
  echo "No secret files to transfer. Done."
  exit 0
fi

read -rp "Proceed? [y/N] " a
[[ "${a}" =~ ^[yY] ]] || { echo "aborted."; exit 1; }

for src in "${existing[@]}"; do
  # Map Mac path → Spark path
  dst="${src/#${MAC_HOME}/${SPARK_HOME}}"
  dst_dir=$(dirname "${dst}")

  src_hash=$(shasum -a 256 "${src}" | cut -d' ' -f1)

  ssh -o BatchMode=yes "${SPARK_USER}@${SPARK_HOST}" "mkdir -p '${dst_dir}'"

  # Backup existing file on Spark before overwrite
  ssh -o BatchMode=yes "${SPARK_USER}@${SPARK_HOST}" \
    "[ -f '${dst}' ] && cp '${dst}' '${dst}.bak.\$(date +%Y%m%d-%H%M%S)' && echo '  backed up existing ${dst}' || true"

  # Transfer + permissions in one shot
  scp -p -q "${src}" "${SPARK_USER}@${SPARK_HOST}:${dst}"
  ssh -o BatchMode=yes "${SPARK_USER}@${SPARK_HOST}" "chmod 600 '${dst}'"

  # Verify
  dst_hash=$(ssh -o BatchMode=yes "${SPARK_USER}@${SPARK_HOST}" "sha256sum '${dst}' 2>/dev/null | cut -d' ' -f1")
  if [[ "${src_hash}" == "${dst_hash}" ]]; then
    echo "  ✓ ${src} → ${dst}  (sha256 match)"
  else
    echo "  ✗ ${src} → ${dst}  (HASH MISMATCH; src=${src_hash:0:12} dst=${dst_hash:0:12})" >&2
    exit 1
  fi
done

echo
echo "Secrets transferred. They are at the Spark with chmod 600."
echo "If any cron payload sources a different env file path on the Mac,"
echo "set SECRET_FILES=\"...\" and rerun:"
echo "  SECRET_FILES=\"$HOME/.special.env $HOME/.another.env\" $0"
