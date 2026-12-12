#!/bin/bash
# ship-preflight.sh — read-only summary of everything push / PR will check.
#
#   ship-preflight.sh --worktree PATH
#
# Run after the commit, before push and pr-with-cleanup.sh (core/ship.md). One
# command replaces the 5–6 separate self-checks the ship stage used to make in
# the longest, most expensive context window (2026-12-05, user), and lists every
# gap at once with the command that fixes it, instead of stopping at the first.
#
# Checks, in order:
#   1. branch: current branch, not blocked by ship.sh block; lists <base>..HEAD
#      so ownership can be judged (workflow.md 步骤 3); uncommitted files are info
#   2. review-ack.sh status
#   3. visible-ack.sh status   (only when the project declares UI paths)
#   4. suite-ack.sh status     (only when the project declares suites)
#   5. active card: Test Scenarios that carry an acceptance id and Result: skip
#      (same reading as pr-with-cleanup.sh, lib/ship-checks.sh)
#   6. active card: task row in metrics
#
# Exit 0 = nothing missing: push, then pr-with-cleanup.sh. Exit 1 = gaps listed.
# Exit 64 = bad usage / not a dev-flow worktree. Never writes anything; a check
# that cannot be computed is reported as「无法核对」, not as a gap (the gate
# itself fails open on the same condition).
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"
# shellcheck source=lib/ship-checks.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/ship-checks.sh"

WORKTREE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --worktree) WORKTREE="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "ship-preflight: 未知参数: $1（用法：ship-preflight.sh --worktree <path>）" >&2; exit 64 ;;
  esac
done
[ -n "$WORKTREE" ] || { echo "ship-preflight: 需要 --worktree <path>" >&2; exit 64; }
ROOT="$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
if [ -z "$ROOT" ] || ! devflow_enabled "$ROOT"; then
  echo "ship-preflight: ${ROOT:-$WORKTREE} 不是启用了 dev-flow 的工作区" >&2; exit 64
fi
devflow_load_profile "$ROOT"
STATE="$(devflow_state "$ROOT")"
S="$DEVFLOW_HOME/scripts"
GAPS=0
ok()   { echo "  ✓ $1"; }
gap()  { echo "  ✗ $1"; [ -z "${2:-}" ] || echo "      补救：$2"; GAPS=$((GAPS + 1)); }
info() { echo "  · $1"; }

echo "[ship-preflight] $ROOT"

# 1. 分支
BRANCH="$(git -C "$ROOT" branch --show-current 2>/dev/null)"
if [ -z "$BRANCH" ]; then
  gap "分支：HEAD 不在任何分支上（detached）" "切回本任务的分支再收尾"
else
  ok "分支：$BRANCH"
fi
[ ! -e "$STATE/ship-block" ] || gap "工作区被 ship.sh block 封锁" "确认原因后 $S/ship.sh unblock"
if BASE="$(devflow_base_ref "$ROOT")"; then
  LOG="$(git -C "$ROOT" log --oneline "$BASE..HEAD" 2>/dev/null)"
  if [ -z "$LOG" ]; then
    gap "$BASE..HEAD 没有提交（还没 commit？）" "commit 本任务的改动"
  else
    info "$BASE..HEAD 的提交（核对都属于本任务，workflow.md 步骤 3）："
    printf '%s\n' "$LOG" | head -20 | sed 's/^/      /'
  fi
else
  info "找不到上游基准 ref，跳过提交列表"
fi
DIRTY="$(git -C "$ROOT" status --porcelain 2>/dev/null | head -20)"
[ -z "$DIRTY" ] || { info "工作区有未提交的文件（与本任务无关的可以留着；审过的路径由下一项核对）："; printf '%s\n' "$DIRTY" | sed 's/^/      /'; }

# 2. 审查指纹
rc=0; msg="$("$S/review-ack.sh" --worktree "$ROOT" status 2>&1 >/dev/null)" || rc=$?
case "$rc" in
  0) ok "审查指纹：与当前内容一致，审过的路径都已提交" ;;
  1) gap "审查指纹：记录之后 diff 又变了" "按 core/review.md 复审 delta，通过后 $S/review-ack.sh --worktree $ROOT record [--paths <清单>]" ;;
  2) gap "审查指纹：当前分支没有记录" "代码审查通过后 $S/review-ack.sh --worktree $ROOT record [--paths <清单>]" ;;
  3) gap "审查指纹：已审路径上有未提交的内容" "commit 这些路径（无关文件用 record --paths 把指纹限定到审过的路径）"
     printf '%s\n' "$msg" | sed 's/^/      /' ;;
  *) info "审查指纹：无法核对（review-ack.sh status ${rc}）" ;;
