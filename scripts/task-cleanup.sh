#!/bin/bash
# Remove the current task's temporary files from one worktree.
#
#   task-cleanup.sh --worktree PATH [--dry-run]
#
# pr-with-cleanup.sh runs this after a PR write. Run it by hand only for a task
# that ends without a PR, when the user asks for its files to be cleared.
#
# What gets deleted is decided here and nowhere else: there is deliberately no
# argument that names a path, and no list filled in during the task. A list the
# agent keeps misses whatever the agent forgot to record, and a cleanup the agent
# runs step by step can stop halfway or reach further than it should.
#
# A worktree holds one task at a time (see active-card.sh), so "this task's files"
# is "this worktree's temp locations". The exception is .playwright-mcp/, which any
# browser started in this worktree writes to, dev-flow or not: there only files changed
# after this task started (active-card-since, else the card pointer's own time) are its
# own. Older ones are left and listed; with neither time known, all are left (2026-12-12:
# four files of unknown origin were deleted and their names never printed). Another
# session's browser files written while this task ran still cannot be told apart.
#   $GIT_DIR/dev-flow/tmp/                        hand-made temp files, dispatcher output
#   <worktree>/.playwright-mcp/                   browser snapshots, logs, screenshots
#   $DEVFLOW_STATE_DIR/transport/<worktree-key>/  review prompts left by a killed dispatch
#
# Screenshots may be the only copy of evidence: with an active card they move to
# the card's assets/playwright/ first. Light tasks have no card, so they go too.
# The full list of browser files is appended to $GIT_DIR/dev-flow/cleanup-files.log before they are deleted.
#
# Refuses a location that is a symlink, sits directly under a symlink, or overlaps
# the card folders. Everything else is untouched, including review fingerprints,
# ledgers and metrics. Files of this task found in the system temp folders are only
# reported: those folders are shared.
#
# Exit: 0 clean; 1 something could not be removed or was refused; 2 usage or not an
# enabled worktree; 3 a review is still running for this worktree, nothing touched.
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

usage() {
  echo "Usage: $(basename "$0") --worktree PATH [--dry-run]"
}

WORKTREE="" DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --worktree) [ $# -ge 2 ] || { usage >&2; exit 2; }; WORKTREE="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
[ -n "$WORKTREE" ] || { usage >&2; exit 2; }

ROOT="$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
if [ -z "$ROOT" ] || ! devflow_enabled "$ROOT"; then
  echo "task-cleanup: refused: ${ROOT:-$WORKTREE} is not a dev-flow enabled worktree" >&2
  exit 2
fi
CALLER_ROOT="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)" || CALLER_ROOT=""
if [ "$CALLER_ROOT" != "$ROOT" ]; then
  echo "task-cleanup: run from the target worktree ($ROOT); current worktree is ${CALLER_ROOT:-none}" >&2
  exit 2
fi
devflow_load_profile "$ROOT"

NAME="$(basename "$ROOT")"
STATE="$(devflow_state "$ROOT")"
TRANSPORT_ROOT="${DEVFLOW_TRANSPORT_DIR:-$DEVFLOW_STATE_DIR/transport}"
PLAYWRIGHT_DIR="$ROOT/.playwright-mcp"

# The active card, unless the pointer is the fixed Light checklist.
CARD=""
if [ -s "$STATE/active-card" ]; then
  candidate="$(cat "$STATE/active-card")"
  [ -f "$candidate/requirement.md" ] && CARD="$candidate"
fi
CARD_ID=""
[ -n "$CARD" ] && CARD_ID="$(basename "$CARD" | sed -nE 's/^([A-Za-z]+-[0-9]{4}-[0-9]{4}).*/\1/p')"

# Matches by name, so a same-named worktree's review also holds this one back.
review_running() {
  ps -axo command= 2>/dev/null | awk -v n="$NAME" '/review-dispatch\.sh/ {
    for (i = 1; i < NF; i++) if ($i == "--worktree") {
      p = $(i + 1); sub(/\/+$/, "", p); k = split(p, a, "/"); if (a[k] == n) f = 1
    }
  } END { exit !f }'
}

real_path() {
  if [ -d "$1" ]; then (cd -P "$1" && pwd -P); else printf '%s' "$1"; fi
}

