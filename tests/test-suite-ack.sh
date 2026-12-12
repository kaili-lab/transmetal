#!/bin/bash
# suite-ack.sh + its two gate entry points (ship-gate.sh push check and
# pr-with-cleanup.sh), in throwaway repos (core/verification.md「全量回归」).
# The script runs the suite itself and reads the exit code; the gate checks what
# is delivered (HEAD) against the record.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
SA="$FLOW/scripts/suite-ack.sh"
ACKSH="$FLOW/scripts/review-ack.sh"
GATE="$FLOW/scripts/hooks/ship-gate.sh"
PR="$FLOW/scripts/pr-with-cleanup.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-suite.XXXXXX")" || exit 1
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state"
export DEVFLOW_SHIP_GATE_AUDIT_LOG="$T/audit.log"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
sa() { ( cd "$T/a" && bash "$SA" "$@" >/dev/null 2>&1; echo $? ); }
gate() {
  local j
  j="$(/usr/bin/python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]}}))' "$1")"
  ( cd "$T/a" && printf '%s' "$j" | env -u CURSOR_VERSION -u OMPCODE CLAUDECODE=1 bash "$GATE" >/dev/null 2>&1; echo $? )
}
last() { tail -1 "$T/audit.log" 2>/dev/null | awk -F'\t' '{print $2}'; }
reack() { ( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 ); }
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<GHSTUB
#!/bin/sh
echo "gh \$*" >> "$T/gh.log"
exit 0
GHSTUB
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

git init -q --bare -b main "$T/remote.git"
g init -q -b main "$T/a"
mkdir -p "$T/a/api/tests" "$T/a/web"
echo 'srv' > "$T/a/api/svc.py"; echo 't' > "$T/a/api/tests/test_svc.py"; echo 'page' > "$T/a/web/page.tsx"
g -C "$T/a" add -A && g -C "$T/a" commit -q -m init
g -C "$T/a" remote add origin "$T/remote.git" && g -C "$T/a" push -q origin main 2>/dev/null
g -C "$T/a" fetch -q origin && g -C "$T/a" remote set-head origin main >/dev/null
g -C "$T/a" checkout -q -b task-1
GD="$(git -C "$T/a" rev-parse --absolute-git-dir)"
mkdir -p "$GD/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/p"
echo p > "$GD/dev-flow/enabled"
PROFILE="$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
printf 'DEVFLOW_BASE_REF=origin/main\n' > "$PROFILE"
# The "suite" passes unless $T/fail exists; it counts its runs in $T/runs.
RUNNER="$T/runner.sh"
cat > "$RUNNER" <<RUN
#!/bin/sh
echo run >> "$T/runs"
[ -f "$T/mutate" ] && echo mutated >> "$T/a/api/svc.py"
[ -f "$T/fail" ] && { echo "1 failed"; exit 1; }
echo "all passed"
RUN
chmod +x "$RUNNER"
runs() { grep -c run "$T/runs" 2>/dev/null || echo 0; }

echo "=== 没有声明套件 ==="
echo s1 > "$T/a/api/svc.py"; g -C "$T/a" commit -q -am be1
check "没声明套件：status 放行" "$(sa status)" 0
check "  configured 答「没有」" "$(sa configured)" 1
check "  run 什么都不跑" "$(sa run)" 0
check "  命令没被执行" "$(runs)" 0

echo "=== 配置与触发 ==="
printf 'DEVFLOW_SUITES="backend"\nDEVFLOW_SUITE_PATHS_backend="api :(exclude)api/tests :(exclude,glob)api/**/*.md"\n' >> "$PROFILE"
check "缺 DEVFLOW_SUITE_CMD_backend：run 拒（64）" "$(sa run)" 64
check "  status 算不了（4，门禁 fail-open）" "$(sa status)" 4
printf 'DEVFLOW_SUITE_CMD_backend="%s"\n' "$RUNNER" >> "$PROFILE"
check "源码改了、没有记录：status=2" "$(sa status)" 2
check "  touches 答「碰了」" "$(sa touches)" 0

