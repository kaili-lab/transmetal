#!/bin/bash
# Copy the publishable part of this repository into a separate public directory.
#
#   export-public.sh DEST [--rev COMMIT]        (default HEAD)
#
# One way, and it never commits, pushes or deletes anything in DEST. To refresh an
# existing public repository, empty its work tree first (`git rm -rq .` there), run
# this, then review and commit in that repository.
#
# Why each step is the way it is:
#   - Content comes from a commit (`git archive`), not from the working tree, so
#     uncommitted, ignored and private/ files cannot get in, and neither can history.
#   - Only the paths in ALLOW are taken. A new top-level path is left out and named
#     in the output until someone adds it here on purpose.
#   - tests/run.sh runs on an unpacked copy of that archive, which includes the
#     denylist scan in tests/test-refs.sh. What reaches DEST is the same archive,
#     unpacked again: tests may leave files behind in the copy they ran in.
#   - No denylist on this machine, or a run that did not report scanning with it,
#     stops the export: "nothing found" must not mean "nothing checked".
#
# A clean run only proves that no word on the list is present. New project words have
# to be added to $DEVFLOW_CONFIG_DIR/publish-denylist by hand.
#
# Exit: 0 exported; 1 a check failed, DEST untouched; 2 usage or refused destination;
# 3 copying into DEST failed partway, DEST is incomplete.
set -u
ALLOW=(
  README.md README.zh-CN.md DESIGN.md DESIGN.zh-CN.md LICENSE VERSION .gitignore
  adapters core docs examples install profiles/example scripts tests
)
refuse() { echo "export-public: $1" >&2; exit 2; }
fail() { echo "export-public: $1" >&2; exit 1; }

DEST="" REV=HEAD
while [ $# -gt 0 ]; do
  case "$1" in
    --rev) [ $# -ge 2 ] || refuse "--rev 缺提交号"; REV="$2"; shift 2 ;;
    -*) refuse "不认识的参数 $1" ;;
    *) [ -z "$DEST" ] || refuse "只能给一个目标目录"; DEST="$1"; shift ;;
  esac
done
[ -n "$DEST" ] || refuse "用法：export-public.sh <目标目录> [--rev <提交>]"

# Inherited GIT_DIR and friends would point every git call below at another repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || fail "找不到源仓库"
[ "$(git -C "$SRC" rev-parse --show-toplevel 2>/dev/null)" = "$SRC" ] || fail "$SRC 不是 git 仓库的根目录，没有可导出的提交"
SHA="$(git -C "$SRC" rev-parse --verify --quiet "$REV^{commit}")" || refuse "找不到提交 $REV"

