#!/bin/bash
# Ship block switch — the counterpart of hooks/ship-gate.sh.
#
#   ship.sh block     write $GIT_DIR/dev-flow/ship-block: this worktree's push /
#                     PR writes are refused until unblock (the owner's manual switch)
#   ship.sh unblock   remove the marker
#   ship.sh status    show block state
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

ACTION="${1:-status}"
devflow_enabled "$PWD" || { echo "ship.sh: 当前目录不是启用了 dev-flow 的 worktree（缺 \$GIT_DIR/dev-flow/enabled）" >&2; exit 1; }
STATE="$(devflow_state "$PWD")"
BLOCK="$STATE/ship-block"
WT="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)"

case "$ACTION" in
  block)
    : > "$BLOCK" || { echo "ship.sh: 写封锁标记失败" >&2; exit 1; }
    echo "ship 已封锁（${WT}）：push / PR 写一律拒绝，直到 ship.sh unblock。"
    ;;
  unblock)
    if [ -e "$BLOCK" ]; then rm -f "$BLOCK" && echo "ship 封锁已解除（${WT}）。"
    else echo "未封锁（${WT}），无需解除。"; fi
    ;;
  status)
    echo "worktree: $WT"
    if [ -e "$BLOCK" ]; then echo "ship: 已封锁（${BLOCK}）→ push / PR 写被拒，ship.sh unblock 解除"
    else echo "ship: 未封锁；push / PR 写由 review-ack 指纹把关"; fi
    ;;
  *)
    echo "用法: ship.sh block | unblock | status" >&2
    exit 2
    ;;
esac
