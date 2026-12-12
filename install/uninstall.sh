#!/bin/bash
# Remove dev-flow from one worktree and restore what install.sh replaced.
#
#   install/uninstall.sh --worktree <path>
#
# Restores CLAUDE.local.md and .claude/settings.local.json from
# $GIT_DIR/dev-flow/backup/ (a symlink comes back as the same symlink, an
# absent file stays absent), then moves the state directory aside to
# $GIT_DIR/dev-flow.uninstalled-<timestamp> instead of deleting it: review
# acks, stage marks and receipts stay inspectable. The project's card root is
# shared by every worktree of the project and is never touched.
set -u
# shellcheck source=../scripts/lib/devflow.sh
. "$(cd "$(dirname "$0")/../scripts/lib" && pwd -P)/devflow.sh"

WT=""
[ "${1:-}" = "--worktree" ] && WT="${2:-}"
[ -n "$WT" ] || { echo "用法: uninstall.sh --worktree <path>" >&2; exit 64; }
ROOT="$(git -C "$WT" rev-parse --show-toplevel 2>/dev/null)" || { echo "uninstall.sh: $WT 不是 git 工作区" >&2; exit 66; }
GD="$(git -C "$ROOT" rev-parse --absolute-git-dir)"
STATE="$GD/dev-flow"
[ -d "$STATE" ] || { echo "uninstall.sh: $ROOT 没有安装 dev-flow" >&2; exit 0; }
BACKUP="$STATE/backup"

restore() { # <dest path> <backup name>
  local dest="$1" name="$2"
  if [ -e "$BACKUP/$name.link" ]; then rm -f "$dest"; ln -s "$(cat "$BACKUP/$name.link")" "$dest"
  elif [ -e "$BACKUP/$name" ]; then rm -f "$dest"; cp -p "$BACKUP/$name" "$dest"
  elif [ -e "$BACKUP/$name.absent" ]; then rm -f "$dest"
  fi
}
# Install writes neither entry file any more, so one found now is the user's, unless it is
# what an older version generated. Keep it; the original stays in the renamed state directory.
restore_entry() { # <name>
  local f="$ROOT/$1"
  if { [ -e "$f" ] || [ -L "$f" ]; } && ! grep -qs 'dev-flow（本工作区）' "$f"; then
    [ -e "$BACKUP/$1.absent" ] || echo "保留了现在的 ${1}，没有用备份覆盖；安装前的原文件在状态目录的 backup/ 里"
    return 0
  fi
  restore "$f" "$1"
}
restore_entry CLAUDE.local.md
restore "$ROOT/.claude/settings.local.json" settings.local.json
restore_entry DEVFLOW.local.md
restore "$ROOT/.omp/config.yml" omp-config.yml
rmdir "$ROOT/.omp" 2>/dev/null || true
restore "$ROOT/.agents/hooks.json" agy-hooks.json
rmdir "$ROOT/.agents" 2>/dev/null || true
# Take back exactly the exclude lines install.sh added.
if [ -f "$STATE/added-excludes" ]; then
  EX="$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd -P)/info/exclude"
  "$DEVFLOW_PY" - "$EX" "$STATE/added-excludes" <<'PY'
import sys
ex, added = sys.argv[1], sys.argv[2]
drop = {l.strip() for l in open(added, encoding="utf-8") if l.strip()}
lines = open(ex, encoding="utf-8").read().split("\n")
open(ex, "w", encoding="utf-8").write("\n".join(l for l in lines if l.strip() not in drop))
PY
fi
mv "$STATE" "$GD/dev-flow.uninstalled-$(date +%Y%m%d-%H%M%S)"
echo "dev-flow 已从 $ROOT 卸载；原文件已恢复，状态目录改名保留在 $GD/"