esac

# 3. 可见变化对账
vc=0; "$S/visible-ack.sh" --worktree "$ROOT" configured >/dev/null 2>&1 || vc=$?
if [ "$vc" -eq 0 ]; then
  rc=0; msg="$("$S/visible-ack.sh" --worktree "$ROOT" status 2>&1 >/dev/null)" || rc=$?
  case "$rc" in
    0) ok "可见变化对账：有记录且与 HEAD 一致（或 diff 不碰 UI 路径）" ;;
    1) gap "可见变化对账：记录之后 UI 路径又改过" "重新对账后 $S/visible-ack.sh --worktree $ROOT record ..."
       printf '%s\n' "$msg" | head -10 | sed 's/^/      /' ;;
    2) gap "可见变化对账：diff 碰了 UI 路径，没有记录" "按 core/verification.md「两种比较」对账后 $S/visible-ack.sh --worktree $ROOT record --result ..." ;;
    *) info "可见变化对账：无法核对（visible-ack.sh status ${rc}）" ;;
  esac
elif [ "$vc" -ne 1 ]; then
  info "可见变化对账：无法核对（visible-ack.sh configured ${vc}）"
fi

# 4. 全量回归
sc=0; "$S/suite-ack.sh" --worktree "$ROOT" configured >/dev/null 2>&1 || sc=$?
if [ "$sc" -eq 0 ]; then
  rc=0; msg="$("$S/suite-ack.sh" --worktree "$ROOT" status 2>&1 >/dev/null)" || rc=$?
  case "$rc" in
    0) ok "全量回归：改到的栈都有通过记录（或没改声明栈的源码）" ;;
    1) gap "全量回归：记录之后范围内内容又变了" "$S/suite-ack.sh --worktree $ROOT run"
       printf '%s\n' "$msg" | head -10 | sed 's/^/      /' ;;
    2) gap "全量回归：改了声明栈的源码，没有通过记录" "$S/suite-ack.sh --worktree $ROOT run（失败时按 core/verification.md「全量回归」的失败处理）"
       printf '%s\n' "$msg" | head -10 | sed 's/^/      /' ;;
    *) info "全量回归：无法核对（suite-ack.sh status ${rc}）" ;;
  esac
elif [ "$sc" -ne 1 ]; then
  info "全量回归：无法核对（suite-ack.sh configured ${sc}）"
fi

# 5–6. 活动卡
CARD_DIR=""
[ -s "$STATE/active-card" ] && CARD_DIR="$(head -n 1 "$STATE/active-card")"
if [ -n "$CARD_DIR" ] && [ -f "$CARD_DIR/requirement.md" ]; then
  skipped="$(devflow_card_skipped "$CARD_DIR/requirement.md")"
  if [ -n "$skipped" ]; then
    gap "验收项：承接验收清单的场景结果是 skip（pr-with-cleanup.sh 会拒绝）" "环境不可用请用户准备；用户看过并接受时 pr-with-cleanup.sh 加 --accept-skip \"<用户原话>\""
    printf '%s\n' "$skipped" | sed 's/^/    /'
  else
    ok "验收项：没有承接验收清单的 skip"
  fi
  card_id="$(devflow_card_id "$CARD_DIR/requirement.md")"
  if [ -z "$card_id" ]; then
    info "度量：卡没有 id，跳过任务行核对"
  elif [ -z "${DEVFLOW_ARTIFACT_ROOT:-}" ]; then
    info "度量：项目配置没有 DEVFLOW_ARTIFACT_ROOT，无法核对 ${card_id} 的任务行"
  else
    row="$(devflow_card_metrics_row "$DEVFLOW_ARTIFACT_ROOT/metrics" "$card_id")" || row="error"
    case "$row" in
      found) ok "度量：有 ${card_id} 的任务行" ;;
      missing) gap "度量：还没有 ${card_id} 的任务行" "按 core/metrics.md 用 $S/metrics-append.py 写入（task 用 ${card_id} 或 ${card_id}-<短名>）" ;;
      *) info "度量：读不了 $DEVFLOW_ARTIFACT_ROOT/metrics，无法核对" ;;
    esac
  fi
else
  info "没有活动卡（Light 任务）：不核对验收项与度量任务行"
fi

if [ "$GAPS" -eq 0 ]; then
  echo "[ship-preflight] 就绪：push 后运行 $S/pr-with-cleanup.sh --worktree $ROOT create|edit ..."
  exit 0
fi
echo "[ship-preflight] ${GAPS} 处缺口，补齐后再跑一次本脚本"
exit 1
