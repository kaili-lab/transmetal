#!/bin/bash
# visible-ack.sh + its two gate entry points (ship-gate.sh push check and
# pr-with-cleanup.sh), in throwaway repos (core/verification.md「两种比较」).
# The gate checks what is delivered (HEAD), never the working tree; it guards
# honest mistakes, not adversarial use (core/design-principles.md).
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
VA="$FLOW/scripts/visible-ack.sh"
ACKSH="$FLOW/scripts/review-ack.sh"
GATE="$FLOW/scripts/hooks/ship-gate.sh"
PR="$FLOW/scripts/pr-with-cleanup.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-visible.XXXXXX")" || exit 1
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state"
export DEVFLOW_SHIP_GATE_AUDIT_LOG="$T/audit.log"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
va() { ( cd "$T/a" && bash "$VA" "$@" >/dev/null 2>&1; echo $? ); }
rec() { ( cd "$T/a" && bash "$VA" record --result skip --note assets/x >/dev/null 2>&1 ); }
gate() {
  local j
  j="$(/usr/bin/python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]}}))' "$1")"
  ( cd "$T/a" && printf '%s' "$j" | env -u CURSOR_VERSION -u OMPCODE CLAUDECODE=1 bash "$GATE" >/dev/null 2>&1; echo $? )
}
last() { tail -1 "$T/audit.log" 2>/dev/null | awk -F'\t' '{print $2}'; }
reack() { ( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 ); }
mkdir -p "$T/bin"
# gh stand-in: logs every call.
cat > "$T/bin/gh" <<GHSTUB
#!/bin/sh
echo "gh \$*" >> "$T/gh.log"
exit 0
GHSTUB
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

git init -q --bare -b main "$T/remote.git"
g init -q -b main "$T/a"
mkdir -p "$T/a/web/src" "$T/a/api"
echo 'button' > "$T/a/web/src/page.tsx"; echo 'srv' > "$T/a/api/svc.py"
echo 'same' > "$T/a/web/src/A.tsx"; echo 'same' > "$T/a/web/src/B.tsx"
g -C "$T/a" add -A && g -C "$T/a" commit -q -m init
g -C "$T/a" remote add origin "$T/remote.git" && g -C "$T/a" push -q origin main 2>/dev/null
g -C "$T/a" fetch -q origin && g -C "$T/a" remote set-head origin main >/dev/null
g -C "$T/a" checkout -q -b task-1
GD="$(git -C "$T/a" rev-parse --absolute-git-dir)"
mkdir -p "$GD/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/p"
echo p > "$GD/dev-flow/enabled"
PROFILE="$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
printf 'DEVFLOW_BASE_REF=origin/main\n' > "$PROFILE"
SLOT="$GD/dev-flow/visible-ack/task-1"

echo "=== 触发与记录 ==="
echo changed > "$T/a/web/src/page.tsx"; g -C "$T/a" commit -q -am ui
check "没声明 UI 路径：status 放行" "$(va status)" 0
check "  touches 答「不碰」" "$(va touches)" 1
printf 'DEVFLOW_UI_PATHS="web/src :(exclude,glob)**/*.test.*"\n' >> "$PROFILE"
check "HEAD 触及 UI 路径、没有记录：status=2" "$(va status)" 2
check "  touches 答「碰了」" "$(va touches)" 0
check "record 结果不合法：拒（64）" "$(va record --result 通过 --note x)" 64
check "record 不写 --note：拒（64）" "$(va record --result 零增删)" 64
check "record（skip + 原因）合法" "$(va record --result skip --note fixture)" 0
check "  已提交的状态与记录一致：status=0" "$(va status)" 0
echo t > "$T/a/web/src/page.test.tsx"; g -C "$T/a" add -A; g -C "$T/a" commit -q -m test
check "只多提交被排除的测试文件：仍匹配" "$(va status)" 0
echo more > "$T/a/web/src/page.tsx"; g -C "$T/a" commit -q -am more
check "记录之后 UI 又改并提交：status=1" "$(va status)" 1
rec
check "  重记后：status=0" "$(va status)" 0
echo s2 > "$T/a/api/svc.py"; g -C "$T/a" commit -q -am backend
check "只改非 UI 路径的提交，不影响记录" "$(va status)" 0

