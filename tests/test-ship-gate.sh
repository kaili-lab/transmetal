#!/bin/bash
# ship-gate.sh + review-ack.sh + ship.sh decisive cases, in throwaway repos.
# No project paths: every repo is created under a temp dir and enabled with the
# same marker the installer writes.
set -u
HERE="$(cd "$(dirname "$0")" && pwd -P)"
FLOW="$(cd "$HERE/.." && pwd -P)"
GATE="$FLOW/scripts/hooks/ship-gate.sh"
ACKSH="$FLOW/scripts/review-ack.sh"
SHIPSH="$FLOW/scripts/ship.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-gate.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state"
export DEVFLOW_SHIP_GATE_AUDIT_LOG="$T/audit.log"
PASS=0; FAIL=0
ok()   { echo "  ok   $1"; PASS=$((PASS+1)); }
bad()  { echo "  not ok  $1"; FAIL=$((FAIL+1)); }
check() { [ "$2" = "$3" ] && ok "$1" || bad "$1 (got $2, want $3)"; }

g() { git -c user.email=t@t -c user.name=t "$@"; }
git init -q --bare -b main "$T/remote.git"
g init -q -b main "$T/a" && g -C "$T/a" commit -q --allow-empty -m init
g -C "$T/a" remote add origin "$T/remote.git" && g -C "$T/a" push -q origin main 2>/dev/null
g -C "$T/a" fetch -q origin && g -C "$T/a" remote set-head origin main >/dev/null
g -C "$T/a" checkout -q -b task-1
g clone -q "$T/remote.git" "$T/b" 2>/dev/null && g -C "$T/b" checkout -q -b other
enable() { mkdir -p "$(git -C "$1" rev-parse --absolute-git-dir)/dev-flow" && echo test > "$(git -C "$1" rev-parse --absolute-git-dir)/dev-flow/enabled"; }

# run <session-dir> <command> [call-cwd]  → prints rc
run() {
  local j
  j="$(/usr/bin/python3 -c 'import json,sys; ti={"command":sys.argv[1]}
if len(sys.argv)>2 and sys.argv[2]: ti["cwd"]=sys.argv[2]
print(json.dumps({"tool_input":ti}))' "$2" "${3:-}")"
  ( cd "$1" && printf '%s' "$j" | env -u CURSOR_VERSION -u OMPCODE CLAUDECODE=1 bash "$GATE" >/dev/null 2>&1; echo $? )
}
last() { tail -1 "$T/audit.log" 2>/dev/null | awk -F'\t' '{print $2}'; }

check "未启用的 worktree：push 不管" "$(run "$T/a" 'git push origin task-1')" 0
enable "$T/a"; enable "$T/b"
check "merge 放行（交由客户端发起审批申请）" "$(run "$T/a" 'gh pr merge 3')" 0
# 裸 gh api 读 PR 被拒时，提示直接给出 gh-get.sh 写法（2026-12-05）
runerr() { local j; j="$(/usr/bin/python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]}}))' "$2")"
  ( cd "$1" && printf '%s' "$j" | env -u CURSOR_VERSION -u OMPCODE CLAUDECODE=1 bash "$GATE" 2>&1 >/dev/null ); }
