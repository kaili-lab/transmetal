#!/bin/bash
# Full-suite record for the dev-flow ship gate (core/verification.md「全量回归」;
# rationale workflow-rationale.md §T).
#
#   suite-ack.sh [--worktree PATH] configured [--rev REV]
#   suite-ack.sh [--worktree PATH] touches [--rev REV] [--base-ref REF]
#   suite-ack.sh [--worktree PATH] run [--suite NAME]... [--base-ref REF]
#   suite-ack.sh [--worktree PATH] skip --suite NAME --user-words TEXT [--base-ref REF]
#   suite-ack.sh [--worktree PATH] status [--rev REV] [--base-ref REF]
#
# Suites are declared with these keys:
#   DEVFLOW_SUITES="backend frontend"            names, [a-z0-9_]
#   DEVFLOW_SUITE_PATHS_<name>="<pathspecs>"     source paths of that stack (tests excluded)
#   DEVFLOW_SUITE_CMD_<name>="<shell command>"   its full suite, run from the worktree root
# Two sources, per key: the personal profile (profile.env) wins; otherwise the project's
# committed `.dev-flow/suites.env` at the checked revision, so a team shares one
# declaration and one person can still run a faster local command. That file is parsed,
# never sourced: only these keys, KEY=VALUE, one layer of quotes stripped, no expansion.
# Empty DEVFLOW_SUITES from both means the project declared none: nothing applies.
#
# Two different questions, two different inputs (2026-12-03 review):
#   - Does a suite apply? The delivered commits change its source paths since
#     merge-base(base, REV) (lib/path_manifest.py; tests excluded by the PATHS).
#   - Is a record still valid? The suite's whole scope — the positive entries of its
#     PATHS, tests included — must be byte-identical to what was run: fingerprint is
#     `git ls-tree -r` of that scope. Changing a test, merging an upstream change
#     into the same stack, or re-running and failing all invalidate it; merging a
#     change to another stack does not. Positive PATHS entries must be plain paths.
# `run` refuses while the scope has uncommitted or untracked files (so what ran is
# what HEAD holds), deletes the old record before running, runs the command itself
# and reads its exit code (2026-12-03: a hand-picked subset was reported as
# verification and CI failed on an omitted file), and records a pass only when it
# exits 0 and HEAD and the scope did not change during the run. `skip` is the only
# other way through and needs the user's own words.
#
# status exit codes: 0 nothing applies or every applicable suite has a matching
# record; 1 a record exists but the source differs; 2 an applicable suite has no
# record; 4 cannot compute (bad base ref, missing REV, git failure).
# run exit codes: 0 recorded (or nothing to run); 1 a command failed; 2 the scope has
# uncommitted / untracked files; 3 HEAD or the scope changed during the run; 64
# usage or configuration error; 4 cannot compute.
set -u
set -o pipefail

# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"
MANIFEST_PY="$(cd "$(dirname "$0")" && pwd -P)/lib/path_manifest.py"

usage() {
  echo "usage: suite-ack.sh [--worktree PATH] configured [--rev REV] | touches [--rev REV] [--base-ref REF] | run [--suite NAME]... [--base-ref REF] | skip --suite NAME --user-words TEXT [--base-ref REF] | status [--rev REV] [--base-ref REF]" >&2
}

WORKTREE="${PWD:-.}"
if [ "${1:-}" = "--worktree" ]; then
  [ -n "${2:-}" ] || { usage; exit 64; }
  WORKTREE="$2"
  shift 2
fi

ROOT="$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
STATE="$(devflow_state "$WORKTREE")" || STATE=""
devflow_load_profile "$WORKTREE"
BASE_REF="$(devflow_base_ref "$WORKTREE")" || BASE_REF=""
KEY="$(devflow_branch_key "$WORKTREE")"
DIR="${STATE:+$STATE/suite-ack}"
SUITES="${DEVFLOW_SUITES:-}"

paths_of() { local v="DEVFLOW_SUITE_PATHS_$1"; printf '%s' "${!v:-}"; }
cmd_of() { local v="DEVFLOW_SUITE_CMD_$1"; printf '%s' "${!v:-}"; }
slot_of() { printf '%s/%s.%s' "$DIR" "$KEY" "$1"; }

# manifest SUITE MODE [REV] — changed source paths of SUITE (see lib/path_manifest.py).
manifest() {
  local specs
  [ -n "$ROOT" ] && [ -n "$BASE_REF" ] || return 1
  specs="$(paths_of "$1")"
  [ -n "$specs" ] || return 1
  set -f
  # shellcheck disable=SC2086
  "$DEVFLOW_PY" "$MANIFEST_PY" "$ROOT" "$BASE_REF" "$2" "${3:-HEAD}" $specs
  local rc=$?
  set +f
  return $rc
}