echo "=== 看交付的提交，不看工作区 ==="
cp "$T/a/web/src/page.tsx" "$T/page.keep"; git -C "$T/a" show main:web/src/page.tsx > "$T/a/web/src/page.tsx"
mv "$SLOT" "$SLOT.bak"
check "本地未提交地还原 UI 改动、没有记录：仍拒（status=2）" "$(va status)" 2
mv "$SLOT.bak" "$SLOT"; cp "$T/page.keep" "$T/a/web/src/page.tsx"
echo draft > "$T/a/web/src/Draft.tsx"
check "无关的未跟踪 UI 草稿不影响 status" "$(va status)" 0
check "  record 时提醒草稿未跟踪、不在记录里" "$( cd "$T/a" && bash "$VA" record --result skip --note x 2>&1 | grep -c '未跟踪，不在这次记录里' )" 1
check "  重记后仍匹配（草稿不进指纹）" "$(va status)" 0
rm -f "$T/a/web/src/Draft.tsx"
echo staged-new > "$T/a/web/src/New.tsx"; g -C "$T/a" add web/src/New.tsx; rec
g -C "$T/a" commit -q -m new-file
check "对账时已 git add 的新文件，原样提交后匹配" "$(va status)" 0

echo "=== 指纹的边界 ==="
g -C "$T/a" mv web/src/A.tsx web/src/C.tsx; g -C "$T/a" commit -q -m A-to-C; rec
g -C "$T/a" mv web/src/C.tsx web/src/A.tsx; g -C "$T/a" mv web/src/B.tsx web/src/C.tsx; g -C "$T/a" commit -q -m B-to-C
check "A 改名为 C 对的账，换成 B 改名为 C：status=1" "$(va status)" 1
g -C "$T/a" mv web/src/C.tsx web/src/B.tsx; g -C "$T/a" commit -q -m undo-rename; rec
printf 'q\n' > "$T/a/web/src/a\"b.tsx"; g -C "$T/a" add -A; g -C "$T/a" commit -q -m quote; rec
printf 'q2\n' > "$T/a/web/src/a\"b.tsx"; g -C "$T/a" commit -q -am quote2
check "文件名带双引号：对账后再改，status=1" "$(va status)" 1
rec
# Upstream moves on with a backend-only commit; merging it moves the merge-base.
g clone -q "$T/remote.git" "$T/up" 2>/dev/null
echo up > "$T/up/api/up.py"; g -C "$T/up" add -A; g -C "$T/up" commit -q -m up; g -C "$T/up" push -q origin main 2>/dev/null
g -C "$T/a" fetch -q origin; g -C "$T/a" merge -q --no-edit origin/main 2>/dev/null
check "合入只改后端的上游：记录仍有效" "$(va status)" 0

echo "=== 开工提交 ==="
START_HEAD="$(git -C "$T/a" rev-parse HEAD)"
check "start 记录开工提交" "$(va start)" 0
check "  start-sha 读出同一个提交" "$( cd "$T/a" && bash "$VA" start-sha 2>/dev/null )" "$START_HEAD"
g -C "$T/a" commit -q --allow-empty -m later
check "  再次 start 不覆盖" "$( cd "$T/a" && bash "$VA" start >/dev/null 2>&1; bash "$VA" start-sha 2>/dev/null )" "$START_HEAD"
for i in $(seq 1 25); do echo d > "$T/a/api/d$i.py"; done
check "  --force 覆盖，并把完整状态（25 条）落盘" "$( cd "$T/a" && bash "$VA" start --force >/dev/null 2>&1; grep -c . "$SLOT.start-status" )" 25
rm -f "$T/a"/api/d*.py
chmod a-w "$GD/dev-flow/visible-ack"
check "记录写不进去：报错（4），不报成功" "$(va record --result skip --note x)" 4
chmod u+w "$GD/dev-flow/visible-ack"

echo "=== ship-gate：push ==="
rec; reack
mv "$SLOT" "$SLOT.bak"
check "审查指纹有效、缺对账记录：push 拒" "$(gate 'git push origin task-1')" 2
check "  审计 deny:visible-missing" "$(last)" deny:visible-missing
mv "$SLOT.bak" "$SLOT"
check "有对账记录：push 放行" "$(gate 'git push origin task-1')" 0
echo v3 > "$T/a/web/src/page.tsx"; g -C "$T/a" commit -q -am ui-v3; reack
check "对账之后 UI 又改了（审查指纹已重记）：push 拒" "$(gate 'git push origin task-1')" 2
check "  审计 deny:visible-mismatch" "$(last)" deny:visible-mismatch

