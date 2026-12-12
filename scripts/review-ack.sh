#!/bin/bash
# Review-freshness fingerprint for the dev-flow ship gate.
#
#   review-ack.sh [--worktree PATH] fingerprint
#   review-ack.sh [--worktree PATH] record [--paths FILE] [--unreviewed-delta REASON]
#   review-ack.sh [--worktree PATH] status
#
# ship-gate.sh denies push / PR writes when status != 0. A missing or
# uncomputable fingerprint is a hard failure, not a review bypass.
# status exit codes: 0 match and committed; 1 the diff changed since the review;
# 2 no ack, or the fingerprint cannot be computed; 3 the fingerprint matches but
# reviewed paths hold uncommitted content (stderr lists them).
#
# One slot per branch: $GIT_DIR/dev-flow/review-ack/<branch-key>. The old
# single-slot design assumed "one worktree, one task" and was overwritten twice
# when a hotfix branch interrupted a task (old flow, 2026-08-19 and
# 2026-08-29). "One task, one branch" is the rule that actually holds.
#
# --paths FILE scopes the fingerprint to the paths the reviewer actually saw
# (one worktree-relative path per line). Long-lived worktrees carry unrelated
# uncommitted changes; unscoped, any edit to one of those invalidates the ack.
# Every listed path must belong to the current change set; the list is stored
# next to the ack, and recording WITHOUT --paths clears it. Scoping does NOT
# make the gate stricter: it does not verify that what is pushed is a subset of
# what was reviewed.
#
# record compares the current change with the per-file snapshot review-dispatch.sh
# took when the latest successful code review of this branch was dispatched
# ($ACK.reviewed), and refuses when a file differs. --unreviewed-delta REASON
# records anyway and keeps the reason and the file names in the ack; it is for a
# delta core/review.md lets through without another review (comments and docs only).
set -u
set -o pipefail

# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

usage() {
  echo "usage: review-ack.sh [--worktree PATH] fingerprint|record [--paths FILE] [--unreviewed-delta REASON]|status" >&2
}

WORKTREE="${PWD:-.}"
if [ "${1:-}" = "--worktree" ]; then
  [ -n "${2:-}" ] || { usage; exit 1; }
  WORKTREE="$2"
  shift 2
fi

ROOT="$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
STATE="$(devflow_state "$WORKTREE")" || STATE=""
devflow_load_profile "$WORKTREE"
BASE_REF="$(devflow_base_ref "$WORKTREE")" || BASE_REF=""
export DEVFLOW_BASE_REF="$BASE_REF"
KEY="$(devflow_branch_key "$WORKTREE")"
ACK="${STATE:+$STATE/review-ack/$KEY}"
ACK_PATHS="${STATE:+$STATE/review-ack/$KEY.paths}"
SNAPSHOT="${STATE:+$STATE/review-ack/$KEY.reviewed}"
FINGERPRINT_PY="$(cd "$(dirname "$0")" && pwd -P)/review-fingerprint.py"

# fingerprint [SCOPE_FILE] — empty SCOPE_FILE means the whole worktree.
fingerprint() {
  [ -n "$ROOT" ] && [ -n "$BASE_REF" ] && [ -r "$FINGERPRINT_PY" ] || return 1
  if [ -n "${1:-}" ]; then
    "$DEVFLOW_PY" "$FINGERPRINT_PY" "$ROOT" "$1"
  else
    "$DEVFLOW_PY" "$FINGERPRINT_PY" "$ROOT"
  fi
}

# Partially staged content invalidates the ack. Scoped runs only judge the
# paths in scope.
index_matches_worktree() {
  local scope_file="${1:-}" path
  [ -n "$ROOT" ] || return 1
  while IFS= read -r -d '' path; do
    if [ -n "$scope_file" ] && ! grep -qxF -- "$path" "$scope_file"; then
      continue
    fi
    git -C "$ROOT" diff --quiet -- ":(literal)$path" || return 1
  done < <(git -C "$ROOT" diff --cached --name-only -z HEAD 2>/dev/null)
}

# Every scoped path must exist in the current change set. Membership is asked of
# git one path at a time: name listings quote non-ASCII paths, so a text match
# would reject them. `:(literal)` keeps glob characters literal.
scope_is_subset() {
  local scope_file="$1" base path ok=0
  base="$(git -C "$ROOT" merge-base "$BASE_REF" HEAD 2>/dev/null)" || return 1
  while IFS= read -r path; do
    [ -n "${path//[[:space:]]/}" ] || continue
    git -C "$ROOT" diff --quiet "$base" -- ":(literal)$path" 2>/dev/null || continue
    [ -n "$(git -C "$ROOT" ls-files --others --exclude-standard -- ":(literal)$path" 2>/dev/null)" ] && continue
    echo "review-ack: '$path' is not in the current change set" >&2
    ok=1
  done < "$scope_file"
  return "$ok"
}

