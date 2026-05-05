#!/usr/bin/env bash
# Scan jobs.json for cron payloads that reference macOS-only tooling.
# These jobs CANNOT run on the Spark and must either:
#   1. Stay on the Mac (run a thin Mac-side openclaw scheduler for these only)
#   2. Be rewritten to use a Linux-equivalent
#   3. Be deleted if obsolete
#
# Output: a report listing each problem job with the offending tool and the
# job name so you can triage before cutover.

set -euo pipefail

STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
JOBS_JSON="${JOBS_JSON:-${STATE_DIR}/cron/jobs.json}"
REPORT="${REPORT:-${HOME}/.openclaw-migration-backup/mac-only-payloads-report.txt}"
mkdir -p "$(dirname "${REPORT}")"

# macOS-only tools to flag. The pattern must indicate a TOOL the script
# shells out to that ONLY exists on macOS — not descriptive prose, not a
# remote API, not a path convention.
#
# Removed (false positives):
#   - blooio / iMessage — Blooio is a cloud iMessage API, works from any OS via HTTP
#   - Library/Application Support — path convention, appears in prose
#   - /Applications/ — same; usually descriptive
MAC_ONLY_TOOLS=(
  "osascript"     # AppleScript runner
  "pbcopy"        # macOS clipboard write
  "pbpaste"       # macOS clipboard read
  "mdfind"        # Spotlight CLI
  "mdls"          # macOS metadata reader
  "say "          # text-to-speech (trailing space avoids matching the word "say")
  "open -a "      # opens macOS apps (trailing space avoids unrelated "open" usage)
  "automator"     # macOS workflow runner
  "AppleScript"
)

[[ -f "${JOBS_JSON}" ]] || { echo "no jobs.json at ${JOBS_JSON}" >&2; exit 1; }

echo "Auditing ${JOBS_JSON} for macOS-only tooling..."
echo

python3 - "${JOBS_JSON}" "${REPORT}" "${MAC_ONLY_TOOLS[@]}" <<'PY'
import json, sys, re

jobs_path, report_path = sys.argv[1:3]
patterns = sys.argv[3:]

data = json.load(open(jobs_path))
jobs = data.get("jobs", []) if isinstance(data, dict) else data

flagged = []  # (job_name, job_id, [(pattern, snippet)])
for job in jobs:
    if not isinstance(job, dict):
        continue
    name = job.get("name", "<unnamed>")
    jid = job.get("id", "<no id>")
    payload = json.dumps(job.get("payload", {})) if "payload" in job else json.dumps(job)
    hits = []
    for pat in patterns:
        # case-insensitive substring (cheaper than regex for this volume)
        idx = payload.lower().find(pat.lower())
        if idx == -1:
            continue
        # grab a 100-char window around the hit for context
        start = max(0, idx - 50)
        end = min(len(payload), idx + len(pat) + 50)
        snippet = payload[start:end].replace("\n", " ")
        hits.append((pat, snippet))
    if hits:
        flagged.append((name, jid, hits))

with open(report_path, "w") as out:
    out.write(f"# macOS-only payload audit\n")
    out.write(f"# Source: {jobs_path}\n")
    out.write(f"# Total jobs scanned: {len(jobs)}\n")
    out.write(f"# Jobs flagged: {len(flagged)}\n")
    out.write(f"#\n")
    out.write(f"# Flagged jobs reference macOS-only tooling and CANNOT run on the Spark.\n")
    out.write(f"# Triage options for each:\n")
    out.write(f"#   1. Keep on Mac (run a thin Mac-side openclaw for these only)\n")
    out.write(f"#   2. Rewrite to use a Linux equivalent (curl, dbus, etc.)\n")
    out.write(f"#   3. Delete if obsolete\n\n")
    if not flagged:
        out.write("(no jobs flagged — all payloads look portable)\n")
    for name, jid, hits in flagged:
        out.write(f"=== {name}\n")
        out.write(f"    id: {jid}\n")
        for pat, snippet in hits:
            out.write(f"    [{pat}]  ...{snippet}...\n")
        out.write("\n")

print(f"Scanned {len(jobs)} jobs, flagged {len(flagged)}.")
print(f"Report: {report_path}")
if flagged:
    print()
    print("Action: review the report and decide per-job whether to keep on Mac,")
    print("rewrite for Linux, or delete. Do this BEFORE finalize-mac-cutover.sh.")
PY
