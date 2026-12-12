#!/usr/bin/env bash
# 派发回归：全部使用隔离的临时 Git 仓库、假 OMP 和临时台账，不触碰真实配置或联网。
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
DISPATCH="$FLOW/scripts/review-dispatch.sh"
PASS=0; FAIL=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-review-dispatch.XXXXXX")" || exit 1
WT="$TMP/repo/proj"
mkdir -p "$WT"
git -C "$WT" init -q || exit 1
GIT_DIR="$(git -C "$WT" rev-parse --absolute-git-dir)" || exit 1
TRANSPORT_TEMP_ROOT="$TMP/transport"
export DEVFLOW_TRANSPORT_DIR="$TRANSPORT_TEMP_ROOT"
# Never read the real machine config or write real state.
export DEVFLOW_CONFIG_DIR="$TMP/config" DEVFLOW_STATE_DIR="$TMP/state"
mkdir -p "$DEVFLOW_CONFIG_DIR"
OVERRIDE="$TMP/test-chain"
printf 'omp:fake/fake-model\n' > "$OVERRIDE"
printf 'probe prompt\n' > "$TMP/p.md"
cleanup() {
  # 只清理由本套件 mktemp 创建的临时目录，不接触真实工作区或模型覆盖。
  /usr/bin/python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

check() { # $1=描述 $2=期望 $3=实得
  if [ "$2" = "$3" ]; then echo "  ok   $1"; PASS=$((PASS+1))
  else echo "  not ok  $1 — 期望 [$2] 实得 [$3]"; FAIL=$((FAIL+1)); fi
}

# 每个用例换一份 stub 与独立 task-key（omp 腿会往 $DEVFLOW_STATE_DIR/transport/<worktree>/<key>
# 落 dispatch.md，共用 key 会互相覆盖）。
run_case() { # $1=stub 脚本内容 $2=超时秒数 $3=task-key [$4=unused] [$5=role] [$6=prompt-file]
  rm -f "$TMP/count" "$TMP/ledger.jsonl" "$TMP/argv"
  printf '%s' "$1" > "$TMP/omp"
  chmod +x "$TMP/omp"
  local prompt_file="${6:-$TMP/p.md}"
  local chain=""
  [ ! -f "$OVERRIDE" ] || chain="$(cat "$OVERRIDE")"
  PATH="$TMP:$PATH" DEVFLOW_REVIEW_OMP_TIMEOUT="$2" \
    DEVFLOW_REVIEW_PROBE_TIMEOUT=10 DEVFLOW_DISPATCH_DIAG_LOG="$TMP/diag.log" \
    DEVFLOW_DISPATCH_LEDGER="$TMP/ledger.jsonl" \
    bash "$DISPATCH" --role "${5:-code-reviewer}" --worktree "$WT" \
      --task-key "$3" --prompt-file "$prompt_file" --chain "$chain" 2>&1
}
calls() { cat "$TMP/count" 2>/dev/null || echo 0; }
# outcome 台账（2026-09-05 第 6 期复盘）：每次尝试一行，按 outcome 计数。
# 台账指向 ${TMP}，不碰真实 metrics/reviewer-dispatches.jsonl。
# grep -c 在零命中时打印 0 但退出码为 1，不能用 `|| echo 0`（会打出两个 0）
outcomes() { if [ -f "$TMP/ledger.jsonl" ]; then grep -c "\"outcome\": \"$1\"" "$TMP/ledger.jsonl" || true; else echo 0; fi; }

COUNTER='C="$(dirname "$0")/count"; N=$(cat "$C" 2>/dev/null || echo 0); echo "$((N+1))" > "$C"'

echo "=== ① 一次成功（正常路径不受分档影响）==="
OUT="$(run_case "#!/bin/sh
$COUNTER
echo FIRST-TRY-OK
" 30 tdisp-ok)"
check "回显成功行" 1 "$(printf '%s' "$OUT" | grep -c '成功 通道=omp')"
check "reviewer 输出原样透出" 1 "$(printf '%s' "$OUT" | grep -c 'FIRST-TRY-OK')"
check "只调一次" 1 "$(calls)"
check "台账：1 行 success" 1 "$(outcomes success)"
check "台账：success 行 transport=omp、无 exhausted" "1 0" "$(grep -c '"transport": "omp"' "$TMP/ledger.jsonl") $(outcomes exhausted)"

echo "=== ①a prompt 已在运输落点 → 不复制自身，仍正常派发 ==="
SAME_PROMPT="$TRANSPORT_TEMP_ROOT/$(basename "$WT")/tdisp-same-path/dispatch.md"
mkdir -p "$(dirname "$SAME_PROMPT")" || exit 1
printf 'already-at-destination\n' > "$SAME_PROMPT"
OUT="$(run_case "#!/bin/sh
$COUNTER
echo SAME-PATH-OK
" 30 tdisp-same-path "" "" "$SAME_PROMPT")"
check "同一路径 prompt 不因 cp 失败而耗尽" 1 "$(printf '%s' "$OUT" | grep -c 'SAME-PATH-OK')"
check "同一路径 prompt 只调一次" 1 "$(calls)"
check "同一路径 prompt 记为 success" 1 "$(outcomes success)"

echo "=== ①b 成功但 stderr 有告警 → success 行保留 stderr 摘录==="
OUT="$(run_case "#!/bin/sh
$COUNTER
echo 'warn: deprecated flag' >&2
echo OK-WITH-WARNING
" 30 tdisp-ok)"
check "仍判成功" 1 "$(printf '%s' "$OUT" | grep -c '成功 通道=omp')"
check "台账 success 行带 stderr 原文" 1 "$(grep -c '"outcome": "success".*deprecated flag' "$TMP/ledger.jsonl")"

echo "=== ①c dispatch-ledger.py 直接调用：原始前 300 字符、换行/tab 换空格、边界（审查指出）==="
LONG="$(/usr/bin/python3 -c 'print("a"*299 + "B" + "c"*50)')"
/usr/bin/python3 "$FLOW/scripts/dispatch-ledger.py" --ledger "$TMP/direct.jsonl" --task t --role r --transport omp --model m --attempt 1 --outcome other --rc 1 --duration-ms 5 --error-excerpt "$LONG" >/dev/null 2>&1
check "恰好截到第 300 字符（末字符是 B）" ok "$(/usr/bin/python3 -c '
import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1])
e=r["error_excerpt"]; print("ok" if len(e)==300 and e[-1]=="B" else "bad:%d:%s"%(len(e),e[-1]))' "$TMP/direct.jsonl")"
/usr/bin/python3 "$FLOW/scripts/dispatch-ledger.py" --ledger "$TMP/direct.jsonl" --task t --role r --transport omp --model m --attempt 1 --outcome other --rc 1 --duration-ms 5 --error-excerpt "$(printf '  line1\n\tline2  \nline3')" >/dev/null 2>&1
check "换行/tab 换成空格、不 strip 不折叠（\\n\\t → 2 空格，'  \\n' → 3 空格）" "  line1  line2   line3" "$(/usr/bin/python3 -c '
import json,sys; print(json.loads(open(sys.argv[1]).read().splitlines()[-1])["error_excerpt"])' "$TMP/direct.jsonl")"
/usr/bin/python3 "$FLOW/scripts/dispatch-ledger.py" --ledger "$TMP/direct.jsonl" --task t --role r --transport omp --model m --attempt 1 --outcome bogus >/dev/null 2>&1; check "未知 outcome 被拒（rc=64）" 64 $?
rm -f "$TMP/direct.jsonl"

