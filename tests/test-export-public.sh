#!/bin/bash
# export-public.sh on a throwaway source repository with a stand-in tests/run.sh:
# what may reach the public directory, and every case that must stop the export.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-export-test.XXXXXX")" || exit 1
T="$(cd -P "$T" && pwd -P)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" TMPDIR="$T/tmp"
mkdir -p "$TMPDIR" "$DEVFLOW_CONFIG_DIR"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
S="$T/src"; D="$T/public"
ex() { bash "$S/scripts/export-public.sh" "$@" > "$T/out" 2>&1; echo $?; }
list() { ( cd "$1" && find . -type f ! -path './.git/*' | LC_ALL=C sort | tr '\n' ' ' ); }

g init -q -b main "$S"
mkdir -p "$S/scripts" "$S/tests" "$S/core" "$S/profiles/example" "$S/profiles/real" "$S/private"
cp "$FLOW/scripts/export-public.sh" "$S/scripts/"
echo readme > "$S/README.md"; echo rule > "$S/core/a.md"; echo ex > "$S/profiles/example/p"; echo secret > "$S/profiles/real/p"
echo top > "$S/notes.txt"; echo note > "$S/private/n.md"; echo private/ > "$S/.gitignore"
# Stand-in suite: scans like test-refs.sh reports, leaves a file behind, fails on demand.
cat > "$S/tests/run.sh" <<'RUN'
#!/bin/bash
R="$(cd "$(dirname "$0")/.." && pwd -P)"
touch "$R/left-by-tests"
git -C "$R" log --format=%s > "$DEVFLOW_CONFIG_DIR/seen-log" 2>&1
echo "${DEVFLOW_HOME:-unset}" > "$DEVFLOW_CONFIG_DIR/seen-home"
grep -rq FORBIDDEN "$R/core" && { echo "  not ok  core/a.md:1 含公开词表里的词「FORBIDDEN」"; exit 1; }
[ ! -e "$DEVFLOW_CONFIG_DIR/skip" ] || echo "  skip  没有 node"
[ -e "$DEVFLOW_CONFIG_DIR/silent" ] || echo "  公开词表：1 个词，已扫 3 个文件"
exit 0
RUN
g -C "$S" add -A; g -C "$S" commit -q -m init
WANT="./.gitignore ./README.md ./core/a.md ./profiles/example/p ./scripts/export-public.sh ./tests/run.sh "

echo "=== 词表是前提 ==="
check "没有词表：拒绝（1）" "$(ex "$D")" 1
check "  目标没有建出来" "$([ -e "$D" ] && echo 1 || echo 0)" 0
: > "$DEVFLOW_CONFIG_DIR/publish-denylist"
check "词表是空文件：拒绝（1）" "$(ex "$D")" 1
echo FORBIDDEN > "$DEVFLOW_CONFIG_DIR/publish-denylist"
touch "$DEVFLOW_CONFIG_DIR/silent"
check "测试通过但没报告扫过词表：拒绝（1）" "$(ex "$D")" 1
check "  目标没有建出来" "$([ -e "$D" ] && echo 1 || echo 0)" 0
rm "$DEVFLOW_CONFIG_DIR/silent"; touch "$DEVFLOW_CONFIG_DIR/skip"
check "有测试被跳过：拒绝（1）" "$(ex "$D")" 1
rm "$DEVFLOW_CONFIG_DIR/skip"

