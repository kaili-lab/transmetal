#!/bin/bash
# Forward a lifecycle event to the project's own hook, if the profile defines one.
#
#   project-hook.sh <stop|session-end|post-tool>     stdin: the tool's hook JSON
#
# Runtime housekeeping (leftover dev servers, browsers, idle-cleanup activity
# stamps) is project-specific, so the core only forwards. The profile names a
# command per event:
#   DEVFLOW_STOP_HOOK, DEVFLOW_SESSION_END_HOOK, DEVFLOW_POST_TOOL_HOOK
# stdin is passed through unchanged and the exit code is returned unchanged
# (a project stop hook may exit 2 to ask the agent to keep going). No command
# configured, or workspace not enabled -> exit 0.
set -u
# shellcheck source=../lib/devflow.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/devflow.sh"

EVENT="${1:-}"
INPUT=""
[ -t 0 ] || INPUT="$(cat 2>/dev/null)" || INPUT=""
ROOT="$(printf '%s' "$INPUT" | "$DEVFLOW_PY" -c 'import json,sys
try: print(json.loads(sys.stdin.read()).get("cwd") or "")
except Exception: pass' 2>/dev/null)" || ROOT=""
ROOT="${ROOT:-$PWD}"
devflow_enabled "$ROOT" || exit 0
devflow_load_profile "$ROOT"
case "$EVENT" in
  stop) CMD="${DEVFLOW_STOP_HOOK:-}" ;;
  session-end) CMD="${DEVFLOW_SESSION_END_HOOK:-}" ;;
  post-tool) CMD="${DEVFLOW_POST_TOOL_HOOK:-}" ;;
  *) echo "project-hook.sh: unknown event '$EVENT'" >&2; exit 0 ;;
esac
[ -n "$CMD" ] || exit 0
cd "$ROOT" || exit 0
# shellcheck disable=SC2086  # the profile value is a command line by design
printf '%s' "$INPUT" | $CMD
exit $?