echo "=== ①d 台账不可写 / 写入卡住 → 派发结果与退出码不受影响（旁路契约）==="
# 不可写：ledger 路径的父目录是普通文件，open 必失败
: > "$TMP/notadir"
OUT="$(PATH="$TMP:$PATH" DEVFLOW_REVIEW_OMP_TIMEOUT=30 DEVFLOW_DISPATCH_LEDGER="$TMP/notadir/ledger.jsonl" \
  bash "$DISPATCH" --role code-reviewer --worktree "$WT" --task-key tdisp-ok --prompt-file "$TMP/p.md" --chain "$(cat "$OVERRIDE")" 2>&1)"; RCX=$?
check "台账不可写时派发仍成功（rc=0）" 0 "$RCX"
check "reviewer 输出仍透出" 1 "$(printf '%s' "$OUT" | grep -c 'OK-WITH-WARNING')"
# 卡住：ledger 路径是 FIFO（无读端，open 阻塞）→ 10s 看门狗放弃该行，派发照常返回
mkfifo "$TMP/ledger.fifo"
START_L="$(date +%s)"
OUT="$(PATH="$TMP:$PATH" DEVFLOW_REVIEW_OMP_TIMEOUT=30 DEVFLOW_DISPATCH_LEDGER="$TMP/ledger.fifo" DEVFLOW_DISPATCH_LEDGER_TIMEOUT=2 \
  bash "$DISPATCH" --role code-reviewer --worktree "$WT" --task-key tdisp-ok --prompt-file "$TMP/p.md" --chain "$(cat "$OVERRIDE")" 2>&1)"; RCX=$?
ELAPSED_L=$(( $(date +%s) - START_L ))
check "台账写入卡住时派发仍成功（rc=0）" 0 "$RCX"
check "报出台账写入超时" 1 "$(printf '%s' "$OUT" | grep -c '台账写入超时')"
if [ "$ELAPSED_L" -lt 20 ]; then echo "  ok   ${ELAPSED_L}s 内返回（未被 FIFO 卡死）"; PASS=$((PASS+1)); else echo "  not ok  被 FIFO 卡住 ${ELAPSED_L}s"; FAIL=$((FAIL+1)); fi
rm -f "$TMP/ledger.fifo" "$TMP/notadir"

echo "=== ② 静默失败 + 探活有响应 → 同通道重试一次（2026-08-29）==="
# 调用序：1=派发（静默失败）→ 2=探活（stub 对含「探活」的调用回 OK）→ 3=重派成功。
OUT="$(run_case "#!/bin/sh
$COUNTER
case \"\$*\" in *探活*) echo OK; exit 0 ;; esac
N=\$(cat \"\$(dirname \"\$0\")/count\")
[ \"\$N\" = 1 ] && exit 1
echo REVIEW-OK-ON-RETRY
" 30 tdisp-silent)"
check "报出静默失败且探活有响应" 1 "$(printf '%s' "$OUT" | grep -c '探活有响应 → 同通道重试')"
check "重试后成功" 1 "$(printf '%s' "$OUT" | grep -c 'REVIEW-OK-ON-RETRY')"
check "共调三次（派发+探活+重派）" 3 "$(calls)"
check "病历落盘 probe=alive" 1 "$(grep -c 'probe=alive' "$TMP/diag.log" 2>/dev/null || echo 0)"
check "台账：1 行 silent-retry + 1 行 success，共 2 行（探活不计）" "1 1 2" "$(outcomes silent-retry) $(outcomes success) $(wc -l < "$TMP/ledger.jsonl" | tr -d ' ')"

echo "=== ②b 静默失败 + 探活无响应 → 通道判死并降级到下一候选（2026-08-29）==="
# 双候选链（单候选只能证明「不盲重试」，证明不了「真的降级」）：
# fake-dead 对派发和探活都静默失败；fake-next 正常返回。
# 调用序：1=dead 派发（静默）→ 2=dead 探活（静默 → 判死）→ 3=next 派发（成功）。
echo "omp:fake/fake-dead,omp:fake/fake-next" > "$OVERRIDE"
OUT="$(run_case "#!/bin/sh
$COUNTER
case \"\$*\" in *fake-next*) echo SECOND-CANDIDATE-OK; exit 0 ;; esac
exit 1
" 30 tdisp-silent-dead)"
echo "omp:fake/fake-model" > "$OVERRIDE"
check "报出探活无响应换道" 1 "$(printf '%s' "$OUT" | grep -c '探活无响应')"
check "第二候选接住并成功" 1 "$(printf '%s' "$OUT" | grep -c 'SECOND-CANDIDATE-OK')"
check "共调三次（dead 派发+dead 探活+next 派发）" 3 "$(calls)"
check "判死通道不出现 尝试=2" 0 "$(printf '%s' "$OUT" | grep -c '尝试=2')"
check "病历落盘 probe=dead" 1 "$(grep -c 'probe=dead' "$TMP/diag.log" 2>/dev/null || echo 0)"
check "台账：1 行 silent-dead（fake-dead）+ 1 行 success（fake-next），无 exhausted" "1 1 0" "$(outcomes silent-dead) $(outcomes success) $(outcomes exhausted)"

echo "=== ③ 有报错文本的真失败 → 不重试，直接换候选 ==="
# stderr 故意带 >300 字节的中文：台账的 excerpt 若按字节裁会切开多字节字符，Python 端
# 若不处理会 UnicodeEncodeError、整行丢失——下面的「1 行 other」断言钉住它。
OUT="$(run_case "#!/bin/sh
$COUNTER
echo 'error: unknown model 模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在模型不存在' >&2
exit 1
" 30 tdisp-real)"
check "不误判成静默失败" 0 "$(printf '%s' "$OUT" | grep -c '静默失败')"
check "走非额度失败分支" 1 "$(printf '%s' "$OUT" | grep -c '非额度失败')"
check "只调一次" 1 "$(calls)"
check "台账：1 行 other + 1 行 exhausted" "1 1" "$(outcomes other) $(outcomes exhausted)"
check "台账：other 行带 stderr 原文" 1 "$(grep -c 'unknown model' "$TMP/ledger.jsonl")"
check "台账：excerpt 截到 300 字符以内且整文件是合法 JSON" ok "$(/usr/bin/python3 -c '
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1], encoding="utf-8")]
o=[r for r in rows if r.get("outcome")=="other"][0]
print("ok" if len(o["error_excerpt"])<=300 and "模型不存在" in o["error_excerpt"] else "bad:"+str(len(o["error_excerpt"])))' "$TMP/ledger.jsonl" 2>&1)"