echo "=== 导出内容 ==="
echo draft >> "$S/core/a.md"; echo new > "$S/core/untracked.md"
check "正常导出（0）" "$(DEVFLOW_HOME=/elsewhere ex "$D")" 0
check "  只有白名单里的已提交文件，没有 private、别的项目配置、未跟踪文件和测试残留" "$(list "$D")" "$WANT"
check "  内容是提交里的，不是工作目录里的" "$(cat "$D/core/a.md")" rule
check "  没带 .git" "$([ -e "$D/.git" ] && echo 1 || echo 0)" 0
check "  可执行位保留" "$([ -x "$D/scripts/export-public.sh" ] && echo 1 || echo 0)" 1
check "  调用方的 DEVFLOW_HOME 不传给测试" "$(cat "$DEVFLOW_CONFIG_DIR/seen-home")" unset
check "  测试副本是只有一次提交的仓库，没有源仓库历史" "$(cat "$DEVFLOW_CONFIG_DIR/seen-log")" export
check "  点名没导出的文件" "$(grep -cE '^    (notes.txt|profiles/real/p)$' "$T/out")" 2
check "  点名白名单里缺的文件" "$(grep -c '这个提交里没有：.*LICENSE' "$T/out")" 1
check "  提醒有未提交的改动" "$(grep -c '未提交的改动' "$T/out")" 1
check "  临时目录清掉了" "$(find "$TMPDIR" -mindepth 1 | wc -l | tr -d ' ')" 0
g -C "$S" checkout -q -- core/a.md; rm "$S/core/untracked.md"

echo "=== 目标目录 ==="
echo mine > "$D/core/a.md"
check "目标不是空的：拒绝（2）" "$(ex "$D")" 2
check "  原有文件没动" "$(cat "$D/core/a.md")" mine
check "目标在源仓库里：拒绝（2）" "$(ex "$S/out")" 2
check "源仓库在目标里：拒绝（2）" "$(ex "$T")" 2
mkdir "$T/real"; ln -s "$T/real" "$T/link"
check "目标是软链接：拒绝（2）" "$(ex "$T/link")" 2
check "没给目标：拒绝（2）" "$(ex)" 2
g init -q -b main "$T/pub"; g -C "$T/pub" commit -q --allow-empty -m first
check "目标是工作目录为空的公开仓库：导出（0）" "$(ex "$T/pub")" 0
check "  原有提交还在，没有新提交" "$(g -C "$T/pub" rev-list --count HEAD)" 1
check "  文件齐全" "$(list "$T/pub")" "$WANT"
g clone -q --no-checkout "$S" "$T/clone" 2>/dev/null
check "目标仓库带源仓库历史：拒绝（2）" "$(ex "$T/clone")" 2
g -C "$S" worktree add -q --detach --no-checkout "$T/wt" 2>/dev/null
check "目标是源仓库的附属工作区：拒绝（2）" "$(ex "$T/wt")" 2
check "目标是别的仓库里的普通子目录：拒绝（2）" "$(ex "$T/clone/public")" 2
check "  目标没有建出来" "$([ -e "$T/clone/public" ] && echo 1 || echo 0)" 0
mkdir "$T/pub/inner"; g init -q "$T/pub/inner"
check "  自己是独立仓库就可以：导出（0）" "$(ex "$T/pub/inner")" 0

echo "=== 检查没通过 ==="
OLD="$(git -C "$S" rev-parse HEAD)"
echo FORBIDDEN > "$S/core/a.md"; g -C "$S" commit -q -am leak
check "命中词表：拒绝（1）" "$(ex "$T/leak")" 1
check "  目标没有建出来" "$([ -e "$T/leak" ] && echo 1 || echo 0)" 0
check "  打印命中的位置" "$(grep -c 'core/a.md:1' "$T/out")" 1
check "--rev 指定干净的旧提交：导出（0）" "$(ex "$T/old" --rev "$OLD")" 0
check "--rev 不存在：拒绝（2）" "$(ex "$T/none" --rev nope)" 2
echo rule > "$S/core/a.md"; ln -s /etc/hosts "$S/core/link"; g -C "$S" add -A; g -C "$S" commit -q -m link
check "内容里有软链接：拒绝（1）" "$(ex "$T/sym")" 1
rm "$S/core/link"; mkdir "$S/core/private"; echo note > "$S/core/private/n.md"; g -C "$S" add -f -A; g -C "$S" commit -q -m nested
check "白名单目录里嵌着 private/：拒绝（1）" "$(ex "$T/nested")" 1
check "导出副本里不能再导出（没有提交可用）" "$(bash "$D/scripts/export-public.sh" "$T/again" >/dev/null 2>&1; echo $?)" 1

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
