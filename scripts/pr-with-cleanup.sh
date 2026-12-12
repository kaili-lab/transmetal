#!/bin/bash
# Create/update a PR and immediately run the project's post-PR cleanup.
#
# The only sanctioned PR-write path (ship-gate denies raw `gh pr create/edit`).
# It pins the PR to the target worktree: the repo comes from that worktree's
# origin, --head must be its current branch, --repo/-R overrides are refused,
# edit targets must be non-fork PRs of the same branch. It re-checks the ship
# block and the review fingerprint itself, because the inner `gh` runs as a
# child process and never passes through the agent's command hook.
#
# Post-PR cleanup is project-specific (dev servers, browsers, seed DB): the
# profile sets DEVFLOW_POST_PR_CLEANUP to a command run with the worktree root
# as $1. No profile command → nothing to clean, said explicitly.
set -u
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"
# shellcheck source=lib/ship-checks.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/ship-checks.sh"

usage() {
  cat <<EOF
Usage: $(basename "$0") --worktree PATH [--keep-runtime "<用户原话>"] [--accept-skip "<用户原话>"] <create|edit> <gh pr args...>

  --keep-runtime  只在用户明确要求 PR 后仍保留服务时用（core/runtime.md）：跳过项目配置的
                  运行时清理（dev server、本地库等），临时文件照清；用户原话记进门禁审计。
  --accept-skip   只在用户看过并明确接受时用：活动卡里承接验收清单的场景（写了「对应 A1」这类编号）
                  结果是 skip 时，默认拒绝建 / 改 PR（core/workflow.md 第 8 步）；用户原话记进门禁审计。

Examples (PR body via stdin, per core/ship.md; no body file on disk):
  printf '%s\n' "body..." | $(basename "$0") --worktree /path/to/worktree create --base main --head my-branch --title "..." --body-file -
  printf '%s\n' "body..." | $(basename "$0") --worktree /path/to/worktree edit 123 --body-file -
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

if [ "${1:-}" != "--worktree" ] || [ -z "${2:-}" ]; then
  usage >&2
  exit 2
fi
WORKTREE="$2"
shift 2
KEEP_RUNTIME=""
ACCEPT_SKIP=""
while :; do
  case "${1:-}" in
    --keep-runtime|--accept-skip)
      quote="$(printf '%s' "${2:-}" | tr '\t\n' '  ')"
      if [ -z "${quote// /}" ]; then
        echo "pr-with-cleanup: $1 要带用户的原话" >&2
        exit 2
      fi
      if [ "$1" = "--keep-runtime" ]; then KEEP_RUNTIME="$quote"; else ACCEPT_SKIP="$quote"; fi
      shift 2
      ;;
    *) break ;;
  esac
done

case "${1:-}" in
  create|edit) ACTION="$1"; shift ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

ROOT="$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
if [ -z "$ROOT" ] || ! devflow_enabled "$ROOT"; then
  echo "pr-with-cleanup: refused: ${ROOT:-$WORKTREE} is not a dev-flow enabled worktree" >&2
  exit 2
fi
devflow_load_profile "$ROOT"

CALLER_ROOT="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)" || CALLER_ROOT=""
if [ "$CALLER_ROOT" != "$ROOT" ]; then
  echo "pr-with-cleanup: run from the target worktree ($ROOT); current worktree is ${CALLER_ROOT:-none}" >&2
  exit 2
fi

BRANCH="$(git -C "$ROOT" branch --show-current 2>/dev/null)" || BRANCH=""
if [ -z "$BRANCH" ]; then
  echo "pr-with-cleanup: target worktree has no current branch: $ROOT" >&2
  exit 2
fi

REMOTE_URL="$(git -C "$ROOT" remote get-url origin 2>/dev/null)" || REMOTE_URL=""
case "$REMOTE_URL" in
  git@*:* ) TARGET_REPO="${REMOTE_URL#*:}" ;;
  http://*/*|https://*/*|ssh://*/* )
    remote_without_scheme="${REMOTE_URL#*://}"
    TARGET_REPO="${remote_without_scheme#*/}"
    ;;
  * ) TARGET_REPO="" ;;
esac
TARGET_REPO="${TARGET_REPO%.git}"
if [[ ! "$TARGET_REPO" =~ ^[^/]+/[^/]+$ ]]; then
  echo "pr-with-cleanup: cannot derive owner/repo from target worktree origin: $REMOTE_URL" >&2
  exit 2
