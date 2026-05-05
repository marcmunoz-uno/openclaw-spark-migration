#!/usr/bin/env bash
# Validate every cron job's payload after migration.
#
# For each job:
#   - bash -n any shell snippet (catches syntax errors)
#   - command -v every binary referenced (catches missing tools)
#   - test -e every file/dir path referenced (catches missing files)
#
# Outputs a green/yellow/red report. Doesn't modify anything.

set -euo pipefail

if [[ -n "${OPENCLAW_HOME:-}" ]]; then
  STATE_DIR="${OPENCLAW_STATE_TARGET:-${OPENCLAW_HOME%/}/.openclaw}"
else
  STATE_DIR="${OPENCLAW_STATE_TARGET:-$HOME/.openclaw}"
fi

JOBS_JSON="${STATE_DIR}/cron/jobs.json"
REPORT="${REPORT:-${STATE_DIR}/payload-validation-$(date +%Y%m%d-%H%M%S).txt}"

[[ -f "${JOBS_JSON}" ]] || { echo "no jobs.json at ${JOBS_JSON}" >&2; exit 1; }

echo "Validating payloads in ${JOBS_JSON}"
echo "Report: ${REPORT}"
echo

python3 - "${JOBS_JSON}" "${REPORT}" <<'PY'
import json, os, re, shutil, subprocess, sys

jobs_path, report_path = sys.argv[1:3]
data = json.load(open(jobs_path))
jobs = data.get("jobs", []) if isinstance(data, dict) else data

# Patterns to extract from payloads
BIN_RE = re.compile(r"(?:^|\s|;|&&|\|\||\$\(|`)([a-zA-Z][\w.-]{2,})(?=\s|$)")
PATH_RE = re.compile(r"(/(?:home|Users|opt|var|tmp|etc)/[A-Za-z0-9_./\\-]+)")
SHELL_BLOCK_RE = re.compile(r"```(?:bash|sh)?\n(.*?)\n```", re.DOTALL)

# Common shell builtins / keywords we should NOT flag as missing tools
SHELL_BUILTINS = {
    "if","then","else","elif","fi","for","do","done","while","until","case","esac",
    "function","return","exit","break","continue","echo","cd","pwd","export","set",
    "unset","alias","source","read","test","true","false","let","local","declare",
    "trap","exec","eval","shift","getopts","ulimit","umask","wait","time","help",
    "and","or","not","in","then","new","var","const","let","import","from","as",
    "this","def","class","print","len","str","int","list","dict","range","with",
    "try","except","finally","raise","yield","async","await","lambda","return",
    "the","a","an","is","are","was","were","be","been","being","have","has","had",
    "this","that","these","those","I","you","we","they","it","what","which","who",
    "where","when","why","how","all","any","each","every","some","most","more","less",
    "and","or","but","not","if","then","else","when","where","while","because","since",
    "make","get","set","run","use","using","read","write","add","remove","update","delete",
    "create","check","verify","ensure","start","stop","restart","stop","kill","wait",
    "yes","no","ok","done","fail","success","error","warning","info","debug","note",
    "log","output","input","data","file","dir","path","url","host","port","user","password",
    "key","value","name","type","size","count","total","sum","avg","mean","max","min",
    "last","first","next","prev","new","old","current","previous","initial","final",
    "json","yaml","toml","csv","xml","html","md","txt","py","js","ts","sh","bash",
    "true","false","null","none","undefined","nan","inf",
    "Note","NOTE","WARNING","Critical","Important","TODO","FIXME","XXX","HACK",
    "src","dst","tgt","val","tmp","cur","prev","new","arg","args","arr","obj","fn","cb",
    "stdout","stderr","stdin",
}

def find_shell_blocks(text):
    """Return list of fenced ```bash blocks for syntax validation."""
    return [m.group(1) for m in SHELL_BLOCK_RE.finditer(text)]

def find_referenced_binaries(text):
    """Heuristic: tokens that look like bin names AND appear at command position."""
    candidates = set()
    # Look at each line individually so we can identify command position
    for line in text.split("\n"):
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        # First token after $ ` && ; | etc. is likely a command
        for m in re.finditer(r"(?:^|;|&&|\|\||\$\(|`)\s*([a-zA-Z][\w.-]{2,})\b", s):
            tok = m.group(1)
            if tok in SHELL_BUILTINS:
                continue
            candidates.add(tok)
    return candidates