check "裸 gh api 读 pulls/N 被拒，提示 gh-get.sh 与原端点" 1 "$(runerr "$T/a" 'gh api repos/o/r/pulls/3 --jq .title' | grep -c 'scripts/gh-get.sh repos/o/r/pulls/3 ')"
check "gh pr create 被拒时不提 gh-get.sh" 0 "$(runerr "$T/a" 'gh pr create --title t' | grep -c 'gh-get.sh')"
check "gh api PUT .../pulls/N/merge 放行" "$(run "$T/a" 'gh api -X PUT repos/o/r/pulls/3/merge')" 0
check "GraphQL merge 放行" "$(run "$T/a" 'gh api graphql -f query=mutation{mergePullRequest}')" 0
check "GraphQL 建 PR 拒，且门禁不报 unbound variable" "$(run "$T/a" 'gh api graphql -f query=mutation{createPullRequest}')" 2; check "  审计 deny:raw-pr-write" "$(last)" deny:raw-pr-write
check "门禁 stderr 无 unbound variable" 0 "$(runerr "$T/a" 'git push origin task-1' | grep -c 'unbound variable')"
check "git worktree add 拒" "$(run "$T/a" 'git worktree add ../tmp-wt -b test origin/main')" 2; check "  审计 deny:worktree-add" "$(last)" deny:worktree-add
check "绝对路径 + -C 的 git worktree add 拒" "$(run "$T/a" '/usr/bin/git -C /tmp worktree add ../tmp-wt -b test')" 2
check "  拒绝提示给出临时工作区脚本，不写死 origin/master" "1 0" "$(runerr "$T/a" 'git worktree add --detach /tmp/x origin/main' | grep -c 'scripts/temp-worktree.sh add') $(runerr "$T/a" 'git worktree add --detach /tmp/x origin/main' | grep -c 'origin/master')"
check "temp-worktree.sh 放行" "$(run "$T/a" "$FLOW/scripts/temp-worktree.sh add origin/main")" 0
check "git worktree list 放行" "$(run "$T/a" 'git worktree list')" 0
check "git worktree remove 放行" "$(run "$T/a" 'git worktree remove ../tmp-wt')" 0
check "raw gh pr create 拒" "$(run "$T/a" 'gh pr create --title x')" 2; check "  审计 deny:raw-pr-write" "$(last)" deny:raw-pr-write
echo x > "$T/a/f.txt"
check "无指纹 push 拒" "$(run "$T/a" 'git push origin task-1')" 2; check "  审计 deny:ack-missing" "$(last)" deny:ack-missing
check "绝对路径 /usr/bin/git push 也被认出" "$(run "$T/a" '/usr/bin/git push origin task-1')" 2
check "cd 后 push 也被认出" "$(run "$T/a" 'cd . && git push origin task-1')" 2
REC="$( cd "$T/a" && bash "$ACKSH" record 2>&1 )" && ok "review-ack record" || bad "review-ack record"
check "  台账里没有成功的代码审查时 record 给出警告" "$(printf '%s' "$REC" | grep -c '台账里没有本工作区成功完成的代码审查')" 1
check "指纹匹配但审过的内容没提交：push 拒" "$(run "$T/a" 'git push origin task-1')" 2; check "  审计 deny:ack-uncommitted" "$(last)" deny:ack-uncommitted
g -C "$T/a" add f.txt && g -C "$T/a" commit -q -m task
check "提交后指纹匹配 push 放行" "$(run "$T/a" 'git push origin task-1')" 0; check "  审计 allow:ack" "$(last)" allow:ack
# The reviewed fix stays in the working tree while HEAD holds the pre-fix commit (2026-11-10).
echo fixed > "$T/a/f.txt"; ( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 )
check "提前 commit、审后的修复没提交：push 拒" "$(run "$T/a" 'git push origin task-1')" 2; check "  审计 deny:ack-uncommitted" "$(last)" deny:ack-uncommitted
g -C "$T/a" commit -q -am fix
check "  修复提交后放行" "$(run "$T/a" 'git push origin task-1')" 0
echo y >> "$T/a/f.txt"
check "审后改文件 push 拒" "$(run "$T/a" 'git push origin task-1')" 2; check "  审计 deny:ack-mismatch" "$(last)" deny:ack-mismatch
( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 ); g -C "$T/a" commit -q -am more
# Scoped ack: an unrelated dirty file neither invalidates it nor counts as uncommitted.
echo junk > "$T/a/unrelated.txt"; printf 'f.txt\n' > "$T/scope"
check "未限定范围时，无关的未跟踪文件算没提交：拒" "$( ( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 ); run "$T/a" 'git push origin task-1')" 2
( cd "$T/a" && bash "$ACKSH" record --paths "$T/scope" >/dev/null 2>&1 )
check "--paths 限定后，无关文件不挡 push" "$(run "$T/a" 'git push origin task-1')" 0
rm -f "$T/a/unrelated.txt"; ( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 )
# Paths git would quote (non-ASCII, spaces) and a deletion left uncommitted.
mkdir -p "$T/a/文档 目录"; echo a > "$T/a/文档 目录/说明 一.md"; printf '文档 目录/说明 一.md\n' > "$T/scope-cn"
( cd "$T/a" && bash "$ACKSH" record --paths "$T/scope-cn" >/dev/null 2>&1 )
check "中文带空格的路径没提交：拒" "$(run "$T/a" 'git push origin task-1')" 2; check "  审计 deny:ack-uncommitted" "$(last)" deny:ack-uncommitted
check "  status 原样列出该路径" "$( cd "$T/a" && bash "$ACKSH" status 2>&1 | grep -c '文档 目录/说明 一.md' )" 1
g -C "$T/a" add "文档 目录" && g -C "$T/a" commit -q -m cn
check "  提交后放行" "$(run "$T/a" 'git push origin task-1')" 0
rm -f "$T/a/文档 目录/说明 一.md"; ( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 )
check "删除了但没提交：拒" "$(run "$T/a" 'git push origin task-1')" 2; check "  审计 deny:ack-uncommitted" "$(last)" deny:ack-uncommitted
g -C "$T/a" commit -q -am rm-cn
check "  删除提交后放行" "$(run "$T/a" 'git push origin task-1')" 0
# record names the review it rests on when the ledger has one for this worktree.
mkdir -p "$T/state"
row() { printf '{"kind":"outcome","timestamp":"2026-01-0%sT00:00:00Z","role":"%s","model":"m/%s","outcome":"%s","worktree":"%s"}\n' "$1" "$2" "$2" "$3" "$4"; }
{ row 1 card-reviewer success "$T/a"; row 2 solution-reviewer success "$T/a"; row 3 panel-a success "$T/a"; row 4 code-reviewer exhausted "$T/a"; row 5 code-reviewer success "$T/b"; } > "$T/state/reviewer-dispatches.jsonl"
( cd "$T/a" && bash "$ACKSH" record >/dev/null 2>&1 ); RC=$?
check "台账可读但本工作区没有成功的代码审查（卡审、方案审、面板、失败的、别的工作区都不算）：拒绝记指纹" "$RC" 1
( cd "$T/a" && DEVFLOW_ACK_ALLOW_UNREVIEWED=1 bash "$ACKSH" record >/dev/null 2>&1 ); RC=$?
check "  用户同意跳过审查时可以放行" "$RC" 0
row 6 code-reviewer success "$T/a" >> "$T/state/reviewer-dispatches.jsonl"
REC="$( cd "$T/a" && bash "$ACKSH" record 2>&1 )"
check "台账里有成功的代码审查时 record 写出是哪一次" "$(printf '%s' "$REC" | grep -c '最近一次成功的代码审查派发.*code-reviewer m/code-reviewer')" 1
check "  指纹文件第二行记下依据" "$(sed -n 2p "$(git -C "$T/a" rev-parse --absolute-git-dir)/dev-flow/review-ack/task-1" | grep -c 'code-reviewer')" 1
rm -f "$T/state/reviewer-dispatches.jsonl"