fi
# A profile may pin the expected repository (owner/name) as a typo guard.
if [ -n "${DEVFLOW_EXPECTED_REPO:-}" ] && [ "$(printf '%s' "$TARGET_REPO" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$DEVFLOW_EXPECTED_REPO" | tr '[:upper:]' '[:lower:]')" ]; then
  echo "pr-with-cleanup: target worktree resolved to $TARGET_REPO, profile expects $DEVFLOW_EXPECTED_REPO" >&2
  exit 2
fi

# Repository overrides break the worktree-to-PR
# ownership check, so refuse them instead of guessing.
for arg in "$@"; do
  case "$arg" in
    --repo|--repo=*|-R|-R*)
      echo "pr-with-cleanup: --repo/-R is not allowed; target repo comes from --worktree $ROOT" >&2
      exit 2
      ;;
  esac
done

if [ "$ACTION" = "create" ]; then
  args=("$@")
  for ((index = 0; index < ${#args[@]}; index++)); do
    case "${args[$index]}" in
      --head)
        [ $((index + 1)) -lt ${#args[@]} ] || { echo "pr-with-cleanup: --head requires a value" >&2; exit 2; }
        head_branch="${args[$((index + 1))]}"
        [[ "$head_branch" != *:* ]] || { echo "pr-with-cleanup: fork-qualified --head is not allowed; use the target worktree branch" >&2; exit 2; }
        [ "$head_branch" = "$BRANCH" ] || { echo "pr-with-cleanup: --head must match target worktree branch $BRANCH" >&2; exit 2; }
        ;;
      --head=*)
        head_branch="${args[$index]#--head=}"
        [[ "$head_branch" != *:* ]] || { echo "pr-with-cleanup: fork-qualified --head is not allowed; use the target worktree branch" >&2; exit 2; }
        [ "$head_branch" = "$BRANCH" ] || { echo "pr-with-cleanup: --head must match target worktree branch $BRANCH" >&2; exit 2; }
        ;;
      -H)
        [ $((index + 1)) -lt ${#args[@]} ] || { echo "pr-with-cleanup: -H requires a value" >&2; exit 2; }
        head_branch="${args[$((index + 1))]}"
        [[ "$head_branch" != *:* ]] || { echo "pr-with-cleanup: fork-qualified -H is not allowed; use the target worktree branch" >&2; exit 2; }
        [ "$head_branch" = "$BRANCH" ] || { echo "pr-with-cleanup: -H must match target worktree branch $BRANCH" >&2; exit 2; }
        ;;
      -H*)
        head_branch="${args[$index]#-H}"
        [[ "$head_branch" != *:* ]] || { echo "pr-with-cleanup: fork-qualified -H is not allowed; use the target worktree branch" >&2; exit 2; }
        [ "$head_branch" = "$BRANCH" ] || { echo "pr-with-cleanup: -H must match target worktree branch $BRANCH" >&2; exit 2; }
        ;;
      --base|-B) [ $((index + 1)) -lt ${#args[@]} ] && base_branch="${args[$((index + 1))]}" ;;
      --base=*) base_branch="${args[$index]#--base=}" ;;
      -B*) base_branch="${args[$index]#-B}" ;;
    esac
  done
else
  if [ -z "${1:-}" ] || [[ "$1" = -* ]]; then
    echo "pr-with-cleanup: edit requires an explicit PR number or branch immediately after edit" >&2
    exit 2
  fi
  selector="$1"
  case "$selector" in
    http://*|https://*)
      echo "pr-with-cleanup: PR URL selectors are not allowed; use a number or branch in the target worktree repo" >&2
      exit 2
      ;;
  esac
  pr_info="$(cd "$ROOT" && env -u GH_REPO -u GH_HOST gh pr view "$selector" --repo "$TARGET_REPO" --json number,headRefName,isCrossRepository --jq '[(.number | tostring), .headRefName, (.isCrossRepository | tostring)] | @tsv')" || {
    echo "pr-with-cleanup: cannot resolve PR head for $selector in target worktree" >&2
    exit 2
  }
  IFS=$'\t' read -r pr_number pr_head is_cross_repository <<EOF
$pr_info
EOF
  if [ "$is_cross_repository" = "true" ]; then
    echo "pr-with-cleanup: PR $selector comes from a fork; edit requires a PR owned by target repository $TARGET_REPO" >&2
    exit 2
  fi
  if [ "$pr_head" != "$BRANCH" ]; then
    echo "pr-with-cleanup: PR head $pr_head does not match target worktree branch $BRANCH" >&2
    exit 2
  fi
  shift
  set -- "$pr_number" "$@"
fi

# PR body checks. Rules alone did not stop these (2026-11-09):
#  1. A single-line body with literal "\n": bash keeps "\n" inside single quotes,
#     so the whole body landed on one line although core/ship.md already said
#     to pipe it via --body-file -.
#  2. A hand-built work-item link in the wrong form: the project's automation
#     never matched it. The profile may set DEVFLOW_PR_LINK_HOST and
#     DEVFLOW_PR_LINK_RE (ERE, whole URL); every URL on that host that carries a
#     6+ digit id must match the RE. Other links on the host are left alone. URLs are cut at
#     the first non-ASCII-URL character, so full-width punctuation right after a link（，）is not
#     taken as part of it.
BODY_STDIN="" BODY_FROM_STDIN=0
body_refuse() { echo "pr-with-cleanup: refused: $1" >&2; exit 2; }
check_body() {
  local text="$1" host url
  if [[ "$text" == *'\n'* ]] && [[ "$text" != *$'\n'*[![:space:]]* ]]; then
    body_refuse "PR 正文只有一行却含字面 \\n（单引号里的 \\n 不会变成换行）。用真实换行，经 stdin 传：printf '%s\\n' \"...\" | $(basename "$0") ... --body-file -"
  fi
  [ -n "${DEVFLOW_PR_LINK_HOST:-}" ] && [ -n "${DEVFLOW_PR_LINK_RE:-}" ] || return 0
  host="${DEVFLOW_PR_LINK_HOST//./\\.}"
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    [[ "$url" =~ [0-9]{6,} ]] || continue
    if ! printf '%s\n' "$url" | grep -Eq -- "$DEVFLOW_PR_LINK_RE"; then
      body_refuse "PR 正文里的链接 $url 不符合项目配置的格式（DEVFLOW_PR_LINK_RE=${DEVFLOW_PR_LINK_RE}）。按工具返回的空间和类型拼，不要手猜。"
    fi
  done < <(printf '%s\n' "$text" | grep -oE "https?://$host/[A-Za-z0-9._~:/?#@!\$&*+,;=%-]*" | sed -E 's/[.,;:]+$//')
  return 0
}
body_args=("$@")
for ((index = 0; index < ${#body_args[@]}; index++)); do
  arg="${body_args[$index]}"
  next="${body_args[$((index + 1))]:-}"
  case "$arg" in
    --body|-b) check_body "$next" ;;
    --body=*) check_body "${arg#--body=}" ;;
    -b?*) check_body "${arg#-b}" ;;
    --body-file|-F|--body-file=*|-F?*)
      case "$arg" in
        --body-file|-F) file="$next" ;;
        --body-file=*) file="${arg#--body-file=}" ;;
        *) file="${arg#-F}" ;;
      esac
      if [ "$file" = "-" ]; then
        BODY_STDIN="$(cat; printf x)"; BODY_STDIN="${BODY_STDIN%x}"; BODY_FROM_STDIN=1
        check_body "$BODY_STDIN"
      elif [ -f "$file" ]; then
        check_body "$(cat "$file")"
      fi
      ;;
  esac
