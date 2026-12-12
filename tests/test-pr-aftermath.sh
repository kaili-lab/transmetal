#!/bin/bash
# pr-aftermath.py: rework candidates after merge, with a fake gh and a temp repo. No network.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
S="$FLOW/scripts/pr-aftermath.py"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-aftermath.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
g() { git -C "$T/r" -c user.email=t@t -c user.name=t "$@"; }
at() { GIT_COMMITTER_DATE="$1" GIT_AUTHOR_DATE="$1" g commit -q -m "$2"; }

git init -q -b main "$T/r"
echo a > "$T/r/a.py"; echo b > "$T/r/b.py"; echo c > "$T/r/c.py"; g add .; at 2026-11-01T10:00:00Z init
echo a2 >> "$T/r/a.py"; echo b2 >> "$T/r/b.py"; g add .; at 2026-11-05T10:00:00Z "feat: the task PR"
MERGE="$(g rev-parse HEAD)"
echo a3 >> "$T/r/a.py"; echo b3 >> "$T/r/b.py"; g add .; at 2026-11-06T10:00:00Z "fix(backend): follow-up on the task"
g rev-parse HEAD > "$T/next-sha"
echo c2 >> "$T/r/c.py"; g add .; at 2026-11-07T10:00:00Z "fix: unrelated file"
echo a4 >> "$T/r/a.py"; g add .; at 2026-11-08T10:00:00Z "feat: next feature touching a.py"
echo a5 >> "$T/r/a.py"; g add .; at 2026-11-30T10:00:00Z "fix: outside the 14-day window"
g update-ref refs/remotes/origin/main HEAD

mkdir -p "$T/bin"
cat > "$T/bin/gh" <<EOF
#!/bin/sh
case "\$*" in
  *pulls/7/commits*) echo '[]' ;;
  *pulls/9/commits*) echo '[{"sha":"'"\$(cat "$T/next-sha")"'"}]' ;;
  *pulls/9*) echo '{"state":"closed","merged_at":"2026-11-06T12:00:00Z","merge_commit_sha":null,"base":{"ref":"main"}}' ;;
  *pulls/7/files*) echo '[{"filename":"a.py"}][{"filename":"b.py"}][]' ;;
  *pulls/7*) echo '{"state":"closed","merged_at":"2026-11-05T10:00:00Z","merge_commit_sha":"$MERGE","base":{"ref":"main"}}' ;;
  *pulls/8*) echo '{"state":"open","merged_at":null}' ;;
  *check-runs*) echo '{"check_runs":[{"name":"test","conclusion":"success"},{"name":"deploy","conclusion":"failure"}]}' ;;
  *) echo "unexpected: \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

printf '%s\n' '{"task":"X-1","date":"2026-11-05","tier":"light"}' \
  '{"stage":"ship","task":"X-1","pr":"https://github.com/o/r/pull/7"}' \
  '{"stage":"ship","task":"X-2","pr":"https://github.com/o/r/pull/8"}' > "$T/m.jsonl"
J="$(python3 -I "$S" --repo-dir "$T/r" --metrics "$T/m.jsonl" --json)"; check "退出码 0" $? 0
q() { printf '%s' "$J" | python3 -I -c "import json,sys; r=json.load(sys.stdin); print($1)"; }
check "只读 ship 行（两条）" "$(q 'len(r)')" 2
check "分页的文件列表拼回来，末页空数组不出错（2 个文件）" "$(q 'r[0]["files"]')" 2
check "窗口内同文件的提交 2 个（不含合并本身、别的文件、窗口外）" "$(q 'r[0]["later_commits_same_files"]')" 2
check "修复候选只有 1 个（feat 不算）" "$(q 'len(r[0]["rework_candidates"])')" 1
check "  候选重叠 2 个文件" "$(q 'r[0]["rework_candidates"][0]["overlap"]')" 2
check "合并提交 CI 失败并点名" "$(q 'r[0]["merge_commit_ci"]["summary"] + "/" + ",".join(r[0]["merge_commit_ci"]["failed"])')" "失败/deploy"
check "未合并的 PR 只报状态" "$(q 'r[1]["state"]')" "未合并"
OUT="$(python3 -I "$S" --repo-dir "$T/r" --pr https://github.com/o/r/pull/7)"
check "文本输出列出候选" "$(printf '%s' "$OUT" | grep -c 'follow-up on the task')" 1
check "不是 PR 链接时报错不崩" "$(python3 -I "$S" --repo-dir "$T/r" --pr https://example.com/x --json | grep -c '不是 GitHub PR 链接')" 1
# 同系列后一个任务（PR 9）的提交改到了 PR 7 的文件：度量里记过就排除，不算 PR 7 的返工
printf '%s\n' '{"stage":"ship","task":"X-1","pr":"https://github.com/o/r/pull/7"}' \
  '{"stage":"ship","task":"X-3","pr":"https://github.com/o/r/pull/9"}' > "$T/m2.jsonl"
J="$(python3 -I "$S" --repo-dir "$T/r" --metrics "$T/m2.jsonl" --json)"
check "属于度量里另一个任务的提交被排除" "$(q 'len(r[0]["rework_candidates"])')" 0
check "  并注明属于哪个任务" "$(q 'r[0]["excluded_other_recorded_tasks"][0]["task"]')" "X-3"
check "  被排除的修复提交保留标记供人确认" "$(q 'r[0]["excluded_other_recorded_tasks"][0]["rework_title"]')" "True"
OUT="$(python3 -I "$S" --repo-dir "$T/r" --metrics "$T/m2.jsonl")"
check "  文本输出单列「已排除但标题是修复」" "$(printf '%s' "$OUT" | grep -c 'follow-up on the task（记在 X-3）')" 1
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
