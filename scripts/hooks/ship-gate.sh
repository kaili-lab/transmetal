#!/bin/bash
# dev-flow ship gate — runs before every shell command the agent issues.
#
# Input: one JSON object on stdin, the Claude Code PreToolUse shape:
#   {"tool_input": {"command": "...", "cwd": "..."?}, "cwd": "..."?}
# Every adapter feeds this same shape. `tool_input.cwd` is the directory the
# command will actually run in when the tool accepts one (omp's bash tool does);
# without it the command runs in the session directory. Output: exit 0 = allow,
# exit 2 + stderr = deny. That plain form is the contract; adapters must not
# translate the deny (core/adapter-contract.md §3).
#
# Scope (deliberately narrow; core/design-principles.md):
#   - git worktree add                                  -> ALWAYS deny (scripts/temp-worktree.sh is the way to a temporary one)
#   - git push / gh pr create|edit / gh api PR writes   -> review-ack fingerprint
#                                                          must match, no ship block
#   - gh pr merge / merge API                           -> allow (client approval gate handles user confirmation)
#   - everything else                                   -> allow untouched
#
# Fail posture: internal errors allow (a broken gate must not lock up every
# push). Merge is not checked here at all. Every gated decision and every
# unrecognized ship-word command is written to the audit log so the gate's real
# hit rate can be counted at retro time.
set -u

# shellcheck source=../lib/devflow.sh
. "$(cd "$(dirname "$0")/.." && pwd -P)/lib/devflow.sh"

AUDIT_LOG="${DEVFLOW_SHIP_GATE_AUDIT_LOG:-$DEVFLOW_STATE_DIR/ship-gate-audit.log}"

allow() { exit 0; }
allow_gated() { audit "allow:$1"; exit 0; }
# deny <code> <message>. A one-argument call still denies (code `unknown`):
# under `set -u` a bare "$2" would crash with exit 1, which the agent treats as
# a non-blocking error — the push would run.
deny() {
  local code="$1" msg="${2:-}"
  if [ $# -lt 2 ]; then code=unknown; msg="$1"; fi
  audit "deny:$code"
  printf '%s\n' "$msg" >&2
  printf '%s\n' "（ship-gate 按命令文本匹配：若本命令并不执行 push / PR 写、只是字符串或 heredoc 里含这些字样，把字面量拆开——如 'git '+'push'——再重试。）" >&2
  exit 2
}

# Audit line: time \t decision \t session dir \t command (one physical line) \t caller
audit() {
  local flat
  mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null || return 0
  flat="$(printf '%s' "${CMD:-}" | tr '\n\t' '  ')"
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "$1" "${SESSION_DIR:-${PWD:-?}}" "$flat" "$(devflow_caller)" \
    >> "$AUDIT_LOG" 2>/dev/null || true
}

INPUT="$(cat 2>/dev/null)" || INPUT=""
[ -n "$INPUT" ] || allow

# field <name>: command | call_cwd | hook_cwd. Parsing failure -> empty -> allow.
field() {
  printf '%s' "$INPUT" | "$DEVFLOW_PY" -c '
import json, sys
try:
    obj = json.loads(sys.stdin.read())
    ti = obj.get("tool_input") or {}
    want = sys.argv[1]
    if want == "command":
        print(ti.get("command") or "")
    elif want == "call_cwd":
        print(ti.get("cwd") or ti.get("workdir") or "")
    else:
        print(obj.get("cwd") or "")
except Exception:
    pass
' "$1" 2>/dev/null
}
CMD="$(field command)" || CMD=""
CALL_CWD="$(field call_cwd)" || CALL_CWD=""
HOOK_CWD="$(field hook_cwd)" || HOOK_CWD=""
SESSION_DIR="${HOOK_CWD:-$PWD}"
[ -n "$CMD" ] || allow

# Only workspaces the installer enabled are gated. The command's own directory
# counts too: a push aimed at an enabled worktree from elsewhere is still gated.
RUN_DIR="${CALL_CWD:-$SESSION_DIR}"
case "$RUN_DIR" in /*) : ;; *) RUN_DIR="$SESSION_DIR/$RUN_DIR" ;; esac
devflow_enabled "$SESSION_DIR" || devflow_enabled "$RUN_DIR" || allow

# --- Layer 1: block unapproved local worktree creation. --------------------
# PR merge is no longer hard-denied here; client permission prompts (Claude ask,
# omp prompt, Codex/agy approval) handle user confirmation instead.
GIT_WORKTREE_ADD_RE='(^|[;&|[:space:]])([^[:space:]]*/)?git([[:space:]]+-C[[:space:]]+[^[:space:]]+)*[[:space:]]+worktree[[:space:]]+add([[:space:]]|$)'
if printf '%s' "$CMD" | grep -qE "$GIT_WORKTREE_ADD_RE"; then
  deny worktree-add "dev-flow ship-gate：禁止在会话内执行 git worktree add 擅自新建 worktree。做任务：在当前 worktree 基于上游基准切新分支，若有未提交改动请先询问用户。只是临时看或跑另一个提交（在基准上复现、补拍改前证据）：用 $DEVFLOW_HOME/scripts/temp-worktree.sh add [<提交>]，用完 remove。"
