#!/bin/bash
# eval-run.sh: renders current rule paths, judges each run mechanically, logs results. Fake claude/omp, no network.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
E="$FLOW/scripts/eval-run.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-eval-test.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }

mkdir -p "$DEVFLOW_CONFIG_DIR/profiles/proj" "$T/root/proj/evals/c1" "$T/bin"
C="$T/root/proj/evals/c1"
# The C locale must not break Chinese in the judge (2026-11-19: [：:] never matched).
cat > "$C/case.env" <<'EOF'
PASS_RE='^[[:space:]*#]*档位[：:][[:space:]*]*Light'
FAIL_RE='^[[:space:]*#]*档位[：:][[:space:]*]*(Standard|High-risk)'
RUNS=2
EOF
printf 'read {{FLOW}}/core/workflow.md and {{PROFILE_DIR}}/profile.md, case {{CASE}}\n' > "$C/prompt.md"
# Fake claude: records its stdin and argv, answers from $T/answer.
printf '#!/bin/sh\ncat > "%s/claude.stdin"\necho "$*" > "%s/claude.argv"\necho "Warning: sign-in"\ncat "%s/answer"\n' "$T" "$T" "$T" > "$T/bin/claude"
printf '#!/bin/sh\necho "$*" > "%s/omp.argv"\ncat "%s/answer"\n' "$T" "$T" > "$T/bin/omp"
chmod +x "$T/bin/claude" "$T/bin/omp"
export PATH="$T/bin:$PATH"

printf '档位：Light，理由：样式\n' > "$T/answer"
OUT="$(LC_ALL=C LANG=C bash "$E" "$C")"; check "从 C 语言环境启动也照样判定中文（脚本自己固定 UTF-8）" $? 0
check "  跑了 RUNS 次" "$(ls "$C/runs" | wc -l | tr -d ' ')" 2
check "  路径换成了当前的 flow 和项目配置" "$(grep -c "$FLOW/core/workflow.md and $DEVFLOW_CONFIG_DIR/profiles/proj/profile.md, case $(cd "$C" && pwd -P)" "$T/claude.stdin")" 1
check "  只给 Read 工具" "$(grep -c -- '--tools Read' "$T/claude.argv")" 1
check "  摘要行跳过登录提示" "$(printf '%s' "$OUT" | grep -c 'run 1: pass  档位：Light')" 1
check "  结果行记下通过数" "$(tail -1 "$C/results.jsonl" | grep -c '"runs":2,"passed":2')" 1

printf '**档位：High-risk**，理由：鉴权\n' > "$T/answer"
bash "$E" "$C" --runs 1 >/dev/null; check "答错时退出 1" $? 1
printf '档位：Light\n后来改成 档位：High-risk\n档位：High-risk\n' > "$T/answer"
bash "$E" "$C" --runs 1 >/dev/null; check "PASS 和 FAIL 都命中时算失败" $? 1

printf '档位：Light\n' > "$T/answer"
bash "$E" "$C" --runs 1 --model omp:prov/m --thinking xhigh >/dev/null; check "omp 通道可用" $? 0
check "  omp 用只读工具、指定模型和思考档位" "$(grep -c -- '--model prov/m --thinking xhigh --tools read,grep,glob' "$T/omp.argv")" 1
check "  omp 加载关掉跨会话记忆的 overlay" "$(grep -c -- "--config $FLOW/adapters/omp/review-overlay.yml" "$T/omp.argv")" 1

bash "$E" "$C" --profile nope >/dev/null 2>&1; check "项目配置不存在时退出 2" $? 2
mkdir -p "$T/root/proj/evals/c2"; bash "$E" "$T/root/proj/evals/c2" >/dev/null 2>&1; check "缺 case.env 时退出 2" $? 2
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
