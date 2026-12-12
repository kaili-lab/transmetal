#!/bin/bash
# Per-turn checklist injection.
#
# Prints the active card's checklist.md (max 60 lines) and then the flow-level
# action rules (core/templates/checklist-rules.md). Each adapter decides how
# that stdout reaches the model: Claude's UserPromptSubmit hook passes it
# through as context; the omp extension wraps it into a before_agent_start
# message. This script only prints.
#
# Not a gate, never blocks: pointer missing, file missing, any internal error
# -> silent exit 0. The 60-line cap matches templates/checklist.md's own
# contract (old flow, 2026-09-18: contract 60 but truncation 80 left a silent
# degradation band).
#
# Workspace: the hook input's "cwd" field when present, else $PWD. Not
# CLAUDE_PROJECT_DIR: a nested launch inherits the outer tool's value and would
# inject another worktree's card.
set -u
trap 'exit 0' ERR
# shellcheck source=../lib/devflow.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/devflow.sh"

INPUT=""
[ -t 0 ] || INPUT="$(cat 2>/dev/null)" || INPUT=""
field() {
  printf '%s' "$INPUT" | "$DEVFLOW_PY" -c 'import json,sys
try: v = json.loads(sys.stdin.read()).get(sys.argv[1]); print(v if isinstance(v, str) else "")
except Exception: pass' "$1" 2>/dev/null
}
ROOT=""; SID=""
if [ -n "$INPUT" ]; then
  ROOT="$(field cwd)" || ROOT=""
  SID="$(field session_id)" || SID=""
fi
ROOT="${ROOT:-$PWD}"
devflow_enabled "$ROOT" || exit 0

STATE="$(devflow_state "$ROOT")"
# This hook firing shows the session has the gates. It covers a session id that changed without
# a session-start event (omp switching sessions in one process) and sessions older than the record.
devflow_mark_loaded "$STATE" "$SID" keep
PTR="$STATE/active-card"
[ -s "$PTR" ] || exit 0
# The pointer outlives sessions and is shared by every conversation in this worktree.
# When active-card.sh recorded which session set it and this tool says which session is
# asking, only that session gets the checklist (2026-12-02): a discussion opened beside
# a task, or an omp subagent, neither receives it nor switches it off by starting.
# Otherwise (no owner, or a tool that sends no session_id): the card must be newer than
# the last session start in this worktree. Setting a card re-arms it; when
# session-started is missing, -nt is true and the checklist is injected as before.
if [ -n "$SID" ] && [ -s "$STATE/active-card-owner" ]; then
  grep -qxF -- "$SID" "$STATE/active-card-owner" 2>/dev/null || exit 0
else
  [ "$PTR" -nt "$STATE/session-started" ] || exit 0
fi
CARD="$(head -n 1 "$PTR" 2>/dev/null || true)"
[ -n "$CARD" ] && [ -d "$CARD" ] || exit 0
CL="$CARD/checklist.md"
[ -f "$CL" ] || exit 0

MAX=60
# Read fully before printing: on failure stdout stays empty (no half header).
CONTENT="$(head -n "$MAX" "$CL" 2>/dev/null)" || exit 0
[ -n "$CONTENT" ] || exit 0
TOTAL="$(awk 'END{print NR}' "$CL" 2>/dev/null || echo 0)"
echo "【dev-flow 活动卡 checklist · 每轮注入】$CL"
printf '%s\n' "$CONTENT"
if [ "${TOTAL:-0}" -gt "$MAX" ]; then
  echo "…（checklist 共 ${TOTAL} 行，已截到 ${MAX} 行：它的契约是 ≤ 60 行，先精简再继续）"
fi
RULES="$DEVFLOW_HOME/core/templates/checklist-rules.md"
if [ -f "$RULES" ]; then
  RULES_CONTENT="$(head -n 20 "$RULES" 2>/dev/null)" || RULES_CONTENT=""
  if [ -n "$RULES_CONTENT" ]; then
    echo "【dev-flow 动作型规则 · 每轮注入】$RULES"
    printf '%s\n' "$RULES_CONTENT"
  fi
fi
exit 0
