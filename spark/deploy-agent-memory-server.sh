#!/usr/bin/env bash
# Deploy agent-memory-server on the Spark, backed by the existing rag-chromadb
# container instead of its original Mac-side PersistentClient.
#
# Prerequisites on the Spark BEFORE running this:
#   1. ~/agent-memory-server/  rsynced from Mac (chroma_db dir excluded — re-built from scratch)
#   2. ~/spark-stack/10-rag-indexer/ deployed and rag-chromadb container running on :8003
#   3. ~/Desktop/obsidian-home/Obsidian Memory/ synced (via the obsidian-memory git repo)
#   4. uv on PATH (needed to create the venv)
#
# What it does:
#   1. Patches config.py to read CHROMA_HOST/CHROMA_PORT/OBSIDIAN_VAULT from env
#      (additive — keeps PersistentClient as fallback so Mac use still works)
#   2. Patches the three call sites (ingest.py, mcp_server.py, watcher.py)
#      to use HttpClient when CHROMA_HOST is set, else PersistentClient.
#   3. Creates a venv with uv, installs requirements.txt
#   4. Re-ingests the synced Obsidian vault into rag-chromadb's `obsidian_memory`
#      collection (separate from the RAG indexer's `knowledge-base` collection)
#
# Idempotent. Safe to re-run.

set -euo pipefail

REPO="${REPO:-${HOME}/agent-memory-server}"
SPARK_VAULT="${SPARK_VAULT:-${HOME}/Desktop/obsidian-home/Obsidian Memory}"
CHROMA_HOST="${CHROMA_HOST:-localhost}"
CHROMA_PORT="${CHROMA_PORT:-8003}"
COLLECTION_NAME="${COLLECTION_NAME:-obsidian_memory}"

[[ -d "${REPO}" ]] || { echo "agent-memory-server not at ${REPO}" >&2; exit 1; }
[[ -d "${SPARK_VAULT}" ]] || { echo "Obsidian vault not at ${SPARK_VAULT}" >&2; exit 1; }
command -v uv >/dev/null || { echo "uv not on PATH — install: curl -LsSf https://astral.sh/uv/install.sh | sh" >&2; exit 1; }

cd "${REPO}"

echo "── 1. Patching config.py for env-var override ──"
if grep -q "CHROMA_HOST = " config.py; then
  echo "  ✓ config.py already env-aware"
else
  cp config.py config.py.bak.$(date +%Y%m%d-%H%M%S)
  python3 - <<'PY'
text = open("config.py").read()
patched = text + """

# ── Spark / HTTP ChromaDB overrides (added by deploy-agent-memory-server.sh) ──
import os
CHROMA_HOST = os.environ.get("CHROMA_HOST")  # e.g. "localhost" → use HttpClient
CHROMA_PORT = int(os.environ.get("CHROMA_PORT", "8003"))

# Allow overriding the vault path from env (Spark's mirror lives elsewhere)
_env_vault = os.environ.get("OBSIDIAN_VAULT")
if _env_vault:
    OBSIDIAN_VAULT = Path(_env_vault)
"""
open("config.py", "w").write(patched)
print("  ✓ patched config.py")
PY
fi

echo
echo "── 2. Patching call sites to use HttpClient when CHROMA_HOST is set ──"
for f in ingest.py mcp_server.py watcher.py; do
  [[ -f "${REPO}/${f}" ]] || continue
  if grep -q "CHROMA_HOST" "${REPO}/${f}"; then
    echo "  ✓ ${f} already env-aware"
    continue
  fi
  cp "${REPO}/${f}" "${REPO}/${f}.bak.$(date +%Y%m%d-%H%M%S)"
  python3 - "${REPO}/${f}" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
# Replace any PersistentClient(path=...) with the env-aware variant
new = text.replace(
    "chromadb.PersistentClient(path=str(CHROMA_DB_PATH))",
    "(chromadb.HttpClient(host=CHROMA_HOST, port=CHROMA_PORT) "
    "if CHROMA_HOST else "
    "chromadb.PersistentClient(path=str(CHROMA_DB_PATH)))"
)
# Make sure CHROMA_HOST/CHROMA_PORT are imported alongside CHROMA_DB_PATH
if "CHROMA_HOST" not in new:
    new = new.replace(
        "from config import",
        "from config import CHROMA_HOST, CHROMA_PORT,",
        1
    )
open(path, "w").write(new)
print(f"  ✓ patched {path}")
PY
done

echo
echo "── 3. Creating venv ──"
if [[ -d "${REPO}/.venv" ]]; then
  echo "  ✓ .venv already present"
else
  uv venv --python 3.12 .venv
fi
echo "  installing requirements.txt..."
uv pip install -r requirements.txt --python "${REPO}/.venv/bin/python" >/dev/null 2>&1 || \
  uv pip install -r requirements.txt --python "${REPO}/.venv/bin/python"

echo
echo "── 4. Verifying rag-chromadb is reachable on ${CHROMA_HOST}:${CHROMA_PORT} ──"
if curl -sf "http://${CHROMA_HOST}:${CHROMA_PORT}/api/v2/heartbeat" >/dev/null; then
  echo "  ✓ chromadb heartbeat ok"
else
  echo "  ✗ chromadb at ${CHROMA_HOST}:${CHROMA_PORT} not reachable" >&2
  echo "    Bring up rag-chromadb first:" >&2
  echo "    cd ~/spark-stack/10-rag-indexer && docker compose up -d" >&2
  exit 1
fi

echo
echo "── 5. Re-ingesting Obsidian vault into '${COLLECTION_NAME}' on Spark ChromaDB ──"
echo "    Vault: ${SPARK_VAULT}"
echo "    Target: http://${CHROMA_HOST}:${CHROMA_PORT}, collection ${COLLECTION_NAME}"
echo
CHROMA_HOST="${CHROMA_HOST}" \
  CHROMA_PORT="${CHROMA_PORT}" \
  OBSIDIAN_VAULT="${SPARK_VAULT}" \
  "${REPO}/.venv/bin/python" "${REPO}/ingest.py"

echo
echo "── 6. Quick sanity check ──"
"${REPO}/.venv/bin/python" - "${CHROMA_HOST}" "${CHROMA_PORT}" "${COLLECTION_NAME}" <<'PY'
import sys, chromadb
host, port, coll = sys.argv[1], int(sys.argv[2]), sys.argv[3]
c = chromadb.HttpClient(host=host, port=port)
collection = c.get_collection(coll)
print(f"  collection '{coll}' has {collection.count()} embeddings")
sample = collection.peek(limit=2)
for i, doc in enumerate(sample.get("documents", [])):
    src = sample.get("metadatas", [{}])[i].get("source_file", "?")
    print(f"  [{i}] {src}: {doc[:120].replace(chr(10),' ')}...")
PY

cat <<EOF

✓ agent-memory-server is deployed.

Next options:
  - Run the FastAPI server:
      cd ${REPO}
      CHROMA_HOST=${CHROMA_HOST} CHROMA_PORT=${CHROMA_PORT} \\
        ./.venv/bin/uvicorn mcp_server:app --host 0.0.0.0 --port 8100
  - Or wire the existing watcher.py into a systemd user service (mirrors the
    Mac setup) so file changes auto-trigger re-embedding:
      systemctl --user enable --now agent-memory-watcher.service

The 'obsidian_memory' collection is now in the same ChromaDB instance as the
RAG indexer's 'knowledge-base' collection. Two separate collections, one
ChromaDB. To list both:
  curl -s http://${CHROMA_HOST}:${CHROMA_PORT}/api/v2/tenants/default_tenant/databases/default_database/collections | jq
EOF
