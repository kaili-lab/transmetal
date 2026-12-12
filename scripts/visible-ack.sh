#!/bin/bash
# Visible-change reconciliation record for the dev-flow ship gate
# (core/verification.md「两种比较」; rationale workflow-rationale.md §V).
#
#   visible-ack.sh [--worktree PATH] start [--sha SHA] [--force]
#   visible-ack.sh [--worktree PATH] start-sha
#   visible-ack.sh [--worktree PATH] configured
#   visible-ack.sh [--worktree PATH] touches [--rev REV] [--base-ref REF]
#   visible-ack.sh [--worktree PATH] before FILE [--from-worktree DIR]
#   visible-ack.sh [--worktree PATH] record --result 零增删|已归属|diff-audited|skip --note TEXT [--after FILE] [--base-ref REF]
#   visible-ack.sh [--worktree PATH] surface [--tier Light|Standard|High-risk] [--prototype] [--base-ref REF]
#   visible-ack.sh [--worktree PATH] status [--rev REV] [--base-ref REF]
#
# --base-ref overrides the profile's base for the merge-base (a PR against a
# non-default base, e.g. a hotfix into a release branch).
#
# UI paths come from the project profile: DEVFLOW_UI_PATHS, whitespace-separated
# git pathspecs relative to the worktree root (exclusions as `:(exclude)...`).
# Empty means the project declared no UI paths: nothing applies.
#
# What is compared is what gets delivered, not the working tree (2026-11-26
# review): `status --rev REV` looks at the UI paths changed between
# merge-base(base, REV) and REV, and fingerprints them as "path -> blob" pairs.
# Both gates check HEAD; the PR wrapper also refuses when HEAD is not what was
# last pushed. It guards honest mistakes, not adversarial use. Untracked files are never
# part of a delivery, so an unrelated UI draft in a long-lived worktree neither
# triggers nor blocks anything. `record` fingerprints the tracked working-tree
# state the reconciliation was done on (staged new files count); when that state
# is later committed unchanged, the fingerprints match. The merge-base SHA is not
# part of the fingerprint, so merging a backend-only upstream does not invalidate
# a record; renames are split into delete + add so the source path counts.
#
# `before FILE` registers the before evidence and is accepted only while the UI
# paths are unchanged since the start commit, so "taken before the code changed"
# is checked by the script, not asserted (2026-11-26 pilot: the incident was that
# nobody compared). `record` with 零增删 / 已归属 needs that registration plus
# `--after FILE`; when both are ui-inventory captures (scripts/ui-inventory.js) it
# runs scripts/ui-inventory-diff.py, prints the list to attribute and stores it in
# the record. `skip` needs only the reason. The files are copied into the record
# slot; the gate still only checks that a record exists and matches.
#
# `surface` runs scripts/ui-diff-surface.py on the current UI diff: the new
# user-visible items, and the channel (exit 0 diff-audited, 1 runtime). Light UI
# changes that remove nothing structural take the diff-audited channel
# (2026-12-05, user): review-dispatch.sh appends the raw request and this list to
# the code review and, when that review returns, stores the list's hash in
# $SLOT.surface-reviewed. `record --result diff-audited` then needs: the raw
# request $GIT_DIR/dev-flow/light-raw-request.md, a matching review-ack, the
# channel still diff-audited, and the reviewed list equal to the current one. No
# before/after capture; the gate check is the same as for every other result.
#
# `start` records the commit the task began from plus the full `git status` at
# that moment. A missed before-capture may be re-taken only from that commit and
# only for paths that file shows clean (core/verification.md).
#
# status exit codes: 0 no UI paths configured, REV does not touch them, or the
# record matches; 1 UI paths differ from the record; 2 REV touches UI paths and
# there is no record; 4 cannot compute (bad base ref, missing REV, git failure).
set -u
set -o pipefail

# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"

