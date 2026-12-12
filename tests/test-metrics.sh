#!/bin/bash
# metrics-append.py: accepts a minimal task row, rejects unknown keys, duplicates, fake zeros are allowed only as values.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
M="$FLOW/scripts/metrics-append.py"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-metrics.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
ROW='{"task":"DF-2026-0001-x","date":"2026-11-01","tier":"light","type":"bug-be","oracle_red":true,"ui_verified":false,"review_findings":0,"review_valid":0,"rounds":0,"stall":null,"subagents":{"code":{"verdict":"通过","findings":0,"addressed":0,"returned":"normal"}},"quality":{"concept_abstraction":{"applicable":false,"findings":0,"addressed":0},"public_boundary":{"applicable":false,"findings":0,"addressed":0}},"tool":"omp","timing":{"wall_min":12,"agent_min":null,"stages":{"build":8},"model":"m"}}'
printf '%s' "$ROW" | python3 -I "$M" --file "$T/m.jsonl" >/dev/null 2>&1; check "合法任务行写入（测量值可为 null）" $? 0
printf '%s' "$ROW" | python3 -I "$M" --file "$T/m.jsonl" >/dev/null 2>&1; check "重复行被拒" $? 1
printf '%s' "${ROW%\}},\"bogus\":1}" | python3 -I "$M" --file "$T/m2.jsonl" >/dev/null 2>&1; check "未知键被拒" $? 1
printf '%s' "$(printf '%s' "$ROW" | sed 's/"wall_min":12/"wall_min":-1/')" | python3 -I "$M" --file "$T/m3.jsonl" >/dev/null 2>&1; check "负数被拒" $? 1
(cd "$T" && printf '%s' "$ROW" | DEVFLOW_CONFIG_DIR="$T/none" python3 -I "$M" >/dev/null 2>&1); check "没配卡片根目录又没给 --file 时明确失败" $? 1
OUT="$(printf '%s' "${ROW%\}},\"team_review\":null}" | python3 -I "$M" --file "$T/m4.jsonl" 2>&1)"; check "任务行带 team_review 被拒" $? 1
check "  拒绝信息指向 ship 行" "$(printf '%s' "$OUT" | grep -c 'ship 行')" 1
# 2026-12-01 第 1 期复盘：整数值的小数按整数收、session 可为 null；非整数小数仍拒
printf '%s' "$(printf '%s' "$ROW" | sed 's/"wall_min":12/"wall_min":42.0,"session":null/')" | python3 -I "$M" --file "$T/m5.jsonl" >/dev/null 2>&1; check "wall_min 42.0 与 session null 被接受" $? 0
check "  落盘为整数 42" "$(grep -c '"wall_min": 42,' "$T/m5.jsonl")" 1
printf '%s' "$(printf '%s' "$ROW" | sed 's/"wall_min":12/"wall_min":42.5/')" | python3 -I "$M" --file "$T/m6.jsonl" >/dev/null 2>&1; check "wall_min 42.5 被拒" $? 1
printf '%s' "$(printf '%s' "$ROW" | sed 's/"wall_min":12/"wall_min":12,"session":""/')" | python3 -I "$M" --file "$T/m7.jsonl" >/dev/null 2>&1; check "session 空串被拒" $? 1
# 2026-12-05 阶段计时拆解：stage-split.py 产出的两项
printf '%s' "$(printf '%s' "$ROW" | sed 's/"wall_min":12/"wall_min":12,"review_model_min":5,"suite_min":null/')" | python3 -I "$M" --file "$T/m8.jsonl" >/dev/null 2>&1; check "review_model_min / suite_min 被接受（可为 null）" $? 0
printf '%s' "$(printf '%s' "$ROW" | sed 's/"wall_min":12/"wall_min":12,"suite_min":2.5/')" | python3 -I "$M" --file "$T/m9.jsonl" >/dev/null 2>&1; check "suite_min 2.5 被拒" $? 1

echo "=== flow_version：自动写入、取不到写 null（2026-12-12）==="
last() { tail -n 1 "$1" | python3 -I -c 'import json,sys; print(json.loads(sys.stdin.read()).get("flow_version", "缺键"))'; }
row() { printf '%s' "$ROW" | sed "s/DF-2026-0001-x/$1/"; }
V="$(bash "$FLOW/scripts/flow-version.sh")"
if [ ! -e "$FLOW/.git" ]; then   # a plain download or a fresh export: no commit to name
  check "dev-flow 自己不是 git 仓库：不输出版本" "$V" ""; V=None
