#!/bin/bash
# session-cost.py: requestId 去重取最大值、打点只认段首词、旧阶段名并入 build、
# 子代理按时间归阶段、未知模型不估价、--since 截取；token 数、omp 会话；metrics-append 收成本字段。
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
S="$FLOW/scripts/session-cost.py"
M="$FLOW/scripts/metrics-append.py"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-cost.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }

python3 -I - "$T" <<'PY'
import json, os, sys
t = sys.argv[1]
def rec(ts, rid, usage, model="claude-opus-5-5", cmd=None):
    content = [{"type": "tool_use", "name": "Bash", "input": {"command": cmd}}] if cmd else [{"type": "text", "text": "x"}]
    return {"type": "assistant", "timestamp": ts, "requestId": rid,
            "message": {"model": model, "content": content, "usage": usage}}
main = [
    # 只是提到脚本名，不是打点 → 归 unmarked；缓存读 100 万 × $0.2
    rec("2026-11-01T00:00:01Z", "r1", {"cache_read_input_tokens": 1_000_000}, cmd="grep stage-mark.sh build notes.md"),
    # 旧阶段名 implement 并入 build（打点那一轮自己就算进 build）
    rec("2026-11-01T00:00:02Z", "r2", {"output_tokens": 0}, cmd="cd /x && stage-mark.sh implement"),
    # 同一请求两行：取最大输出 10 万 × $20
    rec("2026-11-01T00:00:03Z", "r3", {"output_tokens": 50_000}),
    rec("2026-11-01T00:00:03Z", "r3", {"output_tokens": 100_000}),
    # 续行写法的代码审查派发 = 隐式 review；1 小时缓存写 10 万 × $4 × 2
    rec("2026-11-01T00:00:04Z", "r4", {"cache_creation_input_tokens": 100_000,
        "cache_creation": {"ephemeral_1h_input_tokens": 100_000}},
        cmd="~/f/scripts/review-dispatch.sh \\\n  --role code-reviewer --worktree ."),
]
with open(f"{t}/s.jsonl", "w") as fh:
    fh.write("\n".join(json.dumps(r) for r in main) + "\n")
os.makedirs(f"{t}/s/subagents")
with open(f"{t}/s/subagents/agent-1.jsonl", "w") as fh:
    # 子代理 Sonnet 5.5 输出 10 万 × $10，时间在 review 打点之后
    fh.write(json.dumps(rec("2026-11-01T00:00:05Z", "s1", {"output_tokens": 100_000}, model="claude-sonnet-5-5")) + "\n")
with open(f"{t}/s2.jsonl", "w") as fh:
    # 接力的第二个会话：自己没打点，不得沿用第一个会话的 review → unmarked；1 万 × $20
    fh.write(json.dumps(rec("2026-11-01T00:00:06Z", "x1", {"output_tokens": 10_000})) + "\n")
with open(f"{t}/r.jsonl", "w") as fh:
    # 旧流程带前缀的 <前缀>-code-reviewer 算 review；卡审派发不算
    fh.write("\n".join(json.dumps(r) for r in [
        rec("2026-11-01T00:00:01Z", "a1", {"output_tokens": 10_000}, cmd="stage-mark.sh build"),
        rec("2026-11-01T00:00:02Z", "a2", {"output_tokens": 10_000}, cmd="review-dispatch.sh --role legacy-card-reviewer --task-key code-reviewer-x --worktree ."),
        rec("2026-11-01T00:00:03Z", "a3", {"output_tokens": 10_000}, cmd="review-dispatch.sh --role legacy-code-reviewer --worktree ."),
    ]) + "\n")
with open(f"{t}/u.jsonl", "w") as fh:
    fh.write(json.dumps(rec("2026-11-01T00:00:01Z", "u1", {"output_tokens": 10}, model="gpt-x")) + "\n")
with open(f"{t}/a.jsonl", "w") as fh:
    # 顶层只有主模型那 1 万输出（$0.2）；advisor 的 10 万输入只在 iterations 里，按 Fable 5.2 $8 计 $0.8
    fh.write(json.dumps(rec("2026-11-01T00:00:01Z", "v1", {"output_tokens": 10_000, "iterations": [
        {"type": "message", "output_tokens": 10_000},
        {"type": "advisor_message", "model": "claude-fable-5-2", "input_tokens": 100_000}]})) + "\n")
PY

