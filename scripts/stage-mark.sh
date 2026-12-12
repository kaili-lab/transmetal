#!/bin/bash
# stage-mark.sh — stage marks for per-stage timing.
#
#   stage-mark.sh <stage>     stage ∈ intake solution build review ship
#
# Prints one receipt line and appends the same line to
# $GIT_DIR/dev-flow/stage-marks.log. The old flow relied on the command
# appearing in the Claude transcript; that only works for tools whose
# transcripts a parser understands. A file works for every tool.
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

STAGES="intake solution build review ship"
s="${1:-}"
case " $STAGES " in
  *" $s "*) : ;;
  *) echo "stage-mark: 未知阶段「${s}」；可选: $STAGES" >&2; exit 64 ;;
esac
LINE="[stage-mark] $s $(date -u +%FT%TZ) branch=$(devflow_branch_key "$PWD") caller=$(devflow_caller)"
echo "$LINE"
STATE="$(devflow_state "$PWD")" && mkdir -p "$STATE" 2>/dev/null && printf '%s\n' "$LINE" >> "$STATE/stage-marks.log" 2>/dev/null
# When the task really started: "before" screenshots are taken before its card is set.
# active-card.sh takes this over as the start time task-cleanup.sh uses.
[ "$s" != intake ] || [ ! -d "${STATE:-}" ] || { rm -f "$STATE/intake-started"; : > "$STATE/intake-started"; } 2>/dev/null
exit 0