# 指纹绑定审查派发时的内容（2026-12-12）。派发走真实的 review-dispatch.sh + 假 omp，证明整条链路：
# 派发时取快照 → 审查成功后按分支落盘 → record 逐个文件核对。
echo "=== 审查快照：派发之后改过的内容不能直接记指纹 ==="
R="$T/snap"; g init -q -b main "$R"
echo 1 > "$R/f.txt"; echo keep > "$R/other.txt"; echo one > "$R/中文 名.txt"; g -C "$R" add -A; g -C "$R" commit -q -m init
g -C "$R" checkout -q -b task-s; echo 2 > "$R/f.txt"; echo new > "$R/new.txt"; echo two > "$R/中文 名.txt"
enable "$R"; echo snap > "$(git -C "$R" rev-parse --absolute-git-dir)/dev-flow/enabled"
mkdir -p "$DEVFLOW_CONFIG_DIR/profiles/snap"; echo 'DEVFLOW_BASE_REF=main' > "$DEVFLOW_CONFIG_DIR/profiles/snap/profile.env"
mkdir -p "$T/snapbin"; SL="$T/snap-ledger.jsonl"
omp_stub() { printf '#!/bin/sh\n%s\n' "$1" > "$T/snapbin/omp"; chmod +x "$T/snapbin/omp"; }
sdispatch() { # $1=角色（默认 code-reviewer）
  echo diff > "$T/snap-prompt.md"
  PATH="$T/snapbin:$PATH" DEVFLOW_DISPATCH_LEDGER="$SL" DEVFLOW_DISPATCH_DIAG_LOG="$T/snap-diag.log" DEVFLOW_REVIEW_ROUND_CAP=99 \
    bash "$FLOW/scripts/review-dispatch.sh" --role "${1:-code-reviewer}" --worktree "$R" --task-key snap --prompt-file "$T/snap-prompt.md" --chain omp:fake/m >/dev/null 2>&1; }
