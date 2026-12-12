#!/bin/bash
# ui-diff-surface.py: new user-visible items in a UI diff, and the channel (2026-12-05).
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
SF="$FLOW/scripts/ui-diff-surface.py"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-surface.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
R="$T/r"; g init -q -b main "$R"; mkdir -p "$R/web/src" "$R/api"
cat > "$R/web/src/Page.tsx" <<'X'
export function Page({ ok }) {
  return (
    <div>
      <Button type="default">提交</Button>
      <Form.Item name="title" label="标题"><Input /></Form.Item>
      <Table columns={[{ title: '名称', dataIndex: 'name' }, { title: '状态', dataIndex: 'status' }]} />
    </div>
  );
}
X
seq 1 30 | sed 's/^/const line = "第一版";/' > "$R/web/src/Big.tsx"
echo 'x = 1' > "$R/api/a.py"
g -C "$R" add . && g -C "$R" commit -q -m init
reset() { git -C "$R" reset -q --hard; git -C "$R" clean -qfd; }
sf() { "${DEVFLOW_PY:-/usr/bin/python3}" "$SF" --root "$R" --base-ref main --ui-paths "web/src" "$@" 2>&1; }
rc() { "${DEVFLOW_PY:-/usr/bin/python3}" "$SF" --root "$R" --base-ref main --ui-paths "web/src" "$@" >/dev/null 2>&1; echo $?; }
has() { printf '%s' "$1" | grep -cF -- "$2"; }

sed -i '' 's#<Button type="default">提交</Button>#<Button type="primary">提交</Button>#' "$R/web/src/Page.tsx"
OUT="$(sf)"
check "只改属性 → 不算新增、diff-audited" "0 1 0" "$(rc) $(has "$OUT" '（无）') $(has "$OUT" '[元素] <Button>')"

reset
sed -i '' 's#      <Button type="default">提交</Button>#      <Button type="default">提交</Button>\
      {ok \&\& <Tag>已审核</Tag>}\
      // 注释里的中文不算#' "$R/web/src/Page.tsx"
printf 'export const save = () => message.success("保存成功");\nexport const ask = () => Modal.confirm({ title: "确认删除" });\n' > "$R/web/src/new.ts"
OUT="$(sf)"
check "新增中文文案" 1 "$(has "$OUT" '[文案] 已审核')"
check "新增 JSX 元素" 1 "$(has "$OUT" '[元素] <Tag>')"
check "新增条件渲染" 1 "$(has "$OUT" '[条件渲染] {ok && <Tag>')"
check "注释里的中文跳过" 0 "$(has "$OUT" '注释里的中文')"
check "未跟踪新文件：toast 类调用" "1 1" "$(has "$OUT" '[提示] message') $(has "$OUT" '[提示] Modal')"
check "未跟踪新文件：文案" 1 "$(has "$OUT" '[文案] 确认删除')"
check "只有新增 → diff-audited" "0 1" "$(rc) $(has "$OUT" '通道: diff-audited')"
check "清单末尾提醒「清单不是全部」" 1 "$(has "$OUT" '让隐藏内容露出')"
check "Standard 档 → runtime" 1 "$(rc --tier Standard)"
check "带原型对照 → runtime" 1 "$(rc --prototype)"

reset
sed -i '' "s/, { title: '状态', dataIndex: 'status' }//" "$R/web/src/Page.tsx"
OUT="$(sf)"
check "删一列（同一行里）→ runtime，原因写列定义" "1 1" "$(rc) $(has "$OUT" '删除既有 列定义×1')"
reset
sed -i '' '/Form.Item/d' "$R/web/src/Page.tsx"
OUT="$(sf)"
check "删表单项 → runtime" "1 1" "$(rc) $(has "$OUT" '表单项×')"
reset
sed -i '' '/<Button/d' "$R/web/src/Page.tsx"
check "删既有 JSX 节点 → runtime" 1 "$(rc)"
reset
seq 1 25 | sed 's/^/const line = "第二版";/' > "$R/web/src/Big.tsx"
OUT="$(sf)"
check "删改原文件大半 → 按整组件重写，runtime" "1 1" "$(rc) $(has "$OUT" '按整组件重写处理')"
reset
git -C "$R" rm -q web/src/Big.tsx
OUT="$(sf)"
check "整个文件删除 → runtime" "1 1" "$(rc) $(has "$OUT" '整个文件删除')"
reset
echo 'y = "后端文案"' >> "$R/api/a.py"
OUT="$(sf)"
check "UI 路径以外的改动不进清单" "0 0" "$(rc) $(has "$OUT" '后端文案')"
check "基准 ref 不存在 → 2" 2 "$("${DEVFLOW_PY:-/usr/bin/python3}" "$SF" --root "$R" --base-ref nope --ui-paths web/src >/dev/null 2>&1; echo $?)"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