echo "=== ③b 瞬时失败（401）→ 同通道重试一次（2026-10-14 新增档）==="
# 依据：台账里某中转渠道的 `401 Invalid API key (type=INVALID_API_KEY)` 在 24 小时内出现 4 起、共 7 次
# 失败尝试（其中 3 起各同时打死该任务的两个并行卡审角色，
# 另一起只有一次代码审），当时的分类让单候选链当场 exhausted。
# 两侧都要钉：恢复成功（新行为）与持续命中（第二行必须记 other，不是漏记）。
# 区分点：旧代码下第一侧会直接 exhausted 且只调一次，下面两条断言都会红。
FAIL_STUB="#!/bin/sh
$COUNTER
echo 'Working... 401 Invalid API key (type=INVALID_API_KEY)' >&2
exit 1
"
OUT="$(run_case "$FAIL_STUB" 30 tdisp-transient-dead)"
RC=$?
check "持续瞬时失败：第 1 次报「瞬时失败」且只报一次" 1 "$(printf '%s' "$OUT" | grep -c '瞬时失败')"
check "持续瞬时失败：尝试 2 落到非额度失败分支" 1 "$(printf '%s' "$OUT" | grep -c '非额度失败')"
check "持续瞬时失败：共调两次（不触发探活）" 2 "$(calls)"
check "持续瞬时失败：链耗尽 exit 2" 2 "$RC"
check "持续瞬时失败：台账 1 行 transient（attempt 1）" 1 "$(outcomes transient)"
check "持续瞬时失败：attempt 2 不记 transient（台账字段序 attempt 在前）" 0 "$(grep -c '"attempt": 2, "outcome": "transient"' "$TMP/ledger.jsonl")"
check "持续瞬时失败：尝试 2 如实记 other" 1 "$(outcomes other)"
check "持续瞬时失败：1 行 exhausted、0 行 success" "1 0" "$(outcomes exhausted) $(outcomes success)"

