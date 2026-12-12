#!/bin/bash
# pr-with-cleanup.sh: the only PR-write path. Refusals and the success path, with a fake gh.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
PR="$FLOW/scripts/pr-with-cleanup.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-pr.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
mkdir -p "$T/bin"; printf '#!/bin/sh\necho "gh $*" >> "%s/gh.log"\ncase " $* " in *" --body-file - "*) cat > "%s/gh.stdin" ;; esac\nexit 0\n' "$T" "$T" > "$T/bin/gh"; chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"
git init -q --bare -b main "$T/remote.git"
g init -q -b main "$T/a" && g -C "$T/a" commit -q --allow-empty -m init
g -C "$T/a" remote add origin "$T/remote.git" && g -C "$T/a" push -q origin main 2>/dev/null && g -C "$T/a" fetch -q && g -C "$T/a" remote set-head origin main >/dev/null
g -C "$T/a" remote set-url origin "https://github.com/owner/repo.git"
g -C "$T/a" checkout -q -b task-1; echo x > "$T/a/f.txt"
run() { ( cd "$1" && shift && bash "$PR" "$@" >/dev/null 2>&1; echo $? ); }

check "未启用的工作区拒绝" "$(run "$T/a" --worktree "$T/a" create --title t --body x)" 2
mkdir -p "$(git -C "$T/a" rev-parse --absolute-git-dir)/dev-flow" "$DEVFLOW_CONFIG_DIR/profiles/p"
echo p > "$(git -C "$T/a" rev-parse --absolute-git-dir)/dev-flow/enabled"
printf 'DEVFLOW_BASE_REF=origin/main\nDEVFLOW_POST_PR_MARKER=proj-marker\nDEVFLOW_POST_PR_CLEANUP=%s/cleanup.sh\n' "$T" > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
printf '#!/bin/sh\necho "cleanup $1" >> "%s/cleanup.log"\n' "$T" > "$T/cleanup.sh"; chmod +x "$T/cleanup.sh"
check "--repo 覆盖被拒" "$(run "$T/a" --worktree "$T/a" create --repo x/y --title t)" 2
check "--head 不是当前分支被拒" "$(run "$T/a" --worktree "$T/a" create --head other --title t)" 2
check "从别的目录调用被拒" "$(run "$T" --worktree "$T/a" create --title t)" 2
check "没有审查指纹被拒" "$(run "$T/a" --worktree "$T/a" create --title t)" 2
( cd "$T/a" && bash "$FLOW/scripts/review-ack.sh" record >/dev/null 2>&1 )
( cd "$T/a" && bash "$FLOW/scripts/ship.sh" block >/dev/null )
check "封锁中被拒" "$(run "$T/a" --worktree "$T/a" create --title t)" 2
( cd "$T/a" && bash "$FLOW/scripts/ship.sh" unblock >/dev/null )
printf 'DEVFLOW_EXPECTED_REPO=other/repo\n' >> "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
check "仓库与项目配置不符被拒" "$(run "$T/a" --worktree "$T/a" create --title t)" 2
sed -i '' '/DEVFLOW_EXPECTED_REPO/d' "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
check "指纹匹配但审过的内容没提交被拒" "$(run "$T/a" --worktree "$T/a" create --title t)" 2
g -C "$T/a" add f.txt && g -C "$T/a" commit -q -m task
mkdir -p "$T/a/.git/info"; echo .playwright-mcp >> "$T/a/.git/info/exclude"
touch -t 202001010000 "$T/a/.git/dev-flow/active-card-since"   # 任务开始时间；没有它就不删浏览器文件
mkdir -p "$T/a/.playwright-mcp"; touch "$T/a/.playwright-mcp/snap.yml"
check "指纹匹配时放行" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
check "  没有活动卡时不留已交付标记" "$([ -e "$T/a/.git/dev-flow/active-card-delivered" ] && echo 1 || echo 0)" 0
check "  PR 后清掉了本任务的临时文件" "$([ ! -e "$T/a/.playwright-mcp/snap.yml" ] && echo 1 || echo 0)" 1
check "  gh 收到 --repo owner/repo" "$(grep -c 'gh pr create --repo owner/repo' "$T/gh.log")" 1
check "  跑了项目清理，参数是工作区根目录" "$(grep -c "cleanup $(git -C "$T/a" rev-parse --show-toplevel)" "$T/cleanup.log")" 1
GD="$(git -C "$T/a" rev-parse --absolute-git-dir)"
check "  清理成功后两个标记都删掉" "$([ ! -e "$GD/dev-flow/post-pr-cleanup-required" ] && [ ! -e "$GD/proj-marker" ] && echo 1 || echo 0)" 1
printf '#!/bin/sh\nexit 3\n' > "$T/cleanup.sh"
check "清理失败时 PR 仍算成功（rc 0）" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
check "  清理失败时项目标记保留" "$([ -e "$GD/proj-marker" ] && echo 1 || echo 0)" 1
check "  失败提示里是真实退出码 3" "$( cd "$T/a" && bash "$PR" --worktree "$T/a" create --title t 2>&1 >/dev/null | grep -c 'failed with exit 3' )" 1
printf '#!/bin/sh\nexit 0\n' > "$T/cleanup.sh"
rmdir "$T/a/.playwright-mcp"; mkdir "$T/elsewhere"; ln -s "$T/elsewhere" "$T/a/.playwright-mcp"
check "任务文件没清干净时 PR 仍算成功（rc 0）" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
check "  任务文件没清干净时项目标记保留" "$([ -e "$GD/proj-marker" ] && echo 1 || echo 0)" 1
# PR 正文检查（2026-11-09：字面 \n、手拼的工作项链接）
runin() { ( cd "$T/a" && printf '%s' "$1" | bash "$PR" --worktree "$T/a" create --title t --body-file - >/dev/null 2>&1; echo $? ); }
check "单行正文含字面 \\n 被拒" "$(run "$T/a" --worktree "$T/a" create --title t --body 'a\nb')" 2
check "多行正文里出现字面 \\n（如代码）放行" "$(runin 'see printf "a\nb"
second line
')" 0
check "短参数连写 -b 的单行字面 \\n 同样被拒" "$(run "$T/a" --worktree "$T/a" create --title t '-ba\nb')" 2
check "短参数连写 -F- 的正文同样检查" "$( cd "$T/a" && printf '%s' 'a\nb' | bash "$PR" --worktree "$T/a" create --title t -F- >/dev/null 2>&1; echo $? )" 2
rm -f "$T/gh.stdin"
check "经 stdin 的正文放行" "$(runin 'line one
line two
')" 0
check "  正文原样转给 gh" "$(cat "$T/gh.stdin" 2>/dev/null | wc -l | tr -d ' ')" 2
printf "DEVFLOW_PR_LINK_HOST=tracker.example.com\nDEVFLOW_PR_LINK_RE='^https://tracker[.]example[.]com/demo/(task|bug)/[0-9]+\$'\n" >> "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
check "工作项链接格式不符被拒" "$(runin 'Fixes https://tracker.example.com/dmeo/item/1000000001/view
x
')" 2
check "工作项链接格式正确放行（句末标点不算链接）" "$(runin 'Fixes https://tracker.example.com/demo/bug/1000000001.
x
')" 0
check "链接后紧跟全角标点放行" "$(runin '见 https://tracker.example.com/demo/bug/1000000001，已修（https://tracker.example.com/demo/task/1000000002）
x
')" 0
check "同域名但不带编号的链接不查" "$(runin 'Docs https://tracker.example.com/docs/abc
x
')" 0
# 指纹算不出来（基准 ref 不存在）：与 ship-gate 一样 fail-open，并记审计（design-principles.md §4）
g -C "$T/a" checkout -q -b task-2
sed -i '' 's#^DEVFLOW_BASE_REF=.*#DEVFLOW_BASE_REF=origin/no-such-base#' "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
check "指纹无法计算时放行（fail-open）" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
check "  审计里记了 allow-failopen" "$(grep -c 'allow-failopen:review-ack' "$DEVFLOW_STATE_DIR/ship-gate-audit.log" 2>/dev/null)" 1
# visible-ack 自身坏了（configured 返回 0/1 以外）：放行并记审计。用一份坏掉的 flow 副本，不动真实脚本。
cp -R "$FLOW" "$T/flow-copy" && printf '#!/bin/bash\nexit 5\n' > "$T/flow-copy/scripts/visible-ack.sh"
sed -i '' 's#^DEVFLOW_BASE_REF=.*#DEVFLOW_BASE_REF=origin/main#' "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
g -C "$T/a" checkout -q task-1
check "visible-ack configured 意外退出时放行" "$( cd "$T/a" && env -u DEVFLOW_HOME bash "$T/flow-copy/scripts/pr-with-cleanup.sh" --worktree "$T/a" create --title t >/dev/null 2>&1; echo $? )" 0
check "  审计里记了 allow-failopen:visible-ack-error" "$(grep -c 'allow-failopen:visible-ack-error' "$DEVFLOW_STATE_DIR/ship-gate-audit.log" 2>/dev/null)" 1
# 输出接到 | head 时清理不能被 SIGPIPE 杀掉（2026-11-20；第 1 期复盘）。
# 假 gh 先打印 PR 地址再停一下，保证 head 读完一行就退出、之后 wrapper 的输出都写进断掉的管道。
printf '#!/bin/sh\necho "gh $*" >> "%s/gh.log"\necho https://github.com/owner/repo/pull/1\nsleep 1\nexit 0\n' "$T" > "$T/bin/gh"
printf '#!/bin/sh\necho "cleanup line 1"\necho "cleanup line 2"\necho "cleanup $1" >> "%s/cleanup.log"\n' "$T" > "$T/cleanup.sh"
: > "$T/cleanup.log"; rm -rf "$T/a/.playwright-mcp"
( cd "$T/a" && bash "$PR" --worktree "$T/a" create --title t 2>/dev/null | head -1 >/dev/null )
check "输出被 head 截断时仍跑完项目清理" "$(grep -c "^cleanup " "$T/cleanup.log")" 1
check "  两个标记都删掉" "$([ ! -e "$GD/dev-flow/post-pr-cleanup-required" ] && [ ! -e "$GD/proj-marker" ] && echo 1 || echo 0)" 1
# --keep-runtime：用户要求 PR 后仍保留服务时的一次性例外（第 1 期复盘）
: > "$T/cleanup.log"; rm -rf "$T/a/.playwright-mcp"; mkdir -p "$T/a/.playwright-mcp"; touch "$T/a/.playwright-mcp/snap.yml"
check "--keep-runtime 不带原话被拒" "$(run "$T/a" --worktree "$T/a" --keep-runtime "  " create --title t)" 2
check "--keep-runtime 带原话放行" "$(run "$T/a" --worktree "$T/a" --keep-runtime "后端和本地库先别停" create --title t)" 0
check "  没跑项目运行时清理" "$(grep -c "^cleanup " "$T/cleanup.log")" 0
check "  临时文件照清" "$([ ! -e "$T/a/.playwright-mcp/snap.yml" ] && echo 1 || echo 0)" 1
check "  审计记了用户原话" "$(grep -c "keep-runtime.*用户原话：后端和本地库先别停" "$DEVFLOW_STATE_DIR/ship-gate-audit.log")" 1
check "  标记都删掉（用户已决定保留，不再每轮提醒）" "$([ ! -e "$GD/dev-flow/post-pr-cleanup-required" ] && [ ! -e "$GD/proj-marker" ] && echo 1 || echo 0)" 1
# 验收项被 skip 就不建 PR（第 1 期复盘；workflow.md 第 8 步）
mkdir -p "$T/card"; printf '%s\n' '# 卡' '' '## Test Scenarios' '' '- UI-1：入口 → 提交 → 成功。对应 A4。' '  - Form: 移动端模拟器' '  - Result: skip（工具不可用）' '- UI-2：别处 → 照旧' '  - Result: skip（与验收无关）' '' '## Evidence' '- Result: skip 对应 A9（不在 Test Scenarios 节，不算）' > "$T/card/requirement.md"
echo "$T/card" > "$GD/dev-flow/active-card"
OUT="$( cd "$T/a" && bash "$PR" --worktree "$T/a" create --title t 2>&1 >/dev/null; echo "rc=$?" )"
check "承接验收项的场景 skip 时拒绝" "$(printf '%s' "$OUT" | grep -c '^rc=2$')" 1
check "  点名是哪一行（UI-1），不含无关的 UI-2 和别节" "$(printf '%s' "$OUT" | grep -c 'UI-1')/$(printf '%s' "$OUT" | grep -c 'UI-2\|A9')" "1/0"
check "--accept-skip 带原话放行" "$(run "$T/a" --worktree "$T/a" --accept-skip "移动端那条我来验" create --title t)" 0
check "  审计记了 accept-skip 和原话" "$(grep -c "accept-skip.*用户原话：移动端那条我来验" "$DEVFLOW_STATE_DIR/ship-gate-audit.log")" 1
sed -i '' 's/Result: skip（工具不可用）/Result: pass/' "$T/card/requirement.md"
check "验收项都不是 skip 时放行" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
echo "$FLOW/core/templates/light" > "$GD/dev-flow/active-card"
check "Light（活动卡指向固定清单，没有 requirement.md）不查" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
check "  PR 成功后给这张活动卡留已交付标记" "$(cat "$GD/dev-flow/active-card-delivered" 2>/dev/null)" "$FLOW/core/templates/light"
rm -f "$GD/dev-flow/active-card-delivered"
rm -f "$GD/dev-flow/active-card"
# 有活动卡时，度量里必须已有该卡的任务行（第 1 期复盘）
PENV="$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
mkdir -p "$T/card2" "$T/art/metrics/archive"
printf '%s\n' '---' 'id: X-9' 'status: 开发中' '---' '' '## Test Scenarios' '- UI-1：对应 A1' '  - Result: pass' > "$T/card2/requirement.md"
echo "$T/card2" > "$GD/dev-flow/active-card"
check "没配卡片根目录时 fail-open 放行" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
check "  审计记了 allow-failopen:metrics-root-unset" "$(grep -c 'allow-failopen:metrics-root-unset' "$DEVFLOW_STATE_DIR/ship-gate-audit.log")" 1
printf 'DEVFLOW_ARTIFACT_ROOT=%s/art\n' "$T" >> "$PENV"
OUT="$( cd "$T/a" && bash "$PR" --worktree "$T/a" create --title t 2>&1 >/dev/null; echo "rc=$?" )"
check "卡没有任务行时拒绝" "$(printf '%s' "$OUT" | grep -c '^rc=2$')" 1
check "  提示写入任务行" "$(printf '%s' "$OUT" | grep -c 'X-9 的任务行')" 1
printf '%s\n' '{"stage":"ship","task":"X-9","pr":"u"}' '{"task":"X-90-other"}' > "$T/art/metrics/metrics.jsonl"
check "只有 ship 行、或别的卡（X-90）的任务行，仍拒绝" "$(run "$T/a" --worktree "$T/a" create --title t)" 2
printf '%s\n' '{"task":"X-9-restore","date":"2026-12-01"}' > "$T/art/metrics/archive/metrics-a--b.jsonl"
check "任务行已轮转进 archive/ 也算有" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
rm -f "$T/art/metrics/archive/metrics-a--b.jsonl"; printf '%s\n' '{"task":"X-9","date":"2026-12-01"}' >> "$T/art/metrics/metrics.jsonl"
check "metrics.jsonl 里有任务行时放行" "$(run "$T/a" --worktree "$T/a" create --title t)" 0
sed -i '' '/DEVFLOW_ARTIFACT_ROOT/d' "$PENV"; rm -f "$GD/dev-flow/active-card"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
