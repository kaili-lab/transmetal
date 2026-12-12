#!/bin/bash
# What the dev-flow skill runs to start a task, once this session's gates are loaded.
#
#   flow-start.sh        run inside the workspace
#
# Prints what the model needs before it reads the rules: which files to read, the path
# notation they use, this tool's gaps, which review runs, any leftover card and the
# self-check findings. Nothing here loads by default, so a conversation that is not a
# task never carries it. Read-only.
#
# Exit: 0 printed; 3 not installed here, or this session does not have the gates: none has
# started since installing, or this one was opened elsewhere or before the last install.
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
if [ -z "$ROOT" ] || ! devflow_enabled "$ROOT"; then
  echo "flow-start.sh: 这个目录没有安装 dev-flow（先跑 $DEVFLOW_HOME/install/setup.sh）" >&2
  exit 3
fi
devflow_load_profile "$ROOT"
STATE="$(devflow_state "$ROOT")"
# Gates load at session start, and only a session start writes the receipt.
if [ ! -f "$STATE/receipt" ] || [ "$STATE/enabled" -nt "$STATE/receipt" ]; then
  echo "flow-start.sh: 门禁没有加载（安装之后还没有开过新会话）。退出当前工具，在 ${ROOT} 重新打开" >&2
  exit 3
fi
# The receipt only shows that some session loaded them. A session opened in another directory got
# exit 0 here while its own pushes met no gate (2026-12-12). Same id source as active-card.sh.
SID="${PI_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}}"
if [ -n "$SID" ]; then
  if [ ! -f "$STATE/loaded/$SID" ] || [ "$STATE/enabled" -nt "$STATE/loaded/$SID" ]; then
    echo "flow-start.sh: 本会话没有加载这个工作区的门禁（它不是在这里启动的、启动早于最近一次安装，或者这里没装当前工具的接入层）。先在 ${ROOT} 里跑 $DEVFLOW_HOME/install/setup.sh（装过的不会重复装），再在那里新开会话开工" >&2
    exit 3
  fi
# Claude Code and omp always give an id, agy never does, and its gates may not be installed here.
elif [ "$(devflow_caller)" = "?" ] && ! grep -qs 'adapters/agy/hook.py' "$ROOT/.agents/hooks.json"; then
  echo "flow-start.sh: 认不出当前工具，按 agy 处理，而这个工作区没装 agy 的门禁。先跑 $DEVFLOW_HOME/install/setup.sh --tools agy，再在 ${ROOT} 新开会话" >&2
  exit 3
fi

TOOL="$(cut -f2 "$STATE/receipt" | sed -n 's/.*· 工具 \([^ ]*\) ·.*/\1/p')"
MODEL="$(cut -f3 "$STATE/receipt")"
GAPS="$(sed -n 's/^不支持：//p' "$DEVFLOW_HOME/adapters/$TOOL/capabilities.md" 2>/dev/null | head -1)"
PDIR="$DEVFLOW_CONFIG_DIR/profiles/${DEVFLOW_PROFILE:-?}"