RECOVER_STUB="#!/bin/sh
N=\$(cat \"\$(dirname \"\$0\")/count\" 2>/dev/null || echo 0)
echo \"\$((N+1))\" > \"\$(dirname \"\$0\")/count\"
if [ \"\$N\" -eq 0 ]; then
  echo 'Working... 401 Invalid API key (type=INVALID_API_KEY)' >&2
  exit 1
fi
echo RECOVERED-REVIEW-BODY
"
OUT="$(run_case "$RECOVER_STUB" 30 tdisp-transient-recover)"
RC=$?
check "恢复侧：报瞬时失败并重试" 1 "$(printf '%s' "$OUT" | grep -c '瞬时失败')"
check "恢复侧：成功行回显（把这一行抄进 handoff）" 1 "$(printf '%s' "$OUT" | grep -c '成功 通道=omp')"
check "恢复侧：reviewer 正文原样透出" 1 "$(printf '%s' "$OUT" | grep -c 'RECOVERED-REVIEW-BODY')"
check "恢复侧：共调两次（没有多花一次探活）" 2 "$(calls)"
check "恢复侧：exit 0" 0 "$RC"
check "恢复侧：台账 1 行 transient + 1 行 success，无 exhausted" "1 1 0" "$(outcomes transient) $(outcomes success) $(outcomes exhausted)"

echo "=== ④ 撞额度 → 同通道两次后降级（既有规则不被新分档改掉）==="
OUT="$(run_case "#!/bin/sh
$COUNTER
echo 'HTTP 429 Too Many Requests' >&2
exit 1
" 30 tdisp-quota)"
check "两次撞额度回显" 2 "$(printf '%s' "$OUT" | grep -c '撞额度')"
check "共调两次" 2 "$(calls)"
check "额度失败不误判成静默" 0 "$(printf '%s' "$OUT" | grep -c '静默失败')"
check "台账：2 行 quota（attempt 1、2）+ 1 行 exhausted" "2 1" "$(outcomes quota) $(outcomes exhausted)"
check "台账：quota 第 2 行 attempt=2" 1 "$(grep -c '"attempt": 2' "$TMP/ledger.jsonl")"
# 总行数 = 实际尝试次数 + 1 行 exhausted：某分支漏记或重复记都会在这里露出来
check "台账：总行数 = 尝试次数(2) + exhausted(1)" 3 "$(wc -l < "$TMP/ledger.jsonl" | tr -d ' ')"

echo "=== ⑤ 超时 → 到点终止、不重试、无孤儿 ==="
# stub 的 sleep 秒数带 $$ 后缀，做成本次运行独有的值（如 `sleep 4512345`）。
# 原因：孤儿检查用 `pgrep -f`，那是**全命令行子串匹配** —— 写死 `sleep 45` 会把任何命令行
# 含该字串的无关进程算成孤儿，而失败分支还会 `pkill -f` 把它杀掉。误杀无关进程这个失败
# 模式不值得省这一行（code-reviewer 2026-08-27）。
SLEEP_MARK="45$$"
START="$(date +%s)"
OUT="$(run_case "#!/bin/sh
$COUNTER
sleep $SLEEP_MARK
" 3 tdisp-timeout)"
ELAPSED=$(( $(date +%s) - START ))
check "报出超时被终止" 1 "$(printf '%s' "$OUT" | grep -c '超时被终止')"
check "超时不重试同通道" 1 "$(calls)"
check "台账：1 行 timeout" 1 "$(outcomes timeout)"
# 上限 3s + KILL 阶梯 5s + 进程回收；给到 20s 仍远小于 stub 的 sleep。
if [ "$ELAPSED" -lt 20 ]; then
  echo "  ok   ${ELAPSED}s 内返回（未等满 stub 的 ${SLEEP_MARK}s）"; PASS=$((PASS+1))
else
  echo "  not ok  超时未生效：耗时 ${ELAPSED}s"; FAIL=$((FAIL+1))
fi
# 孤儿检查是本套件的核心断言之一：首版只杀一级时，stub 的 sleep 会活下来。
sleep 1
if pgrep -f "sleep $SLEEP_MARK" >/dev/null 2>&1; then
  echo "  not ok  超时后留下孤儿子进程（sleep $SLEEP_MARK 仍在跑）"; FAIL=$((FAIL+1))
  pkill -f "sleep $SLEEP_MARK" 2>/dev/null
else
  echo "  ok   超时后无孤儿子进程"; PASS=$((PASS+1))
fi
# 毫秒级失败**不能**被误判成超时——首版正是在这里错的（看门狗子 shell 被部分杀掉后
# 继续执行 echo timeout）。用长上限 + 立即失败的 stub 钉住它。
OUT="$(run_case "#!/bin/sh
$COUNTER
exit 1
" 300 tdisp-fastfail)"
check "立即失败不被误判成超时" 0 "$(printf '%s' "$OUT" | grep -c '超时被终止')"

echo "=== ⑥ omp 腿的 argv 契约：显式模型 + high effort + 关记忆的叠加配置 ==="
# 为什么钉 argv：API key 通道必须显式传型号；默认 reviewer 选择还必须带合法的高 effort。
# 单次覆盖仍由 DEVFLOW_REVIEW_OMP_THINKING 控制。
ARGV_STUB="#!/bin/sh
$COUNTER
echo \"\$*\" > \"\$(dirname \"\$0\")/argv\"
echo ARGV-RECORDED
"
# 零命中时 grep -c 打印 0 但退出码非 0（同 outcomes 的注释）。
argv_has() { grep -cF -- "$1" "$TMP/argv" 2>/dev/null || true; }

OUT="$(run_case "$ARGV_STUB" 30 tdisp-argv)"
check "argv 已被 stub 记下" 1 "$(printf '%s' "$OUT" | grep -c 'ARGV-RECORDED')"
check "任务级覆盖仍把 --model 传到 argv" 1 "$(argv_has '--model fake/fake-model')"
check "默认传 high effort" 1 "$(argv_has '--thinking high')"
check "只读工具白名单没被放宽" 1 "$(argv_has '--tools read,grep,glob')"
check "仍是一次性无会话形态" 1 "$(argv_has '--no-session')"
check "带关记忆的叠加配置" 1 "$(argv_has 'review-overlay.yml')"
check "不加载工作区的 omp 扩展" 1 "$(argv_has '--no-extensions')"

export DEVFLOW_REVIEW_OMP_THINKING=medium
OUT="$(run_case "$ARGV_STUB" 30 tdisp-argv)"
unset DEVFLOW_REVIEW_OMP_THINKING
check "DEVFLOW_REVIEW_OMP_THINKING 单次覆盖生效" 1 "$(argv_has '--thinking medium')"
check "thinking 覆盖仍显式传 --model" 1 "$(argv_has '--model fake/fake-model')"
check "thinking 覆盖仍是一次性无会话形态" 1 "$(argv_has '--no-session')"
check "thinking 覆盖仍保持只读工具白名单" 1 "$(argv_has '--tools read,grep,glob')"

# ⑥c 没有默认审查模型（2026-11-27）：不点名就不派发；本机遗留的 review-chain.conf 也不读。
printf 'default: omp:test/default-model\n' > "$DEVFLOW_CONFIG_DIR/review-chain.conf"
rm -f "$TMP/count"
printf '%s' "$ARGV_STUB" > "$TMP/omp"; chmod +x "$TMP/omp"
OUT="$(PATH="$TMP:$PATH" bash "$DISPATCH" --role code-reviewer --worktree "$WT" --task-key tdisp-noname \
  --prompt-file "$TMP/p.md" 2>&1)"; RCX=$?
check "没点名审查模型 → rc=64" 64 "$RCX"
check "  提示按 review.md 选模型" 1 "$(printf '%s' "$OUT" | grep -c '查本机替补表')"
check "  不读本机遗留配置、一次都没调用" 0 "$(calls)"
rm -f "$DEVFLOW_CONFIG_DIR/review-chain.conf"

# ⑥d 开工点名 --prefer：按顺序互为后备。
run_prefer() { # $1=stub $2=task-key $3=--prefer 的值 [其余参数原样追加]
  rm -f "$TMP/count" "$TMP/ledger.jsonl" "$TMP/argv"
  printf '%s' "$1" > "$TMP/omp"; chmod +x "$TMP/omp"
  local key="$2" prefer="$3"; shift 3
  PATH="$TMP:$PATH" DEVFLOW_REVIEW_OMP_TIMEOUT=30 DEVFLOW_REVIEW_PROBE_TIMEOUT=10 \
    DEVFLOW_DISPATCH_DIAG_LOG="$TMP/diag.log" DEVFLOW_DISPATCH_LEDGER="$TMP/ledger.jsonl" \
    bash "$DISPATCH" --role code-reviewer --worktree "$WT" --task-key "$key" \
      --prompt-file "$TMP/p.md" --prefer "$prefer" "$@" 2>&1
}
OUT="$(run_prefer "$ARGV_STUB" tdisp-prefer 'omp:test/named')"
check "点名模型被调用" 1 "$(argv_has '--model test/named')"
check "  回显点名的模型" 1 "$(printf '%s' "$OUT" | grep -cF '审查模型（按顺序互为后备）: omp:test/named')"
NAMED_FAILS_STUB="#!/bin/sh
$COUNTER
case \"\$*\" in *test/named*) echo 'model not found' >&2; exit 1 ;; esac
echo REVIEW-FROM-SECOND
"
OUT="$(run_prefer "$NAMED_FAILS_STUB" tdisp-prefer-fallback 'omp:test/named,omp:test/second')"; RCX=$?
check "点名的第一个失败 → 换点名的第二个，rc=0" 0 "$RCX"
check "  接手的是第二个" 1 "$(printf '%s' "$OUT" | grep -cF '成功 通道=omp 模型=test/second')"
FAIL_STUB="#!/bin/sh
$COUNTER
echo boom >&2; exit 1
"
OUT="$(run_prefer "$FAIL_STUB" tdisp-prefer-only 'omp:test/named')"; RCX=$?
check "只点了一个且失败 → 停下 rc=2，不找别的模型" 2 "$RCX"
check "  只调用了点名的那一个（共 1 次）" 1 "$(calls)"
OUT="$(run_prefer "$ARGV_STUB" tdisp-prefer-both 'omp:test/named' --chain 'omp:test/x')"; RCX=$?
check "--prefer 与 --chain 同时给 → rc=64" 64 "$RCX"

# ⑥f 本机替补表（2026-12-05 用户）：--prefer 的每个候选按表追加同厂商低一档替补到链尾、去重；
# --chain 不追加。点名型号下线（model not found，落进 other）时秒切到替补，台账和成功行写明降级。
FB_CONF="$DEVFLOW_CONFIG_DIR/review-fallback.conf"
printf '# 注释行\nomp:test/named*   omp:test/lower\nomp:test/bad*     omp:nomodel\n' > "$FB_CONF"
OUT="$(run_prefer "$NAMED_FAILS_STUB" tdisp-fb 'omp:test/named')"; RCX=$?
check "替补：点名 model not found → 替补接手，rc=0" 0 "$RCX"
check "  链尾追加了替补" 1 "$(printf '%s' "$OUT" | grep -cF '审查模型（按顺序互为后备）: omp:test/named,omp:test/lower')"
check "  成功行写明降级" 1 "$(printf '%s' "$OUT" | grep -cF '成功 通道=omp 模型=test/lower 降级替补=是（原=omp:test/named → 实=omp:test/lower）')"
check "  共调用 2 次（点名 1 次即换道）" 2 "$(calls)"
check "  台账：点名那次记 other，替补那次 success 且带 fallback_from" "1 1" "$(outcomes other) $(grep -c '"outcome": "success".*"fallback_from": "omp:test/named"' "$TMP/ledger.jsonl")"
OUT="$(run_prefer "$ARGV_STUB" tdisp-fb-dedup 'omp:test/named,omp:test/lower')"
check "替补已在点名链里 → 不重复追加" 1 "$(printf '%s' "$OUT" | grep -cF '审查模型（按顺序互为后备）: omp:test/named,omp:test/lower')"
check "  点名的成功时不写降级" 0 "$(printf '%s' "$OUT" | grep -c '降级替补')"
OUT="$(run_prefer "$ARGV_STUB" tdisp-fb-bad 'omp:test/bad1')"; RCX=$?
check "替补写法不对 → 跳过并提示，点名的照常派发" "0 1" "$RCX $(printf '%s' "$OUT" | grep -c '替补写法不对，跳过')"
rm -f "$TMP/count" "$TMP/ledger.jsonl"
printf '%s' "$NAMED_FAILS_STUB" > "$TMP/omp"; chmod +x "$TMP/omp"
OUT="$(PATH="$TMP:$PATH" DEVFLOW_REVIEW_OMP_TIMEOUT=30 DEVFLOW_DISPATCH_DIAG_LOG="$TMP/diag.log" \
  DEVFLOW_DISPATCH_LEDGER="$TMP/ledger.jsonl" bash "$DISPATCH" --role code-reviewer --worktree "$WT" \
  --task-key tdisp-fb-chain --prompt-file "$TMP/p.md" --chain 'omp:test/named' 2>&1)"; RCX=$?
check "--chain 不追加替补：点名失败即 rc=2、只调 1 次" "2 1" "$RCX $(calls)"
rm -f "$FB_CONF"

# ⑥e 角色说明附在提示末尾；余额耗尽直接换下一候选；结束时删掉本次的审查材料目录（2026-11-08）
INLINE_STUB='#!/bin/sh
for arg in "$@"; do case "$arg" in @*) file="${arg#@}" ;; esac; done
echo "FIRST=$(head -1 "$file")"
echo "BRIEF=$(grep -c "^## 角色说明（" "$file")"
echo "BRIEF_BODY=$(grep -c "^# code-reviewer" "$file")"
'
OUT="$(run_case "$INLINE_STUB" 30 tdisp-brief)"
check "提示第一行仍是调用方原文" 1 "$(printf '%s' "$OUT" | grep -c '^FIRST=probe prompt$')"
check "  末尾附上了 code-reviewer 角色说明" 1 "$(printf '%s' "$OUT" | grep -c '^BRIEF=1$')"
check "  附的是全文（含原标题）" 1 "$(printf '%s' "$OUT" | grep -c '^BRIEF_BODY=1$')"
check "成功后删掉本次的审查材料（运行中存在，由上面三条证明）" 0 "$(find "$TRANSPORT_TEMP_ROOT/$(basename "$WT")/tdisp-brief" -type f 2>/dev/null | wc -l | tr -d ' ')"
OUT="$(run_case "$INLINE_STUB" 30 tdisp-nobrief x team-reviewer)"
check "core/roles 里没有同名文件的角色不附" 1 "$(printf '%s' "$OUT" | grep -c '^BRIEF=0$')"
# 发现的证据标准附给每一次派发，不分角色（2026-11-25）
STD_STUB='#!/bin/sh
for arg in "$@"; do case "$arg" in @*) file="${arg#@}" ;; esac; done
echo "STD=$(grep -c "^## 发现的证据标准" "$file")"
echo "LAST=$(tail -1 "$file" | grep -c "以本标准为准")"
'
OUT="$(run_case "$STD_STUB" 30 tdisp-std)"
check "code-reviewer 派发附上发现的证据标准" 1 "$(printf '%s' "$OUT" | grep -c '^STD=1$')"
check "  标准在提示最末尾" 1 "$(printf '%s' "$OUT" | grep -c '^LAST=1$')"
OUT="$(run_case "$STD_STUB" 30 tdisp-std-team x team-reviewer)"
check "没有角色说明的角色同样附上证据标准" 1 "$(printf '%s' "$OUT" | grep -c '^STD=1$')"
: > "$TMP/empty-std.md"
OUT="$(DEVFLOW_FINDING_STANDARD="$TMP/empty-std.md" run_case "$STD_STUB" 30 tdisp-std-empty)"; RCX=$?
check "标准文件为空：不派出（rc=70）" 70 "$RCX"
check "  不调用 OMP" 0 "$(printf '%s' "$OUT" | grep -c '^STD=')"
# 项目审查：角色名等于项目配置的 DEVFLOW_PROJECT_REVIEW_ROLE 时附上 dev-flow 附加项（2026-11-10）
ADD_STUB='#!/bin/sh
for arg in "$@"; do case "$arg" in @*) file="${arg#@}" ;; esac; done
echo "ADDENDUM=$(grep -c "^## dev-flow 附加项" "$file")"
'
OUT="$(run_case "$ADD_STUB" 30 tdisp-noadd x team-reviewer)"
check "没声明项目审查时不附附加项" 1 "$(printf '%s' "$OUT" | grep -c '^ADDENDUM=0$')"
mkdir -p "$GIT_DIR/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/padd"
echo padd > "$GIT_DIR/dev-flow/enabled"
printf 'DEVFLOW_PROJECT_REVIEW_ROLE=team-reviewer\n' > "$DEVFLOW_CONFIG_DIR/profiles/padd/profile.env"
OUT="$(run_case "$ADD_STUB" 30 tdisp-add x team-reviewer)"
check "项目审查角色附上 dev-flow 附加项" 1 "$(printf '%s' "$OUT" | grep -c '^ADDENDUM=1$')"
OUT="$(run_case "$ADD_STUB" 30 tdisp-add-cr x code-reviewer)"
check "  声明了项目审查，code-reviewer 派发也不附" 1 "$(printf '%s' "$OUT" | grep -c '^ADDENDUM=0$')"
rm -rf "$GIT_DIR/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/padd"
cp "$OVERRIDE" "$OVERRIDE.balance-$$"
printf 'omp:fake/broke,omp:fake/next\n' > "$OVERRIDE"
BALANCE_STUB="#!/bin/sh
$COUNTER
case \"\$*\" in *fake/broke*)
  echo 'Working... 402 [code=insufficient_balance] Coding Plan quota is exhausted and wallet balance is insufficient.' >&2
  exit 1 ;;