usage() {
  echo "usage: visible-ack.sh [--worktree PATH] start [--sha SHA] [--force] | start-sha | touches [--rev REV] | before FILE [--from-worktree DIR] | surface [--tier T] [--prototype] [--base-ref REF] | record --result 零增删|已归属|diff-audited|skip --note TEXT [--after FILE] [--base-ref REF] | status [--rev REV] [--base-ref REF] | configured" >&2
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
SLOT="${STATE:+$STATE/visible-ack/$KEY}"
START="${SLOT:+$SLOT.start}"
START_STATUS="${SLOT:+$SLOT.start-status}"
EVID="${SLOT:+$SLOT.evidence}"
DIFF_PY="$(cd "$(dirname "$0")" && pwd -P)/ui-inventory-diff.py"
SURFACE_PY="$(cd "$(dirname "$0")" && pwd -P)/ui-diff-surface.py"
RAW_REQ="${STATE:+$STATE/light-raw-request.md}"
REVIEWED_SURFACE="${SLOT:+$SLOT.surface-reviewed}"
UI_PATHS="${DEVFLOW_UI_PATHS:-}"

# manifest MODE [REV] — prints "path<TAB>mode<TAB>blob" lines (sorted) for UI paths changed
# since merge-base(base, REV or HEAD). MODE=rev reads blobs from REV; MODE=worktree
# reads the tracked working-tree content. Exit 1 when it cannot be computed.
manifest() {
  [ -n "$ROOT" ] && [ -n "$BASE_REF" ] || return 1
  "$DEVFLOW_PY" - "$ROOT" "$BASE_REF" "$1" "${2:-HEAD}" "$UI_PATHS" <<'PY'
import os, subprocess, sys
root, base_ref, mode, rev, ui = sys.argv[1:6]
specs = ui.split()
def git(*a, inp=None):
    return subprocess.run(["git", "-C", root, *a], check=True, capture_output=True, input=inp).stdout
try:
    if mode == "rev":
        git("rev-parse", "--verify", rev + "^{commit}")
    # mode matters: a regular file and a symlink can share a blob
    base = git("merge-base", base_ref, rev if mode == "rev" else "HEAD").strip().decode()
    args = ["diff", "--name-only", "-z", "--no-renames", base]
    if mode == "rev":
        args.append(rev)
    raw = git(*args, "--", *specs)
except subprocess.CalledProcessError:
    sys.exit(1)
paths = sorted({p for p in raw.split(b"\0") if p})
out = []
for p in paths:
    name = os.fsdecode(p)
    try:
        if mode == "rev":
            ls = git("ls-tree", "-z", rev, "--", name).rstrip(b"\0")
            if ls and b" blob " in ls.split(b"\t", 1)[0]:
                meta = ls.split(b"\t", 1)[0].split(b" ")
                fmode, blob = meta[0].decode(), meta[2].decode()
            else:
                fmode, blob = "-", "missing"
        else:
            # The blob git would commit, so an unchanged commit of this state matches
            # the rev-mode manifest: filters apply to files; a symlink's blob is its target.
            # A path that is now a directory (file -> dir/file) counts as deleted here.
            full = os.path.join(root, name)
            if os.path.islink(full):
                fmode = "120000"
                blob = git("hash-object", "--stdin", inp=os.fsencode(os.readlink(full))).strip().decode()
            elif os.path.isfile(full):
                fmode = "100755" if os.stat(full).st_mode & 0o100 else "100644"
                blob = git("hash-object", "--", name).strip().decode()
            else:
                fmode, blob = "-", "missing"
    except (subprocess.CalledProcessError, OSError):
        sys.exit(1)
    out.append(name + "\t" + fmode + "\t" + blob)
sys.stdout.write("".join(line + "\n" for line in out))
PY
}

fp_of() { devflow_sha256 | awk '{print $1}'; }

# surface_out [extra args] — prints the scanner output; returns its exit code.
surface_out() {
  [ -n "$ROOT" ] && [ -n "$BASE_REF" ] && [ -n "$UI_PATHS" ] || return 2
  "$DEVFLOW_PY" "$SURFACE_PY" --root "$ROOT" --base-ref "$BASE_REF" --ui-paths "$UI_PATHS" "$@"
}

CMD="${1:-}"
[ -n "$CMD" ] && shift
REV="HEAD"
BASE_GIVEN=0
case "$CMD" in
  touches|status)
    while [ $# -gt 0 ]; do
      case "$1" in
        --rev) [ -n "${2:-}" ] || { usage; exit 64; }; REV="$2"; shift 2 ;;
        --base-ref) [ -n "${2:-}" ] || { usage; exit 64; }; BASE_REF="$2"; BASE_GIVEN=1; shift 2 ;;
        *) usage; exit 64 ;;
      esac
    done
    ;;
esac