echo "=== pr-with-cleanup ==="
# origin points at a fake GitHub URL (the wrapper derives owner/repo from it), so
# pushes go to the bare repo by path and the tracking ref is refreshed explicitly.
pushx() { g -C "$T/a" push -q "$T/remote.git" "$1" 2>/dev/null; g -C "$T/a" fetch -q "$T/remote.git" "$1:refs/remotes/origin/$1" 2>/dev/null; }
rec; reack
g -C "$T/a" remote set-url origin "https://github.com/owner/repo.git"
pushx task-1
prrun() { ( cd "$T/a" && bash "$PR" --worktree "$T/a" create "$@" --title t --body x >/dev/null 2>&1; echo $? ); }
mv "$SLOT" "$SLOT.bak"
check "HEAD 触及 UI、缺对账记录：建 PR 拒" "$(prrun)" 2
check "  gh 没被调用（没建 PR）" "$(cat "$T/gh.log" 2>/dev/null | grep -c 'pr create')" 0
mv "$SLOT.bak" "$SLOT"
check "有对账记录：建 PR 放行" "$(prrun)" 0
check "  gh 收到 pr create" "$(grep -c 'pr create' "$T/gh.log")" 1
echo v4 > "$T/a/web/src/page.tsx"; g -C "$T/a" commit -q -am ui-v4; rec; reack
check "新提交已对账但忘了 push：建 PR 拒" "$(prrun)" 2
pushx task-1
check "  push 之后：放行" "$(prrun)" 0

echo "=== --base 非默认分支（hotfix 进 release）==="
g -C "$T/a" checkout -q -b rel origin/main
echo red > "$T/a/web/src/page.tsx"; g -C "$T/a" commit -q -am rel-red; pushx rel
g -C "$T/a" checkout -q -b hotfix-1
git -C "$T/a" show origin/main:web/src/page.tsx > "$T/a/web/src/page.tsx"; g -C "$T/a" commit -q -am back-to-main
check "以默认基准（main）看不碰 UI" "$(va status)" 0
check "以 release 为基准：碰了 UI、没有记录（status=2）" "$(va status --base-ref origin/rel)" 2
pushx hotfix-1; reack
check "  建 PR --base rel、没有记录：拒" "$(prrun --base rel)" 2
( cd "$T/a" && bash "$VA" record --result skip --note x --base-ref origin/rel >/dev/null 2>&1 )
check "  按 release 基准 record 后：建 PR --base rel 放行" "$(prrun --base rel)" 0

echo "=== 文件类型 ==="
g -C "$T/a" checkout -q task-1
printf 'authors.txt' > "$T/a/web/src/credits"; g -C "$T/a" add -A; g -C "$T/a" commit -q -m credits; rec
rm "$T/a/web/src/credits"; ln -s authors.txt "$T/a/web/src/credits"; g -C "$T/a" add -A; g -C "$T/a" commit -q -m symlink
check "内容相同的普通文件改成符号链接：status=1" "$(va status)" 1
rec
check "  重记后：status=0" "$(va status)" 0
g -C "$T/a" rm -q web/src/credits; mkdir -p "$T/a/web/src/credits"; echo svg > "$T/a/web/src/credits/icon.svg"; g -C "$T/a" add -A
check "文件改成同名目录：record 能完成" "$(va record --result skip --note x)" 0
g -C "$T/a" commit -q -m file-to-dir
check "  提交后匹配" "$(va status)" 0


echo "=== 改前证据登记与比对（ui-inventory，虚构的馆藏列表）==="
mk_inv() { # $1=file  $2=headers(|-separated)  $3..=controls "role|name|column|states(,)"
  local f="$1" h="$2"; shift 2
  /usr/bin/python3 - "$f" "$h" "$@" <<'PY'
import json, sys
f, h, *cs = sys.argv[1:]
ctrls = []
for c in cs:
    role, name, col, st = (c.split("|") + ["", "", "", ""])[:4]
    ctrls.append({"role": role, "name": name, "column": col, "states": [x for x in st.split(",") if x]})
json.dump({"kind": "ui-inventory/1", "url": "/p", "tables": [{"headers": h.split("|")}], "controls": ctrls}, open(f, "w"), ensure_ascii=False)
PY
}
mk_inv "$T/inv-before.json" "排序|馆藏名称|借期（天）|可借册数|押金（元）|借阅方式|上架间隔（天）|操作" \
  "switch||馆藏名称|checked=true" "textbox|例如:科普读物|馆藏名称|" "spinbutton||借期（天）|" "spinbutton||可借册数|" \
  "spinbutton||押金（元）|" "spinbutton||上架间隔（天）|" "button|删除|操作|" "button|保存更改||"