echo "=== run 由脚本执行并读退出码 ==="
touch "$T/fail"
check "全量失败：run=1" "$(sa run)" 1
check "  命令确实执行了一次" "$(runs)" 1
check "  失败不留记录：status 仍=2" "$(sa status)" 2
rm -f "$T/fail"; touch "$T/mutate"
check "运行期间源码被改：run=3" "$(sa run)" 3
check "  不留记录：status 仍=2" "$(sa status)" 2
rm -f "$T/mutate"; g -C "$T/a" checkout -q -- api/svc.py
check "全量通过：run=0" "$(sa run)" 0
check "  status=0" "$(sa status)" 0
# 阶段计时拆解（2026-12-05）：每次全量记一行耗时，失败的也记；退出码与记录语义不变（上面已断言）。
SRL="$(git -C "$T/a" rev-parse --absolute-git-dir)/dev-flow/suite-runs.log"
check "  耗时记录：失败 1 次、被改 1 次、通过 1 次，各一行" "1 2 3" "$(grep -c ' rc=1 ' "$SRL") $(grep -c ' rc=0 ' "$SRL") $(grep -c '^\[suite-run\] backend start=[0-9TZ:-]* secs=[0-9]* rc=' "$SRL")"
check "  耗时记录带分支" 3 "$(grep -c 'branch=task-1$' "$SRL")"
echo t2 > "$T/a/api/tests/test_svc.py"; g -C "$T/a" commit -q -am tests-only
check "已触发后又改测试：记录失效（status=1）" "$(sa status)" 1
sa run >/dev/null
check "  重跑后：status=0" "$(sa status)" 0
touch "$T/fail"
check "同一份代码重跑失败：run=1" "$(sa run)" 1
check "  旧的通过记录作废：status=2" "$(sa status)" 2
rm -f "$T/fail"; sa run >/dev/null
echo dirty > "$T/a/api/svc.py"
check "范围内有未提交改动：run 拒（2）" "$(sa run)" 2
g -C "$T/a" checkout -q -- api/svc.py
echo new > "$T/a/api/newmod.py"
check "范围内有未跟踪的新源码：run 拒（2）" "$(sa run)" 2
check "  命令没被执行" "$( before=$(runs); sa run >/dev/null; echo $(( $(runs) - before )) )" 0
rm -f "$T/a/api/newmod.py"
echo w > "$T/a/web/page.tsx"; g -C "$T/a" commit -q -am web
check "只改其它栈的文件：仍匹配" "$(sa status)" 0
echo s2 > "$T/a/api/svc.py"; g -C "$T/a" commit -q -am be2
check "记录之后源码又改：status=1" "$(sa status)" 1

echo "=== 合入上游 ==="
sa run >/dev/null
g clone -q "$T/remote.git" "$T/up" 2>/dev/null
echo w-up > "$T/up/web/up.tsx"; g -C "$T/up" add -A; g -C "$T/up" commit -q -m web-up; g -C "$T/up" push -q origin main 2>/dev/null
g -C "$T/a" fetch -q origin; g -C "$T/a" merge -q --no-edit origin/main 2>/dev/null
check "合入只改其它栈的上游：记录仍有效" "$(sa status)" 0
echo b-up > "$T/up/api/other.py"; g -C "$T/up" add -A; g -C "$T/up" commit -q -m api-up; g -C "$T/up" push -q origin main 2>/dev/null
g -C "$T/a" fetch -q origin; g -C "$T/a" merge -q --no-edit origin/main 2>/dev/null
check "合入改了同栈的上游：记录失效（status=1）" "$(sa status)" 1
sa run >/dev/null

echo "=== skip 只能带用户原话 ==="
check "skip 不带原话：拒（64）" "$(sa skip --suite backend)" 64
check "skip 不指明套件：拒（64）" "$(sa skip --user-words '这次不跑')" 64
check "skip 未声明的套件：拒（64）" "$(sa skip --suite nope --user-words '这次不跑')" 64
check "skip 带原话：记下" "$(sa skip --suite backend --user-words '这次不跑，CI 会跑')" 0
check "  status=0" "$(sa status)" 0
check "  记录里有原话" "$(grep -c 'user-words: 这次不跑，CI 会跑' "$GD/dev-flow/suite-ack/task-1.backend")" 1

