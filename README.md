# OpenClaw Mac to DGX Spark Migration

This repo packages the steps needed to move an existing OpenClaw gateway from a macOS machine onto a DGX Spark over SSH.

It is designed for this model:

- The Mac is the current OpenClaw host.
- The DGX Spark becomes the new primary OpenClaw host.
- The Mac becomes the remote control client after migration.

## What gets moved

- OpenClaw state directory such as `~/.openclaw`
- Optional profile state directories such as `~/.openclaw-work`
- OpenClaw workspace such as `~/.openclaw/workspace`

Do not commit the generated archives. They can contain tokens, channel credentials, auth profiles, and conversation history.

## Folder layout

- `mac/preflight-openclaw-migration.sh`
  Checks Mac-side OpenClaw paths, SSH reachability, **Spark-side openclaw at non-PATH locations**, **live crontab jobs that would collide with migration**, and **prior-migration artifacts on the Spark**.
- `mac/disable-mac-autoskill-cron.sh` *(new)*
  Snapshots the current Mac crontab and removes any line matching `cron_daily_replay.sh` (or your `CRON_PATTERN`) so the 5am autoskill job can't fire mid-transfer and write to a now-stale `.openclaw`.
- `mac/restore-mac-autoskill-cron.sh` *(new)*
  Restores the most recent crontab snapshot. Run after migration if you want the Mac side back, or skip if the Spark is now authoritative.
- `mac/stop-openclaw-on-mac.sh` / `mac/start-openclaw-on-mac.sh`
  Stop / restart the local Mac gateway around bundling.
- `mac/create-openclaw-transfer-bundle.sh`
  Creates a timestamped archive of state and workspace on the Mac.
- `mac/copy-bundle-to-spark.sh`
  Copies the generated bundle to the Spark over SCP.
- `spark/restore-openclaw-on-spark.sh`
  Restores the bundle on the Spark. Now: stops any running gateway first, finds openclaw via `OPENCLAW_BIN` → `/home/mxrcmunoz/Desktop/bin/openclaw` → PATH, backs up existing state with timestamp before clobbering.
- `spark/rewrite-mac-paths.sh` *(new)*
  Rewrites `/Users/marcmunoz/.openclaw` → `${OPENCLAW_STATE_TARGET}` and `/Users/marcmunoz/` → `/home/mxrcmunoz/` inside every JSON config in the restored state. Generates a `broken-paths-report-*.txt` listing any rewritten path that doesn't exist on the Spark — those are workloads (autoskill, n8n-workflows, etc.) that need to be migrated separately before their cron jobs can succeed.
- `spark/verify-openclaw-on-spark.sh`
  Runs post-restore + post-rewrite checks: openclaw doctor, residual Mac-path leaks, broken-paths report summary.
- `mac/audit-mac-only-payloads.sh` *(new)*
  Pre-migration scan of `jobs.json` for macOS-only tooling (`osascript`, `blooio`, `pbcopy`, `pbpaste`, `mdfind`, `iMessage`, `/Applications/`, etc.). Per-job report so you can triage BEFORE cutover: keep on Mac, rewrite for Linux, or delete.
- `mac/transfer-secrets-to-spark.sh` *(new)*
  Copies dotenv files (default: `~/.openclaw/.env`, `~/Developer/browser-harness/.env`; extend via `SECRET_FILES=`) over SSH. sha256 verify on both ends, `chmod 600` on Spark, backs up any pre-existing file. NEVER prints values — only key names + lengths.
- `mac/migrate-workloads-to-spark.sh`
  Now uses `--no-owner --no-group` so Mac uid 501 doesn't end up on the Spark.
- `mac/copy-bundle-to-spark.sh`
  Now sha256-verifies the bundle in transit AND copies all six `spark/*.sh` companion scripts in one shot.
- `mac/stop-openclaw-on-mac.sh`
  Now SIGTERMs all `openclaw*` procs (not just gateway), SIGKILLs stragglers, then quiesces 5s for SQLite fsync — guarantees the bundle captures consistent state.
- `mac/finalize-mac-cutover.sh` / `mac/undo-mac-cutover.sh` *(existing)*
  Permanent Spark-becomes-authoritative cutover with marker-file-driven undo.
- `spark/post-migration-fixups.sh` *(new)*
  Idempotent four-step cleanup after restore + rewrite: (1) set TZ to `America/New_York`, (2) rewrite symlinks pointing at `/Users/marcmunoz/*`, (3) chown anything still owned by uid 501, (4) recreate Python venvs (`uv venv && uv pip install -e .`) for every migrated repo with a `pyproject.toml` or `requirements.txt`. `--dry-run` flag.
