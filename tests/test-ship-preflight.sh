#!/bin/bash
# ship-preflight.sh: one read-only summary of what push / PR will check (2026-12-05).
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
PF="$FLOW/scripts/ship-preflight.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-preflight.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state" DEVFLOW_DISPATCH_LEDGER="$T/ledger.jsonl"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
A="$T/a"
g init -q -b main "$A" && mkdir -p "$A/api" && echo 1 > "$A/api/x.py" && g -C "$A" add . && g -C "$A" commit -q -m init
g -C "$A" checkout -q -b task-1
GD="$(git -C "$A" rev-parse --absolute-git-dir)"
mkdir -p "$GD/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/p" "$T/art/metrics" "$T/card"
echo p > "$GD/dev-flow/enabled"
PENV="$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
printf 'DEVFLOW_BASE_REF=main\nDEVFLOW_ARTIFACT_ROOT=%s/art\nDEVFLOW_SUITES="backend"\nDEVFLOW_SUITE_PATHS_backend="api"\nDEVFLOW_SUITE_CMD_backend="true"\n' "$T" > "$PENV"
pf() { bash "$PF" --worktree "$A" 2>&1; }
rc() { bash "$PF" --worktree "$A" >/dev/null 2>&1; echo $?; }

check "不是 dev-flow 工作区 → 64" "$(bash "$PF" --worktree "$T" >/dev/null 2>&1; echo $?)" 64
check "缺 --worktree → 64" "$(bash "$PF" >/dev/null 2>&1; echo $?)" 64

echo 2 > "$A/api/x.py"; g -C "$A" commit -q -am change
OUT="$(pf)"
check "什么都没做 → 1" "$(rc)" 1
check "  列出缺审查指纹" 1 "$(printf '%s' "$OUT" | grep -c '✗ 审查指纹：当前分支没有记录')"
check "  同时列出缺全量记录（不在第一处停下）" 1 "$(printf '%s' "$OUT" | grep -c '✗ 全量回归：改了声明栈的源码')"
check "  每处缺口带补救命令" 2 "$(printf '%s' "$OUT" | grep -c '补救：')"
check "  列出本任务的提交" 1 "$(printf '%s' "$OUT" | grep -c ' change$')"
check "  没有活动卡 → 说明不核对卡" 1 "$(printf '%s' "$OUT" | grep -c '没有活动卡')"

( cd "$A" && DEVFLOW_ACK_ALLOW_UNREVIEWED=1 bash "$FLOW/scripts/review-ack.sh" record >/dev/null 2>&1 )
OUT="$(pf)"
check "记了指纹 → 只剩全量" "1 0 1" "$(rc) $(printf '%s' "$OUT" | grep -c '✗ 审查指纹') $(printf '%s' "$OUT" | grep -c '✗ 全量回归')"
bash "$FLOW/scripts/suite-ack.sh" --worktree "$A" run >/dev/null 2>&1
OUT="$(pf)"
check "全绿 → 0" "$(rc)" 0
check "  提示下一步 pr-with-cleanup" 1 "$(printf '%s' "$OUT" | grep -c '就绪：push 后运行')"

printf '%s\n' '---' 'id: X-9' '---' '' '## Test Scenarios' '- UI-1：对应 A1' '  - Result: skip（工具不可用）' > "$T/card/requirement.md"
echo "$T/card" > "$GD/dev-flow/active-card"
OUT="$(pf)"
check "活动卡：验收项 skip + 缺任务行 → 1，两处都列" "1 1 1" "$(rc) $(printf '%s' "$OUT" | grep -c '✗ 验收项') $(printf '%s' "$OUT" | grep -c '✗ 度量：还没有 X-9')"
sed -i '' 's/Result: skip（工具不可用）/Result: pass/' "$T/card/requirement.md"
printf '%s\n' '{"task":"X-9","date":"2026-12-05"}' > "$T/art/metrics/metrics.jsonl"
check "验收项 pass + 有任务行 → 0" "$(rc)" 0

echo 3 > "$A/api/x.py"
OUT="$(pf)"
check "审过的路径改了没提交 → 指纹失效列为缺口" "1 1" "$(rc) $(printf '%s' "$OUT" | grep -c '✗ 审查指纹：记录之后 diff 又变了')"
check "  未提交文件作为信息列出" 1 "$(printf '%s' "$OUT" | grep -c 'api/x.py')"
g -C "$A" checkout -q -- api/x.py

touch "$GD/dev-flow/ship-block"
check "ship.sh block 封锁 → 1" "$(rc)" 1
rm -f "$GD/dev-flow/ship-block"
check "只读：跑完不改工作区状态" "" "$(git -C "$A" status --porcelain)"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