mk_inv "$T/inv-after.json" "排序|馆藏名称|借阅方式|押金（元）|借期（天）|可借册数|预留天数|上架间隔|启用（保存后生效）|操作" \
  "textbox|例如:科普读物|馆藏名称|" "spinbutton|科普读物 押金|押金（元）|" "spinbutton|科普读物 借期|借期（天）|" \
  "spinbutton|科普读物 可借册数|可借册数|" "spinbutton|科普读物 预留天数|预留天数|" "spinbutton|科普读物 上架间隔|上架间隔|" \
  "switch||启用（保存后生效）|checked=true" "button|删除科普读物|操作|" "button|保存更改||disabled"
DIFF="$(/usr/bin/python3 "$FLOW/scripts/ui-inventory-diff.py" "$T/inv-before.json" "$T/inv-after.json")"; DRC=$?
check "比对：有差异返回 1" "$DRC" 1
check "  报出新增列「预留天数」" "$(printf '%s' "$DIFF" | grep -c '^+ 列 「预留天数」$')" 1
check "  报出新增列「启用」（单位/括注后缀忽略）" "$(printf '%s' "$DIFF" | grep -c '^+ 列 「启用」$')" 1
check "  列名只差「（天）」不算增删" "$(printf '%s' "$DIFF" | grep -c '^[+-] 列 「上架间隔')" 0
check "  开关从「馆藏名称」列移走" "$(printf '%s' "$DIFF" | grep -c '^- 控件 列「馆藏名称」 switch')" 1
check "  页面按钮从可用变禁用：报状态变化" "$(printf '%s' "$DIFF" | grep -c '^~ 状态 页面 button 「保存更改」')" 1
check "  只差可访问名称的控件只进「名称」低优先级段" "$(printf '%s' "$DIFF" | grep -c '^[+-] 控件 列「押金」')" 0
check "两份相同：返回 0「无差异」" "$(/usr/bin/python3 "$FLOW/scripts/ui-inventory-diff.py" "$T/inv-before.json" "$T/inv-before.json" >/dev/null; echo $?)" 0
check "不是 ui-inventory 格式：返回 2" "$(echo '{}' > "$T/bad.json"; /usr/bin/python3 "$FLOW/scripts/ui-inventory-diff.py" "$T/bad.json" "$T/inv-after.json" >/dev/null 2>&1; echo $?)" 2

g -C "$T/a" checkout -q -b task-ev task-1
( cd "$T/a" && bash "$VA" start --force >/dev/null 2>&1 )
check "已归属但没登记改前证据：拒（2）" "$(echo e1 > "$T/a/web/src/page.tsx"; va record --result 已归属 --note x --after "$T/inv-after.json")" 2
g -C "$T/a" checkout -q -- web/src/page.tsx
check "UI 路径未改动时登记改前证据：接受" "$(va before "$T/inv-before.json")" 0
echo e2 > "$T/a/web/src/page.tsx"
check "UI 路径已改动后再登记改前证据：拒（1）" "$(va before "$T/inv-after.json")" 1
check "已归属但没给 --after：拒（64）" "$(va record --result 已归属 --note x)" 64
check "零增删但比对出差异：拒（1）" "$(va record --result 零增删 --note x --after "$T/inv-after.json")" 1
OUT="$( cd "$T/a" && bash "$VA" record --result 已归属 --note x --after "$T/inv-after.json" 2>&1 )"; RC=$?
check "已归属 + 改前改后证据：记录成功" "$RC" 0
check "  打印出要逐项归属的差异清单" "$(printf '%s' "$OUT" | grep -c '+ 列 「预留天数」')" 1
check "  差异清单写进对账记录" "$(grep -c '^diff: + 列 「预留天数」' "$GD/dev-flow/visible-ack/task-ev")" 1
echo moved > "$T/a/api/moved.py"; g -C "$T/a" add api/moved.py; g -C "$T/a" commit -q -m non-ui
( cd "$T/a" && bash "$VA" start --force >/dev/null 2>&1 )
check "start 被 --force 改到新提交后，旧的改前证据不再有效（2）" "$(va record --result 已归属 --note x --after "$T/inv-after.json")" 2
check "skip 只要原因，不要证据" "$(va record --result skip --note '页面跑不起来：缺本地 seed')" 0


