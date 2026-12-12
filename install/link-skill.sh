#!/bin/bash
# Register the dev-flow skill for this user. Once per computer; again after moving this repository.
#
#   install/link-skill.sh            create or refresh
#   install/link-skill.sh --remove   take it back
#
# The only script here that writes outside a workspace, so install.sh never calls it:
#   ~/.agents/skills/dev-flow/SKILL.md   generated with this repository's path; omp and agy read this directory
#   ~/.claude/skills/dev-flow            symlink to the directory above; Claude Code reads this one
# agy reads ~/.agents/skills since 1.5.16 (its changelog; checked on 1.5.29, 2026-12-12), so it needs
# no link of its own. A same-named skill under ~/.gemini wins over this one there.
# Neither path is touched if something else already lives there.
set -u
set -o pipefail
# shellcheck source=../scripts/lib/devflow.sh
. "$(cd "$(dirname "$0")/../scripts/lib" && pwd -P)/devflow.sh"
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
DIR="$HOME/.agents/skills/dev-flow"
LINK="$HOME/.claude/skills/dev-flow"
TARGET="../../.agents/skills/dev-flow"

ours_dir()  { [ ! -L "$DIR" ] && [ ! -L "$DIR/SKILL.md" ] && grep -qF 'install/link-skill.sh' "$DIR/SKILL.md" 2>/dev/null; }
ours_link() { [ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$TARGET" ]; }
absent()    { [ ! -e "$1" ] && [ ! -L "$1" ]; }

if [ "${1:-}" = "--remove" ]; then
  ours_link && rm -f "$LINK"
  if ours_dir; then rm -f "$DIR/SKILL.md"; rmdir "$DIR" 2>/dev/null; fi
  absent "$LINK" && absent "$DIR" && echo "dev-flow skill 已撤销" || echo "还有不是本脚本写的内容，没有动：$LINK $DIR"
  exit 0
fi
[ $# -eq 0 ] || { echo "用法: link-skill.sh [--remove]" >&2; exit 64; }

absent "$DIR" || ours_dir || { echo "link-skill.sh: $DIR 已存在，不是本脚本写的，没有动" >&2; exit 65; }
absent "$LINK" || ours_link || { echo "link-skill.sh: $LINK 已存在，不是本脚本写的，没有动" >&2; exit 65; }

mkdir -p "$DIR" "$(dirname "$LINK")"
"$DEVFLOW_PY" - "$FLOW/install/SKILL.md.tmpl" "$DIR/SKILL.md" "$FLOW" <<'PY'
import sys
tmpl, out, flow = sys.argv[1:4]
t = open(tmpl, encoding="utf-8").read().replace("{{FLOW}}", flow)
open(out, "w", encoding="utf-8").write(t)
PY
ln -sfn "$TARGET" "$LINK"
echo "dev-flow skill 已注册（${DIR}）。在任意 git 项目里打开 Claude Code、omp 或 agy（1.5.16 起），运行 /dev-flow <任务>（omp 里是 /skill:dev-flow <任务>）。"