else check "版本格式：语义版本号 + 短 SHA" "$(printf '%s\n' "$V" | grep -cE '^v[0-9]+\.[0-9]+(\.[0-9]+)?\+[0-9a-f]{7,}(-dirty)?$')" 1; fi
# 老记录没有 flow_version、也没有新 timing 字段：原样保留，去重照常，新行照写
printf '%s\n' "$ROW" > "$T/v.jsonl"; cp "$T/v.jsonl" "$T/v.before"
printf '%s' "$ROW" | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "和老记录重复仍被拒" $? 1
row DF-2026-0002-y | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "老记录后面追加新任务行" $? 0
check "  老记录一字未动" "$(head -n 1 "$T/v.jsonl")" "$(cat "$T/v.before")"
check "  新任务行带当前版本" "$(last "$T/v.jsonl")" "$V"
SHIP='{"stage":"ship","task":"DF-2026-0002-y","date":"2026-11-01","mode":"interactive","pr":"https://example.com/o/r/pull/1","followup_commits":0,"team_review":null,"notes":"n"}'
printf '%s' "$SHIP" | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "ship 行写入" $? 0
check "  ship 行也带当前版本" "$(last "$T/v.jsonl")" "$V"
withv() { row "$1" | sed "s/\"tool\":\"omp\"/\"tool\":\"omp\",\"flow_version\":$2/"; }
withv DF-2026-0003-z '"v0.1+abcdef0"' | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "给了开工时的版本就照用" "$? $(last "$T/v.jsonl")" "0 v0.1+abcdef0"
withv DF-2026-0004-z null | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "显式 null 保留（补记旧任务）" "$? $(last "$T/v.jsonl")" "0 None"
withv DF-2026-0005-z '"v0.1"' | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "缺 SHA 的版本被拒" $? 1
# 装在别处的副本：没有 .git 时取不到版本，哪怕它正好躺在另一个仓库里；记账照常
git init -q "$T/outer" && git -C "$T/outer" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
C="$T/outer/copy"; mkdir "$C" && cp -R "$FLOW/scripts" "$FLOW/VERSION" "$FLOW/.gitignore" "$C/"
check "没有 .git 的副本：不输出、退出 1" "$(bash "$C/scripts/flow-version.sh"; echo "rc=$?")" "rc=1"
row DF-2026-0006-z | python3 -I "$C/scripts/metrics-append.py" --file "$T/v.jsonl" >/dev/null 2>&1; check "  记账照常，flow_version 写 null" "$? $(last "$T/v.jsonl")" "0 None"
git init -q "$C" && git -C "$C" add -A && git -C "$C" -c user.name=t -c user.email=t@t commit -q -m x
SHA="$(git -C "$C" rev-parse --short=7 HEAD)"; VER="$(cat "$FLOW/VERSION")"
check "干净仓库：版本号 + HEAD 短 SHA" "$(bash "$C/scripts/flow-version.sh")" "$VER+$SHA"
echo x > "$C/scripts/new.sh"
check "只多了一个未跟踪的新文件：也带 -dirty" "$(bash "$C/scripts/flow-version.sh")" "$VER+$SHA-dirty"
rm "$C/scripts/new.sh"; echo "# x" >> "$C/scripts/flow-start.sh"
check "有未提交改动：带 -dirty" "$(bash "$C/scripts/flow-version.sh")" "$VER+$SHA-dirty"
echo "0.1 beta" > "$C/VERSION"
check "VERSION 格式不对：不输出、退出 1" "$(bash "$C/scripts/flow-version.sh"; echo "rc=$?")" "rc=1"

echo "=== token 总量字段 ==="
row DF-2026-0007-z | sed 's/"wall_min":12/"wall_min":12,"in_ktok":181,"cache_write_ktok":154,"cache_read_ktok":null,"out_ktok":40,"sub_ktok":0/' | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "token 字段被接受（可为 null）" $? 0
row DF-2026-0008-z | sed 's/"wall_min":12/"wall_min":12,"in_ktok":-1/' | python3 -I "$M" --file "$T/v.jsonl" >/dev/null 2>&1; check "负 token 被拒" $? 1
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