esac
echo NEXT-CANDIDATE-OK
"
OUT="$(run_case "$BALANCE_STUB" 30 tdisp-balance)"; RCX=$?
check "余额耗尽：第一个候选只调一次，第二个接手（共 2 次，rc=0）" "2 0" "$(calls) $RCX"
check "  接手的是下一个候选" 1 "$(printf '%s' "$OUT" | grep -cF '成功 通道=omp 模型=fake/next')"
check "  台账：1 行 quota + 1 行 success" "1 1" "$(outcomes quota) $(outcomes success)"
printf 'omp:fake/fake-model\n' > "$OVERRIDE"
GENERIC_402_STUB="#!/bin/sh
$COUNTER
echo 'HTTP 402 Payment Required' >&2
exit 1
"
OUT="$(run_case "$GENERIC_402_STUB" 30 tdisp-generic-402)"; RCX=$?
check "只有通用的 402 Payment Required → 按普通额度错误，同一候选试两次（rc=2）" "2 2" "$(calls) $RCX"
check "链耗尽后也删掉本次的审查材料" 0 "$(find "$TRANSPORT_TEMP_ROOT/$(basename "$WT")/tdisp-generic-402" -type f 2>/dev/null | wc -l | tr -d ' ')"
mv "$OVERRIDE.balance-$$" "$OVERRIDE"