def find_referenced_paths(text):
    """Absolute paths starting with /home, /Users, /opt, /var, /tmp, /etc."""
    paths = set()
    for m in PATH_RE.finditer(text):
        p = m.group(1).rstrip(".,);")
        # Skip very short / common false positives
        if len(p) < 8:
            continue
        paths.add(p)
    return paths

def shell_syntax_ok(snippet):
    """Run bash -n on the snippet. Returns (ok, error_msg)."""
    try:
        r = subprocess.run(["bash", "-n"], input=snippet, capture_output=True, text=True, timeout=5)
        return (r.returncode == 0, r.stderr.strip())
    except Exception as e:
        return (False, str(e))

results = []  # (level, name, jid, [issues])
totals = {"green": 0, "yellow": 0, "red": 0}

for job in jobs:
    if not isinstance(job, dict):
        continue
    name = job.get("name", "<unnamed>")
    jid = job.get("id", "<no id>")
    payload_text = json.dumps(job.get("payload", {})) if "payload" in job else json.dumps(job)
    issues = []

    # 1. Shell syntax check on any fenced bash blocks
    for snippet in find_shell_blocks(payload_text):
        ok, err = shell_syntax_ok(snippet)
        if not ok:
            issues.append(("syntax", err[:160]))

    # 2. Missing binaries
    for binname in find_referenced_binaries(payload_text):
        # Skip if the token also appears as a function/variable definition in the payload
        if shutil.which(binname):
            continue
        # Don't flag tokens that look like words in markdown prose (heuristic)
        if binname.lower() in SHELL_BUILTINS:
            continue
        # Skip very common false positives
        if binname in {"NOTE","Note","WARN","WARNING","TODO","FIXME","DONE",
                        "TIP","SUMMARY","EXAMPLE","Example","Suggested","Recommended",
                        "the","that","this","with","from","when","then","with","into",
                        "after","before","while","where","under","over","through"}:
            continue
        issues.append(("missing-bin", binname))

    # 3. Missing paths
    for p in find_referenced_paths(payload_text):
        if not os.path.exists(p):
            # We only flag /home/mxrcmunoz/* and /opt/* — others might be runtime-created
            if p.startswith(("/home/mxrcmunoz", "/opt/")):
                issues.append(("missing-path", p))

    if not issues:
        level = "green"
    elif any(c == "syntax" for c, _ in issues):
        level = "red"
    elif sum(1 for c, _ in issues if c == "missing-bin") > 5:
        level = "red"
    else:
        level = "yellow"

    totals[level] += 1
    results.append((level, name, jid, issues))

# Sort: red first, then yellow, then green
order = {"red": 0, "yellow": 1, "green": 2}
results.sort(key=lambda r: (order[r[0]], r[1]))

with open(report_path, "w") as out:
    out.write(f"# Payload validation report\n")
    out.write(f"# {totals['green']} green / {totals['yellow']} yellow / {totals['red']} red of {len(results)} jobs\n\n")
    for level, name, jid, issues in results:
        out.write(f"[{level.upper()}] {name}  ({jid})\n")
        # Dedupe identical issues
        seen = set()
        for cat, det in issues:
            key = (cat, det)
            if key in seen:
                continue
            seen.add(key)
            out.write(f"    {cat}: {det}\n")
        out.write("\n")

print(f"  green:  {totals['green']:>3}  jobs that pass all checks")
print(f"  yellow: {totals['yellow']:>3}  jobs with missing binaries or paths (may be runtime-resolved)")
print(f"  red:    {totals['red']:>3}  jobs with syntax errors or many missing dependencies")
print()
print(f"Full report: {report_path}")
print()
if totals["red"] > 0:
    print(f"Action: review the {totals['red']} red-level jobs before starting the gateway.")
    print(f"  bash spark/start-spark-gateway.sh  # will run regardless, but red jobs will fail when scheduled")
PY
