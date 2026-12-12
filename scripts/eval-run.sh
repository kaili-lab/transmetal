#!/bin/bash
# Replay one eval case against the CURRENT flow rules, N times, and judge each run mechanically.
#
#   eval-run.sh <case-dir> [--runs N] [--model M] [--profile NAME]
#
# A case dir (format: core/evals.md) holds:
#   case.env   PASS_RE=<ERE a passing answer matches>   (required)
#              FAIL_RE=<ERE that fails a run even if PASS_RE matched> (optional)
#              MODEL=<claude alias, or omp:<provider/model>>, THINKING=<omp level>,
#              RUNS=<default run count> (optional)
#   prompt.md  the replayed input. {{FLOW}}, {{PROFILE_DIR}}, {{CASE}} are replaced with
#              absolute paths, so the model reads today's rule files, not a frozen copy.
#   assets/    screenshots and other original inputs (optional)
#
# The model runs headless (`claude -p`, or `omp -p` for omp:<provider/model>) from an empty
# scratch folder with read-only tools,
# and may read the flow, the profile and the case dir. Each run's answer goes to
# <case>/runs/<timestamp>-<i>.txt; one summary line per invocation is appended to
# <case>/results.jsonl together with the flow commit, so a rule change can be compared
# against the runs before it. Exit 0 = every run passed, 1 = some failed, 2 = usage/setup.
set -u
# Judge regexes carry Chinese text. Under the C locale BSD grep treats a bracket like [：:]
# as single bytes and never matches the 3-byte "：" (2026-11-19: three correct answers
# judged as failures). Pin UTF-8, as tests/run.sh does.
export LANG=zh_CN.UTF-8 LC_ALL=zh_CN.UTF-8
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
die() { echo "eval-run: $*" >&2; exit 2; }

CASE="${1:-}"; [ -n "$CASE" ] && [ -d "$CASE" ] || die "用法: eval-run.sh <case-dir> [--runs N] [--model M] [--profile NAME]"
CASE="$(cd "$CASE" && pwd -P)"; shift
RUNS_ARG="" MODEL_ARG="" THINKING_ARG="" PROFILE="${DEVFLOW_EVAL_PROFILE:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --thinking) THINKING_ARG="$2"; shift 2 ;;
    --runs) RUNS_ARG="$2"; shift 2 ;;
    --model) MODEL_ARG="$2"; shift 2 ;;
    --profile) PROFILE="$2"; shift 2 ;;
    *) die "未知参数: $1" ;;
  esac
done
[ -f "$CASE/case.env" ] || die "缺 $CASE/case.env"
[ -f "$CASE/prompt.md" ] || die "缺 $CASE/prompt.md"
PASS_RE="" FAIL_RE="" MODEL="" RUNS="" THINKING=""
# shellcheck disable=SC1091
. "$CASE/case.env"
[ -n "$PASS_RE" ] || die "case.env 没有 PASS_RE"
MODEL="${MODEL_ARG:-${MODEL:-sonnet}}"
RUNS="${RUNS_ARG:-${RUNS:-3}}"
THINKING="${THINKING_ARG:-${THINKING:-}}"
[[ "$RUNS" =~ ^[1-9][0-9]?$ ]] || die "--runs 要 1–99"

CONFIG_DIR="${DEVFLOW_CONFIG_DIR:-$HOME/.config/dev-flow}"
# The case lives under <artifact-root>/evals/<case>; the profile is named after the project.
[ -n "$PROFILE" ] || PROFILE="$(basename "$(dirname "$(dirname "$CASE")")")"
PROFILE_DIR="$CONFIG_DIR/profiles/$PROFILE"
[ -d "$PROFILE_DIR" ] || die "找不到项目配置 ${PROFILE_DIR}（用 --profile 指定）"

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/devflow-eval.XXXXXX")" || die "mktemp 失败"
trap 'rm -rf "${SCRATCH:?}"' EXIT
python3 -I - "$CASE/prompt.md" "$SCRATCH/prompt.md" "$FLOW" "$PROFILE_DIR" "$CASE" <<'PY' || die "渲染 prompt 失败"
import sys
src, dst, flow, prof, case = sys.argv[1:]
t = open(src, encoding="utf-8").read()
t = t.replace("{{FLOW}}", flow).replace("{{PROFILE_DIR}}", prof).replace("{{CASE}}", case)
open(dst, "w", encoding="utf-8").write(t)
PY

mkdir -p "$CASE/runs"
STAMP="$(date +%Y%m%dT%H%M%S)"
COMMIT="$(git -C "$FLOW" rev-parse --short HEAD 2>/dev/null || echo unknown)"
DIRTY="$(git -C "$FLOW" status --porcelain -- core scripts 2>/dev/null | head -1)"
[ -z "$DIRTY" ] || COMMIT="$COMMIT+dirty"
PASSED=0
for i in $(seq 1 "$RUNS"); do
  out="$CASE/runs/$STAMP-$i.txt"
  case "$MODEL" in
    omp:*)
      # Same headless shape as review-dispatch.sh: no session, no extensions, read-only tools,
      # and the review overlay that turns cross-session memory off (--no-session only stops
      # writing a session file; without the overlay a replay can recall the user's correction).
      ( cd "$SCRATCH" && omp -p --no-session --no-extensions --config "$FLOW/adapters/omp/review-overlay.yml" \
          --cwd "$SCRATCH" --model "${MODEL#omp:}" \
          --thinking "${THINKING:-high}" --tools read,grep,glob "@$SCRATCH/prompt.md" < /dev/null ) > "$out" 2>&1 ;;
    *)
      ( cd "$SCRATCH" && claude -p --model "$MODEL" --tools Read --no-session-persistence \
          --add-dir "$FLOW" "$PROFILE_DIR" "$CASE" < "$SCRATCH/prompt.md" ) > "$out" 2>&1 ;;
  esac
  verdict=fail
  if grep -Eq -- "$PASS_RE" "$out" && { [ -z "$FAIL_RE" ] || ! grep -Eq -- "$FAIL_RE" "$out"; }; then
    verdict=pass; PASSED=$((PASSED + 1))
  fi
  printf 'run %d: %s  %s\n' "$i" "$verdict" "$({ grep -m1 -E -- "$PASS_RE${FAIL_RE:+|$FAIL_RE}" "$out" || grep -m1 -v -e '^[[:space:]]*$' -e '^Warning:' -e '^Working' "$out"; } | cut -c1-160)"
done
printf '{"date":"%s","flow_commit":"%s","model":"%s","thinking":"%s","runs":%d,"passed":%d}\n' \
  "$STAMP" "$COMMIT" "$MODEL" "${THINKING:-}" "$RUNS" "$PASSED" >> "$CASE/results.jsonl"
echo "通过 ${PASSED}/${RUNS}（flow ${COMMIT}，模型 ${MODEL}）；原文在 ${CASE}/runs/${STAMP}-*.txt"
[ "$PASSED" -eq "$RUNS" ]