# Reviewed paths whose working-tree content is not what HEAD holds, one per line.
# The fingerprint hashes the working tree, but a push sends commits: with a
# reviewed fix left uncommitted, the gate would pass the pre-fix commit
# (reproduced 2026-11-10). Unscoped, the reviewed set is the whole worktree.
uncommitted_reviewed_paths() {
  local scope_file="${1:-}" path
  if [ -z "$scope_file" ]; then
    git -C "$ROOT" -c core.quotePath=false diff --name-only HEAD 2>/dev/null
    git -C "$ROOT" -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null
    return 0
  fi
  while IFS= read -r path; do
    [ -n "${path//[[:space:]]/}" ] || continue
    if ! git -C "$ROOT" diff --quiet HEAD -- ":(literal)$path" 2>/dev/null \
       || [ -n "$(git -C "$ROOT" ls-files --others --exclude-standard -- ":(literal)$path" 2>/dev/null)" ]; then
      printf '%s\n' "$path"
    fi
  done < "$scope_file"
}

# The latest successful dispatch of a code review for this worktree, from the
# dispatch ledger: "<timestamp> <role> <model>", empty when there is none. Only
# code-reviewer and the profile's project review role count. Line 2 is the branch
# whose content snapshot that dispatch saved, empty when it saved none (a ledger
# row from before 2026-12-12, or the snapshot failed).
# Exit 1 when there is no readable ledger (nothing can be said either way).
last_code_review() {
  local ledger="${DEVFLOW_DISPATCH_LEDGER:-$DEVFLOW_STATE_DIR/reviewer-dispatches.jsonl}"
  [ -r "$ledger" ] || return 1
  "$DEVFLOW_PY" - "$ledger" "$ROOT" "${DEVFLOW_PROJECT_REVIEW_ROLE:-}" <<'PY' 2>/dev/null
import json, os, sys
ledger, root = sys.argv[1], os.path.realpath(sys.argv[2])
roles = ("code-reviewer", sys.argv[3] or "code-reviewer")
last = ""
for line in open(ledger, encoding="utf-8", errors="replace"):
    try: r = json.loads(line)
    except Exception: continue
    role = str(r.get("role", ""))
    if r.get("outcome") != "success" or role not in roles: continue
    if os.path.realpath(str(r.get("worktree", ""))) != root: continue
    last = "%s %s %s\n%s" % (r.get("timestamp", "?"), role, r.get("model", "?"), r.get("snapshot", ""))
print(last)
PY
}

