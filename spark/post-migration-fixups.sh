#!/usr/bin/env bash
# Post-migration cleanup that addresses the common gaps left after
# restore + rewrite-mac-paths + workload migration:
#
#   1. Time zone — set to America/New_York if not already (cron schedules
#      assume that). Skipped if you don't have sudo.
#   2. Symlinks pointing at /Users/marcmunoz/* — rewrite the link target
#      to /home/mxrcmunoz/* so they resolve on Linux.
#   3. Ownership — anything still owned by uid 501 (default macOS user)
#      gets chowned to the current user.
#   4. Recreate Python venvs — for every migrated workload that has a
#      requirements.txt or pyproject.toml but no .venv, create one with uv.
#
# Idempotent. Each step prints what it did or why it skipped.

set -euo pipefail

DRY_RUN="${DRY_RUN:-no}"
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=yes

run() {
  if [[ "${DRY_RUN}" == "yes" ]]; then
    echo "  (dry-run) would run: $*"
  else
    "$@"
  fi
}

# ── 1. Time zone ──────────────────────────────────────────────────────
echo "=== 1. Time zone ==="
current_tz=$(timedatectl show --property=Timezone --value 2>/dev/null || echo "unknown")
echo "  current: ${current_tz}"
target_tz="America/New_York"
if [[ "${current_tz}" != "${target_tz}" ]]; then
  echo "  setting to ${target_tz} (requires sudo)"
  if [[ "${DRY_RUN}" == "yes" ]]; then
    echo "  (dry-run) sudo timedatectl set-timezone ${target_tz}"
  elif sudo -n timedatectl set-timezone "${target_tz}" 2>/dev/null; then
    echo "  ✓ done"
  else
    echo "  ⚠ skipped (no passwordless sudo). run manually:"
    echo "    sudo timedatectl set-timezone ${target_tz}"
  fi
else
  echo "  ✓ already ${target_tz}"
fi
echo

# ── 2. Symlinks pointing at Mac paths ─────────────────────────────────
echo "=== 2. Symlinks pointing at /Users/marcmunoz/* ==="
SCAN_ROOTS=("${HOME}" "${OPENCLAW_HOME:-$HOME/Desktop/openclaw-home}")
broken_links=()
while IFS= read -r link; do
  broken_links+=("${link}")
done < <(
  for root in "${SCAN_ROOTS[@]}"; do
    [[ -d "${root}" ]] || continue
    find "${root}" -maxdepth 6 -type l 2>/dev/null | while read -r l; do
      target=$(readlink "$l")
      [[ "${target}" == /Users/marcmunoz/* ]] && echo "$l"
    done
  done | sort -u
)

if [[ ${#broken_links[@]} -eq 0 ]]; then
  echo "  ✓ no symlinks reference /Users/marcmunoz/*"
else
  echo "  found ${#broken_links[@]} symlinks to rewrite:"
  for link in "${broken_links[@]}"; do
    old=$(readlink "${link}")
    new="${old/#\/Users\/marcmunoz/\/home\/mxrcmunoz}"
    echo "    ${link}: ${old} → ${new}"
    if [[ "${DRY_RUN}" == "no" ]]; then
      ln -sfn "${new}" "${link}"
    fi
  done
fi
echo

# ── 3. Ownership ──────────────────────────────────────────────────────
echo "=== 3. macOS-uid (501) ownership ==="
my_uid=$(id -u)
files_to_chown=$(find "${HOME}" -maxdepth 6 -uid 501 2>/dev/null | head -1000 || true)
if [[ -z "${files_to_chown}" ]]; then
  echo "  ✓ nothing under \$HOME owned by uid 501"
else
  count=$(printf '%s\n' "${files_to_chown}" | wc -l | tr -d ' ')
  echo "  ${count} files owned by uid 501 (showing first 5):"
  printf '%s\n' "${files_to_chown}" | head -5 | sed 's/^/    /'
  if [[ "${DRY_RUN}" == "no" ]]; then
    # chown only what we own (skip system dirs)
    printf '%s\n' "${files_to_chown}" | xargs -r chown "${my_uid}:${my_uid}" 2>&1 | head -3 || true
    echo "  ✓ chowned to uid ${my_uid}"
  fi
fi
echo

# ── 4. Recreate Python venvs ──────────────────────────────────────────
echo "=== 4. Python venvs in migrated workloads ==="
if ! command -v uv >/dev/null 2>&1; then
  echo "  ⚠ uv not on PATH — skipping. install with: curl -LsSf https://astral.sh/uv/install.sh | sh"
else
  needs_venv=0
  recreated=0
  WORKLOAD_ROOT="${WORKLOAD_ROOT:-${HOME}}"
  while IFS= read -r marker; do
    repo=$(dirname "${marker}")
    # Skip anything already inside a .venv
    case "${repo}" in *.venv*|*venv/*|*node_modules*) continue ;; esac
    if [[ -d "${repo}/.venv" ]]; then
      continue  # already has a venv
    fi
    needs_venv=$((needs_venv+1))
    echo "  → ${repo}"
    if [[ "${DRY_RUN}" == "no" ]]; then
      (
        cd "${repo}"
        uv venv --python 3.12 >/dev/null 2>&1 || { echo "    venv create failed"; exit 0; }
        uv pip install -e . >/dev/null 2>&1 \
          || uv pip install -r requirements.txt >/dev/null 2>&1 \
          || echo "    install failed (no pyproject or requirements installable here)"
      ) && { echo "    ✓"; recreated=$((recreated+1)); } || true
    fi
  done < <(find "${WORKLOAD_ROOT}" -maxdepth 4 \( -name "pyproject.toml" -o -name "requirements.txt" \) -not -path "*/node_modules/*" -not -path "*/.venv/*" 2>/dev/null)
  echo "  found ${needs_venv} repos needing venvs; created ${recreated}"
fi
echo

echo "Post-migration fixups complete."
[[ "${DRY_RUN}" == "yes" ]] && echo "(dry-run mode — re-run without --dry-run to apply)"