done

STATE="$(devflow_state "$ROOT")"
mkdir -p "$STATE"
BLOCK="$STATE/ship-block"
MARKER="$STATE/post-pr-cleanup-required"
# The project's own leftover check may look for its own marker name in $GIT_DIR
# (profile DEVFLOW_POST_PR_MARKER); write and clear it alongside ours.
PROJECT_MARKER=""
[ -n "${DEVFLOW_POST_PR_MARKER:-}" ] && PROJECT_MARKER="$(git -C "$ROOT" rev-parse --absolute-git-dir)/$DEVFLOW_POST_PR_MARKER"

if [ -e "$BLOCK" ]; then
  echo "pr-with-cleanup: 该 worktree 已被封锁（ship.sh block）；等 ship.sh unblock 后再 ${ACTION}。" >&2
  exit 2
fi

# Review-freshness gate: mirror the ship-gate hook check so the wrapper is not
# a hole around it. Raw `gh pr create/edit` triggers the PreToolUse hook via
# its command name; wrapper calls do not (the inner `gh` runs as a child
# process). Without this block, the recommended path would be *laxer* than the
# discouraged raw path. See ship-gate.sh review-freshness section for parity.
# Fail posture matches ship-gate.sh (core/design-principles.md §4, §8): only a
# definite answer (mismatch, uncommitted, missing-but-computable) refuses; the
# checker itself being absent or unable to compute lets the PR through with an
# audit line, so a broken tool cannot lock every PR.
SHIP_GATE_AUDIT_LOG="${DEVFLOW_SHIP_GATE_AUDIT_LOG:-$DEVFLOW_STATE_DIR/ship-gate-audit.log}"
fail_open() {
  echo "pr-with-cleanup: ${2}；检查本身出了问题，按 fail-open 放行，已记审计（${SHIP_GATE_AUDIT_LOG}）。" >&2
  mkdir -p "$(dirname "$SHIP_GATE_AUDIT_LOG")" 2>/dev/null \
    && printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "allow-failopen:$1" "$ROOT" "pr-with-cleanup.sh" "$(devflow_caller)" \
      >> "$SHIP_GATE_AUDIT_LOG" 2>/dev/null || true
}
REVIEW_ACK_SH="$DEVFLOW_HOME/scripts/review-ack.sh"
review_status=0
if [ -x "$REVIEW_ACK_SH" ]; then
  review_msg="$("$REVIEW_ACK_SH" --worktree "$ROOT" status 2>&1 >/dev/null)" || review_status=$?