echo "=== 源码没改的分支不需要全量 ==="
g -C "$T/a" checkout -q -b web-only main
echo w2 > "$T/a/web/page.tsx"; g -C "$T/a" commit -q -am web-only
check "只改前端的分支：status 放行" "$(sa status)" 0
echo doc > "$T/a/api/README.md"; g -C "$T/a" add -A; g -C "$T/a" commit -q -m api-doc
check "只改栈内文档：status 放行" "$(sa status)" 0
check "  run 不执行命令" "$( before=$(runs); sa run >/dev/null; echo $(( $(runs) - before )) )" 0
g -C "$T/a" checkout -q task-1

echo "=== ship-gate：push ==="
echo s3 > "$T/a/api/svc.py"; g -C "$T/a" commit -q -am be3; reack
check "审查指纹有效、全量记录过期：push 拒" "$(gate 'git push origin task-1')" 2
check "  审计 deny:suite-mismatch" "$(last)" "deny:suite-mismatch"
rm -f "$GD/dev-flow/suite-ack/task-1.backend"
check "没有全量记录：push 拒" "$(gate 'git push origin task-1')" 2
check "  审计 deny:suite-missing" "$(last)" "deny:suite-missing"
sa run >/dev/null
check "全量通过后：push 放行" "$(gate 'git push origin task-1')" 0
cp "$PROFILE" "$T/profile.keep"; grep -v '^DEVFLOW_SUITE_CMD_backend' "$T/profile.keep" > "$PROFILE"
check "配置缺命令（检查算不了）：push 放行" "$(gate 'git push origin task-1')" 0
check "  审计记下 fail-open" "$(grep -c 'allow-failopen:suite-ack' "$T/audit.log")" 1
cp "$T/profile.keep" "$PROFILE"

echo "=== pr-with-cleanup：建 PR ==="
pushx() { g -C "$T/a" push -q "$T/remote.git" "$1" 2>/dev/null; g -C "$T/a" fetch -q "$T/remote.git" "$1:refs/remotes/origin/$1" 2>/dev/null; }
prrun() { ( cd "$T/a" && bash "$PR" --worktree "$T/a" create "$@" --title t --body x >"$T/pr.out" 2>&1; echo $? ); }
g -C "$T/a" remote set-url origin "https://github.com/owner/repo.git"
pushx task-1
check "有全量记录：建 PR 放行" "$(prrun)" 0
[ -s "$T/gh.log" ] || sed 's/^/    pr: /' "$T/pr.out"
check "  gh 收到 pr create" "$(grep -c 'pr create' "$T/gh.log")" 1
echo s4 > "$T/a/api/svc.py"; g -C "$T/a" commit -q -am be4; reack; pushx task-1
check "源码改后没重跑全量：建 PR 拒" "$(prrun)" 2
check "  gh 没再被调用" "$(grep -c 'pr create' "$T/gh.log")" 1
sa run >/dev/null
check "  重跑通过后：建 PR 放行" "$(prrun)" 0

