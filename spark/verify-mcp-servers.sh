#!/usr/bin/env bash
# Verify every MCP server in OpenClaw's mcporter.json is actually invokable
# on this Spark. Three classes:
#   - http      → curl the URL, expect 2xx or known status
#   - stdio (path-based)  → check binary exists + script exists
#   - stdio (npx)         → check npx exists; the package itself is auto-fetched
#
# Outputs green/yellow/red per server.

set -euo pipefail

if [[ -n "${OPENCLAW_HOME:-}" ]]; then
  STATE_DIR="${OPENCLAW_STATE_TARGET:-${OPENCLAW_HOME%/}/.openclaw}"
else
  STATE_DIR="${OPENCLAW_STATE_TARGET:-$HOME/.openclaw}"
fi

MCP_JSON="${MCP_JSON:-${STATE_DIR}/config/mcporter.json}"

[[ -f "${MCP_JSON}" ]] || { echo "no mcporter.json at ${MCP_JSON}" >&2; exit 1; }

c_red()    { printf '\033[31m%s\033[0m' "$*"; }
c_green()  { printf '\033[32m%s\033[0m' "$*"; }
c_yellow() { printf '\033[33m%s\033[0m' "$*"; }

green=0; yellow=0; red=0

python3 - "${MCP_JSON}" <<'PY' | while IFS=$'\t' read -r status name detail; do
import json, sys
data = json.load(open(sys.argv[1]))
servers = data.get("servers", data.get("mcpServers", {}))
for name, cfg in servers.items():
    typ = cfg.get("type", "stdio")
    if typ == "http" or typ == "sse":
        url = cfg.get("url") or cfg.get("api_base") or ""
        print(f"http\t{name}\t{url}")
    else:
        cmd = cfg.get("command", "")
        args = cfg.get("args", [])
        print(f"stdio\t{name}\t{cmd}|{'|'.join(args)}")
PY
  case "${status}" in
    http)
      if curl -sf --max-time 5 "${detail}" >/dev/null 2>&1; then
        echo "  $(c_green ✓) ${name}  http  ${detail}"
        green=$((green+1))
      elif curl -s --max-time 5 -o /dev/null -w "%{http_code}" "${detail}" 2>/dev/null | grep -qE "^[23]"; then
        echo "  $(c_green ✓) ${name}  http  ${detail}"
        green=$((green+1))
      else
        echo "  $(c_red ✗) ${name}  http  ${detail}  (no response)"
        red=$((red+1))
      fi
      ;;
    stdio)
      cmd="${detail%%|*}"
      args="${detail#*|}"
      first_arg="${args%%|*}"
      # Class A: command is an absolute path
      if [[ "${cmd}" = /* ]]; then
        if [[ ! -x "${cmd}" ]]; then
          echo "  $(c_red ✗) ${name}  stdio command missing: ${cmd}"
          red=$((red+1))
          continue
        fi
        # Check the first script arg too if it looks like a path
        if [[ "${first_arg}" = /* ]] && [[ ! -f "${first_arg}" ]]; then
          echo "  $(c_red ✗) ${name}  stdio script missing: ${first_arg}"
          red=$((red+1))
          continue
        fi
        echo "  $(c_green ✓) ${name}  stdio (path-based) ${cmd}"
        green=$((green+1))
      # Class B: command is bare (npx, conway-terminal, etc.) — use $PATH
      elif command -v "${cmd}" >/dev/null 2>&1; then
        echo "  $(c_green ✓) ${name}  stdio (\$PATH) ${cmd}"
        green=$((green+1))
      else
        echo "  $(c_yellow ⚠) ${name}  stdio command not on \$PATH: ${cmd}"
        yellow=$((yellow+1))
      fi
      ;;
  esac
done

cat <<EOF

Summary: $(c_green green=${green:-0})  $(c_yellow yellow=${yellow:-0})  $(c_red red=${red:-0})

Red:    server CANNOT work as configured — fix path or migrate the script.
Yellow: command not on \$PATH (might still work via npx auto-fetch / shell init).
Green:  responsive / present.

If anything is red, OpenClaw cron payloads that invoke that MCP server will fail.
EOF