# 即便有人把配置误改回空模型，脚本也必须在联网前拒绝，不能静默改用 OMP 默认角色。
echo "omp:" > "$OVERRIDE"
OUT="$(run_case "$ARGV_STUB" 30 tdisp-bare-omp)"
RCX=$?
echo "omp:fake/fake-model" > "$OVERRIDE"
check "裸 omp 候选被拒绝（rc=64）" 64 "$RCX"
check "裸 omp 候选说明显式模型要求" 1 "$(printf '%s' "$OUT" | grep -c '必须写为 omp:<provider/model>')"
check "裸 omp 候选不启动 OMP" 0 "$(calls)"

# `omp:grok` 仍只是提供方，不是 API key 所需的精确型号；不能让模糊匹配卷土重来。
echo "omp:grok" > "$OVERRIDE"
OUT="$(run_case "$ARGV_STUB" 30 tdisp-bare-provider)"
RCX=$?
echo "omp:fake/fake-model" > "$OVERRIDE"
check "只有提供方的 omp 候选被拒绝（rc=64）" 64 "$RCX"
check "只有提供方的 omp 候选说明 provider/model 要求" 1 "$(printf '%s' "$OUT" | grep -c '必须写为 omp:<provider/model>')"
check "只有提供方的 omp 候选不启动 OMP" 0 "$(calls)"

echo

for rejected_key in tdisp-bare-omp tdisp-bare-provider; do
  check "$rejected_key 不创建审查材料目录" 0 "$(if [ -e "$TRANSPORT_TEMP_ROOT/$(basename "$WT")/$rejected_key" ]; then echo 1; else echo 0; fi)"
done
cat > "$TMP/cp" <<'CPFAIL'
#!/bin/sh
printf partial > "$2"
exit 1
CPFAIL
chmod +x "$TMP/cp"
OUT="$(run_case "$ARGV_STUB" 30 tdisp-copy-fail)"
COPY_RC=$?
rm -f "$TMP/cp"
check "复制失败返回70" 70 "$COPY_RC"
check "复制失败不保留审查正文" 0 "$(find "$TRANSPORT_TEMP_ROOT/$(basename "$WT")/tdisp-copy-fail" -type f 2>/dev/null | wc -l | tr -d ' ')"
check "复制失败不调用OMP" 0 "$(calls)"

echo "=== ⑦ 同名工作区与同 task-key 并发输入隔离 ==="
/usr/bin/python3 - "$TMP" "$DISPATCH" <<'PYTEST'
from pathlib import Path
import subprocess,os,sys
root=Path(sys.argv[1]);dispatch=sys.argv[2]
stub=root/'omp'
stub.write_text('#!/bin/sh\nfor arg in "$@"; do case "$arg" in @*) file="${arg#@}" ;; esac; done\nsleep 1\ncat "$file"\n')
stub.chmod(0o755)
env=dict(os.environ,PATH=str(root)+os.pathsep+os.environ['PATH'],DEVFLOW_DISPATCH_LEDGER=str(root/'parallel.jsonl'),DEVFLOW_DISPATCH_DIAG_LOG=str(root/'parallel-diag.log'))
procs=[]
for i in range(3):
 wt=root/('parallel'+str(i))/'proj';wt.mkdir(parents=True)
 subprocess.run(['git','-C',str(wt),'init','-q'],check=True)
 prompt=root/('prompt'+str(i));prompt.write_text('OWN-PROMPT-'+str(i)+'\n')
 cmd=['bash',dispatch,'--worktree',str(wt),'--role','card-reviewer','--task-key','same-key','--prompt-file',str(prompt),'--prefer','omp:test/parallel-model']
 procs.append((i,subprocess.Popen(cmd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)))
for i,p in procs:
 out,_=p.communicate(timeout=30)
 assert p.returncode==0,out
 assert 'OWN-PROMPT-'+str(i) in out,out
 assert all('OWN-PROMPT-'+str(j) not in out for j in range(3) if i!=j),out
assert '模型=test/parallel-model' in out,out
print('parallel input isolation + named model: passed')
PYTEST
check "三个同名工作区的并发输入互不串用，模型来自本机配置" 0 "$?"

echo "=== 审查前检查（审查者不跑项目，收集错误漏到 CI）==="
WT2="$TMP/pre/proj"; mkdir -p "$WT2"; git -C "$WT2" init -q
GD2="$(git -C "$WT2" rev-parse --absolute-git-dir)"; mkdir -p "$GD2/dev-flow"; echo pre > "$GD2/dev-flow/enabled"
mkdir -p "$DEVFLOW_CONFIG_DIR/profiles/pre"
printf '#!/bin/sh\necho "checked $1" >> "%s/pre.log"\n[ -e "%s/pre-ok" ] || { echo COLLECT-ERROR; exit 1; }\n' "$TMP" "$TMP" > "$TMP/precheck.sh"; chmod +x "$TMP/precheck.sh"
printf 'DEVFLOW_PRE_REVIEW_CHECK=%s/precheck.sh\nDEVFLOW_PROJECT_REVIEW_ROLE=team-reviewer\n' "$TMP" > "$DEVFLOW_CONFIG_DIR/profiles/pre/profile.env"
printf '#!/bin/sh\n%s\necho PRE-REVIEW-DISPATCHED\n' "$COUNTER" > "$TMP/omp"; chmod +x "$TMP/omp"
pre_run() { rm -f "$TMP/count"; PATH="$TMP:$PATH" DEVFLOW_DISPATCH_LEDGER="$TMP/pre-ledger.jsonl" DEVFLOW_DISPATCH_DIAG_LOG="$TMP/diag.log" \
  bash "$DISPATCH" --role "$1" --worktree "$WT2" --task-key "pre-$1" --prompt-file "$TMP/p.md" --chain omp:fake/fake-model 2>&1; echo "RC=$?"; }