- `spark/validate-payloads.sh` *(new)*
  Walks every cron payload, runs three checks per job: `bash -n` on fenced shell blocks (syntax errors), `command -v` on every binary token (missing tools), `test -e` on every `/home/mxrcmunoz/*` and `/opt/*` path (missing files). Outputs a green/yellow/red sorted report.
- `spark/start-spark-gateway.sh` *(existing)*
  Guarded gateway start. Refuses to start until path-leak check, broken-paths report, and zero-broken-paths all pass. `--force` to bypass.
- `mac/disable-mac-launchd-jobs.sh` / `mac/restore-mac-launchd-jobs.sh` *(new)*
  macOS uses launchd, not just crontab. Without unloading these plists, OpenClaw + Hermes + agent-memory + godmode + ngrok-mcp would auto-restart on Mac boot/login, defeating the cutover. Targets specifically: `ai.openclaw.gateway`, `ai.hermes.gateway`, `com.agent-memory-server`, `com.agent-memory-watcher`, `com.godmode-api`, `com.marcmunoz.ngrok-mcp`. Snapshots which were loaded for byte-perfect restore.
- `mac/migrate-hermes.sh` / `mac/migrate-godmode.sh` *(new)*
  Hermes (`~/.hermes/`, port 8642) and Godmode (`~/godmode/`) are separate services that OpenClaw's `mcporter.json` references but jobs.json does NOT (so `migrate-workloads-to-spark.sh` doesn't catch them). Each rsyncs the source dir over with sensible excludes; venv must be recreated + service registered with the next two scripts.
- `spark/setup-mcp-server-services.sh` *(new)*
  Creates systemd `--user` services on the Spark for the persistent processes that ran via macOS launchd: agent-memory-server (FastAPI on :8100), agent-memory-watcher, hermes-gateway (:8642), godmode-api. Skipped: ngrok-mcp (Mac-bound auth flow; set up fresh on Spark only if needed). Idempotent — re-runnable.
- `spark/verify-mcp-servers.sh` *(new)*
  Walks every server in `mcporter.json` and verifies it's reachable on this Spark. HTTP servers get curl-pinged. stdio servers with absolute paths get checked for command + script existence. stdio servers using bare commands (npx, conway-terminal) get `command -v` checked. Outputs green/yellow/red so you know which OpenClaw cron payloads will succeed when they invoke these MCP servers.

## Assumptions

- SSH access from the Mac to the Spark works.
- The Spark already has OpenClaw installed.
- You know the OpenClaw state dir and workspace path on the Mac.
- You want the Spark to own the gateway after migration.

## End-to-end flow

```
─ Mac side: prepare ─────────────────────────────────
  ./mac/preflight-openclaw-migration.sh         preflight (warns: live cron, missing Spark bin, prior migration)
  ./mac/audit-mac-only-payloads.sh              flag jobs that use osascript/pbcopy/mdfind/etc — can't run on Linux
  ./mac/disable-mac-autoskill-cron.sh           freeze live cron jobs
  ./mac/stop-openclaw-on-mac.sh                 stop gateway + kill stragglers + 5s quiesce

─ Mac side: transfer ────────────────────────────────
  ./mac/create-openclaw-transfer-bundle.sh      bundle .openclaw + workspace
  ./mac/copy-bundle-to-spark.sh                 scp + sha256 verify + push companion scripts
  ./mac/transfer-secrets-to-spark.sh            scp .env files with chmod 600 + hash verify
  ./mac/migrate-workloads-to-spark.sh           rsync/clone repos referenced by jobs.json (--dry-run first)
  ./mac/migrate-hermes.sh                       rsync ~/.hermes/ (separate from workloads — not in jobs.json)
  ./mac/migrate-godmode.sh                      rsync ~/godmode/ (same — separate service host)

─ Spark side (ssh dgx-spark) ────────────────────────
  bash ~/openclaw-migration/restore-openclaw-on-spark.sh    restore state, stop running gateway
  bash ~/openclaw-migration/rewrite-mac-paths.sh            rewrite /Users/marcmunoz paths + broken-paths report
  bash ~/openclaw-migration/post-migration-fixups.sh        TZ + symlinks + chown + recreate venvs
  bash ~/openclaw-migration/deploy-agent-memory-server.sh   point agent-memory at rag-chromadb on :8003 + re-ingest
  bash ~/openclaw-migration/setup-mcp-server-services.sh    systemd --user services for agent-memory + hermes + godmode
  bash ~/openclaw-migration/verify-mcp-servers.sh           green/yellow/red per MCP server in mcporter.json
  bash ~/openclaw-migration/validate-payloads.sh            green/yellow/red per cron job
  bash ~/openclaw-migration/verify-openclaw-on-spark.sh     openclaw doctor + leak check + report summary
  bash ~/openclaw-migration/start-spark-gateway.sh          GUARDED start (refuses if checks fail)

─ Verification window (24-72 hours) ─────────────────
  Spark gateway running ─ watch logs ─ confirm cron jobs fire
  Mac OpenClaw stays archived/stopped ─ Mac client points at Spark gateway
  Re-enable Mac autoskill cron ONLY if you want a parallel reference run:
    ./mac/restore-mac-autoskill-cron.sh
  When Spark has been clean for 24+ hrs and you trust it: proceed to cutover

─ Mac side: permanent cutover (only after verification passes) ─
  ./mac/disable-mac-launchd-jobs.sh             unload OpenClaw + agent-memory + hermes + godmode + ngrok-mcp launchd plists
  ./mac/finalize-mac-cutover.sh                 archive Mac state + drop OpenClaw cron lines (REVERSIBLE)
```