else
  fail_open review-ack-missing "review-ack.sh 不存在或不可执行"
fi
case "$review_status" in
  0) ;;
  3)
    echo "pr-with-cleanup: 指纹匹配，但已审路径上还有没提交的内容，PR 里的提交不是审过的那份。先 commit（单独一次调用）；无关文件用 $REVIEW_ACK_SH --worktree $ROOT record --paths <清单> 限定范围。" >&2
    printf '%s\n' "$review_msg" >&2
    exit 2
    ;;
  1)
    echo "pr-with-cleanup: 目标 worktree diff 与已 review 指纹不符。重跑代码审查后执行 $REVIEW_ACK_SH --worktree $ROOT record。" >&2
    exit 2
    ;;
  2)
    # No ack for this branch. Refuse only when a fingerprint is computable (as ship-gate.sh).
    if "$REVIEW_ACK_SH" --worktree "$ROOT" fingerprint >/dev/null 2>&1; then
      echo "pr-with-cleanup: 目标 worktree 当前分支没有审查指纹。完成代码审查后执行 $REVIEW_ACK_SH --worktree $ROOT record。" >&2
      exit 2
    fi
    fail_open review-ack-uncomputable "审查指纹无法计算（没有基准 ref 或脚本出错）"
    ;;
  *)
    fail_open review-ack-error "review-ack.sh 意外退出（status ${review_status}）"
    ;;
esac

# Visible-change reconciliation: same check as ship-gate.sh, because the inner
# `gh` here does not trigger the hook (2026-11-26; core/verification.md「两种比较」).
# It guards honest mistakes, not adversarial use (core/design-principles.md), so
# it stays local like review-ack: it checks HEAD, and refuses when HEAD is not
# what was last pushed (forgot to push after the last commit). A PR against a
# non-default --base computes the merge-base against it.
VISIBLE_ACK_SH="$DEVFLOW_HOME/scripts/visible-ack.sh"
visible_status=0
visible_msg=""
# `configured` answers 0 (UI paths declared) or 1 (none); anything else is the checker failing.
visible_configured=0
if [ ! -x "$VISIBLE_ACK_SH" ]; then
  visible_configured=1
  fail_open visible-ack-missing "visible-ack.sh 不存在或不可执行"
else
  "$VISIBLE_ACK_SH" --worktree "$ROOT" configured || visible_configured=$?
  case "$visible_configured" in
    0|1) ;;
    *) fail_open visible-ack-error "visible-ack.sh configured 意外退出（status ${visible_configured}）" ;;
  esac