overlaps() {
  case "$1/" in "$2"/*) return 0 ;; esac
  case "$2/" in "$1"/*) return 0 ;; esac
  return 1
}

touches_cards() {
  local target protected
  target="$(real_path "$1")"
  for protected in "${DEVFLOW_ARTIFACT_ROOT:-}" "$CARD"; do
    [ -n "$protected" ] || continue
    overlaps "$target" "$(real_path "$protected")" && return 0
  done
  return 1
}

# Moves, never overwrites: two tasks can reuse a screenshot name. $2: the task-start file.
keep_screenshots() {
  [ -n "$CARD" ] || return 0
  local dest="$CARD/assets/playwright"
  find "$1" -type f -name '*.png' -newer "$2" -print0 | while IFS= read -r -d '' file; do
    mkdir -p "$dest" || exit 1
    base="$(basename "$file")"
    to="$dest/$base"; n=1
    while [ -e "$to" ]; do to="$dest/${base%.png}-$n.png"; n=$((n + 1)); done
    mv "$file" "$to" || exit 1
  done
}

FAILED=0
# 0: exists and may be cleaned.
usable() {
  local dir="$1"
  [ -e "$dir" ] || [ -L "$dir" ] || return 1
  if [ -L "$dir" ] || [ -L "$(dirname "$dir")" ] || [ ! -d "$dir" ]; then
    echo "task-cleanup: refused (not a plain directory, or under a symlink): $dir" >&2
    FAILED=1; return 1
  fi
  if touches_cards "$dir"; then
    echo "task-cleanup: refused (overlaps the card folders): $dir" >&2
    FAILED=1; return 1
  fi
  return 0
}

clean_location() {
  local dir="$1" count
  usable "$dir" || return 0
  count="$(find "$dir" -mindepth 1 2>/dev/null | wc -l | tr -d ' ')"
  [ "$count" -gt 0 ] || return 0
  if [ "$DRY" -eq 1 ]; then
    echo "将清理: ${dir}（${count} 项）"
    return 0
  fi
  find "$dir" -mindepth 1 -delete 2>/dev/null
  if [ -n "$(find "$dir" -mindepth 1 -print -quit 2>/dev/null)" ]; then
    echo "task-cleanup: not fully removed: $dir" >&2
    FAILED=1; return 0
  fi
  echo "已清理: ${dir}（${count} 项）"
}

list_names() {
  printf '%s\n' "$1" | head -n 20 | sed 's/^/  /'
  [ "$(count_names "$1")" -le 20 ] || echo "  ……（只列前 20 条）"
}
count_names() { if [ -n "$1" ]; then printf '%s\n' "$1" | wc -l | tr -d ' '; else echo 0; fi; }

clean_playwright() {
  local dir="$PLAYWRIGHT_DIR" since="" f mine="" kept
  usable "$dir" || return 0
  for f in "$STATE/active-card-since" "$STATE/active-card"; do
    [ -f "$f" ] && { since="$f"; break; }
  done
  if [ -n "$since" ]; then
    mine="$(find "$dir" -mindepth 1 ! -type d -newer "$since" 2>/dev/null)"
    kept="$(find "$dir" -mindepth 1 ! -type d ! -newer "$since" 2>/dev/null)"
  else
    kept="$(find "$dir" -mindepth 1 ! -type d 2>/dev/null)"
  fi
  if [ -n "$mine" ]; then
    if [ "$DRY" -eq 1 ]; then echo "将清理: ${dir}（$(count_names "$mine") 项）"; else echo "清理: ${dir}（$(count_names "$mine") 项）"; fi
    list_names "$mine"
  fi
  if [ -n "$kept" ]; then
    if [ -n "$since" ]; then echo "保留: ${dir} 里 $(count_names "$kept") 项早于本任务开始，分不出是谁的，没有删："
    else echo "保留: ${dir} 里 $(count_names "$kept") 项，不知道本任务何时开始，没有删："; fi
    list_names "$kept"
  fi
  { [ "$DRY" -eq 0 ] && [ -n "$mine" ]; } || return 0
  printf '%s\n' "$(date '+%F %T')" "$mine" >> "$STATE/cleanup-files.log" 2>/dev/null
  if ! keep_screenshots "$dir" "$since"; then
    echo "task-cleanup: could not move screenshots to the card, left in place: $dir" >&2
    FAILED=1; return 0
  fi
  find "$dir" -mindepth 1 ! -type d -newer "$since" -delete 2>/dev/null
  find "$dir" -mindepth 1 -type d -empty -delete 2>/dev/null
  if [ -n "$(find "$dir" -mindepth 1 ! -type d -newer "$since" -print -quit 2>/dev/null)" ]; then
    echo "task-cleanup: not fully removed: $dir" >&2
    FAILED=1
  fi
}

report_leftovers() {
  local found
  found="$(
    for dir in /tmp "${TMPDIR:-}"; do
      [ -n "$dir" ] && [ -d "$dir" ] || continue
      for key in "$CARD_ID" "$NAME"; do
        [ -n "$key" ] || continue
        find "${dir%/}/" -mindepth 1 -maxdepth 1 -name "*$key*" 2>/dev/null
      done
    done | sort -u
  )"
  [ -n "$found" ] || return 0
  echo "系统临时目录里名字带本任务标识的文件（共用目录，只报告不删除，请确认后手动处理）:"
  printf '%s\n' "$found" | head -n 20 | sed 's/^/  /'
  [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" -le 20 ] || echo "  ……（只列前 20 条）"
}

if review_running; then
  if [ "$DRY" -eq 0 ]; then
    echo "task-cleanup: 本工作区还有审查在跑，这次没有清理；审查结束后重跑: $0 --worktree $ROOT" >&2
    exit 3
  fi
  echo "注意: 本工作区还有审查在跑，实际清理会被拒绝。"
fi

clean_location "$STATE/tmp"
clean_playwright
clean_location "$TRANSPORT_ROOT/$(devflow_worktree_key "$ROOT")"
report_leftovers
exit "$FAILED"