echo "=== 审查补充的 6 条（2026-11-26）==="
# 5. 同列两个按钮对调禁用状态
mk_inv "$T/sw-b.json" "排序|馆藏名称" "button|上移|排序|disabled" "button|下移|排序|"
mk_inv "$T/sw-a.json" "排序|馆藏名称" "button|上移|排序|" "button|下移|排序|disabled"
check "上移、下移对调禁用状态：报状态变化" "$(/usr/bin/python3 "$FLOW/scripts/ui-inventory-diff.py" "$T/sw-b.json" "$T/sw-a.json" | grep -c '^~ 状态 列「排序」 button')" 1
# 4. 开工后新建、尚未 git add 的 UI 文件：改前登记拒绝；开工后改了 UI 以外的文件：登记时列出
g -C "$T/a" checkout -q -f -b task-r4 task-1
g -C "$T/a" clean -q -fd -- web api
( cd "$T/a" && bash "$VA" start --force >/dev/null 2>&1 )
echo newpage > "$T/a/web/src/NewPage.tsx"
check "开工后新建、未 git add 的 UI 文件：改前登记拒（1）" "$(va before "$T/inv-before.json")" 1
rm -f "$T/a/web/src/NewPage.tsx"
echo api-change > "$T/a/api/svc.py"
check "开工后改了 UI 以外的文件：登记成功但列出该文件" "$( cd "$T/a" && bash "$VA" before "$T/inv-before.json" 2>&1 | grep -c 'api/svc.py' )" 1
g -C "$T/a" checkout -q -- api/svc.py
# 3. 补拍：临时工作区在开工提交 → 登记回本任务
SSHA="$( cd "$T/a" && bash "$VA" start-sha 2>/dev/null )"
echo changed-ui > "$T/a/web/src/page.tsx"
check "  本任务已改 UI，直接登记改前证据被拒" "$(va before "$T/inv-before.json")" 1
g -C "$T/a" worktree add -q --detach "$T/supp" "$SSHA"
check "补拍工作区在开工提交：--from-worktree 登记回本任务" "$(va before "$T/inv-before.json" --from-worktree "$T/supp")" 0
check "  登记后本任务可以按「已归属」记录" "$(va record --result 已归属 --note x --after "$T/inv-after.json")" 0
g -C "$T/supp" checkout -q --detach HEAD~1 2>/dev/null
check "补拍工作区不在开工提交：拒（1）" "$(va before "$T/inv-before.json" --from-worktree "$T/supp")" 1
g -C "$T/a" worktree remove --force "$T/supp"
g -C "$T/a" checkout -q -- web/src/page.tsx
# 2. 按 release 基准记录后，push 不带基准也按同一基准判断
g -C "$T/a" checkout -q hotfix-1
reack
check "hotfix 按 release 基准记录过：push 按记录的基准判断，放行" "$(gate 'git push origin hotfix-1')" 0
# 1. 新分支从没 push 过：建 PR 拒
g -C "$T/a" checkout -q -b never-pushed task-1
rec; reack
check "新分支从没 push 过：建 PR 拒" "$( cd "$T/a" && bash "$PR" --worktree "$T/a" create --title t --body x 2>&1 | grep -c '还没 push 过' )" 1