fi
if [ "$visible_configured" -eq 0 ]; then
  pushed="$(git -C "$ROOT" rev-parse -q --verify "refs/remotes/origin/$BRANCH" 2>/dev/null)" || pushed=""
  if [ -z "$pushed" ]; then
    echo "pr-with-cleanup: 没找到 origin/${BRANCH}，像是还没 push 过。先 push（push 会经过门禁检查），再建 / 改 PR。" >&2
    exit 2
  fi
  if [ "$pushed" != "$(git -C "$ROOT" rev-parse HEAD)" ]; then
    echo "pr-with-cleanup: 本地 HEAD 与上次推送的 origin/$BRANCH 不一致。先 push（push 会经过门禁检查），再建 / 改 PR。" >&2
    exit 2
  fi
  vis_args=(status)
  [ -n "${base_branch:-}" ] && vis_args+=(--base-ref "origin/$base_branch")
  visible_msg="$("$VISIBLE_ACK_SH" --worktree "$ROOT" "${vis_args[@]}" 2>&1 >/dev/null)" || visible_status=$?
fi
case "$visible_status" in
  0) ;;
  2)
    echo "pr-with-cleanup: diff 触及项目的 UI 路径，但当前分支没有可见变化对账记录。按 core/verification.md「两种比较」做照旧对照，然后执行 $VISIBLE_ACK_SH --worktree $ROOT record --result 零增删|已归属|diff-audited|skip --note <证据或原因> [--after <改后证据>]（零增删、已归属必须带 --after）。" >&2
    exit 2
    ;;
  1)
    echo "pr-with-cleanup: HEAD 里 UI 路径的内容与对账记录不同（记录之后又改过，或记录时的改动没有原样提交）。重新对账后 record，再建 / 改 PR。" >&2
    printf '%s\n' "$visible_msg" >&2
    exit 2
    ;;
  *)
    printf '%s\n' "$visible_msg" >&2
    fail_open visible-ack-uncomputable "visible-ack.sh 无法计算（status ${visible_status}）"
    ;;
esac

# Full-suite record: same check as ship-gate.sh (core/verification.md「全量回归」,
# 2026-12-03). Checks HEAD, so HEAD must be what was last pushed.
SUITE_ACK_SH="$DEVFLOW_HOME/scripts/suite-ack.sh"
suite_status=0
suite_msg=""
suite_configured=1
if [ ! -x "$SUITE_ACK_SH" ]; then
  fail_open suite-ack-missing "suite-ack.sh 不存在或不可执行"
else
  suite_configured=0
  "$SUITE_ACK_SH" --worktree "$ROOT" configured >/dev/null || suite_configured=$?
  # The declaration can live in the project repository and change per commit: if the
  # local HEAD declares none but the pushed branch does, still check (HEAD must match).
  if [ "$suite_configured" -eq 1 ] && git -C "$ROOT" rev-parse -q --verify "refs/remotes/origin/$BRANCH" >/dev/null 2>&1; then
    "$SUITE_ACK_SH" --worktree "$ROOT" configured --rev "refs/remotes/origin/$BRANCH" >/dev/null && suite_configured=0
  fi
  case "$suite_configured" in
    0|1) ;;
    *) fail_open suite-ack-error "suite-ack.sh configured 意外退出（status ${suite_configured}）"; suite_configured=1 ;;
  esac
fi
if [ "$suite_configured" -eq 0 ]; then
  pushed="$(git -C "$ROOT" rev-parse -q --verify "refs/remotes/origin/$BRANCH" 2>/dev/null)" || pushed=""
  if [ -z "$pushed" ] || [ "$pushed" != "$(git -C "$ROOT" rev-parse HEAD)" ]; then
    echo "pr-with-cleanup: 本地 HEAD 与上次推送的 origin/$BRANCH 不一致（或还没 push 过）。先 push（push 会经过门禁检查），再建 / 改 PR。" >&2
    exit 2
  fi
  suite_args=(status)
  suite_hint=""
  [ -n "${base_branch:-}" ] && { suite_args+=(--base-ref "origin/$base_branch"); suite_hint=" --base-ref origin/${base_branch}"; }
  suite_msg="$("$SUITE_ACK_SH" --worktree "$ROOT" "${suite_args[@]}" 2>&1 >/dev/null)" || suite_status=$?