srec() { ( cd "$R" && DEVFLOW_DISPATCH_LEDGER="$SL" bash "$ACKSH" record "$@" >"$T/snap-out" 2>&1 ); echo $?; }
said() { grep -c -- "$1" "$T/snap-out"; }
SACK="$(git -C "$R" rev-parse --absolute-git-dir)/dev-flow/review-ack"
omp_stub 'echo REVIEWED'
sdispatch cross-model-review
check "思路审核（cross-model-review）不算代码审查：拒" "$(srec)" 1
sdispatch; check "派发后没改过：记上" "$(srec)" 0
g -C "$R" add -A; g -C "$R" commit -q -m c1; check "  只是提交了同样的内容：仍记上" "$(srec)" 0
echo 3 > "$R/f.txt"; echo 3 > "$R/中文 名.txt"; echo late > "$R/late.txt"; rm "$R/new.txt"
check "派发后又改：拒" "$(srec)" 1
check "  点名改过、新增、删掉的文件（中文名原样）" "$(said '^  f.txt$')$(said '^  late.txt$')$(said '^  new.txt$')$(said '^  中文 名.txt$')" 1111
check "  没改的文件不列" "$(said 'other.txt')" 0
check "  拒绝时不改旧指纹" "$( cd "$R" && bash "$ACKSH" status >/dev/null 2>&1; echo $? )" 1
check "只改注释的出口：不写理由，拒" "$(srec --unreviewed-delta '  ')" 1
check "  写明理由：记上" "$(srec --unreviewed-delta '只改了注释')" 0
check "  理由和文件名留在指纹记录里" "$(grep -c '^unreviewed-delta: 只改了注释' "$SACK/task-s") $(grep -c '^unreviewed-path: f.txt$' "$SACK/task-s")" "1 1"
sdispatch; check "重派后记上，不再需要理由" "$(srec)" 0
check "  记录里不留旧理由" "$(grep -c '^unreviewed-' "$SACK/task-s")" 0
omp_stub "echo 9 > '$R/f.txt'; echo REVIEWED"
sdispatch; check "审查进行中被改：拒（快照取自派发开始）" "$(srec)" 1
omp_stub 'echo boom >&2; exit 1'
sdispatch; check "重派失败：不更新快照，仍拒" "$(srec)" 1
omp_stub 'echo REVIEWED'; sdispatch
echo noise > "$R/other.txt"; printf 'f.txt\n中文 名.txt\n' > "$T/snap-scope"
check "审后动了无关文件：不带 --paths 拒" "$(srec)" 1
check "  --paths 只列已审文件：记上" "$(srec --paths "$T/snap-scope")" 0
check "  --paths 与理由可以同时给" "$(srec --paths "$T/snap-scope" --unreviewed-delta 'x')" 0
g -C "$R" checkout -q -- other.txt; g -C "$R" add -A; g -C "$R" commit -q -m c2
# 换基：上游动了别的文件，本任务每个文件的前后内容都没变，不必重审；上游动了同一个文件就要。
g -C "$R" checkout -q main; echo up > "$R/other.txt"; g -C "$R" commit -q -am up1; g -C "$R" checkout -q task-s; g -C "$R" rebase -q main
check "干净换基（上游只动了别的文件）：记上" "$(srec)" 0
g -C "$R" checkout -q main; echo up > "$R/f.txt"; g -C "$R" commit -q -am up2; g -C "$R" checkout -q task-s; g -C "$R" merge -q -s ours main
check "上游动了同一个文件、合并后内容没变：实际 diff 变了，拒" "$(srec)" 1
# 改名：没提交时是「一删一增」，提交后 git 默认认成改名、只列新路径。两种状态必须算同一份改动。
seq 1 30 > "$R/mv-a.txt"; g -C "$R" add mv-a.txt; g -C "$R" commit -q -m mv0; g -C "$R" branch -f main; mv "$R/mv-a.txt" "$R/mv-b.txt"
sdispatch; srec >/dev/null; g -C "$R" add -A; g -C "$R" commit -q -m mv1
check "改名后只是提交：指纹仍一致" "$( cd "$R" && bash "$ACKSH" status >/dev/null 2>&1; echo $? )" 0
check "  再 record 也记上" "$(srec)" 0
echo 'DEVFLOW_PROJECT_REVIEW_ROLE=team-reviewer' >> "$DEVFLOW_CONFIG_DIR/profiles/snap/profile.env"
echo 7 > "$R/f.txt"; sdispatch team-reviewer; check "项目审查角色的派发同样绑定：没改过记上，改过拒" "$(srec)$(echo 8 > "$R/f.txt"; srec)" 01
echo 'DEVFLOW_BASE_REF=main' > "$DEVFLOW_CONFIG_DIR/profiles/snap/profile.env"
g -C "$R" add -A; g -C "$R" commit -q -m c3; sdispatch; g -C "$R" checkout -q -b hotfix; echo h > "$R/h.txt"; g -C "$R" add -A; g -C "$R" commit -q -m h; sdispatch; g -C "$R" checkout -q task-s
check "热修插队：审 A、审 B、切回 A，A 没改过仍记上" "$(srec)" 0
g -C "$R" checkout -q -b task-s2
check "别的分支的审查不算本分支的：拒" "$(srec)" 1
check "  用户同意不审时可放行" "$( export DEVFLOW_ACK_ALLOW_UNREVIEWED=1; srec )" 0
check "  指纹记录里写明是获准跳过" "$(grep -c '^unreviewed: ' "$SACK/task-s2")" 1
sed -i '' 's/, "snapshot": "[^"]*"//' "$SL"
check "升级前留下的台账（没有快照字段）：照旧记上，只提示" "$(srec) $(said '没有审查快照')" "0 1"
SP="$DEVFLOW_CONFIG_DIR/profiles/snap/profile.env"; echo 'DEVFLOW_BASE_REF=no-such-ref' > "$SP"
g -C "$R" checkout -q task-s; sdispatch; echo 'DEVFLOW_BASE_REF=main' > "$SP"
check "派发时取不到快照：审查照常完成，旧快照删掉，record 只提示" "$([ -e "$SACK/task-s.reviewed" ] && echo 1 || echo 0) $(srec) $(said '没有审查快照')" "0 0 1"
echo broken > "$SACK/task-s.reviewed"
check "快照文件坏了：放行并提示（fail-open）" "$(srec) $(said '核对不了审查快照')" "0 1"
echo '{"f.txt": 1' > "$SACK/task-s.reviewed"; mkdir -p "$T/crashpy"
printf '#!/bin/sh\ncase "$*" in *--changed-since*) exit 1 ;; esac\nexec /usr/bin/python3 "$@"\n' > "$T/crashpy/py"; chmod +x "$T/crashpy/py"
check "  比对脚本崩溃（退出码也是 1，但没有文件名）：同样放行并提示" "$(export DEVFLOW_PY="$T/crashpy/py"; srec) $(said '核对不了审查快照')" "0 1"