fp_of() { devflow_sha256 | awk '{print $1}'; }

# scope_of SUITE — positive PATHS entries (the suite's whole tree, tests included).
scope_of() { local x out=""; set -f; for x in $(paths_of "$1"); do case "$x" in :*) ;; *) out="$out $x" ;; esac; done; set +f; printf '%s' "${out# }"; }
# scope_fp SUITE REV — fingerprint of the committed scope at REV.
# The effective PATHS and CMD are part of it: changing the suite's command (in the
# project file or the personal profile) invalidates a record made with the old one.
scope_fp() {
  local sc tree rc; sc="$(scope_of "$1")"; [ -n "$sc" ] || return 1
  set -f
  # shellcheck disable=SC2086
  tree="$(git -C "$ROOT" ls-tree -r "$2" -- $sc 2>/dev/null)"; rc=$?
  set +f
  [ "$rc" -eq 0 ] || return "$rc"
  printf '%s\npaths: %s\ncmd: %s\n' "$tree" "$(paths_of "$1")" "$(cmd_of "$1")" | fp_of
}
# scope_dirty SUITE — uncommitted or untracked (not ignored) files in the scope.
scope_dirty() {
  local sc; sc="$(scope_of "$1")"
  set -f
  # shellcheck disable=SC2086
  git -C "$ROOT" -c core.quotePath=false status --porcelain --untracked-files=all -- $sc 2>/dev/null
  local rc=$?; set +f; return "$rc"
}

valid_name() { printf '%s' "$1" | grep -qE '^[a-z0-9_]+$'; }

check_config() {
  local s
  for s in $SUITES; do
    valid_name "$s" || { echo "suite-ack: 套件名只能用小写字母、数字、下划线：$s" >&2; return 64; }
    [ -n "$(paths_of "$s")" ] || { echo "suite-ack: 项目配置缺 DEVFLOW_SUITE_PATHS_$s" >&2; return 64; }
    [ -n "$(cmd_of "$s")" ] || { echo "suite-ack: 项目配置缺 DEVFLOW_SUITE_CMD_$s" >&2; return 64; }
  done
  return 0
}

# write_record SUITE RESULT FP MANIFEST EXTRA... — EXTRA lines are "key: value".
write_record() {
  local s="$1" result="$2" fp="$3" m="$4" slot
  shift 4
  slot="$(slot_of "$s")"
  mkdir -p "$DIR" || return 4
  { printf '%s\nresult: %s\nbase: %s\ntime: %s\n' "$fp" "$result" "$BASE_REF" "$(date '+%F %T')"
    for line in "$@"; do printf '%s\n' "$line"; done
    printf '%s\n' "$m" | grep . | sed 's/^/path: /'
    true; } > "$slot.tmp" && mv -f "$slot.tmp" "$slot" || { rm -f "$slot.tmp"; return 4; }
}

CMD="${1:-}"
[ -n "$CMD" ] && shift
REV="HEAD"
BASE_GIVEN=0
ONLY=""
WORDS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --rev) [ -n "${2:-}" ] || { usage; exit 64; }; REV="$2"; shift 2 ;;
    --base-ref) [ -n "${2:-}" ] || { usage; exit 64; }; BASE_REF="$2"; BASE_GIVEN=1; shift 2 ;;
    --suite) [ -n "${2:-}" ] || { usage; exit 64; }; ONLY="$ONLY $2"; shift 2 ;;
    --user-words) [ $# -ge 2 ] || { usage; exit 64; }; WORDS="$2"; shift 2 ;;
    *) usage; exit 64 ;;
  esac
done
case "$CMD" in
  touches|status) [ -z "$ONLY" ] && [ -z "$WORDS" ] || { usage; exit 64; } ;;
  run) [ -z "$WORDS" ] && [ "$REV" = HEAD ] || { usage; exit 64; } ;;
  skip) [ "$REV" = HEAD ] || { usage; exit 64; } ;;
esac