fi
case "$suite_status" in
  0) ;;
  2)
    echo "pr-with-cleanup: diff 改了项目声明的技术栈源码，但没有对应的全量测试通过记录。运行 $SUITE_ACK_SH --worktree $ROOT run${suite_hint:-}；只有用户明确说这次不跑时，才用 skip --suite <名>${suite_hint:-} --user-words \"<用户原话>\"。" >&2
    printf '%s\n' "$suite_msg" >&2
    exit 2
    ;;
  1)
    echo "pr-with-cleanup: 全量测试记录之后范围内内容又变了（源码、测试或合入的同栈上游）。重新运行 $SUITE_ACK_SH --worktree $ROOT run${suite_hint:-}，再建 / 改 PR。" >&2
    printf '%s\n' "$suite_msg" >&2
    exit 2
    ;;
  *)
    printf '%s\n' "$suite_msg" >&2
    fail_open suite-ack-uncomputable "suite-ack.sh 无法计算（status ${suite_status}）"
    ;;
esac

# 验收项对应的检查被 skip 就停（workflow.md 第 8 步）。原来只靠文字，有个任务预写了「工具不可用则 skip」，
# 没实测就跳过了移动端验收仍建了 PR（2026-11-29；第 1 期复盘）。只看活动卡（Light 没有卡，不在此列）。
CARD_DIR=""
[ -s "$STATE/active-card" ] && CARD_DIR="$(head -n 1 "$STATE/active-card")"
if [ -n "$CARD_DIR" ] && [ -f "$CARD_DIR/requirement.md" ]; then
  skipped="$(devflow_card_skipped "$CARD_DIR/requirement.md")"
  if [ -n "$skipped" ]; then
    if [ -z "$ACCEPT_SKIP" ]; then
      echo "pr-with-cleanup: 活动卡里承接验收清单的场景结果是 skip，按 core/workflow.md 第 8 步停下，把缺口交给用户，不建 / 改 PR：" >&2
      printf '%s\n' "$skipped" >&2
      echo "环境或工具不可用时请用户准备，不要跳过。用户看过并明确接受这些缺口后，加 --accept-skip \"<用户原话>\" 再运行。卡：$CARD_DIR" >&2
      exit 2
    fi
    mkdir -p "$(dirname "$SHIP_GATE_AUDIT_LOG")" 2>/dev/null \
      && printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "accept-skip" "$ROOT" "用户原话：$ACCEPT_SKIP" "$(devflow_caller)" \
        >> "$SHIP_GATE_AUDIT_LOG" 2>/dev/null || true
    echo "pr-with-cleanup: 验收项有 skip，用户已接受（已记审计）。用户原话：$ACCEPT_SKIP"
  fi
fi

# 交付了却没有任务行（2026-12-01 第 1 期复盘：本期 7 张已交付的卡在度量里一行都没有）。
# 任务行在 handoff 写（workflow.md 第 8 步），本来就早于建 PR，所以这里只核对、不加步骤。
# 已轮转进 archive/ 的行也算（复盘后再改 PR 的情形）。读不了度量按 fail-open 放行并记审计。
if [ -n "$CARD_DIR" ] && [ -f "$CARD_DIR/requirement.md" ]; then
  card_id="$(devflow_card_id "$CARD_DIR/requirement.md")"
  if [ -n "$card_id" ]; then
    if [ -z "${DEVFLOW_ARTIFACT_ROOT:-}" ]; then
      fail_open metrics-root-unset "项目配置没有 DEVFLOW_ARTIFACT_ROOT，无法核对 ${card_id} 的任务行"
    else
      row_state="$(devflow_card_metrics_row "$DEVFLOW_ARTIFACT_ROOT/metrics" "$card_id")" || row_state="error"
      case "$row_state" in
        found) ;;
        missing)
          echo "pr-with-cleanup: 度量里还没有 ${card_id} 的任务行。按 core/metrics.md 在 handoff 时用 $DEVFLOW_HOME/scripts/metrics-append.py 写入任务行（task 用 ${card_id} 或 ${card_id}-<短名>），再建 / 改 PR。卡：$CARD_DIR" >&2
          exit 2
          ;;
        *) fail_open metrics-unreadable "读不了 $DEVFLOW_ARTIFACT_ROOT/metrics 下的度量，无法核对 ${card_id} 的任务行" ;;
      esac
    fi
  fi
