#!/bin/bash
# task-cleanup.sh: deletes only its fixed locations, keeps evidence, refuses anything odd.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
CLEAN="$FLOW/scripts/task-cleanup.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-cleanup.XXXXXX")" || exit 1
T="$(cd -P "$T" && pwd -P)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state" TMPDIR="$T/systmp"
mkdir -p "$TMPDIR"
unset DEVFLOW_TRANSPORT_DIR
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
exists() { [ -e "$1" ] && echo 1 || echo 0; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
run() { ( cd "$1" && shift && bash "$CLEAN" "$@" >"$T/out" 2>"$T/err"; echo $? ); }

W="$T/wt-cleanup-a"; O="$T/wt-cleanup-b"
g init -q -b main "$W" && g -C "$W" commit -q --allow-empty -m init
g init -q -b main "$O" && g -C "$O" commit -q --allow-empty -m init
SAME="$T/other-parent/wt-cleanup-a"
g init -q -b main "$SAME" && g -C "$SAME" commit -q --allow-empty -m init
key() { ( . "$FLOW/scripts/lib/devflow.sh"; devflow_worktree_key "$1" ); }
KA="$(key "$W")"; KB="$(key "$O")"; KS="$(key "$SAME")"
GD="$(git -C "$W" rev-parse --absolute-git-dir)"
S="$GD/dev-flow"; TR="$DEVFLOW_STATE_DIR/transport"
CARDS="$T/cards"; CARD="$CARDS/requirements/2026/DF-2026-0042-sample"

check "未启用的工作区拒绝" "$(run "$W" --worktree "$W")" 2
mkdir -p "$S" "$(git -C "$O" rev-parse --absolute-git-dir)/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/p" "$CARD/assets"
echo p > "$S/enabled"; echo p > "$(git -C "$O" rev-parse --absolute-git-dir)/dev-flow/enabled"
echo "DEVFLOW_ARTIFACT_ROOT=$CARDS" > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
touch "$CARD/requirement.md"; echo "$CARD" > "$S/active-card"; echo fp > "$S/review-ack"

seed() {
  mkdir -p "$S/tmp/sub" "$W/.playwright-mcp/nested" "$TR/$KA/key/role.x" "$TR/$KB/key"
  touch "$S/tmp/sub/a.diff" "$W/.playwright-mcp/page.yml" "$TR/$KA/key/role.x/dispatch.md" "$TR/$KB/key/other.md"
  echo shot > "$W/.playwright-mcp/nested/before-01.png"
}

seed; touch "$W/keep.txt"
check "从别的工作区调用被拒" "$(run "$O" --worktree "$W")" 2
check "不接受路径参数" "$(run "$W" --worktree "$W" "$T/keep")" 2
check "--dry-run 成功" "$(run "$W" --worktree "$W" --dry-run)" 0
check "  --dry-run 不删文件" "$(exists "$S/tmp/sub/a.diff")$(exists "$W/.playwright-mcp/page.yml")$(exists "$TR/$KA/key/role.x/dispatch.md")" 111
check "  --dry-run 不移动截图" "$(exists "$CARD/assets/playwright/before-01.png")" 0

check "实际清理成功" "$(run "$W" --worktree "$W")" 0
check "  三个位置都清空" "$(find "$S/tmp" "$W/.playwright-mcp" "$TR/$KA" -mindepth 1 | wc -l | tr -d ' ')" 0
check "  截图移到卡目录" "$(exists "$CARD/assets/playwright/before-01.png")" 1
check "  别的工作区的文件还在" "$(exists "$TR/$KB/key/other.md")" 1
check "  长期状态和卡都还在" "$(exists "$S/review-ack")$(exists "$S/active-card")$(exists "$S/enabled")$(exists "$CARD/requirement.md")$(exists "$W/keep.txt")" 11111
check "再跑一次也成功" "$(run "$W" --worktree "$W")" 0

mkdir -p "$W/.playwright-mcp/nested"; echo second > "$W/.playwright-mcp/nested/before-01.png"
check "同名截图也能清理" "$(run "$W" --worktree "$W")" 0
check "  不覆盖已有截图" "$(cat "$CARD/assets/playwright/before-01.png")/$(cat "$CARD/assets/playwright/before-01-1.png")" shot/second

echo "$FLOW/core/templates/light" > "$S/active-card"
echo light > "$W/.playwright-mcp/light.png"
check "Light 任务清理成功" "$(run "$W" --worktree "$W")" 0
check "  Light 截图不进任何卡目录" "$(exists "$W/.playwright-mcp/light.png")$(find "$FLOW/core/templates/light" -name '*.png' | wc -l | tr -d ' ')" 00
echo "$CARD" > "$S/active-card"

mkdir -p "$TR/$KS"; touch "$TR/$KS/same-name.md"
check "同名工作区的键不同" "$([ "$KA" != "$KS" ] && echo 1 || echo 0)" 1
check "同名工作区时清理成功" "$(run "$W" --worktree "$W")" 0
check "  同名工作区的文件还在" "$(exists "$TR/$KS/same-name.md")" 1

echo stuck > "$W/.playwright-mcp/stuck.png"; chmod 555 "$CARD/assets/playwright"
check "截图移不走时报错" "$(run "$W" --worktree "$W")" 1
check "  移不走的截图不删" "$(exists "$W/.playwright-mcp/stuck.png")" 1
chmod 755 "$CARD/assets/playwright"

rmdir "$W/.playwright-mcp/nested" 2>/dev/null
rm -rf "$W/.playwright-mcp"; mkdir "$T/precious"; touch "$T/precious/data"; ln -s "$T/precious" "$W/.playwright-mcp"
check "清理位置是软链接时报错" "$(run "$W" --worktree "$W")" 1
check "  软链接指向的文件还在" "$(exists "$T/precious/data")" 1
rm "$W/.playwright-mcp"

mkdir -p "$T/realstate/$KA"; touch "$T/realstate/$KA/data"; ln -s "$T/realstate" "$T/linked"
check "父目录是软链接时报错" "$(DEVFLOW_TRANSPORT_DIR="$T/linked" run "$W" --worktree "$W")" 1
check "  父目录软链接下的文件还在" "$(exists "$T/realstate/$KA/data")" 1

mkdir -p "$T/ov/$KA"; touch "$T/ov/$KA/card-file"
echo "DEVFLOW_ARTIFACT_ROOT=$T/ov/$KA/cards" > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
mkdir -p "$T/ov/$KA/cards"
check "清理位置包含卡目录时报错" "$(DEVFLOW_TRANSPORT_DIR="$T/ov" run "$W" --worktree "$W")" 1
check "  卡目录旁的文件还在" "$(exists "$T/ov/$KA/card-file")" 1
echo "DEVFLOW_ARTIFACT_ROOT=$CARDS" > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"

mkdir -p "$S/tmp/locked"; touch "$S/tmp/locked/f"; chmod 555 "$S/tmp/locked"
check "删不掉时报错" "$(run "$W" --worktree "$W")" 1
chmod 755 "$S/tmp/locked"; rm -f "$S/tmp/locked/f"; rmdir "$S/tmp/locked"

touch "$TMPDIR/DF-2026-0042-prompt.md" "$TMPDIR/wt-cleanup-a-pr-body.md" "$TMPDIR/unrelated.md"
check "系统临时目录有残留时仍成功" "$(run "$W" --worktree "$W")" 0
check "  报告带卡号和工作区名的文件" "$(grep -c -e 'DF-2026-0042-prompt.md' -e 'wt-cleanup-a-pr-body.md' "$T/out")" 2
check "  不报告无关文件" "$(grep -c 'unrelated.md' "$T/out")" 0
check "  系统临时目录的文件不删" "$(exists "$TMPDIR/DF-2026-0042-prompt.md")$(exists "$TMPDIR/wt-cleanup-a-pr-body.md")" 11

mkdir -p "$T/fake" "$S/tmp"; touch "$S/tmp/in-use"
printf '#!/bin/bash\nsleep 30\n' > "$T/fake/review-dispatch.sh"
bash "$T/fake/review-dispatch.sh" --role r --worktree "$W" --task-key k & FAKE=$!
sleep 0.2
check "审查在跑时拒绝清理" "$(run "$W" --worktree "$W")" 3
check "  审查在跑时不删文件" "$(exists "$S/tmp/in-use")" 1
check "  --dry-run 不受影响" "$(run "$W" --worktree "$W" --dry-run)" 0
kill "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null
check "审查结束后可以清理" "$(run "$W" --worktree "$W")" 0
check "  文件已清" "$(exists "$S/tmp/in-use")" 0

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
