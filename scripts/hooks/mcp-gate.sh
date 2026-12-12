#!/bin/bash
# dev-flow MCP gate — runs before every MCP tool call (Claude PreToolUse, matcher `mcp__.*`).
#
# ship-gate.sh only sees shell commands. A code-hosting MCP server (GitHub,
# GitLab, ...) can create, update or merge a pull request and write files to a
# branch without any shell command, which would go around the fingerprint. MCP
# merge tools are denied too: per-call confirmation is configured only for the
# shell `gh pr merge` (Claude `ask`, omp `prompt`), so merges go through the
# shell. The omp adapter blocks its `github` tool for the same reason.
#
# Input: the PreToolUse JSON on stdin ({"tool_name": "mcp__<server>__<tool>", "cwd": ...}).
# Output: exit 0 = allow, exit 2 + stderr = deny.
#
# Matching is on the tool's own name, by the plain names these servers use;
# reads, comments and reviews pass. A server that names its tools differently is
# not recognized (core/design-principles.md §6: plain forms only). Fail posture:
# internal errors allow.
set -u
# shellcheck source=../lib/devflow.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/devflow.sh"

AUDIT_LOG="${DEVFLOW_SHIP_GATE_AUDIT_LOG:-$DEVFLOW_STATE_DIR/ship-gate-audit.log}"
INPUT="$(cat 2>/dev/null)" || INPUT=""
[ -n "$INPUT" ] || exit 0
field() {
  printf '%s' "$INPUT" | "$DEVFLOW_PY" -c 'import json,sys
try: print(json.loads(sys.stdin.read()).get(sys.argv[1]) or "")
except Exception: pass' "$1" 2>/dev/null
}
NAME="$(field tool_name)" || NAME=""
DIR="$(field cwd)" || DIR=""
DIR="${DIR:-$PWD}"
case "$NAME" in mcp__*) : ;; *) exit 0 ;; esac
devflow_enabled "$DIR" || exit 0

TOOL="$(printf '%s' "${NAME##*__}" | tr '[:upper:]' '[:lower:]')"
# deny <code> <message>. A one-argument call still denies: under `set -u` a bare "$2"
# would exit 1, which the tool treats as a non-blocking error.
deny() {
  if [ $# -lt 2 ]; then set -- unknown "${1:-dev-flow mcp-gate: denied}"; fi
  mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null \
    && printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "deny:$1" "$DIR" "$NAME" "$(devflow_caller)" >> "$AUDIT_LOG" 2>/dev/null
  printf '%s\n' "$2" >&2
  exit 2
}
case "$TOOL" in
  merge_pull_request|merge_merge_request|accept_merge_request|enable_pull_request_auto_merge|enable_auto_merge)
    deny mcp-merge "dev-flow：MCP 工具（${NAME}）合并 PR 不会逐次请你确认，被拒。要合并请在 shell 里用 gh pr merge，客户端会弹窗请你确认；或在代码托管平台上合并。" ;;
  create_pull_request|create_pull_request_with_copilot|update_pull_request|update_pull_request_branch|create_merge_request|update_merge_request|save_merge_request|push_files|create_or_update_file|delete_file|add_commit)
    deny mcp-pr-write "dev-flow：MCP 工具（${NAME}）写 PR 或直接往分支写文件，不经过 ship 门禁。push 用 shell 里的 git push，写 PR 用 $DEVFLOW_HOME/scripts/pr-with-cleanup.sh --worktree <target> create|edit ...。" ;;
esac
exit 0