case "${1:-}" in
  fingerprint)
    fingerprint
    ;;
  record)
    [ -n "$ACK" ] || { echo "review-ack: not in a git repo" >&2; exit 1; }
    SCOPE="" DELTA_REASON="" DELTA=""
    shift
    while [ $# -gt 0 ]; do
      case "$1" in
        --paths) [ -n "${2:-}" ] || { usage; exit 1; }; SCOPE="$2"; shift 2 ;;
        --unreviewed-delta)
          DELTA_REASON="$(printf '%s' "${2:-}" | tr '\n' ' ')"
          [ -n "${DELTA_REASON//[[:space:]]/}" ] || { echo "review-ack: --unreviewed-delta 要写明理由" >&2; exit 1; }
          shift 2 ;;
        *) echo "review-ack: unexpected argument '$1'" >&2; usage; exit 1 ;;
      esac
    done
    if [ -n "$SCOPE" ]; then
      [ -r "$SCOPE" ] || { echo "review-ack: cannot read paths file '$SCOPE'" >&2; exit 1; }
      scope_is_subset "$SCOPE" || { echo "review-ack: refusing to record a scope that is not part of the current change set" >&2; exit 1; }
    fi
    index_matches_worktree "$SCOPE" || { echo "review-ack: staged content differs from the working tree" >&2; exit 1; }
    FP="$(fingerprint "$SCOPE")" || { echo "review-ack: cannot compute fingerprint (base ref '${BASE_REF:-unresolved}')" >&2; exit 1; }
    # Line 1 is the fingerprint (all `status` reads); line 2 names the latest
    # successful code-review dispatch for this worktree. A missing ledger only warns (it is a side
    # log); a readable ledger with no successful code review for this worktree is
    # the "review never completed, recorded anyway" shape and is refused, unless
    # the user allowed it (DEVFLOW_ACK_ALLOW_UNREVIEWED=1).
    LEDGER_OK=1
    REVIEW="$(last_code_review)" || { LEDGER_OK=0; REVIEW=""; }
    SNAP_BRANCH="$(printf '%s\n' "$REVIEW" | sed -n 2p)"; REVIEW="$(printf '%s\n' "$REVIEW" | sed -n 1p)"
    if [ -z "$REVIEW" ] && [ "$LEDGER_OK" = 1 ] && [ "${DEVFLOW_ACK_ALLOW_UNREVIEWED:-}" != 1 ]; then
      echo "review-ack: 没有记指纹：派发台账里没有本工作区成功完成的代码审查。审查没跑完就按 core/review.md 的 Failure rule 报告，不要 push。用户明确同意不经审查出货时，加环境变量 DEVFLOW_ACK_ALLOW_UNREVIEWED=1 重跑。" >&2
      exit 1
    fi
    # Was this the content that was dispatched? Definite answers refuse; a missing or
    # unreadable snapshot only warns (design-principles §4), except when the latest
    # review did save one, for another branch: then this branch was not reviewed.
    if [ "${DEVFLOW_ACK_ALLOW_UNREVIEWED:-}" != 1 ]; then
      if [ -f "$SNAPSHOT" ]; then
        CHANGED_RC=0
        DELTA="$("$DEVFLOW_PY" "$FINGERPRINT_PY" --changed-since "$SNAPSHOT" "$ROOT" ${SCOPE:+"$SCOPE"})" || CHANGED_RC=$?
        # A Python crash also exits 1; a real "changed" always names a file.
        [ "$CHANGED_RC" != 1 ] || [ -n "$DELTA" ] || CHANGED_RC=2
        if [ "$CHANGED_RC" = 1 ] && [ -z "$DELTA_REASON" ]; then
          {
            echo "review-ack: 没有记指纹：这些文件在最近一次代码审查派发之后又改过："
            printf '%s\n' "$DELTA" | head -20 | sed 's/^/  /'
            echo "改了可执行代码：按 core/review.md 重派审查，通过后再 record。和本任务无关的文件：用 --paths 只列已审文件。只改了注释或文档：加 --unreviewed-delta \"<理由>\"。"
          } >&2
          exit 1
        elif [ "$CHANGED_RC" -gt 1 ]; then
          DELTA=""; echo "review-ack: 警告：核对不了审查快照 ${SNAPSHOT}，没有检查派发之后有没有改过。" >&2
        fi
      elif [ -n "$SNAP_BRANCH" ]; then
        echo "review-ack: 没有记指纹：最近一次代码审查审的是分支 ${SNAP_BRANCH}，当前分支 ${KEY} 没有审查记录。在当前分支重派审查，通过后再 record。" >&2
        exit 1
      elif [ -n "$REVIEW" ]; then
        echo "review-ack: 警告：最近一次代码审查没有审查快照（2026-12-12 之前派发的，或当时没取到），没有检查派发之后有没有改过。" >&2
      fi
    fi
    mkdir -p "$(dirname "$ACK")" || { echo "review-ack: cannot create $(dirname "$ACK")" >&2; exit 1; }
    {
      printf '%s\nreview: %s\n' "$FP" "${REVIEW:-none on ledger}"
      [ "${DEVFLOW_ACK_ALLOW_UNREVIEWED:-}" != 1 ] || echo "unreviewed: DEVFLOW_ACK_ALLOW_UNREVIEWED=1，没有核对审查记录和快照"
      if [ -n "$DELTA" ]; then
        printf 'unreviewed-delta: %s\n' "$DELTA_REASON"
        printf '%s\n' "$DELTA" | sed 's/^/unreviewed-path: /'
      fi
    } > "$ACK"
    [ -z "$DELTA" ] || echo "review-ack: 审查之后的这些改动未经复审（理由：${DELTA_REASON}）：$(printf '%s' "$DELTA" | tr '\n' ' ')。写进 handoff。" >&2
    if [ -z "$REVIEW" ]; then
      echo "review-ack: 警告：派发台账里没有本工作区成功完成的代码审查（台账缺失或已获准跳过）。指纹只证明「之后没改过」，不证明「审过」。" >&2
    else
      echo "review-ack: 本工作区最近一次成功的代码审查派发: $REVIEW" >&2
    fi
    if [ -n "$SCOPE" ]; then
      grep -v '^[[:space:]]*$' "$SCOPE" > "$ACK_PATHS"
      echo "review-ack: recorded $FP for branch $KEY (scoped to $(grep -c '' "$ACK_PATHS") path(s))"
    else
      rm -f "$ACK_PATHS"
      echo "review-ack: recorded $FP for branch $KEY"
    fi
    ;;
  status)
    [ -n "$ACK" ] || exit 2
    [ -f "$ACK" ] || exit 2
    SCOPE=""
    [ -f "$ACK_PATHS" ] && SCOPE="$ACK_PATHS"
    FP="$(fingerprint "$SCOPE")" || exit 2
    index_matches_worktree "$SCOPE" || exit 1
    [ "$(head -1 "$ACK" 2>/dev/null)" = "$FP" ] || exit 1
    LEFT="$(uncommitted_reviewed_paths "$SCOPE")"
    if [ -n "$LEFT" ]; then
      echo "review-ack: 已审路径上有未提交的内容，推出去的提交不是审过的那份：" >&2
      printf '%s\n' "$LEFT" | head -20 | sed 's/^/  /' >&2
      exit 3
    fi
    exit 0
    ;;
  *)
    usage
    exit 1
    ;;
esac
