#!/bin/bash
# One command from a git project to an installed and checked dev-flow workspace.
#
#   install/setup.sh [--worktree <path>] [--profile <name>] [--tools claude,omp,agy]
#                    [--force]
#
# Safe to run again: it creates only what is missing, then refreshes and checks.
#   profile   default: the name this workspace is already installed under, else the
#             origin repository's name (every worktree of a repository shares one),
#             else the directory name
#   creates   $DEVFLOW_CONFIG_DIR/profiles/<name>/   from profiles/example, base branch filled in
#   runs      install.sh, then doctor.sh
#   --force   a workspace not yet under dev-flow that already has an entry file or hooks
#             belongs to something else, so setup stops there unless told otherwise.
#             install.sh backs the originals up; uninstall.sh restores them.
#
# Exit: 0 ready; 2 installed but doctor still reports FAIL; 64 usage;
#       65 stopped by the check above; 66 not a git workspace.
set -u
set -o pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=../scripts/lib/devflow.sh
. "$HERE/../scripts/lib/devflow.sh"

WT="$PWD" PROFILE="" TOOLS="claude,omp,agy" FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --worktree|--profile|--tools)
      [ $# -ge 2 ] || { echo "setup.sh: $1 缺少取值" >&2; exit 64; } ;;
  esac
  case "$1" in
    --worktree) WT="$2"; shift 2 ;;
    --profile) PROFILE="$2"; shift 2 ;;
    --tools) TOOLS="$2"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "setup.sh: 未知参数 $1" >&2; exit 64 ;;
  esac
done
ROOT="$(git -C "$WT" rev-parse --show-toplevel 2>/dev/null)" || { echo "setup.sh: $WT 不是 git 工作区" >&2; exit 66; }

# These values end up in a sourced file and in sed expressions, so only plain characters pass.
valid_name()  { case "$1" in ""|.*|*[!A-Za-z0-9._-]*) return 1 ;; esac; }
repo_name()   { local u="${1%/}"; u="${u##*[/:]}"; printf '%s' "${u%.git}"; }

if [ -z "$PROFILE" ]; then
  if devflow_enabled "$ROOT"; then
    PROFILE="$(devflow_profile_name "$ROOT")"
  else
    PROFILE="$(repo_name "$(git -C "$ROOT" remote get-url origin 2>/dev/null)")"
    [ -n "$PROFILE" ] || PROFILE="$(basename "$ROOT")"
  fi
fi
valid_name "$PROFILE" || { echo "setup.sh: 项目配置名只能用字母、数字、点、下划线、连字符：${PROFILE}（用 --profile 指定）" >&2; exit 64; }

# Before anything is written. The skill makes installing one sentence away, so a workspace
# that runs another flow must not be converted by accident.
if [ "$FORCE" = 0 ] && ! devflow_enabled "$ROOT"; then
  FOUND=""
  for f in CLAUDE.local.md DEVFLOW.local.md .omp/config.yml; do
    if [ -e "$ROOT/$f" ] || [ -L "$ROOT/$f" ]; then FOUND="$FOUND $f"; fi
  done
  # install.sh rebuilds hooks and permissions. Losing `allow` only means more prompts, and
  # Claude Code writes those itself; losing hooks, `deny` or `ask` removes a protection.
  if [ -f "$ROOT/.claude/settings.local.json" ] && "$DEVFLOW_PY" - "$ROOT/.claude/settings.local.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    p = d.get("permissions") or {}
    sys.exit(0 if d.get("hooks") or p.get("deny") or p.get("ask") else 1)
except Exception:
    sys.exit(0)  # unreadable: install.sh would discard it
PY
  then
    FOUND="$FOUND .claude/settings.local.json"
  fi
  if [ -f "$ROOT/.agents/hooks.json" ] && ! "$DEVFLOW_PY" -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); sys.exit(0 if isinstance(d, dict) else 1)' "$ROOT/.agents/hooks.json" 2>/dev/null; then
    FOUND="$FOUND .agents/hooks.json"
  fi
  if [ -n "$FOUND" ]; then
    echo "setup.sh: 没有安装。${ROOT} 还没接 dev-flow，但已有这些文件，可能属于另一套流程：$FOUND" >&2
    echo "  安装会替换或移走它们（原文件有备份，uninstall.sh 能恢复）。确认要这样做就加 --force。" >&2
    exit 65
  fi
fi

mkdir -p "$DEVFLOW_CONFIG_DIR/profiles"
PDIR="$DEVFLOW_CONFIG_DIR/profiles/$PROFILE"
if [ ! -e "$PDIR" ]; then
  BASE="$(devflow_base_ref "$ROOT")" || BASE=""
  case "$BASE" in *[!A-Za-z0-9._/-]*) BASE="" ;; esac
  cp -R "$DEVFLOW_HOME/profiles/example" "$PDIR"
  sed -e 's|^DEVFLOW_ARTIFACT_ROOT=.*|DEVFLOW_ARTIFACT_ROOT="$HOME/.local/share/dev-flow/'"$PROFILE"'"|' \
      -e 's|^DEVFLOW_BASE_REF=.*|DEVFLOW_BASE_REF='"$BASE"'|' \
      "$DEVFLOW_HOME/profiles/example/profile.env" > "$PDIR/profile.env"
  echo "新建项目配置：${PDIR}（上游基准：${BASE:-没解析出来}）"
fi

bash "$HERE/install.sh" --worktree "$ROOT" --profile "$PROFILE" --tools "$TOOLS" || exit $?
echo
DOC="$(bash "$HERE/doctor.sh" --worktree "$ROOT" 2>&1)"; RC=$?
printf '%s\n\n' "$DOC"

if [ "$RC" -eq 0 ]; then
  echo "已就绪。门禁只在会话启动时加载：退出正在运行的 Claude Code、omp 或 agy，在 ${ROOT} 重新打开，看到「【dev-flow 回执】」后，运行 /dev-flow <任务> 开工（omp 里是 /skill:dev-flow <任务>）。"
  exit 0
fi
echo "还差上面的 FAIL 项，补完重跑本命令："
if printf '%s' "$DOC" | grep -q 'profile.md 还是模板'; then
  echo "  - 填写 ${PDIR}/profile.md（可以让 AI 读仓库的 CLAUDE.md / AGENTS.md 起草，由人确认）"
fi
exit 2