echo "=== 项目仓库里的套件声明（.dev-flow/suites.env）==="
g init -q -b main "$T/p"
mkdir -p "$T/p/svc" "$T/p/.dev-flow"
echo a > "$T/p/svc/a.py"
cat > "$T/p/.dev-flow/suites.env" <<SUITES
# 团队共享的声明
DEVFLOW_SUITES="svc"
DEVFLOW_SUITE_PATHS_svc='svc'
DEVFLOW_SUITE_CMD_svc="echo team >> $T/pruns"
PATH=/nonexistent
DEVFLOW_SUITE_CMD_x=\$(touch $T/pwned)
SUITES
g -C "$T/p" add -A; g -C "$T/p" commit -q -m init
g -C "$T/p" checkout -q -b t2
PGD="$(git -C "$T/p" rev-parse --absolute-git-dir)"; mkdir -p "$PGD/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/q"
echo q > "$PGD/dev-flow/enabled"
printf 'DEVFLOW_BASE_REF=main\nDEVFLOW_SUITES=\n' > "$DEVFLOW_CONFIG_DIR/profiles/q/profile.env"
psa() { ( cd "$T/p" && bash "$SA" "$@" >/dev/null 2>&1; echo $? ); }
echo b > "$T/p/svc/a.py"; g -C "$T/p" commit -q -am b
check "项目文件声明、个人配置留空：status=2" "$(psa status)" 2
check "  run 执行项目文件里的命令" "$(psa run; grep -c team "$T/pruns" 2>/dev/null)" "$(printf '0\n1')"
check "  其它键不生效、不展开 \$(...)" "$([ -e "$T/pwned" ] && echo pwned || echo safe)" safe
printf 'DEVFLOW_SUITE_CMD_svc="echo mine >> %s/pruns"\n' "$T" >> "$DEVFLOW_CONFIG_DIR/profiles/q/profile.env"
echo c > "$T/p/svc/a.py"; g -C "$T/p" commit -q -am c
psa run >/dev/null
check "个人配置的命令优先于项目文件" "$(grep -c mine "$T/pruns")" 1
check "  项目文件的命令没再跑" "$(grep -c team "$T/pruns")" 1
printf '#!/bin/sh\necho py >> %s/pyused\nexec python3 "$@"\n' "$T" > "$T/bin/mypy"; chmod +x "$T/bin/mypy"
check "DEVFLOW_PY 覆盖解释器：status 正常" "$( cd "$T/p" && DEVFLOW_PY="$T/bin/mypy" bash "$SA" status >/dev/null 2>&1; echo $? )" 0
check "  确实用了指定的解释器" "$([ -s "$T/pyused" ] && echo used || echo unused)" used

echo "=== 声明变化与回执 ==="
check "configured 输出栈名" "$( cd "$T/p" && bash "$SA" configured 2>/dev/null )" svc
sleep 1; printf 'x\t· 工具 claude-code ·\n' > "$PGD/dev-flow/receipt"
FS="$FLOW/scripts/flow-start.sh"
unset PI_SESSION_ID CLAUDE_CODE_SESSION_ID; export DEVFLOW_CALLER=claude   # flow-start 核对本会话，别用跑测试的那个会话的号和工具
check "开工回执：已声明时列出栈名" "$( cd "$T/p" && bash "$FS" 2>/dev/null | grep -c '全量回归：已声明套件 svc' )" 1
sed -i.bak '/DEVFLOW_SUITE_CMD_svc="echo mine/d' "$DEVFLOW_CONFIG_DIR/profiles/q/profile.env"
psa run >/dev/null
check "  去掉个人覆盖、按项目命令重跑：status=0" "$(psa status)" 0
sed -i.bak "s|echo team >> |echo team2 >> |" "$T/p/.dev-flow/suites.env"; g -C "$T/p" commit -q -am cmd-only
check "只改项目文件里的全量命令：旧记录失效（status=1）" "$(psa status)" 1
psa run >/dev/null
check "  按新命令重跑后：status=0" "$(psa status)" 0
printf 'DEVFLOW_SUITES="svc"\r\nDEVFLOW_SUITE_PATHS_svc="svc"\r\nDEVFLOW_SUITE_CMD_svc="echo crlf >> %s/pruns"\r\n' "$T" > "$T/p/.dev-flow/suites.env"
echo d > "$T/p/svc/a.py"; g -C "$T/p" commit -q -am crlf
check "CRLF 声明：能解析（命令变了，旧记录失效 status=1）" "$(psa status)" 1
psa run >/dev/null
check "  跑过后 status=0" "$(psa status)" 0
check "  执行的是 CRLF 文件里的命令" "$(grep -c crlf "$T/pruns")" 1
printf 'DEVFLOW_BASE_REF=main\nDEVFLOW_SUITES=\n' > "$DEVFLOW_CONFIG_DIR/profiles/q/profile.env"
g -C "$T/p" rm -q .dev-flow/suites.env; g -C "$T/p" commit -q -m drop-decl
check "当前提交删了声明：configured=1" "$( cd "$T/p" && bash "$SA" configured >/dev/null 2>&1; echo $? )" 1
check "  configured --rev 上一提交仍有声明" "$( cd "$T/p" && bash "$SA" configured --rev HEAD~1 2>/dev/null )" svc
check "  开工回执明说没有声明" "$( cd "$T/p" && bash "$FS" 2>/dev/null | grep -c '本项目没有声明全量套件' )" 1