If anything goes wrong, every step has a reversal:

```bash
./mac/restore-mac-autoskill-cron.sh   # undo the cron freeze
./mac/restore-mac-launchd-jobs.sh     # re-load Mac launchd jobs
./mac/start-openclaw-on-mac.sh        # bring Mac gateway back up
./mac/undo-mac-cutover.sh             # restore archived ~/.openclaw + crontab snapshot
```

If the Spark uses a custom OpenClaw home instead of `~/.openclaw`, set these before restore:

```bash
export OPENCLAW_HOME="/home/mxrcmunoz/Desktop/openclaw-home"
export OPENCLAW_STATE_TARGET="/home/mxrcmunoz/Desktop/openclaw-home/.openclaw"
export OPENCLAW_WORKSPACE_TARGET="/home/mxrcmunoz/Desktop/openclaw-home/.openclaw/workspace"
```

## Mac Remote Settings

If you want the Mac OpenClaw client to talk to the Spark gateway over LAN during migration, use:

- Spark host: `192.168.1.139`
- Gateway port: `18789`
- Gateway token: read it from the Spark file `~/Desktop/openclaw-home/.openclaw/openclaw.json`
- Spark LAN launcher: `/home/mxrcmunoz/Desktop/bin/ocgw-lan`

Start the Spark gateway in LAN mode:

```bash
/home/mxrcmunoz/Desktop/bin/ocgw-lan
```

Then on the Mac, connect using either of these patterns:

1. OpenClaw macOS app or client using the Spark gateway directly

```text
URL: ws://192.168.1.139:18789
Token: <gateway token from the Spark config>
```

2. SSH directly into the Spark and run the restore there

```bash
ssh mxrcmunoz@192.168.1.139
```

For migration itself, SSH is still the preferred transport. The LAN gateway is mainly useful if you want Mac-side agents or clients to coordinate against the Spark during the transition window.

## Recommended migration order

1. Stop the OpenClaw gateway on the Mac before bundling.
2. Confirm OpenClaw is runnable on the Spark before you move real state.
3. Create the transfer bundle on the Mac.
4. Copy the bundle to the Spark over SCP.
5. SSH into the Spark and restore the bundle there.
6. Run `openclaw doctor`.
7. Start the gateway on the Spark.
8. Run the Spark verification script.
9. Repoint the macOS app to the Spark using Remote over SSH.

## Safety notes

- Treat the bundle like a secrets archive.
- Prefer a private repo only for the scripts and docs, never for the generated bundle.
- Verify file ownership on the Spark matches the user that will run the gateway.
- If your current setup uses a non-default profile or custom `OPENCLAW_STATE_DIR`, set those explicitly when you run the scripts.
- Do a dry run on the Spark first with a fresh local OpenClaw config so you know the CLI, SSH, and gateway startup all work before you migrate secrets and sessions.

## Example

Bundle with a custom profile and workspace:

```bash
OPENCLAW_STATE_DIR="$HOME/.openclaw-work" \
OPENCLAW_WORKSPACE_DIR="$HOME/.openclaw/workspace-work" \
./mac/create-openclaw-transfer-bundle.sh
```

Copy to a specific host and folder:

```bash
SPARK_HOST=spark-ce3d.local \
SPARK_USER=mxrcmunoz \
REMOTE_DIR=/home/mxrcmunoz/migrations \
./mac/copy-bundle-to-spark.sh
```

## Should OpenClaw be working on the Spark first?

Yes. That is the safer order.

Before you migrate your real state, confirm on the Spark that:

- `openclaw --version` works
- `openclaw status` works
- `openclaw doctor` runs cleanly enough to complete
- you can start the gateway there
- you can SSH from the Mac to the Spark without prompts

That reduces the risk of mixing migration problems with installation problems. Treat the migration as a second step, not the first step.