OUT="$(pre_run code-reviewer)"
check "检查失败时代码审查不派发（rc 65）" "RC=65 0" "$(printf '%s' "$OUT" | grep -o 'RC=[0-9]*') $(calls)"
check "  失败输出透出" 1 "$(printf '%s' "$OUT" | grep -c COLLECT-ERROR)"
check "  检查拿到工作区根目录" 1 "$(grep -c "checked $(git -C "$WT2" rev-parse --show-toplevel)" "$TMP/pre.log")"
OUT="$(pre_run team-reviewer)"
check "项目审查角色同样拦" "RC=65" "$(printf '%s' "$OUT" | grep -o 'RC=[0-9]*')"
OUT="$(pre_run card-reviewer)"
check "非代码审查角色不跑检查" "RC=0 1" "$(printf '%s' "$OUT" | grep -o 'RC=[0-9]*') $(calls)"
touch "$TMP/pre-ok"
OUT="$(pre_run code-reviewer)"
check "检查通过后照常派发" "RC=0 1" "$(printf '%s' "$OUT" | grep -o 'RC=[0-9]*') $(calls)"

# ⑧ agy 通道（2026-11-28 用户：Gemini 走自己的 Antigravity 订阅，不经 omp）
echo "=== ⑧ agy 通道 ==="
AGY_STUB='#!/bin/sh
D="$(dirname "$0")"
N=$(cat "$D/count" 2>/dev/null || echo 0); echo "$((N+1))" > "$D/count"
printf "%s\n" "$@" > "$D/agy-argv"; pwd -P > "$D/agy-cwd"
printf "%s\n%s\n" "$HOME" "$(readlink "$HOME/Library/Keychains")" > "$D/agy-home"
for arg in "$@"; do case "$arg" in -p=@*) file="${arg#-p=@}" ;; esac; done
mkdir -p "$HOME/.gemini/antigravity-cli/conversations"; : > "$HOME/.gemini/antigravity-cli/conversations/c.db"
case "$*" in
  *agy-fail*) echo "model error" >&2; exit 1 ;;
  *agy-slow*) echo "error: print timeout after 5s with the turn still in progress" >&2
              printf "{\"status\":\"ERROR\",\"response\":\"\"}"; exit 3 ;;
esac
TEXT="FIRST=$(head -1 "$file")
BRIEF=$(grep -c "^## 角色说明（" "$file")"
/usr/bin/python3 -c "import json,sys; print(json.dumps({\"status\": \"SUCCESS\", \"response\": sys.argv[1]}))" "$TEXT"
'
agy_home() { sed -n 1p "$TMP/agy-home" 2>/dev/null; }
run_agy() { # $1=task-key $2=--prefer 的值
  rm -f "$TMP/count" "$TMP/ledger.jsonl" "$TMP/agy-argv" "$TMP/agy-cwd"
  printf '%s' "$AGY_STUB" > "$TMP/agy"; chmod +x "$TMP/agy"
  printf '#!/bin/sh\necho OMP-FALLBACK-OK\n' > "$TMP/omp"; chmod +x "$TMP/omp"
  PATH="$TMP:$PATH" DEVFLOW_REVIEW_AGY_TIMEOUT=30 DEVFLOW_REVIEW_PROBE_TIMEOUT=10 \
    DEVFLOW_DISPATCH_DIAG_LOG="$TMP/diag.log" DEVFLOW_DISPATCH_LEDGER="$TMP/ledger.jsonl" \
    bash "$DISPATCH" --role code-reviewer --worktree "$WT" --task-key "$1" \
      --prompt-file "$TMP/p.md" --prefer "$2" 2>&1
}
agy_argv_has() { grep -cxF -- "$1" "$TMP/agy-argv" 2>/dev/null || true; }
OUT="$(run_agy tdisp-agy 'agy:gemini-4-neon-high')"; RCX=$?
check "agy 点名 → 成功 rc=0" 0 "$RCX"
check "  回显成功行带 agy 通道" 1 "$(printf '%s' "$OUT" | grep -cF '成功 通道=agy 模型=gemini-4-neon-high')"
check "  显式传型号" 1 "$(agy_argv_has 'gemini-4-neon-high')"
check "  只读 deny 规则随会话传入" 1 "$(grep -c 'write_file(/)' "$TMP/agy-argv")"
check "  拒跑命令" 1 "$(grep -cF 'command(*)' "$TMP/agy-argv")"
check "  关掉斜杠命令展开" 1 "$(agy_argv_has '--disable-slash-commands')"
check "  不用 plan 模式（无头会挂）、不另传 --effort（与带档位的型号冲突）" "0 0" "$(agy_argv_has '--mode') $(agy_argv_has '--effort')"
check "  在工作区目录里跑" "$(cd "$WT" && pwd -P)" "$(cat "$TMP/agy-cwd" 2>/dev/null)"
check "  提示经 @文件 传入，第一行是调用方原文" 1 "$(printf '%s' "$OUT" | grep -c '^FIRST=probe prompt$')"
check "  同样附上角色说明" 1 "$(printf '%s' "$OUT" | grep -c '^BRIEF=1$')"
check "  台账 transport=agy" 1 "$(grep -c '"transport": "agy"' "$TMP/ledger.jsonl")"
check "  要 JSON 输出（拿对话 ID）" 1 "$(agy_argv_has 'json')"
check "  用临时 HOME 跑，不是用户的 HOME" "yes" "$([ -n "$(agy_home)" ] && [ "$(agy_home)" != "$HOME" ] && echo yes)"
check "  临时 HOME 里只把钥匙串指回真实位置（登录用）" "$HOME/Library/Keychains" "$(sed -n 2p "$TMP/agy-home")"
check "  跑完临时 HOME 整个删掉（agy 写进去的对话随之消失）" "gone" "$([ -e "$(agy_home)" ] || echo gone)"
OUT="$(run_agy tdisp-agy-bad 'agy:google/gemini-4-neon-high')"; RCX=$?
check "agy 候选写成 provider/model → rc=64、不派发" "64 0" "$RCX $(calls)"
OUT="$(run_agy tdisp-agy-fb 'agy:agy-fail,omp:test/second')"; RCX=$?
check "agy 失败 → 换点名的 omp 后备，rc=0" 0 "$RCX"
check "  接手的是 omp" 1 "$(printf '%s' "$OUT" | grep -c 'OMP-FALLBACK-OK')"
OUT="$(run_agy tdisp-agy-slow 'agy:agy-slow')"; RCX=$?
check "agy 自己的 print timeout → 记 timeout、链耗尽 rc=2" "2 1" "$RCX $(outcomes timeout)"
check "  超时那次的临时 HOME 同样删掉" "gone" "$([ -e "$(agy_home)" ] || echo gone)"