# review-diff.sh: the reviewer's diff covers what the fingerprint covers, new files included.
DIFFSH="$FLOW/scripts/review-diff.sh"
echo new > "$T/a/brand-new.txt"; echo z >> "$T/a/f.txt"
D="$( cd "$T/a" && bash "$DIFFSH" )"
check "review-diff 含已跟踪文件的改动" "$(printf '%s' "$D" | grep -c '^+++ b/f.txt')" 1
check "review-diff 含未跟踪的新文件（git diff 不含）" "$(printf '%s' "$D" | grep -c '^+++ b/brand-new.txt')$(g -C "$T/a" diff origin/main | grep -c 'brand-new.txt')" 10
check "review-diff --paths 只出清单里的路径" "$( cd "$T/a" && bash "$DIFFSH" --paths "$T/scope" | grep -c '^+++ b/' )" 1
printf 'no-such-file.txt\n' > "$T/scope-bad"
check "review-diff --paths 一条都没命中时警告" "$( cd "$T/a" && bash "$DIFFSH" --paths "$T/scope-bad" 2>&1 >/dev/null | grep -c '一条改动都没有' )" 1
check "review-diff --stat 列出新文件" "$( cd "$T/a" && bash "$DIFFSH" --stat | grep -c 'brand-new.txt | new file' )" 1
check "review-diff 不留下暂存改动" "$(g -C "$T/a" diff --cached --name-only | wc -l | tr -d ' ')" 0
rm -f "$T/a/brand-new.txt"; g -C "$T/a" checkout -q f.txt