echo "=== 同时缺记录与过期：提示两类都列 ==="
printf 'DEVFLOW_SUITES="api2 web2"\nDEVFLOW_SUITE_PATHS_api2="api"\nDEVFLOW_SUITE_CMD_api2="true"\nDEVFLOW_SUITE_PATHS_web2="web"\nDEVFLOW_SUITE_CMD_web2="true"\n' >> "$PROFILE"
g -C "$T/a" checkout -q task-1
( cd "$T/a" && bash "$SA" run --suite web2 >/dev/null 2>&1 )
echo w9 > "$T/a/web/page.tsx"; g -C "$T/a" commit -q -am web9
MSG="$( cd "$T/a" && bash "$SA" status 2>&1 >/dev/null; echo "rc=$?" )"
check "缺记录优先：status=2" "$(printf '%s' "$MSG" | sed -n 's/^rc=//p')" 2
check "  提示列出缺记录的 api2" "$(printf '%s' "$MSG" | grep -c '没有全量通过记录的套件：.*api2')" 1
check "  提示也列出过期的 web2" "$(printf '%s' "$MSG" | grep -c '内容变了.*web2')" 1

echo "=== stage-split.py 拆解 review 阶段（2026-12-05）==="
SSD="$(git -C "$T/a" rev-parse --absolute-git-dir)/dev-flow"; SSB="$(git -C "$T/a" branch --show-current)"
printf '[stage-mark] build 2026-12-05T10:00:00Z branch=%s caller=x\n[stage-mark] review 2026-12-05T10:10:00Z branch=%s caller=x\n[stage-mark] ship 2026-12-05T11:00:00Z branch=%s caller=x\n[stage-mark] review 2026-12-05T09:00:00Z branch=other caller=x\n' "$SSB" "$SSB" "$SSB" > "$SSD/stage-marks.log"
printf '[suite-run] backend start=2026-12-05T10:20:00Z secs=600 rc=0 branch=%s\n[suite-run] backend start=2026-12-05T09:00:00Z secs=600 rc=0 branch=%s\n' "$SSB" "$SSB" > "$SSD/suite-runs.log"
ROOTA="$(git -C "$T/a" rev-parse --show-toplevel)"
printf '{"kind":"outcome","transport":"omp","timestamp":"2026-12-05T10:20:00Z","duration_ms":300000,"worktree":"%s","role":"code-reviewer"}\n{"kind":"outcome","transport":"chain","timestamp":"2026-12-05T10:30:00Z","duration_ms":0,"worktree":"%s"}\n{"kind":"outcome","transport":"omp","timestamp":"2026-12-05T10:40:00Z","duration_ms":120000,"worktree":"/elsewhere"}\n' "$ROOTA" "$ROOTA" > "$T/ss-ledger.jsonl"
unset PI_SESSION_ID CLAUDE_CODE_SESSION_ID   # 全套常在 agent 会话里跑，别去读那个会话的记录
SSJ="$("${DEVFLOW_PY:-/usr/bin/python3}" "$FLOW/scripts/stage-split.py" --worktree "$T/a" --ledger "$T/ss-ledger.jsonl" --json)"
check "stage-split：本分支各阶段分钟、审查模型 5 分钟、全量只算开工后的 10 分钟" \
  '{"wall_min": 60, "agent_min": null, "wait_min": null, "away_min": null, "stages": {"build": 10, "review": 50, "ship": 0}, "review_model_min": 5, "suite_min": 10}' "$SSJ"
