#!/bin/bash
# Session-start load receipt.
#
#   session-start.sh --tool <claude|omp|...>     stdin: optional hook JSON ({"cwd", "model", "source", "session_id"})
#
# Shows the user one line and writes the same receipt to $GIT_DIR/dev-flow/receipt, which
# install/doctor.sh and scripts/flow-start.sh read without trusting the model
# (core/adapter-contract.md §5). Nothing reaches the model's context: most conversations
# in a workspace are not tasks, and what a task needs comes from scripts/flow-start.sh
# when the dev-flow skill starts one. Silent outside enabled workspaces.
# Never blocks: any failure -> exit 0 with whatever was printed.
set -u
trap 'exit 0' ERR
# shellcheck source=../lib/devflow.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/devflow.sh"

TOOL="unknown"
[ "${1:-}" = "--tool" ] && TOOL="${2:-unknown}"
INPUT=""
[ -t 0 ] || INPUT="$(cat 2>/dev/null)" || INPUT=""
field() {
  printf '%s' "$INPUT" | "$DEVFLOW_PY" -c 'import json,sys
try:
    v = json.loads(sys.stdin.read()).get(sys.argv[1])
    print(v if isinstance(v, str) else (v or {}).get("id", "") if isinstance(v, dict) else "")
except Exception: pass' "$1" 2>/dev/null
}
ROOT="$(field cwd)"; ROOT="${ROOT:-$PWD}"
MODEL="$(field model)"
devflow_enabled "$ROOT" || exit 0
devflow_load_profile "$ROOT"
STATE="$(devflow_state "$ROOT")"
mkdir -p "$STATE" 2>/dev/null

VERSION="$(git -C "$DEVFLOW_HOME" rev-parse --short HEAD 2>/dev/null || echo uncommitted)"
GAPS="$(sed -n 's/^不支持：//p' "$DEVFLOW_HOME/adapters/$TOOL/capabilities.md" 2>/dev/null | head -1)"
[ -n "$GAPS" ] || GAPS="（未找到 adapters/$TOOL/capabilities.md）"

# The skill cannot be auto-invoked (a model started it unasked, 2026-11-09), so the line says how.
if [ "$TOOL" = omp ]; then START="/skill:dev-flow"; else START="/dev-flow"; fi
LINE="dev-flow ${VERSION} · 工具 ${TOOL} · 项目 ${DEVFLOW_PROFILE:-?} · 门禁 ship-gate · 开工 ${START} · 本工具不支持：${GAPS}"
printf '%s\t%s\t%s\n' "$(date '+%F %T')" "$LINE" "${MODEL:-?}" > "$STATE/receipt" 2>/dev/null

# A new conversation starts outside the flow: active-card-context.sh stays silent until a
# card is set after this mark. Claude says when it is only resuming or compacting; omp does
# not, but a resumed session keeps its id (both measured 2026-11-09).
SID="$(field session_id)"
SOURCE="$(field source)"
case "$SOURCE" in
  resume|compact) ;;
  *) if [ "$SOURCE" = clear ] || [ -z "$SID" ] || [ "$SID" != "$(cat "$STATE/session-id" 2>/dev/null)" ]; then
       touch "$STATE/session-started" 2>/dev/null
     fi ;;
esac
# The card's owner (active-card.sh) is matched by session id. A /clear that keeps the id is
# still a new conversation, so it gives the card up.
if [ "$SOURCE" = clear ] && [ -n "$SID" ] && grep -qxF -- "$SID" "$STATE/active-card-owner" 2>/dev/null; then
  rm -f "$STATE/active-card-owner"
fi
if [ -n "$SID" ]; then printf '%s\n' "$SID" > "$STATE/session-id" 2>/dev/null; fi
# Compacting continues the same process, so it does not prove the hooks were loaded again.
if [ "$SOURCE" = compact ]; then devflow_mark_loaded "$STATE" "$SID" keep; else devflow_mark_loaded "$STATE" "$SID"; fi
find "$STATE/loaded" -type f -mtime +30 -delete 2>/dev/null || true

# For the user's eyes, never the model's context: with this line in context (it names the
# start command), omp's model went looking for the skill and started the flow unasked
# (measured 2026-11-09). Claude shows systemMessage to the user; the omp adapter puts
# plain stdout in its footer.
if [ "$TOOL" = claude ]; then
  "$DEVFLOW_PY" -c 'import json,sys; print(json.dumps({"systemMessage": sys.argv[1]}, ensure_ascii=False))' "【dev-flow 回执】$LINE"
else
  echo "【dev-flow 回执】$LINE"
fi
exit 0