get() { python3 -I -c "import json,sys;d=json.load(sys.stdin);v=d$1;print(v if v is None else round(v,2))"; }
OUT="$(python3 -I "$S" --file "$T/s.jsonl" --json)"
check "合计 = 0.2 + 2.0 + 0.8 + 子代理 1.0" "$(printf '%s' "$OUT" | get '["cost_usd"]')" 4.0
check "提到脚本名不算打点 → unmarked" "$(printf '%s' "$OUT" | get '["stage_cost_usd"]["unmarked"]')" 0.2
check "implement 并入 build，重复行取最大值" "$(printf '%s' "$OUT" | get '["stage_cost_usd"]["build"]')" 2.0
check "续行的审查派发算 review，子代理按时间归 review" "$(printf '%s' "$OUT" | get '["stage_cost_usd"]["review"]')" 1.8
check "主会话上下文中位数（千 token）" "$(printf '%s' "$OUT" | get '["ctx_ktok_p50"]')" 50
OUT="$(python3 -I "$S" --file "$T/s.jsonl" --json --since 2026-11-01T00:00:03Z)"
check "--since 截掉之前的请求" "$(printf '%s' "$OUT" | get '["cost_usd"]')" 3.8
OUT="$(python3 -I "$S" --file "$T/s.jsonl" --file "$T/s2.jsonl" --json)"
check "多个会话相加" "$(printf '%s' "$OUT" | get '["cost_usd"]')" 4.2
check "每个会话只按自己的打点切阶段" "$(printf '%s' "$OUT" | get '["stage_cost_usd"]["unmarked"]')" 0.4
OUT="$(python3 -I "$S" --file "$T/s.jsonl" --as-model claude-sonnet-5-5 --json)"
check "--as-model 全部按 Sonnet 5.5 价重算（0.1 + 1.0 + 0.4 + 1.0）" "$(printf '%s' "$OUT" | get '["cost_usd"]')" 2.5
python3 -I "$S" --file "$T/s.jsonl" --as-model gpt-x >/dev/null 2>&1; check "--as-model 不认识的模型被拒" $? 1
OUT="$(python3 -I "$S" --file "$T/r.jsonl" --json)"
check "卡审派发不算 review 打点（只看 --role 后面那个词）" "$(printf '%s' "$OUT" | get '["stage_cost_usd"]["build"]')" 0.4
check "旧流程 legacy-code-reviewer 算 review" "$(printf '%s' "$OUT" | get '["stage_cost_usd"]["review"]')" 0.2
OUT="$(python3 -I "$S" --file "$T/a.jsonl" --json)"
check "advisor 的花费从 iterations 里按它自己的模型计入" "$(printf '%s' "$OUT" | get '["cost_usd"]')" 1.0
OUT="$(python3 -I "$S" --file "$T/u.jsonl" --json)"
check "价目表外的模型：总价写 null 不估" "$(printf '%s' "$OUT" | get '["cost_usd"]')" None
python3 -I "$S" --file "$T/s.jsonl" --since 2026-11-01T00:00:03 >/dev/null 2>&1; check "不带时区的 --since 被拒" $? 1