SST="$("${DEVFLOW_PY:-/usr/bin/python3}" "$FLOW/scripts/stage-split.py" --worktree "$T/a" --ledger "$T/ss-ledger.jsonl")"
check "  文字输出：修复 / 等待 45 分钟、全量占比" "1 1" "$(printf '%s' "$SST" | grep -c '修复 / 等待 45 分钟') $(printf '%s' "$SST" | grep -c '共 10 分钟，占墙钟 17%')"
check "  没有打点的分支：rc=1、JSON 全 null" '{"wall_min": null, "agent_min": null, "wait_min": null, "away_min": null, "stages": null, "review_model_min": null, "suite_min": null}' "$("${DEVFLOW_PY:-/usr/bin/python3}" "$FLOW/scripts/stage-split.py" --worktree "$T/a" --branch nope --json 2>/dev/null)"

echo "=== stage-split.py 等人时间（2026-12-12）==="
# 任务窗口 10:00–11:00。两种工具各一份记录，表达同一段经过，结果必须一样：
#   09:50 停下 → 10:05 回话（窗口内 5 分钟；整段 15 分钟，算等）
#   10:10 提问 → 10:14 回答（等 4 分钟）；10:20 停下，10:25 后台通知唤醒（不是人）
#   10:26 停下 → 10:50 回话（离开 24 分钟）；11:05 收尾
python3 -I - "$T" <<'PY'
import json, sys
t = sys.argv[1]
def at(hm): return f"2026-12-05T{hm}:00.000Z"
def dump(name, rows):
    with open(f"{t}/{name}", "w") as fh: fh.write("\n".join(json.dumps(r) for r in rows) + "\n")
def ca(hm, *b): return {"type": "assistant", "timestamp": at(hm), "message": {"role": "assistant", "content": list(b)}}
def cu(hm, c, **k): return {"type": "user", "timestamp": at(hm), "message": {"role": "user", "content": c}, **k}
txt = {"type": "text", "text": "x"}
claude = [cu("09:40", "start", origin={"kind": "human"}), ca("09:50", txt), cu("10:05", "go", origin={"kind": "human"}),
          ca("10:10", txt, {"type": "tool_use", "id": "q", "name": "AskUserQuestion", "input": {}}),
          cu("10:14", [{"type": "tool_result", "tool_use_id": "q", "content": "a"}]),
          ca("10:20", txt), cu("10:25", "done", origin={"kind": "task-notification"}),
          ca("10:26", txt), cu("10:50", "ok"), ca("11:05", txt)]
dump("hc.jsonl", claude)
# 并行的另一个会话：10:06 提问、10:50 才答，盖住上面后两段等人
dump("hp.jsonl", [cu("09:40", "start"), ca("10:06", {"type": "tool_use", "id": "p", "name": "AskUserQuestion", "input": {}}),
                  cu("10:50", [{"type": "tool_result", "tool_use_id": "p", "content": "a"}]), ca("11:05", txt)])
dump("h1.jsonl", claude[:7]); dump("h2.jsonl", claude[7:])
def om(hm, **m): return {"type": "message", "id": hm, "timestamp": at(hm), "message": m}
def oa(hm, *b): return om(hm, role="assistant", content=list(b))
def ou(hm, who="user"): return om(hm, role="user", attribution=who, content=[txt])
dump("ho.jsonl", [ou("09:40"), oa("09:50", txt), ou("10:05"),
                  oa("10:10", {"type": "toolCall", "id": "q", "name": "ask", "arguments": {}}),
                  om("10:14", role="toolResult", toolCallId="q", content=[]),
                  oa("10:20", txt), ou("10:25", "agent"), oa("10:26", txt), ou("10:50"), oa("11:05", txt)])
# 打断：工具还在跑时用户按停，从打断那一刻起算等人
dump("hi.jsonl", [cu("09:55", "start"), ca("10:10", {"type": "tool_use", "id": "b", "name": "Bash", "input": {}}),
                  cu("10:20", [{"type": "text", "text": "[Request interrupted by user for tool use]"}]),
                  cu("10:30", "other"), ca("11:00", txt)])
