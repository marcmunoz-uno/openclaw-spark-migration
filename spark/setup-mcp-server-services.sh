#!/usr/bin/env bash
# Create systemd --user services on the Spark for the persistent MCP servers
# that previously ran via macOS launchd:
#   - agent-memory-server (FastAPI)
#   - agent-memory-watcher (file watcher)
#   - hermes-gateway
#   - godmode-api
#
# Skipped intentionally:
#   - ngrok-mcp (Mac-bound auth flow; set up fresh on Spark only if you want it)
#
# Idempotent: re-running re-installs unit files and re-enables. Existing
# services are stopped and recreated.

set -euo pipefail

UNIT_DIR="${HOME}/.config/systemd/user"
mkdir -p "${UNIT_DIR}"

declare -A SERVICES=(
  [agent-memory-server]="${HOME}/agent-memory-server|.venv/bin/uvicorn mcp_server:app --host 0.0.0.0 --port 8100"
  [agent-memory-watcher]="${HOME}/agent-memory-server|.venv/bin/python watcher.py"
  [hermes-gateway]="${HOME}/.hermes/hermes-agent|.venv/bin/python -m hermes.gateway"
  [godmode-api]="${HOME}/godmode|.venv/bin/python -m godmode.api"
)

# Per-service env (CHROMA_HOST etc.) — agent-memory needs to talk to rag-chromadb
declare -A SERVICE_ENV=(
  [agent-memory-server]="CHROMA_HOST=localhost CHROMA_PORT=8003 OBSIDIAN_VAULT=${HOME}/Desktop/obsidian-home/Obsidian Memory"
  [agent-memory-watcher]="CHROMA_HOST=localhost CHROMA_PORT=8003 OBSIDIAN_VAULT=${HOME}/Desktop/obsidian-home/Obsidian Memory"
  [hermes-gateway]=""
  [godmode-api]=""
)

write_unit() {
  local name="$1" workdir="$2" exec="$3" envline="$4"
  local unit_file="${UNIT_DIR}/${name}.service"
  cat > "${unit_file}" <<EOF
[Unit]
Description=${name} (migrated from macOS launchd)
After=network.target

[Service]
Type=simple
WorkingDirectory=${workdir}
EOF
  if [[ -n "${envline}" ]]; then
    # systemd Environment= takes one VAR=val; emit multiple lines if needed
    for kv in ${envline}; do
      [[ "${kv}" == *=* ]] && echo "Environment=${kv}" >> "${unit_file}"
    done
  fi
  cat >> "${unit_file}" <<EOF
ExecStart=${workdir}/${exec}
Restart=on-failure
RestartSec=5
StandardOutput=append:/tmp/${name}.log
StandardError=append:/tmp/${name}.log

[Install]
WantedBy=default.target
EOF
  echo "  wrote: ${unit_file}"
}

installed=0
skipped=0
for name in "${!SERVICES[@]}"; do
  IFS='|' read -r workdir execstart <<<"${SERVICES[$name]}"
  envline="${SERVICE_ENV[$name]:-}"

  if [[ ! -d "${workdir}" ]]; then
    echo "  [skip] ${name}: working dir ${workdir} missing — migrate it first"
    skipped=$((skipped+1))
    continue
  fi

  echo "→ ${name}"
  write_unit "${name}" "${workdir}" "${execstart}" "${envline}"
  installed=$((installed+1))
done

echo
echo "Reloading systemd user daemon"
systemctl --user daemon-reload

echo
echo "Enabling + starting installed services"
for name in "${!SERVICES[@]}"; do
  IFS='|' read -r workdir _ <<<"${SERVICES[$name]}"
  [[ -d "${workdir}" ]] || continue
  systemctl --user enable --now "${name}.service" 2>&1 | sed 's/^/  /' || true
  sleep 1
  if systemctl --user is-active --quiet "${name}.service"; then
    echo "  ✓ ${name} active"
  else
    echo "  ✗ ${name} not active — check journalctl --user -u ${name}.service"
  fi
done

cat <<EOF

Summary: installed=${installed} skipped=${skipped}

Tail logs:    journalctl --user -u <name>.service -f
Restart all:  systemctl --user restart agent-memory-server.service agent-memory-watcher.service hermes-gateway.service godmode-api.service
Disable all:  systemctl --user disable --now agent-memory-server.service ...

Verify the MCP servers respond:
  bash spark/verify-mcp-servers.sh
EOF
