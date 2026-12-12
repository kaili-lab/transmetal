#!/bin/bash
# Generate the diff a code reviewer is given.
#
#   review-diff.sh [--worktree PATH] [--paths FILE] [--stat]
#
# Prints, on stdout, the diff from merge-base(base ref, HEAD) to the working
# tree for the same path set review-ack.sh fingerprints: every path changed
# since the merge-base plus every untracked file, or exactly the paths in FILE
# (one worktree-relative path per line; pass the same file to
# `review-ack.sh record --paths`).
#
# Why a script: a plain `git diff <base>` leaves out untracked files, and the
# review runs before the commit, so a new file was never shown to the reviewer
# while the fingerprint covered it and the gate let it through (reproduced
# 2026-11-10). One path set for both closes that.
#
# --stat prints the per-file summary instead (new files listed as such).
# Read-only: no index change, no temp file. Exit: 0 printed (possibly empty);
# 1 not a git worktree or the base cannot be resolved; 64 usage.
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

WORKTREE="${PWD:-.}" SCOPE="" STAT=0
while [ $# -gt 0 ]; do
  case "$1" in
    --worktree) [ -n "${2:-}" ] || { echo "review-diff: --worktree 缺少取值" >&2; exit 64; }; WORKTREE="$2"; shift 2 ;;
    --paths) [ -n "${2:-}" ] || { echo "review-diff: --paths 缺少取值" >&2; exit 64; }; SCOPE="$2"; shift 2 ;;
    --stat) STAT=1; shift ;;
    *) echo "usage: review-diff.sh [--worktree PATH] [--paths FILE] [--stat]" >&2; exit 64 ;;
  esac
done
ROOT="$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null)" || { echo "review-diff: $WORKTREE 不是 git 工作区" >&2; exit 1; }
if [ -n "$SCOPE" ] && [ ! -r "$SCOPE" ]; then echo "review-diff: 读不了路径清单 $SCOPE" >&2; exit 64; fi
devflow_load_profile "$ROOT"
BASE_REF="$(devflow_base_ref "$ROOT")" || { echo "review-diff: 解析不了上游基准（DEVFLOW_BASE_REF / origin/HEAD）" >&2; exit 1; }
BASE="$(git -C "$ROOT" merge-base "$BASE_REF" HEAD 2>/dev/null)" || { echo "review-diff: 算不出 $BASE_REF 与 HEAD 的 merge-base" >&2; exit 1; }

# Pathspecs: the scope file's lines, taken literally; none = the whole worktree.
SPECS=()
if [ -n "$SCOPE" ]; then
  while IFS= read -r line; do
    [ -n "${line//[[:space:]]/}" ] || continue
    SPECS+=(":(literal)$line")
  done < "$SCOPE"
  [ "${#SPECS[@]}" -gt 0 ] || { echo "review-diff: 路径清单是空的：$SCOPE" >&2; exit 64; }
fi

cd "$ROOT" || exit 1
MODE=(); [ "$STAT" = 1 ] && MODE=(--stat)
if [ -n "$SCOPE" ] && git diff --quiet "$BASE" -- "${SPECS[@]}" \
   && [ -z "$(git ls-files --others --exclude-standard -- "${SPECS[@]}" | head -n 1)" ]; then
  echo "review-diff: 警告：路径清单 $SCOPE 里的路径一条改动都没有，输出是空的；核对清单是不是写错了" >&2
fi
git --no-pager diff ${MODE[@]+"${MODE[@]}"} "$BASE" -- ${SPECS[@]+"${SPECS[@]}"} || exit 1
# Untracked files, as "new file" diffs. --no-index exits 1 when the two sides
# differ, which is every time here.
while IFS= read -r -d '' path; do
  if [ "$STAT" = 1 ]; then
    printf ' %s | new file (untracked), %s lines\n' "$path" "$(wc -l < "$path" 2>/dev/null | tr -d ' ')"
  else
    git --no-pager diff --no-index -- /dev/null "$path"
  fi
done < <(git ls-files --others --exclude-standard -z -- ${SPECS[@]+"${SPECS[@]}"})
exit 0
