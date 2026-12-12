#!/bin/bash
# A temporary second worktree, for looking at or running another commit without
# touching this worktree's branch or uncommitted work.
#
#   temp-worktree.sh add [<commit>]   prints the new worktree's path; default: the upstream base
#   temp-worktree.sh remove <path>    deletes it, with whatever was installed or changed in it
#
# core/verification.md needs one twice: to rerun a failing test on the base, and to
# retake "before" evidence. `git worktree add` itself stays denied in a session
# (ship-gate.sh and each tool's permission list); those lists match text and cannot allow
# only the temporary kind, so the rules asked for a command the gate refused (2026-12-12). What this script can make is fixed: detached HEAD, never
# a branch, under the system temp folder. The folder carries this worktree's name, so
# task-cleanup.sh reports one that was left behind.
#
# remove only takes worktrees that add made (marked in their own git dir).
#
# Exit: 0 done; 1 remove failed; 2 usage, not a git worktree, unknown commit, or not ours.
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

usage() { echo "用法: $(basename "$0") add [<提交>] | remove <路径>" >&2; exit 2; }
die() { echo "temp-worktree: $1" >&2; exit 2; }
MARK="devflow-temp-worktree"

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
[ -n "$ROOT" ] || die "不在 git 工作区内"

case "${1:-}" in
  add)
    [ $# -le 2 ] || usage
    REV="${2:-}"
    case "$REV" in -*) usage ;; esac
    if [ -z "$REV" ]; then
      devflow_load_profile "$ROOT"
      REV="$(devflow_base_ref "$ROOT")" || die "解析不了上游基准，请写明提交"
    fi
    SHA="$(git -C "$ROOT" rev-parse -q --verify "$REV^{commit}" 2>/dev/null)" || die "没有这个提交：$REV"
    PARENT="$(mktemp -d "${TMPDIR:-/tmp}/devflow-$(basename "$ROOT").XXXXXX")" || die "建不了临时目录"
    PARENT="$(cd -P "$PARENT" && pwd -P)"
    DIR="$PARENT/worktree"
    if ! git -C "$ROOT" worktree add -q --detach "$DIR" "$SHA" >&2 \
      || ! : > "$(git -C "$DIR" rev-parse --absolute-git-dir)/$MARK"; then
      git -C "$ROOT" worktree remove --force "$DIR" 2>/dev/null
      rmdir "$PARENT" 2>/dev/null
      die "建临时工作区失败"
    fi
    echo "temp-worktree: ${REV}（${SHA}），没有装依赖；用完运行 $0 remove $DIR" >&2
    echo "$DIR"
    ;;
  remove)
    [ $# -eq 2 ] || usage
    DIR="$(git -C "$2" rev-parse --show-toplevel 2>/dev/null)" || DIR=""
    { [ -n "$DIR" ] && [ -f "$(git -C "$DIR" rev-parse --absolute-git-dir)/$MARK" ]; } \
      || die "不是本脚本建的临时工作区，不删：$2"
    COMMON="$(cd "$DIR" && cd "$(git rev-parse --git-common-dir)" && pwd -P)"
    git --git-dir="$COMMON" worktree remove --force "$DIR" || { echo "temp-worktree: 没删干净：$DIR" >&2; exit 1; }
    rmdir "$(dirname "$DIR")" 2>/dev/null
    echo "已删除临时工作区：$DIR"
    ;;
  *) usage ;;
esac