echo "=== ⑨ claude 通道（2026-12-05 用户：Claude 模型走 Claude CLI）==="
# 假 claude：记下参数、工作目录和标准输入的第一行。真实 claude 默认会加载全局 CLAUDE.md、记忆、
# 工作区 hook 和全部 MCP 工具（2026-12-05 实测），所以参数里必须有 --safe-mode 等隔离开关。
CLAUDE_STUB="#!/bin/sh
$COUNTER
D=\"\$(dirname \"\$0\")\"
echo \"\$*\" > \"\$D/claude-argv\"; pwd -P > \"\$D/claude-cwd\"; head -1 > \"\$D/claude-stdin\"
case \"\$*\" in *quota-model*) echo 'Claude AI usage limit reached' >&2; exit 1 ;; esac
case \"\$*\" in *window-model*) echo \"You've hit your 5-hour limit · resets 8:50pm (Asia/Singapore)\"; exit 1 ;; esac
echo CLAUDE-REVIEW-OK
"
run_claude() { # $1=task-key $2=--prefer
  rm -f "$TMP/count" "$TMP/ledger.jsonl" "$TMP/claude-argv" "$TMP/claude-cwd" "$TMP/claude-stdin"
  printf '%s' "$CLAUDE_STUB" > "$TMP/claude"; chmod +x "$TMP/claude"
  printf 'PROMPT-FIRST-LINE\n' > "$TMP/cp.md"
  PATH="$TMP:$PATH" DEVFLOW_REVIEW_CLAUDE_TIMEOUT=30 DEVFLOW_REVIEW_PROBE_TIMEOUT=10 \
    DEVFLOW_DISPATCH_DIAG_LOG="$TMP/diag.log" DEVFLOW_DISPATCH_LEDGER="$TMP/ledger.jsonl" \
    bash "$DISPATCH" --role code-reviewer --worktree "$WT" --task-key "$1" --prompt-file "$TMP/cp.md" --prefer "$2" 2>&1
}
cargv() { grep -cF -- "$1" "$TMP/claude-argv" 2>/dev/null || true; }
OUT="$(run_claude tdisp-claude 'claude:sonnet')"; RCX=$?
check "claude:sonnet → 成功 rc=0、透出审查正文" "0 1" "$RCX $(printf '%s' "$OUT" | grep -c 'CLAUDE-REVIEW-OK')"
check "  成功行写通道 claude" 1 "$(printf '%s' "$OUT" | grep -cF '成功 通道=claude 模型=sonnet')"
check "  -p 与 --model sonnet" "1 1" "$(cargv '-p') $(cargv '--model sonnet')"
check "  隔离：--safe-mode、--strict-mcp-config、--no-session-persistence" "1 1 1" "$(cargv '--safe-mode') $(cargv '--strict-mcp-config') $(cargv '--no-session-persistence')"
check "  只读：--tools Read,Grep,Glob，没有写工具" "1 0" "$(cargv '--tools Read,Grep,Glob') $(grep -cE 'Write|Edit|Bash' "$TMP/claude-argv")"
check "  effort 默认 high" 1 "$(cargv '--effort high')"
check "  在被审工作区里运行" "$(cd "$WT" && pwd -P)" "$(cat "$TMP/claude-cwd")"
check "  提示从标准输入进" "PROMPT-FIRST-LINE" "$(cat "$TMP/claude-stdin")"
OUT="$(run_claude tdisp-claude-quota 'claude:quota-model')"; RCX=$?
check "Claude 额度文案（usage limit）记 quota、链耗尽 rc=2" "2 2" "$RCX $(outcomes quota)"
check "  原文没有恢复时间时不编一行" 0 "$(printf '%s' "$OUT" | grep -c '额度恢复时间')"
OUT="$(run_claude tdisp-claude-window 'claude:window-model')"; RCX=$?
check "Claude 5 小时额度用完（2026-12-12 台账原文）记 quota，不记 other" "2 2 0" "$RCX $(outcomes quota) $(outcomes other)"
check "  不再说非额度失败" 0 "$(printf '%s' "$OUT" | grep -c '非额度失败')"
check "  链耗尽时写出恢复时间（原文在 stdout）" 1 "$(printf '%s' "$OUT" | grep -c '额度恢复时间.*claude:window-model.*resets 8:50pm (Asia/Singapore)')"
OUT="$(run_claude tdisp-claude-bad 'claude:')"; RCX=$?
check "claude: 没写型号 → rc=64、不调用" "64 0" "$RCX $(calls)"
OUT="$(run_claude tdisp-claude-slash 'claude:a/b')"; RCX=$?
check "claude 型号带 / → rc=64" 64 "$RCX"

echo "=== 轮次上限（第 1 期复盘）==="
CAPL="$TMP/cap-ledger.jsonl"; : > "$CAPL"
for i in 1 2 3 4 5 6; do printf '{"task":"tcap","role":"code-reviewer","outcome":"success","timestamp":"2026-12-01T0%s:00:00Z","model":"m%s"}\n' "$i" "$i" >> "$CAPL"; done
printf '{"task":"tcap","role":"code-reviewer","outcome":"quota","timestamp":"x","model":"q"}\n{"task":"tcap","role":"card-reviewer","outcome":"success","timestamp":"x","model":"c"}\n{"task":"other","role":"code-reviewer","outcome":"success","timestamp":"x","model":"o"}\n' >> "$CAPL"
run_cap() { # $1=task-key $2...=额外参数
  local key="$1"; shift
  rm -f "$TMP/count"
  printf '#!/bin/sh\n%s\necho CAP-OK\n' "$COUNTER" > "$TMP/omp"; chmod +x "$TMP/omp"
  PATH="$TMP:$PATH" DEVFLOW_REVIEW_OMP_TIMEOUT=30 DEVFLOW_REVIEW_PROBE_TIMEOUT=10 \
    DEVFLOW_DISPATCH_DIAG_LOG="$TMP/cap-diag.log" DEVFLOW_DISPATCH_LEDGER="$CAPL" \
    bash "$DISPATCH" --role code-reviewer --worktree "$WT" --task-key "$key" \
      --prompt-file "$TMP/p.md" --prefer omp:fake/m "$@" 2>&1
}
OUT="$(run_cap tcap)"; RCX=$?
check "已成功 6 次 → 第 7 次 rc=64、不派发" "64 0" "$RCX $(calls)"
check "  列出前 6 轮（只算 success、同任务同角色）" 6 "$(printf '%s' "$OUT" | grep -c '2026-12-01T0')"
check "  告诉调用方怎么继续" 1 "$(printf '%s' "$OUT" | grep -c 'continue-after-rounds')"
OUT="$(run_cap tcap --continue-after-rounds "继续审，这轮只看 W3")"; RCX=$?
check "带用户原话 → 派发" "0 1" "$RCX $(calls)"
check "  原话记进诊断日志" 1 "$(grep -c 'continue-after-rounds task=tcap.*继续审，这轮只看 W3' "$TMP/cap-diag.log")"
OUT="$(run_cap other)"; RCX=$?
check "别的任务（台账里只有 1 次）不受影响" "0 1" "$RCX $(calls)"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