fi

# --- Layer 2: push / PR write reach the fingerprint gate. -------------------
# Plain forms only. Cluttered variants (env -S wrappers, alias injection,
# executables in variables) are deliberately not parsed; ship-word commands the
# matcher does not recognize land in the audit log as evidence.
GIT_PUSH_RE='(^|[;&|[:space:]])([^[:space:]]*/)?git([[:space:]]+-[^[:space:]]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+push([[:space:]]|$)'
GH_PR_WRITE_RE='(^|[;&|[:space:]])gh[[:space:]]+pr[[:space:]]+(create|edit)([[:space:]]|$)'
GH_API_PR_WRITE_RE='(^|[;&|[:space:]])gh[[:space:]]+api([[:space:]]+-X[[:space:]]+[^[:space:]]+|[[:space:]]+--method[[:space:]]+[^[:space:]]+|[[:space:]]+-[fF][[:space:]]+[^[:space:]]+|[[:space:]]+--raw-field[[:space:]]+[^[:space:]]+|[[:space:]]+--field[[:space:]]+[^[:space:]]+|[[:space:]]+-[^[:space:]]+)*[[:space:]]+[^[:space:]]*/pulls(/[0-9]+)?([[:space:]?]|$)'
GH_GQL_RE='(^|[;&|[:space:]])gh[[:space:]]+api[[:space:]]+graphql([[:space:]]|$)'
GH_GQL_PR_WRITE_TERMS='(createPullRequest|updatePullRequest|closePullRequest|reopenPullRequest|markPullRequestReadyForReview)'

is_pr_write=0
is_git_push=0
printf '%s' "$CMD" | grep -qE "$GH_PR_WRITE_RE|$GH_API_PR_WRITE_RE" && is_pr_write=1
if [ $is_pr_write -eq 0 ] && printf '%s' "$CMD" | grep -qE "$GH_GQL_RE" \
   && printf '%s' "$CMD" | grep -qE "$GH_GQL_PR_WRITE_TERMS"; then
  is_pr_write=1
fi
printf '%s' "$CMD" | grep -qE "$GIT_PUSH_RE" && is_git_push=1

if [ $is_pr_write -eq 0 ] && [ $is_git_push -eq 0 ]; then
  if printf '%s' "$CMD" | grep -qE '\b(git[[:space:]]+.*push|gh[[:space:]]+pr[[:space:]]+(create|edit|merge)|gh[[:space:]]+api.*/pulls)'; then
    audit "unmatched-ship-word"
  fi
  allow
fi

# PR write: only through pr-with-cleanup.sh (its command line has no `gh pr`).
if [ $is_pr_write -eq 1 ]; then
  # 裸 `gh api .../pulls` 多半是读（12-02~12-03 用户反馈：读 PR 评论被拒后模型来回试、反复弹权限），
  # 拒绝时直接给出只读包装的写法（2026-12-05）。按方法区分仍靠不住，所以照旧拒，只改提示。
  read_hint=""
  if printf '%s' "$CMD" | grep -qE "$GH_API_PR_WRITE_RE"; then
    ep="$(printf '%s' "$CMD" | grep -oE '[^[:space:]'"'"'"]*/pulls[^[:space:]'"'"'"]*' | head -1)"
    read_hint="