fi

cleanup_after_pr() {
  # 调用方常把输出接到 | head / | tail。读端提前关掉后，下一次写 stdout 会收到 SIGPIPE，
  # 把 wrapper 和正在跑的清理一起杀掉，标记残留、服务没停（2026-11-20）。
  # 所以忽略 SIGPIPE，清理命令的输出先进日志再原样打印：打印失败不影响清理本身和标记的删除。
  trap '' PIPE
  local log="$STATE/post-pr-cleanup.log"
  : > "$log"
  echo ""
  local clean=1
  if [ -z "${DEVFLOW_POST_PR_CLEANUP:-}" ]; then
    echo "post-PR cleanup: 项目配置没有 DEVFLOW_POST_PR_CLEANUP，不用清理运行时资源。"
  elif [ -n "$KEEP_RUNTIME" ]; then
    # 一次性例外（2026-12-01 第 1 期复盘：11-19、11-27 两次用户要求保留，PR 后清理却会停掉）。
    mkdir -p "$(dirname "$SHIP_GATE_AUDIT_LOG")" 2>/dev/null \
      && printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "keep-runtime" "$ROOT" "用户原话：$KEEP_RUNTIME" "$(devflow_caller)" \
        >> "$SHIP_GATE_AUDIT_LOG" 2>/dev/null || true
    echo "post-PR cleanup: 按用户要求保留运行时资源，没有运行项目清理（已记审计）。用户原话：$KEEP_RUNTIME"
    echo "post-PR cleanup: 以后要停时运行：$DEVFLOW_POST_PR_CLEANUP $ROOT"
  else
    echo "post-PR cleanup: $DEVFLOW_POST_PR_CLEANUP $ROOT"
    # shellcheck disable=SC2086  # the profile value is a command line by design
    status=0
    $DEVFLOW_POST_PR_CLEANUP "$ROOT" >>"$log" 2>&1 || status=$?
    if [ "$status" -ne 0 ]; then
      cat "$log" 2>/dev/null
      clean=0
      echo "post-PR cleanup: failed with exit $status after PR $ACTION. PR operation already succeeded; rerun: $DEVFLOW_POST_PR_CLEANUP $ROOT" >&2
    else
      cat "$log" 2>/dev/null
    fi
  fi
  : > "$log"
  # After the project's cleanup, so a browser it stopped is no longer writing files.
  if ! "$DEVFLOW_HOME/scripts/task-cleanup.sh" --worktree "$ROOT" >>"$log" 2>&1; then
    clean=0
    cat "$log" 2>/dev/null
    echo "post-PR cleanup: task files not fully cleared after PR $ACTION. PR operation already succeeded; rerun: $DEVFLOW_HOME/scripts/task-cleanup.sh --worktree $ROOT" >&2
  else
    cat "$log" 2>/dev/null
  fi
  if [ "$clean" -eq 1 ]; then
    rm -f "$MARKER" ${PROJECT_MARKER:+"$PROJECT_MARKER"}
    echo "post-PR cleanup: done."
  fi
  return 0
}

cd "$ROOT"
printf 'PR %s started at %s\n' "$ACTION" "$(date '+%F %T')" > "$MARKER"
[ -n "$PROJECT_MARKER" ] && cp "$MARKER" "$PROJECT_MARKER"

run_gh() {
  if [ "$BODY_FROM_STDIN" -eq 1 ]; then
    printf '%s' "$BODY_STDIN" | env -u GH_REPO -u GH_HOST gh pr "$ACTION" --repo "$TARGET_REPO" "$@"
  else
    env -u GH_REPO -u GH_HOST gh pr "$ACTION" --repo "$TARGET_REPO" "$@"
  fi
}
if run_gh "$@"; then
  # For flow-start.sh: this card is delivered, a later session need not ask before moving on.
  if [ -s "$STATE/active-card" ]; then head -n 1 "$STATE/active-card" > "$STATE/active-card-delivered" 2>/dev/null || true; fi
  cleanup_after_pr
else
  status=$?
  echo "pr-with-cleanup: gh pr $ACTION failed; keeping cleanup marker for Stop hook visibility: $MARKER" >&2
  exit "$status"
fi