# Destination: a new or empty directory, or a repository whose work tree is empty.
[ ! -L "$DEST" ] || refuse "目标 $DEST 是软链接"
[ ! -e "$DEST" ] || [ -d "$DEST" ] || refuse "目标 $DEST 不是目录"
PARENT="$(cd "$(dirname "$DEST")" 2>/dev/null && pwd -P)" || refuse "目标的上级目录不存在：$(dirname "$DEST")"
if [ -d "$DEST" ]; then DEST="$(cd "$DEST" && pwd -P)" || refuse "进不去目标目录"
else DEST="${PARENT%/}/$(basename "$DEST")"; fi
check_dest() {
  local extra host
  case "$DEST/" in "$SRC"/*) refuse "目标在源仓库里面：$DEST" ;; esac
  case "$SRC/" in "${DEST%/}"/*) refuse "源仓库在目标里面：$DEST" ;; esac
  # A plain folder inside some repository would be committed into that repository, history and all.
  if [ ! -e "$DEST/.git" ] && host="$(git -C "$PARENT" rev-parse --show-toplevel 2>/dev/null)"; then
    refuse "目标在另一个 git 仓库 $host 里面；换个位置，或先在目标里 git init"
  fi
  [ -d "$DEST" ] || return 0
  extra="$(find "$DEST" -mindepth 1 -maxdepth 1 ! -name .git)" || refuse "读不了目标目录：$DEST"
  [ -z "$extra" ] || refuse "目标目录不是空的，本脚本不删也不覆盖：$(printf '%s\n' "$extra" | head -n 3 | tr '\n' ' ')"
  [ -e "$DEST/.git" ] || return 0
  [ -d "$DEST/.git" ] || refuse "目标的 .git 不是目录（可能是某个仓库的附属工作区）"
  local root
  for root in $(git -C "$SRC" rev-list --max-parents=0 "$SHA"); do
    ! git -C "$DEST" cat-file -e "$root" 2>/dev/null || refuse "目标仓库里有源仓库的历史，不能当公开仓库用"
  done
}
check_dest

DENY="${DEVFLOW_CONFIG_DIR:-$HOME/.config/dev-flow}/publish-denylist"
[ -s "$DENY" ] || fail "没有公开词表 ${DENY}（不存在或为空），不导出"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/devflow-export.XXXXXX")" || fail "建不了临时目录"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

present=() missing=()
for p in "${ALLOW[@]}"; do
  if git -C "$SRC" cat-file -e "$SHA:$p" 2>/dev/null; then present+=("$p"); else missing+=("$p"); fi
done
[ "${#present[@]}" -gt 0 ] || fail "白名单里的路径在 ${SHA} 里一个都没有"
mkdir "$TMP/check" || fail "建不了临时目录"
git -C "$SRC" archive --format=tar -o "$TMP/export.tar" "$SHA" -- "${present[@]}" || fail "git archive 失败"
tar -xf "$TMP/export.tar" -C "$TMP/check" || fail "解包失败"
links="$(find "$TMP/check" -type l)"
[ -z "$links" ] || fail "导出内容里有软链接，可能指向仓库外：$links"
nested="$(find "$TMP/check" -name private)"
[ -z "$nested" ] || fail "导出内容里有名为 private 的路径：$nested"
# Taken before the tests run: they may add files to this copy.
( cd "$TMP/check" && find . -type f | LC_ALL=C sort ) > "$TMP/files" || fail "列不出导出文件"

# Make the copy what readers will have, a repository with commits: flow-version.sh needs one.
( cd "$TMP/check" && git init -q && git add -A -f && git -c user.name=export -c user.email=export@localhost \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m export ) || fail "测试副本建不成仓库"

echo "export-public: 在导出副本上跑 tests/run.sh（提交 ${SHA:0:7}，$(grep -c . "$TMP/files") 个文件）"
# DEVFLOW_HOME from the caller's shell would make the copy test this repository instead of itself.
if ! env -u DEVFLOW_HOME bash "$TMP/check/tests/run.sh" > "$TMP/run.log" 2>&1; then
  grep -E 'not ok|FAILED|MISSING|NOT REGISTERED|Error' "$TMP/run.log" | head -n 40 >&2
  KEEP="$(mktemp "${TMPDIR:-/tmp}/devflow-export-log.XXXXXX")" && cp "$TMP/run.log" "$KEEP" && echo "export-public: 完整日志 $KEEP" >&2
  fail "检查或测试没通过，没有导出"
fi
# A suite may skip itself and still exit 0 (no node, for one); locally that is fine, here it is not a pass.
if grep -iE '^ *skip[ :]' "$TMP/run.log" >&2; then fail "有测试被跳过，补齐上面缺的工具再导出"; fi
grep -E '公开词表：[0-9]+ 个词，已扫 [0-9]+ 个文件' "$TMP/run.log" || fail "测试通过了，但没看到词表扫描的结果，不导出"

check_dest   # the tests take minutes; DEST may have changed meanwhile
mkdir -p "$DEST" && tar -xf "$TMP/export.tar" -C "$DEST" \
  || { echo "export-public: 写入 $DEST 中途失败，目标不完整" >&2; exit 3; }
( cd "$DEST" && find . -type f ! -path './.git/*' | LC_ALL=C sort ) | cmp -s - "$TMP/files" \
  || { echo "export-public: $DEST 的文件和测试过的不一致" >&2; exit 3; }

echo "export-public: 已导出到 $DEST"
[ "${#missing[@]}" -eq 0 ] || echo "  白名单里有、这个提交里没有：${missing[*]}"
skipped="$(git -C "$SRC" -c core.quotePath=false ls-tree -r --name-only "$SHA" | sed 's#^#./#' | LC_ALL=C sort | LC_ALL=C comm -23 - "$TMP/files")"
[ -z "$skipped" ] || { echo "  提交里有、不在白名单、没有导出："; printf '%s\n' "$skipped" | sed 's#^\./#    #'; }
[ -z "$(git -C "$SRC" status --porcelain 2>/dev/null)" ] || echo "  提醒：源仓库有未提交的改动，它们不在导出内容里"
echo "  公开仓库里提交前，先确认 git config user.email 是准备公开的地址"