echo "=== diff-audited：Light UI 轻量通道（2026-12-05）==="
# 新工作区，避免和上面的分支状态互相影响。审查走真实的 review-dispatch.sh + 假 omp，
# 证明「派发时附上清单 → 成功后记下清单哈希 → record 核对」这条链路是通的。
L="$T/l"; g init -q -b main "$L"; mkdir -p "$L/web/src"
printf '<Button type="default">提交</Button>\n<Table columns={[{ dataIndex: "name" }]} />\n' > "$L/web/src/p.tsx"
g -C "$L" add -A && g -C "$L" commit -q -m init && g -C "$L" checkout -q -b light-1
LGD="$(git -C "$L" rev-parse --absolute-git-dir)"; mkdir -p "$LGD/dev-flow"; echo p > "$LGD/dev-flow/enabled"
LP="$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"; cp "$LP" "$T/lp.keep"
printf 'DEVFLOW_BASE_REF=main\nDEVFLOW_UI_PATHS="web/src"\n' > "$LP"
lva() { ( cd "$L" && bash "$VA" "$@" >/dev/null 2>&1; echo $? ); }
lerr() { ( cd "$L" && bash "$VA" "$@" 2>&1 >/dev/null ); }
lrec() { lva record --result diff-audited --note "Light 轻量通道"; }
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in @*) cp "${a#@}" "%s/last-dispatch.md" ;; esac; done\necho "## 新增可见项核对"\n' "$T" > "$T/bin/omp"; chmod +x "$T/bin/omp"
ldispatch() { echo "diff" > "$T/lp.md"; ( cd "$L" && DEVFLOW_DISPATCH_LEDGER="$T/l-ledger.jsonl" bash "$FLOW/scripts/review-dispatch.sh" --role code-reviewer --worktree "$L" --task-key light --prompt-file "$T/lp.md" --prefer omp:fake/m >/dev/null 2>&1 ); }
lack() { ( cd "$L" && DEVFLOW_DISPATCH_LEDGER="$T/l-ledger.jsonl" bash "$ACKSH" record "$@" >/dev/null 2>&1 ); }
# 没重派就记指纹现在会被拒；下面两处要测的是其后的清单检查，走带理由的出口越过指纹这一层。
lack_delta() { lack --unreviewed-delta "测清单检查"; }
printf '<Button type="primary">提交</Button>\n<Table columns={[{ dataIndex: "name" }]} />\n<Tag>已审核</Tag>\n' > "$L/web/src/p.tsx"
check "没有原始需求文件：diff-audited 拒（2）" "$(lrec)" 2
( cd "$L" && printf '把提交按钮改成蓝色\n' | bash "$FLOW/scripts/active-card.sh" raw --start >/dev/null )
check "没有审查指纹：拒（2）" "$(lrec)" 2
ldispatch; lack
check "派发时附上了原始需求和清单" "1 1 1" "$(grep -c '## 新增可见项核对（Light UI' "$T/last-dispatch.md") $(grep -c '把提交按钮改成蓝色' "$T/last-dispatch.md") $(grep -cF '[文案] 已审核' "$T/last-dispatch.md")"
check "审查通过后记下了清单哈希" 1 "$([ -s "$LGD/dev-flow/visible-ack/light-1.surface-reviewed" ] && echo 1 || echo 0)"
check "原文 + 审查指纹 + 审过当前清单：diff-audited 记上（0）" "$(lrec)" 0
check "  记录里有原文与清单的哈希" "1 1" "$(grep -c '^raw: ' "$LGD/dev-flow/visible-ack/light-1") $(grep -c '^surface: ' "$LGD/dev-flow/visible-ack/light-1")"
g -C "$L" add -A && g -C "$L" commit -q -m light
check "提交后 status 一致（0）" "$(lva status)" 0
echo '<Alert>新提示</Alert>' >> "$L/web/src/p.tsx"; g -C "$L" commit -q -am more
check "记录后又改 UI：status 失效（1）" "$(lva status)" 1
lack; check "没重派就记指纹：被拒，指纹仍是旧的（1）" "$( cd "$L" && bash "$ACKSH" status >/dev/null 2>&1; echo $? )" 1
lack_delta
check "审查没看过新清单：diff-audited 拒（2）" "$(lrec)" 2
check "  提示重派代码审查" 1 "$(lerr record --result diff-audited --note x | grep -c '重派代码审查')"
ldispatch; lack
check "重派后记上（0）" "$(lrec)" 0
sed -i '' '/<Table/d' "$L/web/src/p.tsx"; lack_delta
check "删了既有列：要走运行时，diff-audited 拒（2）" "$(lrec)" 2
check "  拒绝信息写明原因" 1 "$(lerr record --result diff-audited --note x | grep -c '列定义')"
g -C "$L" checkout -q -- web/src/p.tsx
( cd "$L" && bash "$FLOW/scripts/active-card.sh" clear >/dev/null )
check "active-card.sh clear 删掉原始需求文件" 0 "$([ -e "$LGD/dev-flow/light-raw-request.md" ] && echo 1 || echo 0)"
cp "$T/lp.keep" "$LP"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