# mcp-gate.sh: code-hosting MCP tools that write PRs or merge go around ship-gate.sh.
MCP="$FLOW/scripts/hooks/mcp-gate.sh"
mcp() { ( cd "$1" && printf '{"tool_name":"%s","cwd":"%s"}' "$2" "$1" | bash "$MCP" >/dev/null 2>&1; echo $? ); }
check "MCP merge_pull_request 拒" "$(mcp "$T/a" mcp__github__merge_pull_request)" 2; check "  审计 deny:mcp-merge" "$(last)" deny:mcp-merge
check "MCP create_pull_request 拒" "$(mcp "$T/a" mcp__github__create_pull_request)" 2; check "  审计 deny:mcp-pr-write" "$(last)" deny:mcp-pr-write
check "MCP push_files 拒" "$(mcp "$T/a" mcp__plugin_x_github__push_files)" 2
check "MCP create_pull_request_with_copilot 拒" "$(mcp "$T/a" mcp__github__create_pull_request_with_copilot)" 2; check "  审计 deny:mcp-pr-write" "$(last)" deny:mcp-pr-write
check "MCP GitLab save_merge_request 拒" "$(mcp "$T/a" mcp__gitlab__save_merge_request)" 2; check "  审计 deny:mcp-pr-write" "$(last)" deny:mcp-pr-write
check "MCP GitLab add_commit 拒" "$(mcp "$T/a" mcp__gitlab__add_commit)" 2; check "  审计 deny:mcp-pr-write" "$(last)" deny:mcp-pr-write
check "MCP 读 PR 放行" "$(mcp "$T/a" mcp__github__get_pull_request)" 0
check "MCP PR review 放行" "$(mcp "$T/a" mcp__github__create_pull_request_review)" 0
check "无关的 MCP 工具放行" "$(mcp "$T/a" mcp__playwright__browser_click)" 0
check "未启用的目录不管" "$(mcp "$T" mcp__github__merge_pull_request)" 0
( set -u; DEVFLOW_STATE_DIR="$T/state"; . "$FLOW/scripts/lib/devflow.sh"; AUDIT_LOG="$T/audit.log"; DIR="$T/a"; NAME=mcp__x__y; eval "$(sed -n '/^deny() {/,/^}/p' "$MCP")"; deny "msg" ) 2>/dev/null
check "MCP 门禁单参数 deny 仍以 exit 2 拒绝" "$?" 2
check "MCP 门禁遇到坏 JSON 放行" "$( (cd "$T/a" && printf 'not json' | bash "$MCP" >/dev/null 2>&1; echo $?) )" 0
g -C "$T/a" checkout -q -b task-2
check "指纹按分支存：换分支后无指纹" "$(run "$T/a" 'git push origin task-2')" 2
g -C "$T/a" checkout -q task-1
check "切回原分支指纹仍在" "$(run "$T/a" 'git push origin task-1')" 0
( cd "$T/a" && bash "$SHIPSH" block >/dev/null )
check "封锁中 push 拒" "$(run "$T/a" 'git push origin task-1')" 2; check "  审计 deny:blocked" "$(last)" deny:blocked
( cd "$T/a" && bash "$SHIPSH" unblock >/dev/null )
check "git -C 跨 worktree push 拒" "$(run "$T/a" "git -C $T/b push origin other")" 2; check "  审计 deny:cross-worktree" "$(last)" deny:cross-worktree
check "工具的 cwd 参数指向另一个 worktree：按跨 worktree 拒" "$(run "$T/a" 'git push origin other' "$T/b")" 2
check "  审计 deny:cross-worktree" "$(last)" deny:cross-worktree
check "会话不在启用目录、cwd 参数指向启用目录：仍然把关" "$(run "$T" 'git push origin other' "$T/b")" 2
g -C "$T/a" tag v-test origin/main
check "纯 tag push 放行" "$(run "$T/a" 'git push origin v-test')" 0; check "  审计 allow:tag" "$(last)" allow:tag
check "复合命令不算纯 tag，落回指纹门（门禁看的是当前分支的指纹，不是被推分支的；已知限制）" "$(run "$T/a" 'git push origin v-test && git push origin task-2')" 0
check "git stash push 不算 push，记 unmatched" "$(run "$T/a" 'git stash push -m x')" 0
check "  审计 unmatched-ship-word" "$(last)" unmatched-ship-word
check "坏 JSON 放行" "$( (cd "$T/a" && printf 'not json' | bash "$GATE" >/dev/null 2>&1; echo $?) )" 0
( set -u; . "$FLOW/scripts/lib/devflow.sh"; eval "$(sed -n '/^deny() {/,/^}/p' "$GATE")"; audit() { printf '%s' "$1" > "$T/unk"; }; deny "msg" ) 2>/dev/null; RC=$?
[ "$RC" = 2 ] && [ "$(cat "$T/unk" 2>/dev/null)" = "deny:unknown" ] && ok "单参数 deny 仍以 exit 2 拒绝，记 deny:unknown" || bad "单参数 deny（rc=${RC}）"
NF="$(tail -1 "$T/audit.log" | awk -F'\t' '{print NF ":" $5}')"
check "审计行五列，第五列调用方" "$NF" "5:claude"
( cd "$T/a" && printf '{"tool_input":{"command":"gh pr merge 9"}}' | DEVFLOW_CALLER=omp CLAUDECODE=1 bash "$GATE" >/dev/null 2>&1 )
check "接入层显式声明的调用方优先于继承来的变量" "$(tail -1 "$T/audit.log" | awk -F'\t' '{print $5}')" omp

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
