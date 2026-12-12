# shellcheck shell=bash
# Card checks shared by pr-with-cleanup.sh (the gate) and ship-preflight.sh (the
# read-only summary), so both read the active card the same way. Source after lib/devflow.sh.

# Test Scenarios that carry an acceptance id (「对应 A1」) and Result: skip.
# Prints one indented line per scenario; nothing when none. $1 = requirement.md
# (workflow.md 第 8 步; one task pre-wrote「工具不可用则 skip」and shipped).
devflow_card_skipped() {
  awk '
    function flush() { if (blk != "" && blk ~ /对应[^。]*[A-Z][0-9]/ && blk ~ /Result:[[:space:]]*skip/) print "  " first; blk = "" }
    /^## / { flush(); ins = ($0 ~ /^## Test Scenarios/); next }
    !ins { next }
    /^- / { flush(); first = $0; blk = $0; next }
    /^[[:space:]]+/ { if (blk != "") blk = blk " " $0; next }
    { flush() }
    END { flush() }
  ' "$1"
}

# Card id from requirement.md front matter; empty when absent. $1 = requirement.md
devflow_card_id() {
  awk '/^---[[:space:]]*$/ { n++; next } n == 1 && /^id:/ { sub(/^id:[[:space:]]*/, ""); gsub(/[[:space:]"]/, ""); print; exit }' "$1"
}

# Is there a task row for card $2 in metrics dir $1 (metrics.jsonl + archive/*.jsonl)?
# Prints found | missing; non-zero exit when the metrics cannot be read.
devflow_card_metrics_row() {
  "$DEVFLOW_PY" -I - "$1" "$2" <<'PY' 2>/dev/null
import glob, json, os, sys
mdir, cid = sys.argv[1], sys.argv[2]
files = [os.path.join(mdir, "metrics.jsonl")] + sorted(glob.glob(os.path.join(mdir, "archive", "*.jsonl")))
for f in files:
    if not os.path.exists(f):
        continue
    for line in open(f, encoding="utf-8"):
        try:
            r = json.loads(line)
        except ValueError:
            continue
        t = str(r.get("task", ""))
        if "stage" not in r and (t == cid or t.startswith(cid + "-")):
            print("found")
            sys.exit(0)
print("missing")
PY
}
