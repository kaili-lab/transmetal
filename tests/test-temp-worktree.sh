#!/bin/bash
# temp-worktree.sh: the one way a task may open a second worktree. Detached, temporary, removable only if it made it.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
TW="$FLOW/scripts/temp-worktree.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-tempwt.XXXXXX")" || exit 1
T="$(cd -P "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state" TMPDIR="$T/systmp"
unset DEVFLOW_BASE_REF
mkdir -p "$TMPDIR"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
exists() { [ -e "$1" ] && echo 1 || echo 0; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
tw() { ( cd "$W" && bash "$TW" "$@" 2>"$T/err" ); }

git init -q --bare -b main "$T/remote.git"
W="$T/proj"; g init -q -b main "$W"; echo base > "$W/f.txt"; g -C "$W" add f.txt; g -C "$W" commit -q -m base
g -C "$W" remote add origin "$T/remote.git"; g -C "$W" push -q origin main 2>/dev/null; g -C "$W" fetch -q origin; g -C "$W" remote set-head origin main >/dev/null
BASE="$(git -C "$W" rev-parse HEAD)"
g -C "$W" checkout -q -b task; echo task > "$W/f.txt"; g -C "$W" commit -q -am task
echo dirty > "$W/f.txt"

D="$(tw add)"; RC=$?
check "add 不带参数：成功" "$RC" 0
[ -d "$D" ] || { echo "PASS=$PASS FAIL=${FAIL}（没建出工作区，后面不跑）"; exit 1; }
check "  内容是上游基准，不是任务分支" "$(cat "$D/f.txt" 2>/dev/null)" base
check "  detached，没有新建分支" "$(git -C "$D" symbolic-ref -q HEAD >/dev/null 2>&1; echo $?) $(git -C "$W" branch | wc -l | tr -d ' ')" "1 2"
check "  和本工作区是同一个仓库" "$(cd "$D" 2>/dev/null && cd "$(git rev-parse --git-common-dir)" && pwd -P)" "$W/.git"
[[ "$D" == "$TMPDIR"/*proj* ]] && IN_TMP=1 || IN_TMP=0
check "  放在临时目录，名字带工作区名（收尾报告按它找残留）" "$IN_TMP" 1
check "  本工作区的分支和未提交改动没动" "$(git -C "$W" branch --show-current) $(cat "$W/f.txt")" "task dirty"
mkdir -p "$D/node_modules"; echo x > "$D/node_modules/x"; echo changed > "$D/f.txt"
check "remove：带着依赖和改动也能删" "$(tw remove "$D" >/dev/null; echo $?)$(exists "$D")" 00
check "  git 里的登记和外层临时目录都没了" "$(git -C "$W" worktree list | wc -l | tr -d ' ') $(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')" "1 0"

D="$(tw add HEAD)"; check "add 指定提交" "$(cat "$D/f.txt" 2>/dev/null)" task; tw remove "$D" >/dev/null
check "提交不存在：退出 2，不留目录" "$(tw add no-such-rev >/dev/null; echo $?) $(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')" "2 0"
check "不接受选项（例如 -b）" "$(tw add -b >/dev/null; echo $?)$(tw add -b x >/dev/null; echo $?)" 22

g -C "$W" worktree add -q --detach "$T/handmade" "$BASE" 2>/dev/null
check "不是它建的工作区：拒绝删除" "$(tw remove "$T/handmade" >/dev/null; echo $?)$(exists "$T/handmade/f.txt")" 21
check "本工作区自己：拒绝删除" "$(tw remove "$W" >/dev/null; echo $?)$(exists "$W/f.txt")" 21
mkdir "$T/plain"; check "普通目录：拒绝删除" "$(tw remove "$T/plain" >/dev/null; echo $?)$(exists "$T/plain")" 21
check "不在 git 工作区里：退出 2" "$(cd "$T" && bash "$TW" add >/dev/null 2>&1; echo $?)" 2

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