case "$CMD" in
  start)
    [ -n "$SLOT" ] || { echo "visible-ack: not in a git repo" >&2; exit 4; }
    SHA="" FORCE=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --sha) [ -n "${2:-}" ] || { usage; exit 64; }; SHA="$2"; shift 2 ;;
        --force) FORCE=1; shift ;;
        *) usage; exit 64 ;;
      esac
    done
    SHA="$(git -C "$ROOT" rev-parse --verify "${SHA:-HEAD}^{commit}" 2>/dev/null)" || { echo "visible-ack: cannot resolve commit '${SHA:-HEAD}'" >&2; exit 4; }
    if [ -f "$START" ] && [ "$FORCE" -ne 1 ]; then
      echo "visible-ack: 开工提交已记录为 $(head -1 "$START")，不覆盖（确需改用 --force）"
      exit 0
    fi
    mkdir -p "$(dirname "$START")" || exit 4
    git -C "$ROOT" -c core.quotePath=false status --porcelain --untracked-files=all > "$START_STATUS.tmp" 2>/dev/null \
      && printf '%s\n' "$SHA" > "$START.tmp" \
      && mv -f "$START_STATUS.tmp" "$START_STATUS" && mv -f "$START.tmp" "$START" \
      || { rm -f "$START.tmp" "$START_STATUS.tmp"; echo "visible-ack: 写不进开工记录 $START" >&2; exit 4; }
    echo "visible-ack: 开工提交 ${SHA}（分支 ${KEY}）"
    n="$(grep -c . "$START_STATUS" || true)"
    if [ "${n:-0}" -gt 0 ]; then
      echo "visible-ack: 注意：开工时工作区有 ${n} 条未提交 / 未跟踪路径，完整清单在 ${START_STATUS}。清单里的路径漏取改前证据时，不能从开工提交补拍。" >&2
    fi
    ;;
  configured)
    [ -n "$UI_PATHS" ]
    ;;
  before)
    FILE="" FROM=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --from-worktree) [ -n "${2:-}" ] || { usage; exit 64; }; FROM="$2"; shift 2 ;;
        -*) usage; exit 64 ;;
        *) [ -z "$FILE" ] || { usage; exit 64; }; FILE="$1"; shift ;;
      esac
    done
    [ -n "$FILE" ] && [ -f "$FILE" ] && [ -s "$FILE" ] || { echo "visible-ack: before 需要一个存在且非空的证据文件" >&2; exit 64; }
    [ -n "$UI_PATHS" ] || { echo "visible-ack: 项目没有声明 UI 路径（DEVFLOW_UI_PATHS），无需登记"; exit 0; }
    [ -f "$START" ] || { echo "visible-ack: 还没有记录开工提交，先运行 start" >&2; exit 2; }
    SSHA="$(head -1 "$START")"
    # Paths that were already dirty or untracked when the task started (start-status).
    START_DIRTY="$(sed -E 's/^.{3}//; s/^.* -> //' "$START_STATUS" 2>/dev/null)"
    CHECK="$ROOT"
    if [ -n "$FROM" ]; then
      # A missed before-capture re-taken in a temporary worktree at the start commit
      # (verification.md「改前漏取的补救」) is registered back into this task here.
      CHECK="$(git -C "$FROM" rev-parse --show-toplevel 2>/dev/null)" || { echo "visible-ack: --from-worktree 不是 git 工作区：$FROM" >&2; exit 64; }
      [ "$(git -C "$CHECK" rev-parse --git-common-dir 2>/dev/null | (cd "$CHECK" && xargs realpath))" = "$(git -C "$ROOT" rev-parse --git-common-dir | (cd "$ROOT" && xargs realpath))" ] \
        || { echo "visible-ack: --from-worktree 与本任务不是同一个仓库" >&2; exit 64; }
      [ "$(git -C "$CHECK" rev-parse HEAD)" = "$SSHA" ] || { echo "visible-ack: 补拍工作区的 HEAD 不是开工提交 ${SSHA}" >&2; exit 1; }
      set -f
      # shellcheck disable=SC2086
      AT_START="$(git -C "$ROOT" -c core.quotePath=false ls-files -co --exclude-standard -- $UI_PATHS 2>/dev/null | grep -Fxf <(printf '%s\n' "$START_DIRTY") || true)"
      set +f
      if [ -n "${START_DIRTY//[[:space:]]/}" ] && [ -n "$AT_START" ]; then
        echo "visible-ack: 开工时下列 UI 路径已有未提交改动，开工提交代表不了当时的页面，不能补拍（按 verification.md 记 skip）：" >&2
        printf '%s\n' "$AT_START" | head -20 | sed 's/^/  /' >&2
        exit 1
      fi
    fi
    set -f
    # shellcheck disable=SC2086
    git -C "$CHECK" diff --quiet "$SSHA" -- $UI_PATHS 2>/dev/null; rc=$?
    # shellcheck disable=SC2086
    NEW_UI="$(git -C "$CHECK" -c core.quotePath=false ls-files --others --exclude-standard -- $UI_PATHS 2>/dev/null)"
    set +f
    [ -z "$FROM" ] && NEW_UI="$(printf '%s\n' "$NEW_UI" | grep -vFxf <(printf '%s\n' "$START_DIRTY" | grep . || echo '/nonexistent') | grep . || true)"
    if [ "$rc" -ne 0 ] || [ -n "$NEW_UI" ]; then
      echo "visible-ack: UI 路径相对开工提交 ${SSHA} 已经有改动（含开工后新建、尚未 git add 的 UI 文件），这份文件不能证明是改前拍的。按 verification.md「改前漏取的补救」从开工提交另起临时工作区补拍，然后在本任务工作区运行：visible-ack.sh before <文件> --from-worktree <临时工作区>。" >&2
      [ -n "$NEW_UI" ] && printf '%s\n' "$NEW_UI" | head -20 | sed 's/^/  新建：/' >&2
      exit 1
    fi
    # Product code outside the UI paths (an API that changes a button's default)
    # can change the page too; the script cannot tell which of those matter, so it
    # lists them for the person capturing to judge.
    OTHER="$(git -C "$CHECK" -c core.quotePath=false diff --name-only "$SSHA" 2>/dev/null | grep -vFxf <(printf '%s\n' "$START_DIRTY" | grep . || echo '/nonexistent') | grep . || true)"
    mkdir -p "$EVID" || exit 4
    ext="${FILE##*.}"; [ "$ext" = "$FILE" ] && ext="txt"
    cp "$FILE" "$EVID/before.$ext.tmp" && mv -f "$EVID/before.$ext.tmp" "$EVID/before.$ext" \
      && printf 'start: %s\nsha256: %s\nsource: %s\nfrom: %s\n' "$SSHA" "$(devflow_sha256 "$FILE" | awk '{print $1}')" "$FILE" "${FROM:-task worktree}" > "$EVID/before.meta" \
      || { echo "visible-ack: 写不进改前证据 $EVID" >&2; exit 4; }
    rm -f "$EVID"/before.*.tmp
    find "$EVID" -maxdepth 1 -name 'before.*' ! -name "before.$ext" ! -name before.meta -delete 2>/dev/null
    echo "visible-ack: 已登记改前证据（开工提交 ${SSHA}，UI 路径未改动${FROM:+，来自补拍工作区 ${FROM}}）"
    if [ -n "$OTHER" ]; then
      echo "visible-ack: 注意：开工后下列 UI 路径以外的文件已有改动。其中若有会改变这个页面的（例如接口改了按钮默认状态），这份改前证据不算数，按补拍流程重拍：" >&2
      printf '%s\n' "$OTHER" | head -20 | sed 's/^/  /' >&2
    fi
    ;;
  start-sha)
    [ -n "$START" ] && [ -f "$START" ] || { echo "visible-ack: 没有记录开工提交（开工时运行 start）" >&2; exit 2; }
    head -1 "$START"
    echo "开工时工作区状态（完整）：$START_STATUS" >&2
    ;;
  touches)
    [ -n "$UI_PATHS" ] || exit 1
    M="$(manifest rev "$REV")" || { echo "visible-ack: cannot list UI paths changed in $REV (base ref '${BASE_REF:-unresolved}')" >&2; exit 4; }
    [ -n "$M" ] || exit 1
    printf '%s\n' "$M" | cut -f1
    ;;
  surface)
    [ -n "$UI_PATHS" ] || { echo "visible-ack: 项目没有声明 UI 路径（DEVFLOW_UI_PATHS）" >&2; exit 64; }
    SARGS=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --tier) [ -n "${2:-}" ] || { usage; exit 64; }; SARGS+=(--tier "$2"); shift 2 ;;
        --prototype) SARGS+=(--prototype); shift ;;
        --base-ref) [ -n "${2:-}" ] || { usage; exit 64; }; BASE_REF="$2"; shift 2 ;;
        *) usage; exit 64 ;;
      esac
    done
    surface_out ${SARGS[@]+"${SARGS[@]}"}
    exit $?
    ;;
  record)
    [ -n "$SLOT" ] || { echo "visible-ack: not in a git repo" >&2; exit 4; }
    RESULT="" NOTE="" AFTER=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --result) [ $# -ge 2 ] || { usage; exit 64; }; RESULT="$2"; shift 2 ;;
        --note) [ $# -ge 2 ] || { usage; exit 64; }; NOTE="$2"; shift 2 ;;
        --after) [ -n "${2:-}" ] || { usage; exit 64; }; AFTER="$2"; shift 2 ;;
        --base-ref) [ -n "${2:-}" ] || { usage; exit 64; }; BASE_REF="$2"; shift 2 ;;
        *) usage; exit 64 ;;
      esac
    done
    case "$RESULT" in 零增删|已归属|diff-audited|skip) ;; *) echo "visible-ack: --result 只能是 零增删 / 已归属 / diff-audited / skip" >&2; exit 64 ;; esac
    [ -n "${NOTE//[[:space:]]/}" ] || { echo "visible-ack: --note 必填：证据路径，或 skip 的原因" >&2; exit 64; }
    [ -n "$UI_PATHS" ] || { echo "visible-ack: 项目没有声明 UI 路径（DEVFLOW_UI_PATHS），无需记录"; exit 0; }
    DIFF_OUT=""
    AUDIT_LINES=""
    if [ "$RESULT" = diff-audited ]; then
      [ -s "$RAW_REQ" ] || { echo "visible-ack: diff-audited 需要 Light 原始需求 ${RAW_REQ}（开工时 active-card.sh raw --start 记下），没有就走 before / record --after。" >&2; exit 2; }
      ack_rc=0; "$(cd "$(dirname "$0")" && pwd -P)/review-ack.sh" --worktree "$ROOT" status >/dev/null 2>&1 || ack_rc=$?
      case "$ack_rc" in
        0|3) ;;   # 3 = matches, reviewed paths not committed yet: normal before the commit
        *) echo "visible-ack: diff-audited 需要本次 diff 的代码审查已通过并 review-ack record（review-ack status ${ack_rc}）。" >&2; exit 2 ;;
      esac
      SURF="$(surface_out)"; src=$?
      case "$src" in
        0) ;;
        1) echo "visible-ack: 这次 UI 改动要走运行时对账，不能用 diff-audited：" >&2
           printf '%s\n' "$SURF" | sed -n '/^需要运行时对账/,$p' | sed 's/^/  /' >&2; exit 2 ;;
        *) echo "visible-ack: 扫描不了 UI diff（ui-diff-surface.py ${src}）" >&2; exit 4 ;;
      esac
      SURF_FP="$(printf '%s' "$SURF" | fp_of)"
      if [ ! -f "$REVIEWED_SURFACE" ] || [ "$(head -1 "$REVIEWED_SURFACE")" != "$SURF_FP" ]; then
        echo "visible-ack: 最近一次代码审查没有看过当前这份新增可见项清单（审查后 UI diff 变了，或派发时没附上）。按 core/review.md 重派代码审查（有原始需求文件时派发脚本自动附清单），通过后再 record。" >&2
        exit 2
      fi
      AUDIT_LINES="raw: $(devflow_sha256 "$RAW_REQ" | awk '{print $1}')