只是读 PR（GET）的话，改用只读包装（允许列表内、不弹权限）：$DEVFLOW_HOME/scripts/gh-get.sh ${ep:-repos/<owner>/<repo>/pulls/<n>} [--jq <表达式>] [--paginate]"
  fi
  deny raw-pr-write "dev-flow ship-gate：raw gh PR 写操作被拒；请使用 $DEVFLOW_HOME/scripts/pr-with-cleanup.sh --worktree <target> create|edit ...${read_hint}"
fi

# --- git push: resolve target, check ownership, block, fingerprint ----------
# Target = `git -C <dir>` if present, else the directory the command runs in
# (the call's own cwd when the tool passes one). Resolution failure -> allow.
TARGET_DIR="$RUN_DIR"
extracted="$(printf '%s' "$CMD" | grep -oE 'git[[:space:]]+-C[[:space:]]+[^[:space:];&|]+' | head -1 | awk '{print $NF}')" || extracted=""
if [ -n "$extracted" ]; then
  case "$extracted" in /*) TARGET_DIR="$extracted" ;; *) TARGET_DIR="$RUN_DIR/$extracted" ;; esac
fi
TARGET_ROOT="$(git -C "$TARGET_DIR" rev-parse --show-toplevel 2>/dev/null)" || TARGET_ROOT=""
[ -n "$TARGET_ROOT" ] || allow
devflow_enabled "$TARGET_ROOT" || allow

SESSION_ROOT="$(git -C "$SESSION_DIR" rev-parse --show-toplevel 2>/dev/null)" || SESSION_ROOT=""
if [ -n "$SESSION_ROOT" ] && [ "$TARGET_ROOT" != "$SESSION_ROOT" ]; then
  deny cross-worktree "dev-flow ship-gate：push 必须在目标 worktree 的会话内执行；当前会话属于 ${SESSION_ROOT}，命令目标是 ${TARGET_ROOT}。"
fi

# Pure tag push: allow without fingerprint. A deploy tag carries no diff; it
# names a commit that must already be on origin. Strict form only:
#   git push <remote> <tag> [<tag>...]   — whole command is that single push,
# every <tag> is a local tag (not also a branch), no refspec colon, no option,
# and every tag's commit is reachable from some origin/* ref.
push_tail=""
if printf '%s' "$CMD" | grep -qE '^[[:space:]]*git[[:space:]]+push[[:space:]]+[^;&|]+$'; then
  push_tail="$(printf '%s' "$CMD" | sed -E 's/^[[:space:]]*git[[:space:]]+push[[:space:]]+//')"
fi
if [ -n "$push_tail" ]; then
  set -f; set -- $push_tail; set +f
  if [ $# -ge 2 ]; then
    pure_tag=1
    remote="$1"; shift
    case "$remote" in -*|*:*) pure_tag=0 ;; esac
    for ref in "$@"; do
      [ "$pure_tag" -eq 1 ] || break
      case "$ref" in -*|*:*) pure_tag=0; break ;; esac
      name="${ref#refs/tags/}"
      git -C "$TARGET_ROOT" rev-parse -q --verify "refs/tags/$name" >/dev/null 2>&1 || { pure_tag=0; break; }
      git -C "$TARGET_ROOT" rev-parse -q --verify "refs/heads/$name" >/dev/null 2>&1 && { pure_tag=0; break; }
      [ -n "$(git -C "$TARGET_ROOT" branch -r --contains "refs/tags/$name" --list 'origin/*' 2>/dev/null | head -1)" ] || { pure_tag=0; break; }
    done
    [ "$pure_tag" -eq 1 ] && allow_gated tag
  fi
fi

STATE="$(devflow_state "$TARGET_ROOT")" || allow
if [ -e "$STATE/ship-block" ]; then
  deny blocked "dev-flow ship-gate：该 worktree 已被封锁（ship.sh block）。等 ship.sh unblock 后再 push / 建 PR。"
fi

REVIEW_ACK_SH="$DEVFLOW_HOME/scripts/review-ack.sh"
if [ -x "$REVIEW_ACK_SH" ]; then
  ACK_MSG="$("$REVIEW_ACK_SH" --worktree "$TARGET_ROOT" status 2>&1 >/dev/null)"
  case $? in
    3) deny ack-uncommitted "dev-flow ship-gate：指纹匹配，但已审路径上还有没提交的内容，push 出去的提交不是审过的那份。先把它们 commit（门禁在命令执行前检查：这条命令自己就带着 commit 时，拆成两次调用，先 commit 再 push）；与本任务无关的文件，用 review-ack.sh --worktree $TARGET_ROOT record --paths <清单> 把指纹限定到审过的路径。
$ACK_MSG" ;;
    1) deny ack-mismatch "dev-flow ship-gate：目标 worktree 的 diff 与已审查的指纹不符。按 core/review.md 重跑代码审查，再执行 review-ack.sh --worktree $TARGET_ROOT record。" ;;
    2)
      # No ack for this branch. Deny only when a fingerprint is computable;
      # an uncomputable one (no base ref, broken script) fails open.
      if "$REVIEW_ACK_SH" --worktree "$TARGET_ROOT" fingerprint >/dev/null 2>&1; then
        deny ack-missing "dev-flow ship-gate：目标 worktree 当前分支没有审查指纹。完成代码审查后执行 review-ack.sh --worktree $TARGET_ROOT record 再重试。"
      fi
      ;;
  esac
fi
# Visible-change reconciliation (core/verification.md「两种比较」, 2026-11-26):
# the commits being pushed (HEAD) touching the project's UI paths need a matching
# visible-ack record.
# Uncomputable (exit 4) fails open, like the review fingerprint above.
VISIBLE_ACK_SH="$DEVFLOW_HOME/scripts/visible-ack.sh"
if [ -x "$VISIBLE_ACK_SH" ]; then
  VIS_MSG="$("$VISIBLE_ACK_SH" --worktree "$TARGET_ROOT" status 2>&1 >/dev/null)"
  case $? in
    2) deny visible-missing "dev-flow ship-gate：diff 触及项目的 UI 路径，但当前分支没有可见变化对账记录。按 core/verification.md「两种比较」做照旧对照（声明不改可见行为时期望零增删），然后执行 visible-ack.sh --worktree $TARGET_ROOT record --result 零增删|已归属|diff-audited|skip --note <证据或原因> [--after <改后证据>]（零增删、已归属必须带 --after）。" ;;
    1) deny visible-mismatch "dev-flow ship-gate：HEAD 里 UI 路径的内容与对账记录不同（记录之后又改过，或记录时的改动没有原样提交）。重新做照旧对照，再执行 visible-ack.sh --worktree $TARGET_ROOT record。
$VIS_MSG" ;;
  esac
fi
# Full suite (core/verification.md「全量回归」, 2026-12-03): the commits
# being pushed changing a declared stack's source need a matching suite-ack record.
# Uncomputable (exit 4) fails open, like the checks above.
SUITE_ACK_SH="$DEVFLOW_HOME/scripts/suite-ack.sh"
if [ -x "$SUITE_ACK_SH" ]; then
  SUITE_MSG="$("$SUITE_ACK_SH" --worktree "$TARGET_ROOT" status 2>&1 >/dev/null)"
  case $? in
    2) deny suite-missing "dev-flow ship-gate：diff 改了项目声明的技术栈源码，但没有对应的全量测试通过记录。按下面 suite-ack 给出的命令在 $TARGET_ROOT 重跑（由脚本执行全量并读退出码）；只有用户明确说这次不跑时，才用 skip --suite <名> --base-ref <同上> --user-words \"<用户原话>\"。
$SUITE_MSG" ;;
    1) deny suite-mismatch "dev-flow ship-gate：全量测试记录之后范围内内容又变了（源码、测试或合入的同栈上游）。按下面 suite-ack 给出的命令在 $TARGET_ROOT 重跑。
$SUITE_MSG" ;;
    0) ;;
    *) audit "allow-failopen:suite-ack" ;;
  esac
else
  audit "allow-failopen:suite-ack-missing"
fi
allow_gated ack
