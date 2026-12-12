#!/bin/bash
# install.sh → doctor.sh → hooks fire → uninstall.sh restores, in a throwaway repo.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-install.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
export DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state"
# The suite itself runs inside Claude Code or omp sessions; their ids would make active-card.sh record an
# owner and flow-start.sh look for a session that never started here.
unset CLAUDE_CODE_SESSION_ID PI_SESSION_ID
PASS=0; FAIL=0
ok()  { echo "  ok   $1"; PASS=$((PASS+1)); }
bad() { echo "  not ok  $1"; FAIL=$((FAIL+1)); }
t()   { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
g() { git -c user.email=t@t -c user.name=t "$@"; }

git init -q --bare -b main "$T/remote.git"
g init -q -b main "$T/wt" && g -C "$T/wt" commit -q --allow-empty -m init
g -C "$T/wt" remote add origin "$T/remote.git" && g -C "$T/wt" push -q origin main 2>/dev/null && g -C "$T/wt" fetch -q origin
g -C "$T/wt" remote set-head origin main >/dev/null
mkdir -p "$T/wt/.claude"
printf '{"enabledMcpjsonServers":["keepme"],"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/old/ship-gate.sh"}]}]}}' > "$T/wt/.claude/settings.local.json"
printf 'old entry\n' > "$T/old-entry.md"; ln -s "$T/old-entry.md" "$T/wt/CLAUDE.local.md"
mkdir -p "$T/wt/.omp"; printf 'keepme-omp: 1\n' > "$T/old-omp.yml"; ln -s "$T/old-omp.yml" "$T/wt/.omp/config.yml"
mkdir -p "$T/wt/.agents"; printf '{"keep-hook":{"Stop":[]}}\n' > "$T/old-agy-hooks.json"; ln -s "$T/old-agy-hooks.json" "$T/wt/.agents/hooks.json"

mkdir -p "$DEVFLOW_CONFIG_DIR/profiles/p"
printf '# 项目配置：p\n' > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.md"
printf 'DEVFLOW_ARTIFACT_ROOT=%s\nDEVFLOW_BASE_REF=origin/main\nDEVFLOW_STOP_HOOK=%s\n' "$T/cards" "$T/stop.sh" > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
printf '{"deny":["Edit(db/migrations/**)"]}' > "$DEVFLOW_CONFIG_DIR/profiles/p/claude-permissions.json"
printf -- '- { match: "make deploy*", approval: deny }\n' > "$DEVFLOW_CONFIG_DIR/profiles/p/omp-patterns.yml"
printf '#!/bin/sh\ncat >/dev/null; echo "leftover: dev server on :3000" >&2; exit 2\n' > "$T/stop.sh"; chmod +x "$T/stop.sh"

bash "$FLOW/install/install.sh" --worktree "$T/wt" --profile p >/dev/null 2>&1; t "install 成功" '[ $? = 0 ]'
GD="$(git -C "$T/wt" rev-parse --absolute-git-dir)"
t "写了安装标记" '[ "$(cat "$GD/dev-flow/enabled")" = p ]'
t "不生成默认加载的入口，原有的移走" '[ ! -e "$T/wt/CLAUDE.local.md" ] && [ ! -L "$T/wt/CLAUDE.local.md" ] && [ ! -e "$T/wt/DEVFLOW.local.md" ]'
t "原符号链接已备份" '[ "$(cat "$GD/dev-flow/backup/CLAUDE.local.md.link")" = "$T/old-entry.md" ]'
t "settings 保留无关键" 'grep -q keepme "$T/wt/.claude/settings.local.json"'
t "settings 不再有旧 hook" '! grep -q "/old/ship-gate.sh" "$T/wt/.claude/settings.local.json"'
t "settings 有本流程 ship-gate" 'grep -q "$FLOW/scripts/hooks/ship-gate.sh" "$T/wt/.claude/settings.local.json"'
t "settings 把 MCP 工具交给 mcp-gate" 'grep -q "mcp__\.\*" "$T/wt/.claude/settings.local.json" && grep -q "$FLOW/scripts/hooks/mcp-gate.sh" "$T/wt/.claude/settings.local.json"'
t "项目权限并进去了" 'grep -q "db/migrations" "$T/wt/.claude/settings.local.json"'
t "核心权限里没有 python3 -" '! grep -q "Bash(python3 -)" "$T/wt/.claude/settings.local.json"'
t "flow 脚本路径已填好" 'grep -q "Bash($FLOW/scripts/\*)" "$T/wt/.claude/settings.local.json"'
t "omp 配置不默认加载入口" '! grep -q "contextFiles\|DEVFLOW.local.md" "$T/wt/.omp/config.yml"'
t "omp 叠加配置带项目 pattern" 'grep -q "make deploy" "$T/wt/.omp/config.yml" && ! grep -q "{{" "$T/wt/.omp/config.yml"'
t "omp 配置指向本流程的扩展" 'grep -qF "$FLOW/adapters/omp/dev-flow.ts" "$T/wt/.omp/config.yml"'
t "原有 .omp/config.yml 是符号链接：备份链接，不改它指向的文件" '[ "$(cat "$GD/dev-flow/backup/omp-config.yml.link")" = "$T/old-omp.yml" ] && ! grep -q dev-flow "$T/old-omp.yml" && [ ! -L "$T/wt/.omp/config.yml" ]'
t ".omp/config.yml 不进 git" 'grep -qx .omp/config.yml "$T/wt/.git/info/exclude"'
t "agy hooks 指向本流程且保留原有其它 hook" 'grep -qF "$FLOW/adapters/agy/hook.py" "$T/wt/.agents/hooks.json" && grep -q keep-hook "$T/wt/.agents/hooks.json"'
t "原有 .agents/hooks.json 是符号链接：备份链接，不改它指向的文件" '[ "$(cat "$GD/dev-flow/backup/agy-hooks.json.link")" = "$T/old-agy-hooks.json" ] && ! grep -q dev-flow "$T/old-agy-hooks.json" && [ ! -L "$T/wt/.agents/hooks.json" ]'
t "生成的 JSON 以换行结尾（检查全仓的 Prettier 会因为缺换行报错，2026-12-12）" '[ -z "$(tail -c 1 "$T/wt/.claude/settings.local.json")" ] && [ -z "$(tail -c 1 "$T/wt/.agents/hooks.json")" ]'
t ".agents/hooks.json 不进 git" 'grep -qx .agents/hooks.json "$T/wt/.git/info/exclude"'
t "忽略规则写进目标仓库，而不是调用者所在的仓库" 'grep -qx .omp/config.yml "$T/wt/.git/info/exclude" && ! grep -qx .omp/config.yml "$FLOW/.git/info/exclude" 2>/dev/null'
t "卡片根目录建好了" '[ -d "$T/cards/requirements" ] && [ -d "$T/cards/metrics" ]'

# Re-install must not overwrite the original backup with dev-flow's own output.
touch -t 202001010000 "$GD/dev-flow/enabled"
bash "$FLOW/install/install.sh" --worktree "$T/wt" --profile p >/dev/null 2>&1
t "重装没改变会话加载的内容：不动安装标记（不逼着重开会话）" '[ "$(date -r "$GD/dev-flow/enabled" +%Y)" = 2020 ]'
printf '{"deny":["Edit(db/migrations/**)","Edit(infra/**)"]}' > "$DEVFLOW_CONFIG_DIR/profiles/p/claude-permissions.json"
bash "$FLOW/install/install.sh" --worktree "$T/wt" --profile p >/dev/null 2>&1
t "重装改变了 hook 或权限：重写安装标记" '[ "$(date -r "$GD/dev-flow/enabled" +%Y)" != 2020 ]'
t "重装不覆盖原始备份" '[ "$(cat "$GD/dev-flow/backup/CLAUDE.local.md.link")" = "$T/old-entry.md" ] && grep -q "/old/ship-gate.sh" "$GD/dev-flow/backup/settings.local.json"'

# Hooks behave as installed.
OUT="$(cd "$T/wt" && printf '{"cwd":"%s","model":"test-model","session_id":"s1"}' "$T/wt" | bash "$FLOW/scripts/hooks/session-start.sh" --tool claude)"
t "session-start 打出回执" 'printf "%s" "$OUT" | grep -q "【dev-flow 回执】"'
t "  会话开始只有这一行" '[ "$(printf "%s\n" "$OUT" | wc -l | tr -d " ")" = 1 ]'
t "  Claude 用 systemMessage，只给用户看，不进模型上下文" 'printf "%s" "$OUT" | grep -q "^{\"systemMessage\": \"【dev-flow 回执】"'
t "  回执带工具不支持项" 'printf "%s" "$OUT" | grep -q "本工具不支持：敏感文件"'
t "  回执写明怎么开工" 'printf "%s" "$OUT" | grep -q "开工 /dev-flow"'
OUTO="$(cd "$T/wt" && printf '{"cwd":"%s"}' "$T/wt" | bash "$FLOW/scripts/hooks/session-start.sh" --tool omp)"
t "  omp 的回执写的是 omp 的命令" 'printf "%s" "$OUTO" | grep -q "开工 /skill:dev-flow"'
OUT="$(cd "$T/wt" && printf '{"cwd":"%s","model":"test-model","session_id":"s1"}' "$T/wt" | bash "$FLOW/scripts/hooks/session-start.sh" --tool claude)"
t "  回执写进文件" '[ -s "$GD/dev-flow/receipt" ]'
t "  模型写进回执文件" '[ "$(cut -f3 "$GD/dev-flow/receipt")" = test-model ]'
FS="$(cd "$T/wt" && bash "$FLOW/scripts/flow-start.sh")"; RC=$?
t "flow-start 给出要读的规则和路径记号" '[ "$RC" = 0 ] && printf "%s" "$FS" | grep -qF "$FLOW/core/workflow.md" && printf "%s" "$FS" | grep -qF "$DEVFLOW_CONFIG_DIR/profiles/p/profile.md" && printf "%s" "$FS" | grep -qF "<cards>" && printf "%s" "$FS" | grep -qF "$T/cards"'
t "  按回执认出本工具" 'printf "%s" "$FS" | grep -qF "adapters/claude/capabilities.md" && printf "%s" "$FS" | grep -q "不支持：敏感文件"'
t "  首行带 dev-flow 版本，和 flow-version.sh 一致" '[ "$(printf "%s" "$FS" | head -n 1)" = "【dev-flow 开工回执】$(bash "$FLOW/scripts/flow-version.sh" || echo 版本未知)" ]'
t "  带上本会话模型" 'printf "%s" "$FS" | grep -q "test-model"'
t "  未声明项目审查时写 code-reviewer" 'printf "%s" "$FS" | grep -q "代码审查：code-reviewer"'
(cd "$T" && bash "$FLOW/scripts/flow-start.sh" >/dev/null 2>&1); t "  不是安装过的工作区：退出 3" '[ $? = 3 ]'
touch -t 203001010000 "$GD/dev-flow/enabled"
(cd "$T/wt" && bash "$FLOW/scripts/flow-start.sh" >/dev/null 2>&1); t "  安装之后还没开过新会话：退出 3" '[ $? = 3 ]'
touch -t 202001010000 "$GD/dev-flow/enabled"
PENV="$DEVFLOW_CONFIG_DIR/profiles/p/profile.env"
cp "$PENV" "$PENV.bak"; echo 'DEVFLOW_PROJECT_REVIEW_ROLE=team-x' >> "$PENV"
OUTR="$(cd "$T/wt" && bash "$FLOW/scripts/flow-start.sh")"
mv "$PENV.bak" "$PENV"
t "  声明项目审查时写角色且不跑 code-reviewer" 'printf "%s" "$OUTR" | grep -q "代码审查：项目审查（team-x），不跑 code-reviewer"'
OUT2="$(cd "$T/wt" && printf '{"cwd":"%s"}' "$T/wt" | bash "$FLOW/scripts/hooks/project-hook.sh" stop 2>&1)"; RC=$?
t "project-hook 转发 stop，退出码原样" '[ "$RC" = 2 ] && printf "%s" "$OUT2" | grep -q leftover'
OUT3="$(cd "$T/wt" && printf '{"cwd":"%s"}' "$T/wt" | bash "$FLOW/scripts/hooks/project-hook.sh" post-tool 2>&1)"; RC=$?
t "没配置的事件直接 exit 0" '[ "$RC" = 0 ] && [ -z "$OUT3" ]'
mkdir -p "$T/cards/requirements/2026/DF-2026-0001-x"; printf -- '---\nid: x\n---\n' > "$T/cards/requirements/2026/DF-2026-0001-x/requirement.md"; printf -- '- [ ] 第一行\n' > "$T/cards/requirements/2026/DF-2026-0001-x/checklist.md"
(cd "$T/wt" && bash "$FLOW/scripts/active-card.sh" set "$T/cards/requirements/2026/DF-2026-0001-x" >/dev/null)
# Mtimes are one second apart at best here, so each case sets them by hand: card set after this session began.
armed() { touch -t 202001010000 "$GD/dev-flow/session-started"; touch -t 202001020000 "$GD/dev-flow/active-card"; }
inj() { (cd "$T/wt" && printf '{"cwd":"%s"}' "$T/wt" | bash "$FLOW/scripts/hooks/active-card-context.sh"); }
ss()  { (cd "$T/wt" && printf '{"cwd":"%s",%s}' "$T/wt" "$1" | bash "$FLOW/scripts/hooks/session-start.sh" --tool claude >/dev/null); }
armed; OUT4="$(inj)"
t "本会话设的活动卡每轮注入" 'printf "%s" "$OUT4" | grep -q "第一行" && printf "%s" "$OUT4" | grep -q "动作型规则"'
armed; ss '"source":"startup","session_id":"s2"'; t "新会话不注入上一个任务的卡" '[ -z "$(inj)" ]'
armed; ss '"source":"resume","session_id":"s9"'; t "resume 继续注入" '[ -n "$(inj)" ]'
armed; ss '"source":"compact","session_id":"s9"'; t "compact 继续注入" '[ -n "$(inj)" ]'
armed; ss '"session_id":"s9"'; t "会话 id 没变（omp 恢复时）继续注入" '[ -n "$(inj)" ]'
armed; ss '"source":"clear","session_id":"s9"'; t "/clear 算新会话" '[ -z "$(inj)" ]'
armed; ss '"session_id":"s10"'; t "换了会话 id 不注入" '[ -z "$(inj)" ]'
(cd "$T/wt" && bash "$FLOW/scripts/active-card.sh" set "$T/cards/requirements/2026/DF-2026-0001-x" >/dev/null); touch -t 202001010000 "$GD/dev-flow/session-started"
t "本会话重新 set 后恢复注入" '[ -n "$(inj)" ]'
OUT6="$(cd "$T/wt" && bash "$FLOW/scripts/flow-start.sh")"
t "开工回执提示活动卡可能是上个任务的，带设置时间" 'printf "%s" "$OUT6" | grep -qE "活动卡（[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} 设，可能是上个任务留下的）"'
t "  给出新任务先 clear 的命令" 'printf "%s" "$OUT6" | grep -q "active-card.sh clear"'
t "  给出接着做时重新 set 的命令" 'printf "%s" "$OUT6" | grep -q "active-card.sh set .*DF-2026-0001-x"'
(cd "$T/wt" && bash "$FLOW/scripts/active-card.sh" light >/dev/null)
OUT7="$(cd "$T/wt" && bash "$FLOW/scripts/flow-start.sh")"
t "  Light 清单给的是 light 命令" 'printf "%s" "$OUT7" | grep -q "scripts/active-card.sh light"'
(cd "$T/wt" && bash "$FLOW/scripts/active-card.sh" set "$T/cards/requirements/2026/DF-2026-0001-x" >/dev/null)
OUT5="$(cd "$T" && printf '{"cwd":"%s"}' "$T" | bash "$FLOW/scripts/hooks/active-card-context.sh")"
t "未启用目录不注入" '[ -z "$OUT5" ]'
# Owner (2026-12-02): the session that set the card, read from the tool's shell env; only it gets the checklist.
OWN="$GD/dev-flow/active-card-owner"
# A second session opened in the same worktree was told to take the card over while the first was still working (2026-12-12).
fsid() { (cd "$T/wt" && env "$@" bash "$FLOW/scripts/flow-start.sh"); }
# The gates belong to a session, not to the workspace (2026-12-12): a session opened in another
# directory ran flow-start here, got exit 0, and its pushes would have met no gate at all.
fsrc() { fsid "$@" >/dev/null 2>"$T/fserr"; echo $?; }
LOADED="$GD/dev-flow/loaded"
t "没在这里启动的会话：不放行，说明要在这里新开" '[ "$(fsrc CLAUDE_CODE_SESSION_ID=stranger)" = 3 ] && grep -q "本会话没有加载.*setup.sh.*新开会话" "$T/fserr"'
ss '"source":"startup","session_id":"first"'; ss '"source":"startup","session_id":"second"'
t "  在这里启动过的会话放行，后开的会话不影响先开的" '[ "$(fsrc CLAUDE_CODE_SESSION_ID=first)$(fsrc CLAUDE_CODE_SESSION_ID=second)" = 00 ]'
t "  omp 在 Claude 里启动时看 omp 的会话号" '[ "$(fsrc PI_SESSION_ID=stranger CLAUDE_CODE_SESSION_ID=first)" = 3 ]'
turn() { (cd "$T/wt" && printf '{"cwd":"%s","session_id":"%s"}' "$T/wt" "$1" | bash "$FLOW/scripts/hooks/active-card-context.sh" >/dev/null); }
mv "$GD/dev-flow/active-card" "$T/card-aside"; turn switched; mv "$T/card-aside" "$GD/dev-flow/active-card"
t "  会话中途换了会话号（omp 切换会话不触发启动事件）：每轮 hook 补记，没有活动卡也记" '[ "$(fsrc PI_SESSION_ID=switched)" = 0 ]'
touch -t 201901010000 "$LOADED/first"
t "  启动早于最近一次安装：不放行" '[ "$(fsrc CLAUDE_CODE_SESSION_ID=first)" = 3 ]'
turn first; ss '"source":"compact","session_id":"first"'
t "  每轮 hook 和 compact 不会把它变新" '[ "$(fsrc CLAUDE_CODE_SESSION_ID=first)" = 3 ]'
ss '"source":"resume","session_id":"first"'
t "  重新打开（resume）后放行" '[ "$(fsrc CLAUDE_CODE_SESSION_ID=first)" = 0 ]'
ss '"source":"startup","session_id":"../evil"'
t "  会话号带路径字符：不写文件" '[ ! -e "$GD/dev-flow/evil" ]'
ss '"source":"startup","session_id":"other"'
# agy exports no session id. When only other tools are installed here it has no gates either.
mv "$T/wt/.agents/hooks.json" "$T/agy-aside"
t "认不出工具、又没装 agy 接入层：不放行，给出补装命令" '[ "$(fsrc -u CLAUDECODE -u OMPCODE -u CURSOR_VERSION -u DEVFLOW_CALLER)" = 3 ] && grep -q -- "--tools agy" "$T/fserr"'
mv "$T/agy-aside" "$T/wt/.agents/hooks.json"
t "  装了就照旧放行" '[ "$(fsrc -u CLAUDECODE -u OMPCODE -u CURSOR_VERSION -u DEVFLOW_CALLER)" = 0 ]'
(cd "$T/wt" && CLAUDE_CODE_SESSION_ID=first bash "$FLOW/scripts/active-card.sh" set "$T/cards/requirements/2026/DF-2026-0001-x" >/dev/null)
OUT9="$(fsid CLAUDE_CODE_SESSION_ID=second)"
t "别的会话设的活动卡：开工回执要求先问用户" 'printf "%s" "$OUT9" | grep -q "活动卡属于另一个会话" && printf "%s" "$OUT9" | grep -q "先问用户"'
t "  不再说可能是上个任务留下的" '! printf "%s" "$OUT9" | grep -q "可能是上个任务留下的"'
t "  接手和清除的命令都写明要用户确认之后才跑" 'printf "%s" "$OUT9" | grep -q "用户确认由本会话接手.*active-card.sh set" && printf "%s" "$OUT9" | grep -q "用户确认那个任务已经结束.*active-card.sh clear"'
t "  flow-start 不改活动卡和它的归属" '[ "$(cat "$OWN")" = first ] && [ -s "$GD/dev-flow/active-card" ]'
t "  自己设的卡照旧提示" 'fsid CLAUDE_CODE_SESSION_ID=first | grep -q "可能是上个任务留下的"'
t "  取不到会话号时照旧提示" 'fsid | grep -q "可能是上个任务留下的"'
t "  omp 在 Claude 里启动时按 omp 的会话号比" 'fsid PI_SESSION_ID=other CLAUDE_CODE_SESSION_ID=first | grep -q "活动卡属于另一个会话"'
# Delivered (pr-with-cleanup.sh leaves the mark): the next task in this worktree is not asked to wait (2026-12-12 review).
DLV="$GD/dev-flow/active-card-delivered"
head -n 1 "$GD/dev-flow/active-card" > "$DLV"
OUTD="$(fsid CLAUDE_CODE_SESSION_ID=second)"
t "  别的会话的卡已经建过 PR：不要求先问用户" '! printf "%s" "$OUTD" | grep -q "活动卡属于另一个会话" && printf "%s" "$OUTD" | grep -q "已建过 PR，可能是上个任务留下的"'
echo /some/other/card > "$DLV"
t "  标记是另一张卡的：照样要求先问" 'fsid CLAUDE_CODE_SESSION_ID=second | grep -q "活动卡属于另一个会话"'
(cd "$T/wt" && CLAUDE_CODE_SESSION_ID=first bash "$FLOW/scripts/active-card.sh" set "$T/cards/requirements/2026/DF-2026-0001-x" >/dev/null)
t "  重新 set（PR 后返工）：标记清掉，又要求先问" '[ ! -e "$DLV" ] && fsid CLAUDE_CODE_SESSION_ID=second | grep -q "活动卡属于另一个会话"'
# active-card-since: when this card's task started. task-cleanup.sh keeps anything older.
SINCE="$GD/dev-flow/active-card-since"; CARDX="$T/cards/requirements/2026/DF-2026-0001-x"
year() { date -r "$SINCE" +%Y 2>/dev/null; }
ac() { (cd "$T/wt" && bash "$FLOW/scripts/active-card.sh" "$@" >/dev/null); }
ac clear; t "clear 一并删掉任务开始时间" '[ ! -e "$SINCE" ]'
ac set "$CARDX"; t "set 记下任务开始时间" '[ -e "$SINCE" ]'
touch -t 202001010000 "$SINCE" 2>/dev/null; ac set "$CARDX"; t "  换会话重新 set 同一张卡，开始时间不变" '[ "$(year)" = 2020 ]'
INT="$GD/dev-flow/intake-started"
t "intake 打点留下开始时间，别的阶段不留" '(cd "$T/wt" && bash "$FLOW/scripts/stage-mark.sh" build >/dev/null); [ ! -e "$INT" ] && (cd "$T/wt" && bash "$FLOW/scripts/stage-mark.sh" intake >/dev/null) && [ -e "$INT" ]'
touch -t 202001010000 "$GD/dev-flow/session-started"; touch -t 202101010000 "$INT"; ac clear; ac set "$CARDX"
t "  定卡时用 intake 打点的时间（复现截图早于定卡），用完就没有了" '[ "$(year)" = 2021 ] && [ ! -e "$INT" ]'
touch -t 201901010000 "$INT"; ac clear; ac set "$CARDX"
t "  打点早于本会话开始：是上个任务的，不用" '[ "$(year)" != 2019 ] && [ -e "$SINCE" ]'
rm -f "$INT"; touch -t 202001010000 "$SINCE" 2>/dev/null
ac light; t "  换成 Light 任务时重新记" '[ -e "$SINCE" ] && [ "$(year)" != 2020 ]'
touch -t 202001010000 "$SINCE" 2>/dev/null; ac light; t "  连着两个 Light 任务也重新记" '[ -e "$SINCE" ] && [ "$(year)" != 2020 ]'
touch -t 202001010000 "$SINCE" 2>/dev/null; ac set "$CARDX"; t "  换成另一张卡时重新记" '[ -e "$SINCE" ] && [ "$(year)" != 2020 ]'
ownset() { (cd "$T/wt" && env "$@" bash "$FLOW/scripts/active-card.sh" "${CMD:-set}" "$T/cards/requirements/2026/DF-2026-0001-x" >/dev/null); }
injs() { (cd "$T/wt" && printf '{"cwd":"%s","session_id":"%s"}' "$T/wt" "$1" | bash "$FLOW/scripts/hooks/active-card-context.sh"); }
ownset CLAUDE_CODE_SESSION_ID=A; touch -t 202001020000 "$GD/dev-flow/active-card"; ss '"source":"startup","session_id":"B"'
t "定卡的会话在同工作区另开会话后仍注入" '[ -n "$(injs A)" ]'
t "  后开的会话不注入" '[ -z "$(injs B)" ]'
ownset CLAUDE_CODE_SESSION_ID=A; armed
t "先开着的别的会话不注入后面定的卡" '[ -z "$(injs B)" ]'
t "  定卡的会话注入" '[ -n "$(injs A)" ]'
ss '"source":"resume","session_id":"A"'; t "  定卡的会话恢复后仍注入（恢复不换 id，2026-12-02 实测）" '[ -n "$(injs A)" ]'
ownset PI_SESSION_ID=P CLAUDE_CODE_SESSION_ID=C; armed
t "omp 在 Claude 的 shell 里启动时只认 omp 自己的 id：omp 会话注入" '[ -n "$(injs P)" ]'
t "  继承来的父会话 id 不算：Claude 会话不注入" '[ -z "$(injs C)" ]'
CMD=light ownset CLAUDE_CODE_SESSION_ID=L; t "light 也记下定卡的会话" '[ "$(cat "$OWN")" = L ]'
ownset; t "shell 里没有会话 id 时不留 owner" '[ ! -e "$OWN" ]'
armed; t "  没有 owner 时照旧按卡与会话开始的先后判断" '[ -n "$(injs X)" ]'
ownset CLAUDE_CODE_SESSION_ID=A; armed; t "hook 没给 session_id 时照旧判断" '[ -n "$(inj)" ]'
armed; ss '"source":"clear","session_id":"A"'; t "定卡会话 /clear 后不再注入" '[ -z "$(injs A)" ] && [ ! -e "$OWN" ]'
ownset CLAUDE_CODE_SESSION_ID=A; (cd "$T/wt" && bash "$FLOW/scripts/active-card.sh" clear >/dev/null)
t "clear 一并删掉 owner" '[ ! -e "$OWN" ]'
(cd "$T/wt" && bash "$FLOW/scripts/active-card.sh" set "$T/cards/requirements/2026/DF-2026-0001-x" >/dev/null)

DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/wt" 2>&1)"; RC=$?
t "doctor 全部通过" '[ "$RC" = 0 ]' || printf '%s\n' "$DOC" | grep FAIL
t "  doctor 查了解释器" 'printf "%s" "$DOC" | grep -q "^OK   python3（"'
cp "$PENV" "$PENV.bak"; echo 'DEVFLOW_PROJECT_REVIEW_ROLE=team-x' >> "$PENV"
DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/wt" 2>&1)"
t "doctor：profile.env 声明了项目审查而 profile.md 没提，给 WARN" 'printf "%s" "$DOC" | grep -q "WARN.*team-x"'
cp "$PENV.bak" "$PENV"; echo 'DEVFLOW_PROJECT_REVIEW_ROLE=code-reviewer' >> "$PENV"
bash "$FLOW/install/doctor.sh" --worktree "$T/wt" >/dev/null 2>&1; t "doctor：项目审查角色与本流程角色重名，FAIL" '[ $? = 1 ]'
mv "$PENV.bak" "$PENV"
cp "$FLOW/profiles/example/profile.md" "$DEVFLOW_CONFIG_DIR/profiles/p/profile.md"
DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/wt" 2>&1)"; RC=$?
t "doctor 抓到没填的 profile.md 模板" '[ "$RC" = 1 ] && printf "%s" "$DOC" | grep -q "profile.md 还是模板"'
printf '# 项目配置：p\n\n## 验证\nmake test，见 `<flow>/core/verification.md`\n\n## 数据边界\n<哪些库可写（本地），哪些只读（共享测试库、预发、生产）>\n' > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.md"
DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/wt" 2>&1)"; RC=$?
t "doctor 抓到只填了一半的模板，并指出是哪一行" '[ "$RC" = 1 ] && printf "%s" "$DOC" | grep -q "哪些库可写"'
printf '# 项目配置：p\n\n见 `<flow>/core/verification.md`\n' > "$DEVFLOW_CONFIG_DIR/profiles/p/profile.md"
bash "$FLOW/install/doctor.sh" --worktree "$T/wt" >/dev/null 2>&1; t "规则里真正用的 <flow> 不算模板残留" '[ $? = 0 ]'

# Migrating a workspace installed by a version that loaded the entry by default.
printf '# dev-flow（本工作区）\nold\n' > "$T/wt/CLAUDE.local.md"; cp "$T/wt/CLAUDE.local.md" "$T/wt/DEVFLOW.local.md"
printf 'contextFiles:\n  extra: ["DEVFLOW.local.md"]\n' >> "$T/wt/.omp/config.yml"
DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/wt" 2>&1)"; RC=$?
t "doctor 抓到旧版默认入口和 omp 配置" '[ "$RC" = 1 ] && printf "%s" "$DOC" | grep -q "CLAUDE.local.md 是旧版的默认入口" && printf "%s" "$DOC" | grep -q "还在默认加载入口"'
bash "$FLOW/install/install.sh" --worktree "$T/wt" --profile p >/dev/null 2>&1
t "重装移走旧版生成的入口" '[ ! -e "$T/wt/CLAUDE.local.md" ] && [ ! -e "$T/wt/DEVFLOW.local.md" ] && ! grep -q contextFiles "$T/wt/.omp/config.yml"'
t "  原始备份还在" '[ "$(cat "$GD/dev-flow/backup/CLAUDE.local.md.link")" = "$T/old-entry.md" ]'
printf 'my notes\n' > "$T/wt/CLAUDE.local.md"
bash "$FLOW/install/install.sh" --worktree "$T/wt" --profile p >/dev/null 2>&1
t "重装不动用户后来自己写的 CLAUDE.local.md" 'grep -q "my notes" "$T/wt/CLAUDE.local.md"'
DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/wt" 2>&1)"; RC=$?
t "  doctor 只提醒，不算失败" '[ "$RC" = 0 ] && printf "%s" "$DOC" | grep -q "^WARN 有 CLAUDE.local.md"'
rm -f "$T/wt/CLAUDE.local.md"

bash "$FLOW/install/uninstall.sh" --worktree "$T/wt" >/dev/null 2>&1
t "卸载后入口恢复成原符号链接" '[ -L "$T/wt/CLAUDE.local.md" ] && [ "$(readlink "$T/wt/CLAUDE.local.md")" = "$T/old-entry.md" ]'
t "卸载后 settings 恢复原样" 'grep -q "/old/ship-gate.sh" "$T/wt/.claude/settings.local.json"'
t "卸载后不再启用" '[ ! -e "$GD/dev-flow/enabled" ]'
t "状态目录改名保留" 'ls -d "$GD"/dev-flow.uninstalled-* >/dev/null 2>&1'
t "卸载撤掉安装加的忽略规则" '! grep -qx .omp/config.yml "$T/wt/.git/info/exclude" && ! grep -qx .claude/settings.local.json "$T/wt/.git/info/exclude" && ! grep -qx .agents/hooks.json "$T/wt/.git/info/exclude"'
t "卸载删掉 DEVFLOW.local.md（原本不存在）" '[ ! -e "$T/wt/DEVFLOW.local.md" ]'
t "卸载恢复原有 .omp/config.yml 符号链接" '[ -L "$T/wt/.omp/config.yml" ] && [ "$(readlink "$T/wt/.omp/config.yml")" = "$T/old-omp.yml" ]'
t "卸载恢复原有 .agents/hooks.json 符号链接" '[ -L "$T/wt/.agents/hooks.json" ] && [ "$(readlink "$T/wt/.agents/hooks.json")" = "$T/old-agy-hooks.json" ]'
t "卡片根目录不动" '[ -d "$T/cards/requirements/2026/DF-2026-0001-x" ]'

g init -q -b main "$T/wt2" && g -C "$T/wt2" commit -q --allow-empty -m init
bash "$FLOW/install/install.sh" --worktree "$T/wt2" --profile p >/dev/null 2>&1
OUT8="$(cd "$T/wt2" && bash "$FLOW/scripts/flow-start.sh" 2>&1)"; RC=$?
t "装好后还没开过会话：flow-start 说要重开" '[ "$RC" = 3 ] && printf "%s" "$OUT8" | grep -q "重新打开"'
printf 'later\n' > "$T/wt2/CLAUDE.local.md"; printf 'later too\n' > "$T/wt2/DEVFLOW.local.md"
bash "$FLOW/install/uninstall.sh" --worktree "$T/wt2" >/dev/null 2>&1
t "卸载不删安装后用户自己写的入口文件" 'grep -q later "$T/wt2/CLAUDE.local.md" && grep -q "later too" "$T/wt2/DEVFLOW.local.md"'

g init -q -b main "$T/wt3" && g -C "$T/wt3" commit -q --allow-empty -m init
printf 'original\n' > "$T/wt3/CLAUDE.local.md"
bash "$FLOW/install/install.sh" --worktree "$T/wt3" --profile p >/dev/null 2>&1
printf 'new notes\n' > "$T/wt3/CLAUDE.local.md"
OUT9="$(bash "$FLOW/install/uninstall.sh" --worktree "$T/wt3" 2>&1)"
t "卸载不用备份覆盖用户后来写的内容，并说明" 'grep -q "new notes" "$T/wt3/CLAUDE.local.md" && printf "%s" "$OUT9" | grep -q "保留了现在的 CLAUDE.local.md"'
t "  安装前的原文件还在备份里" 'grep -q original "$T"/wt3/.git/dev-flow.uninstalled-*/backup/CLAUDE.local.md'
g init -q -b main "$T/wt4" && g -C "$T/wt4" commit -q --allow-empty -m init
printf 'original\n' > "$T/wt4/CLAUDE.local.md"
bash "$FLOW/install/install.sh" --worktree "$T/wt4" --profile p >/dev/null 2>&1
printf '# dev-flow（本工作区）\nold\n' > "$T/wt4/CLAUDE.local.md"
bash "$FLOW/install/uninstall.sh" --worktree "$T/wt4" >/dev/null 2>&1
t "旧版生成的入口照常换回原文件" '[ "$(cat "$T/wt4/CLAUDE.local.md")" = original ]'

# Interpreter: on macOS DEVFLOW_PY resolves to /usr/bin/python3 anyway, so a leftover
# hardcoded path passes every test above. Use one that logs its calls, under a path with a space.
t "install/ 里没有写死的解释器" '! grep -nE "/usr/bin/python3|(^|[^A-Za-z0-9_./-])python3 +-" "$FLOW"/install/*'
MYPY="$T/py dir/mypy"; mkdir -p "$T/py dir"
printf '#!/bin/sh\necho call >> "%s"\nexec "%s" "$@"\n' "$T/py-calls" "$(command -v python3)" > "$MYPY"; chmod +x "$MYPY"
used() { rm -f "$T/py-calls"; env HOME="$T/user" DEVFLOW_PY="$MYPY" "$@" > "$T/py-out" 2>&1; USED_RC=$?; [ -s "$T/py-calls" ]; }
g init -q -b main "$T/wt5" && g -C "$T/wt5" commit -q --allow-empty -m init
g -C "$T/wt5" remote add origin "$T/remote.git" && g -C "$T/wt5" fetch -q origin
mkdir -p "$T/wt5/.claude" "$T/wt5/.agents"; echo '{}' > "$T/wt5/.claude/settings.local.json"; echo '{}' > "$T/wt5/.agents/hooks.json"
t "DEVFLOW_PY 覆盖解释器：link-skill" 'used bash "$FLOW/install/link-skill.sh" && [ "$USED_RC" = 0 ] && [ -f "$T/user/.agents/skills/dev-flow/SKILL.md" ]'
t "  setup（含 install、doctor）" 'used bash "$FLOW/install/setup.sh" --worktree "$T/wt5" --profile p --tools claude,omp,agy && [ "$USED_RC" = 0 ]'
t "  install" 'used bash "$FLOW/install/install.sh" --worktree "$T/wt5" --profile p && [ "$USED_RC" = 0 ]'
t "  doctor，并报出用的是哪个" 'used bash "$FLOW/install/doctor.sh" --worktree "$T/wt5" && [ "$USED_RC" = 0 ] && grep -qF "OK   python3（${MYPY}）" "$T/py-out"'
# agy runs the command text long after install, without DEVFLOW_PY in its environment: the
# resolved path must be in the file, and the text must survive a shell.
AGY_CMD="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["dev-flow"]["SessionStart"][0]["command"])' "$T/wt5/.agents/hooks.json")"
t "agy hook 命令里是解析后的解释器" 'printf "%s" "$AGY_CMD" | grep -qF "$MYPY" && ! printf "%s" "$AGY_CMD" | grep -qF DEVFLOW_PY'
rm -f "$T/py-calls"
OUTA="$(cd "$T/wt5" && printf '{"cwd":"%s"}' "$T/wt5" | env -u DEVFLOW_PY sh -c "$AGY_CMD" 2>/dev/null)"
t "  照原样交给 shell 能跑出回执" 'printf "%s" "$OUTA" | grep -q "【dev-flow 回执】" && [ -s "$T/py-calls" ]'
mv "$MYPY" "$MYPY.gone"
bash "$FLOW/install/doctor.sh" --worktree "$T/wt5" > "$T/py-out" 2>&1; RC=$?
t "agy hook 写着的解释器后来没了：doctor 报 FAIL" '[ "$RC" = 1 ] && grep -q "^FAIL agy hooks" "$T/py-out"'
mv "$MYPY.gone" "$MYPY"
DEVFLOW_PY="$T/none" bash "$FLOW/install/doctor.sh" --worktree "$T/wt5" > "$T/py-out" 2>&1; RC=$?
t "解释器跑不起来：doctor 报 FAIL" '[ "$RC" = 1 ] && grep -qF "FAIL python3（$T/none）跑不起来" "$T/py-out"'
t "DEVFLOW_PY 覆盖解释器：uninstall" 'used bash "$FLOW/install/uninstall.sh" --worktree "$T/wt5" && [ "$USED_RC" = 0 ] && ! grep -qx .agents/hooks.json "$T/wt5/.git/info/exclude"'

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