surface: $SURF_FP"
    elif [ "$RESULT" != skip ]; then
      BEFORE_FILE="$(find "$EVID" -maxdepth 1 -name 'before.*' ! -name before.meta 2>/dev/null | head -1)"
      if [ -z "$BEFORE_FILE" ] || [ ! -f "$EVID/before.meta" ]; then
        echo "visible-ack: 结果为「${RESULT}」需要先用 before 登记改前证据（改代码前拍）。确实拍不到就用 --result skip 并写明原因。" >&2
        exit 2
      fi
      if [ "$(sed -n 's/^start: //p' "$EVID/before.meta")" != "$( [ -f "$START" ] && head -1 "$START")" ]; then
        echo "visible-ack: 登记的改前证据属于另一次开工（start 被 --force 改过），重新登记。" >&2
        exit 2
      fi
      [ -n "$AFTER" ] && [ -f "$AFTER" ] && [ -s "$AFTER" ] || { echo "visible-ack: 结果为「${RESULT}」需要 --after <改后证据文件>" >&2; exit 64; }
      aext="${AFTER##*.}"; [ "$aext" = "$AFTER" ] && aext="txt"
      cp "$AFTER" "$EVID/after.$aext" || { echo "visible-ack: 写不进改后证据 $EVID" >&2; exit 4; }
      if [ "${BEFORE_FILE##*.}" = json ] && [ "$aext" = json ]; then
        DIFF_OUT="$("$DEVFLOW_PY" "$DIFF_PY" "$BEFORE_FILE" "$EVID/after.json")"; drc=$?
        [ "$drc" -le 1 ] || { echo "visible-ack: 证据文件不是 ui-inventory 格式，无法比对" >&2; exit 64; }
        if [ "$RESULT" = 零增删 ] && [ "$drc" -eq 1 ]; then
          echo "visible-ack: 结果写的是「零增删」，但比对出了差异，逐项归属后用「已归属」记录：" >&2
          printf '%s\n' "$DIFF_OUT" | sed 's/^/  /' >&2
          exit 1
        fi
      fi
    fi
    M="$(manifest worktree)" || { echo "visible-ack: cannot compute UI-path state (base ref '${BASE_REF:-unresolved}')" >&2; exit 4; }
    FP="$(printf '%s' "$M" | fp_of)" || exit 4
    set -f
    # shellcheck disable=SC2086
    UNTRACKED="$(git -C "$ROOT" -c core.quotePath=false ls-files --others --exclude-standard -- $UI_PATHS 2>/dev/null)"
    set +f
    mkdir -p "$(dirname "$SLOT")" || exit 4
    START_SHA="none"; [ -f "$START" ] && START_SHA="$(head -1 "$START")"
    { printf '%s\nresult: %s\nnote: %s\nstart: %s\nbase: %s\n' "$FP" "$RESULT" "$(printf '%s' "$NOTE" | tr '\n' ' ')" "$START_SHA" "$BASE_REF"; printf '%s\n' "$M" | sed 's/^/path: /'; [ -n "$DIFF_OUT" ] && printf '%s\n' "$DIFF_OUT" | sed 's/^/diff: /'; [ -n "$AUDIT_LINES" ] && printf '%s\n' "$AUDIT_LINES"; true; } > "$SLOT.tmp" \
      && mv -f "$SLOT.tmp" "$SLOT" \
      || { rm -f "$SLOT.tmp"; echo "visible-ack: 写不进对账记录 $SLOT" >&2; exit 4; }
    echo "visible-ack: recorded $RESULT for branch $KEY ($(printf '%s' "$M" | grep -c . || true) UI path(s))"
    if [ -n "$DIFF_OUT" ]; then
      echo "visible-ack: 改前 → 改后的可见差异（每项都要在需求原文 / 已裁决事项 / 改前事实里找到依据，写进验证结论）："
      printf '%s\n' "$DIFF_OUT" | sed 's/^/  /'
    fi
    if [ -n "$UNTRACKED" ]; then
      echo "visible-ack: 注意：下列 UI 路径上的文件未跟踪，不在这次记录里。属于本任务的，先 git add 再重新 record；不属于的可以不管，它们不会被交付：" >&2
      printf '%s\n' "$UNTRACKED" | sed 's/^/  /' >&2
    fi
    ;;
  status)
    [ -n "$UI_PATHS" ] || exit 0
    [ -n "$ROOT" ] || exit 4
    # Without an explicit --base-ref, compare against the base the record was made
    # on (a hotfix reconciled against a release branch is pushed with no --base).
    if [ "$BASE_GIVEN" -eq 0 ] && [ -n "$SLOT" ] && [ -f "$SLOT" ]; then
      rb="$(sed -n 's/^base: //p' "$SLOT" | head -1)"
      [ -n "$rb" ] && BASE_REF="$rb"
    fi
    M="$(manifest rev "$REV")" || exit 4
    [ -n "$M" ] || exit 0
    [ -n "$SLOT" ] && [ -f "$SLOT" ] || exit 2
    FP="$(printf '%s' "$M" | fp_of)" || exit 4
    if [ "$(head -1 "$SLOT")" != "$FP" ]; then
      echo "visible-ack: $REV 里 UI 路径的内容与对账记录不同（记录之后又改过，或记录时的改动没有原样提交）。" >&2
      exit 1
    fi
    exit 0
    ;;
  *)
    usage
    exit 64
    ;;
esac