PROBLEMS=""
add() { PROBLEMS="${PROBLEMS}
- $1"; }
[ -f "$PDIR/profile.md" ] || add "缺项目配置 $PDIR/profile.md"
if [ -n "${DEVFLOW_ARTIFACT_ROOT:-}" ]; then
  [ -d "$DEVFLOW_ARTIFACT_ROOT" ] || add "卡片根目录不存在：$DEVFLOW_ARTIFACT_ROOT"
else
  add "项目配置没有 DEVFLOW_ARTIFACT_ROOT（卡片根目录）"
fi
BASE="$(devflow_base_ref "$ROOT")" || BASE=""
if [ -z "$BASE" ]; then
  add "解析不了上游基准（DEVFLOW_BASE_REF / origin/HEAD）；审查指纹和门禁会 fail-open"
else
  BEHIND="$(git -C "$ROOT" rev-list --count "HEAD..$BASE" 2>/dev/null || echo "?")"
  [ "$BEHIND" = "0" ] || add "本工作区落后 $BASE ${BEHIND} 个提交：读现有代码判断「现状」前，先按 workflow.md 第 2 步对齐"
fi

echo "【dev-flow 开工回执】$(bash "$DEVFLOW_HOME/scripts/flow-version.sh" || echo 版本未知)"
echo "- 先通读：\`$DEVFLOW_HOME/core/workflow.md\`、\`$PDIR/profile.md\` 和 \`$DEVFLOW_HOME/adapters/${TOOL:-?}/capabilities.md\`（本工具的接入方式和用法注意，例如读 GitHub 走哪个脚本才不弹权限窗）。"
echo "- 路径记号：\`<flow>\` = \`$DEVFLOW_HOME\`；\`<cards>\` = \`${DEVFLOW_ARTIFACT_ROOT:-<未配置>}\`；\`<project>\` = \`$PDIR\`。"
echo "- **不要**加载别的开发流程的 skill 或规则文件（项目配置会点名具体是哪些）。那些流程目录里的项目资产（业务基线、seed、UI runbook 等）只按项目配置的指引去读。"
echo "- 团队共享的仓库规则（\`CLAUDE.md\`、\`AGENTS.md\`）仍然是项目规则的权威；本流程不覆盖也不改写它们。"
echo "- 本工具（${TOOL:-未知}）不支持：${GAPS:-未知}。缺流程保证时按 \`workflow.md\`「工具能力不够时」处理。"
if [ -n "${DEVFLOW_PROJECT_REVIEW_ROLE:-}" ]; then
  echo "- 代码审查：项目审查（${DEVFLOW_PROJECT_REVIEW_ROLE}），不跑 code-reviewer"
else
  echo "- 代码审查：code-reviewer（项目未声明项目审查）"
fi
if [ -n "$MODEL" ] && [ "$MODEL" != "?" ]; then echo "- 本会话模型：${MODEL}"; fi
if SUITE_NAMES="$(bash "$DEVFLOW_HOME/scripts/suite-ack.sh" --worktree "$ROOT" configured 2>/dev/null)"; then
  echo "- 全量回归：已声明套件 ${SUITE_NAMES}（\`core/verification.md\`「全量回归」，push / PR 前门禁核对）"
else
  echo "- 全量回归：**本项目没有声明全量套件**（\`profile.env\` 或仓库 \`.dev-flow/suites.env\` 的 \`DEVFLOW_SUITES\`），push / PR 前不会核对全量；收尾仍按 \`verification.md\` 自己跑并在报告里写明。"
fi

# The pointer outlives sessions: at this point it may belong to an earlier task (a test
# worktree kept a Light pointer that was still injected five days later, 2026-11-08).
CARD="$(head -n 1 "$STATE/active-card" 2>/dev/null || true)"
if [ -n "$CARD" ]; then
  SET_AT="$(date -r "$STATE/active-card" '+%F %H:%M' 2>/dev/null || echo '?')"
  if [ "$CARD" = "$DEVFLOW_HOME/core/templates/light" ]; then RESUME="active-card.sh light"; else RESUME="active-card.sh set $CARD"; fi
  # A different owner may still be working: a second session
  # opened by mistake was told to take the card over mid-task (2026-12-12). Whether the owner is
  # alive cannot be told from here, and handing a card to a new session is a normal step
  # (workflow.md「接力停点」), so this asks instead of refusing. Once its PR is up there is
  # nothing to wait for.
  OWNER="$(head -n 1 "$STATE/active-card-owner" 2>/dev/null || true)"
  PR_UP=""
  [ "$(head -n 1 "$STATE/active-card-delivered" 2>/dev/null || true)" != "$CARD" ] || PR_UP="已建过 PR，"
  if [ -z "$PR_UP" ] && [ -n "$OWNER" ] && [ -n "$SID" ] && [ "$OWNER" != "$SID" ]; then
    echo "- **活动卡属于另一个会话**（${SET_AT} 设，会话 ${OWNER}）：$CARD"
    echo "  那个会话可能还在做这个任务。先问用户它是否还在进行；用户回答前，不改代码，不切分支，不运行 active-card.sh 的 set / light / clear（两个会话会同时改这个工作区，clear 还会停掉对方的清单）。用户开工时已经明确说由本会话接手的，不用再问。"
    echo "  用户确认由本会话接手 → 先跑 $DEVFLOW_HOME/scripts/${RESUME}，再读它的 checklist.md；用户确认那个任务已经结束、本次是新任务 → 先跑 $DEVFLOW_HOME/scripts/active-card.sh clear，定档后再 set / light。"
  else
    echo "- 活动卡（${SET_AT} 设，${PR_UP}可能是上个任务留下的）：$CARD"
    echo "  接着做这个任务 → 先跑 $DEVFLOW_HOME/scripts/${RESUME}，再读它的 checklist.md；本次是新任务 → 先跑 $DEVFLOW_HOME/scripts/active-card.sh clear，定档后再 set / light。"
  fi
fi
if [ -n "$PROBLEMS" ]; then
  echo "- 自检发现：$PROBLEMS"
fi
exit 0