# Project-declared suites (see header). Keys already set non-empty by the profile win.
if [ -n "$ROOT" ]; then
  PROJECT_SUITES="$(git -C "$ROOT" show "$REV:.dev-flow/suites.env" 2>/dev/null)" || PROJECT_SUITES=""
  while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    k="${line%%=*}"; v="${line#*=}"
    [ "$k" != "$line" ] || continue
    case "$k" in *[!A-Za-z0-9_]*|'') continue ;; esac
    case "$k" in DEVFLOW_SUITES|DEVFLOW_SUITE_PATHS_*|DEVFLOW_SUITE_CMD_*) ;; *) continue ;; esac
    case "$v" in
      \"*\") v="${v#\"}"; v="${v%\"}" ;;
      \'*\') v="${v#\'}"; v="${v%\'}" ;;
    esac
    eval "cur=\${$k:-}"
    [ -n "$cur" ] && continue
    printf -v "$k" '%s' "$v"
  done <<EOF_SUITES
$PROJECT_SUITES
EOF_SUITES
  SUITES="${DEVFLOW_SUITES:-}"
fi

case "$CMD" in
  configured)
    # Prints the declared suite names (one line) and exits 0; exits 1 when none.
    [ -n "${SUITES// /}" ] || exit 1
    echo $SUITES
    ;;
  touches)
    [ -n "${SUITES// /}" ] || exit 1
    check_config || exit 64
    hit=0
    for s in $SUITES; do
      M="$(manifest "$s" rev "$REV")" || { echo "suite-ack: 算不出 $s 改动的路径（基准 '${BASE_REF:-unresolved}'）" >&2; exit 4; }
      [ -n "$M" ] && { echo "$s"; hit=1; }
    done
    [ "$hit" -eq 1 ]
    ;;
  run)
    [ -n "$DIR" ] || { echo "suite-ack: not in a git repo" >&2; exit 4; }
    [ -n "${SUITES// /}" ] || { echo "suite-ack: 项目没有声明全量套件（DEVFLOW_SUITES），无需运行"; exit 0; }
    check_config || exit 64
    for s in $ONLY; do
      case " $SUITES " in *" $s "*) ;; *) echo "suite-ack: 项目没有声明套件 ${s}" >&2; exit 64 ;; esac
    done
    TARGETS=""
    for s in $SUITES; do
      [ -n "$ONLY" ] && case " $ONLY " in *" $s "*) ;; *) continue ;; esac
      M="$(manifest "$s" worktree)" || { echo "suite-ack: 算不出 ${s} 改动的路径（基准 '${BASE_REF:-unresolved}'）" >&2; exit 4; }
      D="$(scope_dirty "$s")" || { echo "suite-ack: git status 失败，算不出 ${s} 是否干净" >&2; exit 4; }
      if [ -n "$M" ] || [ -n "$D" ]; then TARGETS="$TARGETS $s"
      elif [ -n "$ONLY" ]; then echo "suite-ack: ${s} 的源码相对基准没有改动，不需要跑全量"
      fi
    done
    if [ -z "${TARGETS// /}" ]; then
      echo "suite-ack: 没有套件的源码改动，不需要跑全量"
      exit 0
    fi
    for s in $TARGETS; do
      D="$(scope_dirty "$s")" || exit 4
      if [ -n "$D" ]; then
        echo "suite-ack: ${s} 范围内有未提交或未跟踪的文件。全量要跑在已提交的状态上（交付的就是它）：属于本任务的先 commit，不属于的移出或忽略，再重跑：" >&2
        printf '%s\n' "$D" | head -20 | sed 's/^/  /' >&2
        exit 2
      fi
    done
    STATUS=0
    for s in $TARGETS; do
      SLOT="$(slot_of "$s")"
      rm -f "$SLOT" || exit 4
      HEAD_BEFORE="$(git -C "$ROOT" rev-parse HEAD)" || exit 4
      FP="$(scope_fp "$s" HEAD)" || exit 4
      M="$(manifest "$s" rev HEAD)" || exit 4
      LOG="${SLOT}.log"
      mkdir -p "$DIR" || exit 4
      C="$(cmd_of "$s")"
      echo "suite-ack: 运行 ${s} 全量：${C}（输出同时写入 ${LOG}）"
      T0="$(date +%s)"; T0_ISO="$(date -u +%FT%TZ)"
      ( cd "$ROOT" && bash -c "$C" ) 2>&1 | tee "$LOG"
      rc=${PIPESTATUS[0]}
      # 阶段计时拆解（2026-12-05：一个任务的 review 阶段记 52 分钟、派发台账只有 5.4 分钟，说不清
      # 时间花在哪）：每次全量（通过或失败）记一行耗时，旁路写入，写不进不影响退出码和记录。
      printf '[suite-run] %s start=%s secs=%s rc=%s branch=%s\n' "$s" "$T0_ISO" "$(( $(date +%s) - T0 ))" "$rc" "$KEY" \
        >> "$STATE/suite-runs.log" 2>/dev/null || true
      if [ "$rc" -ne 0 ]; then
        echo "suite-ack: ${s} 全量失败（退出码 ${rc}），没有通过记录（之前的记录已作废）。修好后重跑；判断是与本任务无关的偶发失败时重跑一次，仍失败就把失败和理由交给用户决定（skip 需要用户原话）。" >&2
        STATUS=1
        continue
      fi
      D="$(scope_dirty "$s")" || { echo "suite-ack: git status 失败，${s} 不记录" >&2; exit 4; }
      if [ "$(git -C "$ROOT" rev-parse HEAD)" != "$HEAD_BEFORE" ] || [ -n "$D" ]; then
        echo "suite-ack: ${s} 运行期间提交或文件有变化，这次结果不代表当前代码，没有记录。改完提交后重跑。" >&2
        [ "$STATUS" -eq 0 ] && STATUS=3
        continue
      fi
      write_record "$s" pass "$FP" "$M" "cmd: ${C}" "log: ${LOG}" "head: ${HEAD_BEFORE}" || { echo "suite-ack: 写不进记录 ${SLOT}" >&2; exit 4; }
      echo "suite-ack: recorded pass for ${s} on branch ${KEY}（HEAD ${HEAD_BEFORE}）"
    done
    exit "$STATUS"
    ;;
  skip)
    [ -n "$DIR" ] || { echo "suite-ack: not in a git repo" >&2; exit 4; }
    [ -n "${SUITES// /}" ] || { echo "suite-ack: 项目没有声明全量套件（DEVFLOW_SUITES），无需记录"; exit 0; }
    check_config || exit 64
    [ -n "${ONLY// /}" ] || { echo "suite-ack: skip 要用 --suite 指明跳过哪个套件" >&2; exit 64; }
    [ -n "${WORDS//[[:space:]]/}" ] || { echo "suite-ack: skip 必须带 --user-words \"<用户原话>\"：只有用户能决定不跑全量" >&2; exit 64; }
    for s in $ONLY; do
      case " $SUITES " in *" $s "*) ;; *) echo "suite-ack: 项目没有声明套件 ${s}" >&2; exit 64 ;; esac
      D="$(scope_dirty "$s")" || exit 4
      [ -z "$D" ] || { echo "suite-ack: ${s} 范围内有未提交或未跟踪的文件，先 commit 再记录 skip（记录对应已提交的状态）" >&2; exit 2; }
      FP="$(scope_fp "$s" HEAD)" || exit 4
      M="$(manifest "$s" rev HEAD)" || exit 4
      write_record "$s" skip "$FP" "$M" "user-words: $(printf '%s' "$WORDS" | tr '\n' ' ')" || { echo "suite-ack: 写不进记录 $(slot_of "$s")" >&2; exit 4; }
      echo "suite-ack: recorded skip for ${s} on branch ${KEY}（用户原话已记录）"
    done
    ;;
  status)
    [ -n "${SUITES// /}" ] || exit 0
    [ -n "$ROOT" ] || exit 4
    check_config >/dev/null 2>&1 || { check_config; exit 4; }
    MISSING="" STALE="" HINT=""
    for s in $SUITES; do
      SLOT="$(slot_of "$s")"
      # Without --base-ref, decide "applies" against the base the record was made on.
      SBASE="$BASE_REF"
      if [ "$BASE_GIVEN" -eq 0 ] && [ -f "$SLOT" ]; then
        rb="$(sed -n 's/^base: //p' "$SLOT" | head -1)"
        [ -n "$rb" ] && SBASE="$rb"
      fi
      M="$(BASE_REF="$SBASE" manifest "$s" rev "$REV")" || exit 4
      [ -n "$M" ] || continue
      if [ ! -f "$SLOT" ]; then
        MISSING="$MISSING $s"
      else
        FP="$(scope_fp "$s" "$REV")" || exit 4
        [ "$(head -1 "$SLOT")" = "$FP" ] && continue
        STALE="$STALE $s"
      fi
      # Only suites that need a re-run, each with the base it was judged against.
      HINT="${HINT}  suite-ack.sh run --suite ${s} --base-ref ${SBASE}"$'\n'
    done
    [ -n "$MISSING$STALE" ] || exit 0
    [ -z "$MISSING" ] || printf 'suite-ack: 源码有改动但没有全量通过记录的套件：%s\n' "${MISSING# }" >&2
    [ -z "$STALE" ] || printf 'suite-ack: 全量记录之后内容变了（源码、测试、同栈上游或全量命令）的套件：%s\n' "${STALE# }" >&2
    printf 'suite-ack: 重跑命令（基准按判定时用的）：\n%s' "$HINT" >&2
    [ -n "$MISSING" ] && exit 2
    exit 1
    ;;
  *)
    usage
    exit 64
    ;;
esac