PY
human() { "${DEVFLOW_PY:-/usr/bin/python3}" "$FLOW/scripts/stage-split.py" --worktree "$T/a" --ledger "$T/ss-ledger.jsonl" --json "$@" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(d["wall_min"], d["agent_min"], d["wait_min"], d["away_min"])'; }
check "Claude 会话：墙钟 60 = 干活 27 + 等 9 + 离开 24" "60 27 9 24" "$(human --session-file "$T/hc.jsonl")"
check "omp 会话：同一段经过结果相同" "60 27 9 24" "$(human --session-file "$T/ho.jsonl")"
check "接力的两个会话一起传：结果相同" "60 27 9 24" "$(human --session-file "$T/h1.jsonl" --session-file "$T/h2.jsonl")"
check "  只传后一个：没覆盖整个任务，写 null 不估" "60 None None None" "$(human --session-file "$T/h2.jsonl")"
check "  只传前一个：同上" "60 None None None" "$(human --session-file "$T/h1.jsonl")"
check "并行会话重叠的等人时间只算一次" "60 11 5 44" "$(human --session-file "$T/hc.jsonl" --session-file "$T/hp.jsonl")"
check "用户打断后隔 10 分钟才说话：算等人" "60 50 10 0" "$(human --session-file "$T/hi.jsonl")"
# 秒级边界：墙钟 982 秒 = 等 31 + 离开 931 + 干活 20。分别取整是 1 + 16 + 0 = 17，超过 16
printf '[stage-mark] build 2026-12-05T10:00:00Z branch=%s caller=x\n[stage-mark] ship 2026-12-05T10:16:22Z branch=%s caller=x\n' "$SSB" "$SSB" > "$SSD/stage-marks.log"; mv "$SSD/suite-runs.log" "$T/suite-runs.bak"
python3 -I - "$T" <<'PY'
import json, sys
t = sys.argv[1]
def r(kind, ms, c): return json.dumps({"type": kind, "timestamp": f"2026-12-05T10:{ms}Z", "message": {"role": kind, "content": c}})
txt = [{"type": "text", "text": "x"}]
open(f"{t}/hs.jsonl", "w").write("\n".join([r("user", "00:00", "a"), r("assistant", "00:10", txt), r("user", "00:41", "b"),
    r("assistant", "00:46", txt), r("user", "16:17", "c"), r("assistant", "16:22", txt)]) + "\n")
PY
: > "$T/empty.jsonl"
sec() { "${DEVFLOW_PY:-/usr/bin/python3}" "$FLOW/scripts/stage-split.py" --worktree "$T/a" --ledger "$T/empty.jsonl" --json "$@" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(d["wall_min"], d["agent_min"], d["wait_min"], d["away_min"])'; }
check "取整后三份之和仍等于墙钟，且没有负数" "16 0 0 16" "$(sec --session-file "$T/hs.jsonl")"
# 任务分支在 intake 之后才建：intake 打点落在前一个任务的分支上
printf '[stage-mark] intake 2026-12-05T06:00:00Z branch=prev caller=x\n[stage-mark] ship 2026-12-05T07:00:00Z branch=prev caller=x\n[stage-mark] intake 2026-12-05T09:00:00Z branch=prev caller=x\n[stage-mark] solution 2026-12-05T09:20:00Z branch=prev caller=x\n[stage-mark] build 2026-12-05T09:30:00Z branch=%s caller=x\n[stage-mark] ship 2026-12-05T10:00:00Z branch=%s caller=x\n' "$SSB" "$SSB" > "$SSD/stage-marks.log"
stages() { "${DEVFLOW_PY:-/usr/bin/python3}" "$FLOW/scripts/stage-split.py" --worktree "$T/a" --ledger "$T/empty.jsonl" --json | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(d["wall_min"], d["stages"])'; }
check "建分支前的 intake / solution 算进本任务，更早的任务不算" "60 {'intake': 20, 'solution': 10, 'build': 30, 'ship': 0}" "$(stages)"
sed -i.bak '/T09:[02]0:00Z/d' "$SSD/stage-marks.log"
check "  前面紧挨着的是上个任务的 ship：不往前算" "30 {'build': 30, 'ship': 0}" "$(stages)"
mv "$T/suite-runs.bak" "$SSD/suite-runs.log"
check "会话找不到：写 null，其余照给" "60 None None None" "$(human --session no-such-session)"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
