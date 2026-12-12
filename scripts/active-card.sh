#!/bin/bash
# Active-card pointer — one "current task card" per worktree.
#
#   active-card.sh set <card-dir>   write the card dir's absolute path to $GIT_DIR/dev-flow/active-card
#   active-card.sh light            Light tier (no card, no folder): point at the fixed
#                                   core/templates/light/ checklist; the same hook injects it
#   active-card.sh show             print the pointer (exit 1, no output, when unset)
#   active-card.sh clear            remove the pointer and the Light raw request (task done / before switching cards)
#   active-card.sh raw --start      Light: start $GIT_DIR/dev-flow/light-raw-request.md with the
#                                   user's request read verbatim from stdin (replaces the previous task's)
#   active-card.sh raw              Light: append one more verbatim user sentence about scope (stdin),
#                                   timestamped; never rewrites earlier entries
#
# The raw request is what the code review checks every new visible item against
# when a Light UI change takes the diff-audited channel (core/verification.md「两种比较」,
# 2026-12-05). Append-only, so something the user agreed to later is on file and
# is not judged unauthorized; the file is the user's words, never a paraphrase.
#
# The pointer lives in the worktree's git dir, travels with the worktree and is
# never committed. Consumers: hooks/active-card-context.sh (per-turn checklist
# injection) and the session-start self-check.
#
# Why a pointer at all (old flow, 2026-09-03): a card's decision file and
# checklist ended up in a temp dir and could not be found from the next session.
# Ruling: task files live in the card folder, and the checklist is visible
# every turn.
#
# set / light also write $GIT_DIR/dev-flow/active-card-owner: the id of the session
# whose shell ran this. The per-turn hook then injects only into that session, so
# another conversation in the same worktree (or an omp subagent) neither receives this
# task's checklist nor switches it off by starting (2026-12-02). One id only, the
# innermost tool's: omp started from a Claude Code shell also carries the parent's
# CLAUDE_CODE_SESSION_ID (measured 2026-12-02), which names the parent session, not
# this one, so PI_SESSION_ID wins when both are set. (The reverse nesting, Claude Code
# started from an omp shell, would record the omp id and leave that Claude session
# without the checklist; neither tool is used that way.) No id -> no owner file, and
# the hook falls back to the worktree-wide session-start mark.
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

STATE="$(devflow_state "$PWD")" || { echo "active-card.sh: 不在 git worktree 内" >&2; exit 2; }
mkdir -p "$STATE" || exit 2
PTR="$STATE/active-card"
OWNER="$STATE/active-card-owner"
LIGHT_DIR="$DEVFLOW_HOME/core/templates/light"
RAW="$STATE/light-raw-request.md"

# Write via temp + mv: the hook reads the pointer every turn.
write_ptr() {
  local tmp="$PTR.tmp.$$"
  printf '%s\n' "$1" > "$tmp" && mv -f "$tmp" "$PTR" || { rm -f "$tmp"; echo "active-card.sh: 写指针失败" >&2; return 2; }
}
# Written before the pointer. Any failure leaves no owner file: the hook then uses the
# worktree-wide rule instead of going silent.
write_owner() {
  local id="${PI_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}}" tmp="$OWNER.tmp.$$"
  if [ -n "$id" ] && printf '%s\n' "$id" > "$tmp" && mv -f "$tmp" "$OWNER"; then return 0; fi
  rm -f "$tmp" "$OWNER"
}

case "${1:-}" in
  set)
    DIR="${2:-}"
    [ -n "$DIR" ] || { echo "用法: active-card.sh set <card-dir>" >&2; exit 2; }
    DIR="$(cd "$DIR" 2>/dev/null && pwd -P)" || { echo "active-card.sh: 目录不存在: ${2}" >&2; exit 2; }
    [ -f "$DIR/requirement.md" ] || { echo "active-card.sh: $DIR 里没有 requirement.md，不是卡目录" >&2; exit 2; }
    write_owner
    write_ptr "$DIR" || exit 2
    echo "活动卡 → $DIR"
    [ -f "$DIR/checklist.md" ] || echo "提示: 该卡还没有 checklist.md，从 $DEVFLOW_HOME/core/templates/checklist.md 复制一份" >&2
    ;;
  light)
    [ -f "$LIGHT_DIR/checklist.md" ] || { echo "active-card.sh: 找不到 Light 清单 $LIGHT_DIR/checklist.md" >&2; exit 2; }
    write_owner
    write_ptr "$LIGHT_DIR" || exit 2
    echo "Light 清单已挂载 → $LIGHT_DIR/checklist.md（固定内容，每轮注入；任务契约留在对话里的 inline [PLAN]）"
    ;;
  show)
    [ -s "$PTR" ] || exit 1
    cat "$PTR"
    ;;
  clear)
    rm -f "$PTR" "$OWNER" "$RAW"
    echo "活动卡指针已清除"
    ;;
  raw)
    [ "${2:-}" = "" ] || [ "${2:-}" = "--start" ] || { echo "用法: active-card.sh raw [--start] < 用户原话" >&2; exit 2; }
    [ ! -t 0 ] || { echo "active-card.sh raw: 从标准输入读用户原话（例如 <<'EOF' ... EOF），不要转述" >&2; exit 2; }
    TEXT="$(cat)"
    [ -n "${TEXT//[[:space:]]/}" ] || { echo "active-card.sh raw: 原话为空" >&2; exit 2; }
    if [ "${2:-}" = "--start" ]; then
      { printf '# Light 原始需求（逐字，只追加）\n\n## 开工原文 %s\n\n%s\n' "$(date -u +%FT%TZ)" "$TEXT"; } > "$RAW.tmp.$$" \
        && mv -f "$RAW.tmp.$$" "$RAW" || { rm -f "$RAW.tmp.$$"; echo "active-card.sh: 写不进 $RAW" >&2; exit 2; }
      echo "已记开工原文 → $RAW"
    else
      [ -s "$RAW" ] || { echo "active-card.sh raw: 还没有开工原文，先用 raw --start" >&2; exit 2; }
      printf '\n## 补充 %s\n\n%s\n' "$(date -u +%FT%TZ)" "$TEXT" >> "$RAW" || exit 2
      echo "已追加用户原话 → $RAW"
    fi
    ;;
  *)
    echo "用法: active-card.sh set <card-dir> | light | show | clear | raw [--start]" >&2; exit 2 ;;
esac