echo "=== token 数与 omp 会话（2026-12-12）==="
fields() { python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(*(d[k] for k in sys.argv[1:]))' "$@"; }
TOK="in_ktok cache_write_ktok cache_read_ktok out_ktok sub_ktok"
check "Claude：输入 / 缓存写 / 缓存读 / 主会话输出 / 子代理输出" "$(python3 -I "$S" --file "$T/s.jsonl" --json | fields $TOK)" "0 100 1000 100 100"
check "advisor 的 token 从 iterations 计入" "$(python3 -I "$S" --file "$T/a.jsonl" --json | fields $TOK)" "100 0 0 10 0"
python3 -I - "$T" <<'PY'
import json, os, sys
t = sys.argv[1]
def write(p, rows):
    with open(p, "w") as fh: fh.write("\n".join(json.dumps(r) for r in rows) + "\n")
def cl(rid, model, out): return {"type": "assistant", "timestamp": "2026-11-01T00:00:06Z", "requestId": rid,
                                 "message": {"model": model, "content": [], "usage": {"output_tokens": out}}}
write(f"{t}/u2.jsonl", [cl("u2", "gpt-x", 7_000)])
os.makedirs(f"{t}/s/subagents/workflows/wf_1")
write(f"{t}/s/subagents/workflows/wf_1/agent-2.jsonl", [cl("w1", "claude-sonnet-5-5", 100_000)])

d = f"{t}/h/.omp/agent/sessions/-proj"
name = "2026-11-01T00-00-00-000Z_omp-1"
os.makedirs(f"{d}/{name}/Sub")
def u(i, o, r, w): return {"input": i, "output": o, "cacheRead": r, "cacheWrite": w, "totalTokens": i + o + r + w}
def asst(i, rid, usage, model="claude-opus-5-5"):
    return {"type": "message", "id": i, "timestamp": "2026-11-01T00:00:01.000Z",
            "message": {"role": "assistant", "provider": "p", "model": model, "responseId": rid, "content": [], "usage": usage}}
write(f"{d}/{name}.jsonl", [
    {"type": "session", "id": "omp-1", "timestamp": "2026-11-01T00:00:00.000Z"},
    asst("a1", "R1", u(10_000, 2_000, 30_000, 5_000)),
    # 辅助调用（压缩等）：用量直接在记录上，计入 token，不算主会话上下文
    {"type": "model_usage", "id": "m1", "timestamp": "2026-11-01T00:00:02.000Z", "provider": "p", "model": "x",
     "purpose": "compaction", "usage": u(4_000, 1_000, 0, 0)}])
write(f"{d}/{name}/Sub.jsonl", [asst("b1", "R1", u(10_000, 2_000, 30_000, 5_000)),   # 分叉带过来的 R1：不重复算
                                asst("b2", "R2", u(1_000, 7_000, 0, 0))])
write(f"{d}/{name}/Sub/Nested.jsonl", [asst("c1", None, u(1_000, 3_000, 0, 0))])       # 子代理的子代理，没有 responseId
PY
check "价目表外的模型：成本 null，token 照记" "$(python3 -I "$S" --file "$T/u2.jsonl" --json | fields cost_usd out_ktok)" "None 7"
check "Claude 嵌套在 workflows/ 下的子代理也算" "$(python3 -I "$S" --file "$T/s.jsonl" --json | fields sub_ktok cost_usd)" "200 5.0"
OUT="$(env -u CLAUDE_CODE_SESSION_ID HOME="$T/h" PI_SESSION_ID=omp-1 python3 -I "$S" --json)"
check "omp：按 PI_SESSION_ID 找到会话，去重、嵌套子代理、辅助调用" "$(printf '%s' "$OUT" | fields $TOK)" "16 5 30 3 10"
check "  成本写 null（哪怕模型名在价目表里），上下文不含辅助调用" "$(printf '%s' "$OUT" | fields cost_usd stage_cost_usd ctx_ktok_p50)" "None None 45"
check "两个会话标识都在：取 omp 的" "$(HOME="$T/h" PI_SESSION_ID=omp-1 CLAUDE_CODE_SESSION_ID=none python3 -I "$S" --json | fields out_ktok)" 3
NULLS="None None None None None None None None"
OUT="$(env -u PI_SESSION_ID -u CLAUDE_CODE_SESSION_ID HOME="$T/h" python3 -I "$S" --json 2>/dev/null)"; RC=$?
check "拿不到会话标识：退出 1、JSON 全 null" "$RC $(printf '%s' "$OUT" | fields $TOK cost_usd stage_cost_usd ctx_ktok_p50)" "1 $NULLS"
OUT="$(HOME="$T/h" python3 -I "$S" --session omp-1 --session gone --json 2>/dev/null)"; RC=$?
check "几个会话里少一个：整体 null，不给部分合计" "$RC $(printf '%s' "$OUT" | fields $TOK cost_usd stage_cost_usd ctx_ktok_p50)" "1 $NULLS"
OUT="$(python3 -I "$S" --file "$T/s.jsonl" --file "$T/gone.jsonl" --json 2>/dev/null)"; RC=$?
check "几个文件里一个读不了：同样整体 null" "$RC $(printf '%s' "$OUT" | fields $TOK cost_usd stage_cost_usd ctx_ktok_p50)" "1 $NULLS"
check "同一会话的前一个任务用 --since 截掉，token 不重复计" "$(python3 -I "$S" --file "$T/s.jsonl" --since 2026-11-01T00:00:04Z --json | fields $TOK)" "0 100 0 0 200"

ROW='{"task":"DF-2026-0001-c","date":"2026-11-01","tier":"light","type":"bug-be","oracle_red":true,"ui_verified":false,"review_findings":0,"review_valid":0,"rounds":0,"stall":null,"quality":{"concept_abstraction":{"applicable":false,"findings":0,"addressed":0},"public_boundary":{"applicable":false,"findings":0,"addressed":0}},"timing":{"cost_usd":4.0,"stage_cost_usd":{"build":2.0,"unmarked":0.2},"ctx_ktok_p50":50}}'
printf '%s' "$ROW" | python3 -I "$M" --file "$T/m.jsonl" >/dev/null 2>&1; check "metrics-append 收下成本字段" $? 0
printf '%s' "${ROW/\"cost_usd\":4.0/\"cost_usd\":-1}" | python3 -I "$M" --file "$T/m2.jsonl" >/dev/null 2>&1; check "负成本被拒" $? 1
printf '%s' "${ROW/\"build\":2.0/\"bogus\":2.0}" | python3 -I "$M" --file "$T/m3.jsonl" >/dev/null 2>&1; check "stage_cost_usd 未知阶段被拒" $? 1
printf '%s' "${ROW/\"cost_usd\":4.0/\"cost_usd\":null}" | python3 -I "$M" --file "$T/m4.jsonl" >/dev/null 2>&1; check "成本量不到写 null 可以" $? 0

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
