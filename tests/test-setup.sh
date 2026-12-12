#!/bin/bash
# setup.sh (one command for a project) and link-skill.sh (once per computer),
# in throwaway repositories under a throwaway HOME.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-setup.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" DEVFLOW_CONFIG_DIR="$T/config" DEVFLOW_STATE_DIR="$T/state"
mkdir -p "$HOME" "$T/remotes"
PASS=0; FAIL=0
ok()  { echo "  ok   $1"; PASS=$((PASS+1)); }
bad() { echo "  not ok  $1"; FAIL=$((FAIL+1)); }
t()   { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
g() { git -c user.email=t@t -c user.name=t "$@"; }
SETUP="$FLOW/install/setup.sh"
LS="$FLOW/install/link-skill.sh"

new_repo() { # <name>: a clone of a bare remote called <name>.git, default branch trunk
  git init -q --bare -b trunk "$T/remotes/$1.git"
  g init -q -b trunk "$T/$1" && g -C "$T/$1" commit -q --allow-empty -m init
  g -C "$T/$1" remote add origin "$T/remotes/$1.git" && g -C "$T/$1" push -q origin trunk 2>/dev/null
  g -C "$T/$1" fetch -q origin && g -C "$T/$1" remote set-head origin trunk >/dev/null
}

# --- A new project, from nothing
new_repo shop
OUT="$(bash "$SETUP" --worktree "$T/shop" 2>&1)"; RC=$?
P="$DEVFLOW_CONFIG_DIR/profiles/shop"
t "新项目：配置名取自 origin" '[ -f "$P/profile.env" ] && [ -f "$P/profile.md" ]'
t "  上游基准取自 origin/HEAD" 'grep -qx "DEVFLOW_BASE_REF=origin/trunk" "$P/profile.env"'
t "  卡片目录用这个项目的名字" 'grep -q "dev-flow/shop\"" "$P/profile.env" && [ -d "$HOME/.local/share/dev-flow/shop/requirements" ]'
t "  已安装" '[ "$(cat "$T/shop/.git/dev-flow/enabled")" = shop ]'
t "  模板没填时退出码是 2" '[ "$RC" = 2 ]'
t "  告诉人还差 profile.md" 'printf "%s" "$OUT" | grep -q "填写 .*profile.md"'
t "  不再建审查候选链" '[ ! -e "$DEVFLOW_CONFIG_DIR/review-chain.conf" ]'

# --- Filling in the rest
bash "$SETUP" --worktree "$T/shop" --review-model acme/m-1 >/dev/null 2>&1
t "--review-model 已去掉，给了就按未知参数拒绝" '[ $? = 64 ]'
printf '# 项目配置：shop\nhand edit\n' > "$P/profile.md"
OUT="$(bash "$SETUP" --worktree "$T/shop" 2>&1)"; RC=$?
t "填完后退出码是 0" '[ "$RC" = 0 ]' || printf '%s\n' "$OUT"
t "  提示重开会话" 'printf "%s" "$OUT" | grep -q "重新打开"'
bash "$SETUP" --worktree "$T/shop" >/dev/null 2>&1
t "重跑不覆盖手工改过的配置" 'grep -q "hand edit" "$P/profile.md"'

# --- Second worktree of the same repository
g -C "$T/shop" worktree add -q --detach "$T/shop-two" >/dev/null 2>&1
bash "$SETUP" --worktree "$T/shop-two" >/dev/null 2>&1
t "同仓库的 linked worktree 共用一份配置" '[ $? = 0 ] && [ "$(cat "$(git -C "$T/shop-two" rev-parse --absolute-git-dir)/dev-flow/enabled")" = shop ] && [ ! -e "$DEVFLOW_CONFIG_DIR/profiles/shop-two" ]'
t "默认工作区是当前目录" '(cd "$T/shop" && bash "$SETUP" >/dev/null 2>&1)'

# --- A workspace that already belongs to something else
new_repo other
printf 'other flow\n' > "$T/other-entry.md"; ln -s "$T/other-entry.md" "$T/other/CLAUDE.local.md"
OUT="$(bash "$SETUP" --worktree "$T/other" 2>&1)"; RC=$?
t "已有别的入口文件：停下" '[ "$RC" = 65 ] && printf "%s" "$OUT" | grep -q CLAUDE.local.md'
t "  什么都没写" '[ ! -e "$T/other/.git/dev-flow" ] && [ ! -e "$DEVFLOW_CONFIG_DIR/profiles/other" ] && [ "$(readlink "$T/other/CLAUDE.local.md")" = "$T/other-entry.md" ]'
bash "$SETUP" --worktree "$T/other" --force >/dev/null 2>&1
t "  --force 才安装，原链接有备份" '[ "$(cat "$T/other/.git/dev-flow/backup/CLAUDE.local.md.link")" = "$T/other-entry.md" ]'

new_repo hooked; mkdir -p "$T/hooked/.claude"
printf '{"hooks":{"Stop":[]}}' > "$T/hooked/.claude/settings.local.json"
bash "$SETUP" --worktree "$T/hooked" >/dev/null 2>&1; t "settings 里已有 hooks：停下" '[ $? = 65 ]'
stops() { # <settings json>: 0 when setup refuses a workspace holding this settings file
  local d; d="$(mktemp -d "$T/s.XXXXXX")"
  g init -q -b trunk "$d" && g -C "$d" commit -q --allow-empty -m init; mkdir -p "$d/.claude"
  printf '%s' "$1" > "$d/.claude/settings.local.json"
  bash "$SETUP" --worktree "$d" --profile shop >/dev/null 2>&1
  [ $? = 65 ] && [ ! -e "$d/.git/dev-flow" ]
}
t "settings 里有 deny：停下" 'stops "{\"permissions\":{\"deny\":[\"Edit(db/**)\"]}}"'
t "settings 里有 ask：停下" 'stops "{\"permissions\":{\"ask\":[\"Bash(rm *)\"]}}"'
t "键名转义过的 hooks：照样认出来" 'stops "{\"\\u0068ooks\":{\"Stop\":[1]}}"'
t "settings 读不了：停下，不当成空的" 'stops "not json"'
t "只有 allow：不算保护，不拦" '! stops "{\"permissions\":{\"allow\":[\"Bash(ls)\"]}}"'
new_repo plain; mkdir -p "$T/plain/.claude"
printf '{"enabledMcpjsonServers":["x"]}' > "$T/plain/.claude/settings.local.json"
bash "$SETUP" --worktree "$T/plain" >/dev/null 2>&1; t "settings 没有 hooks：照常安装" '[ -f "$T/plain/.git/dev-flow/enabled" ]'
bash "$SETUP" --worktree >/dev/null 2>&1; t "选项缺取值：64" '[ $? = 64 ]'

# --- Naming
named() { # <origin-url>: prints the directory listing delta of the profile created for that origin
  local d; d="$(mktemp -d "$T/n.XXXXXX")"
  g init -q -b trunk "$d" && g -C "$d" commit -q --allow-empty -m init
  [ -z "$1" ] || g -C "$d" remote add origin "$1"
  bash "$SETUP" --worktree "$d" >/dev/null 2>&1
  head -n 1 "$d/.git/dev-flow/enabled" 2>/dev/null
}
t "scp 形式的 origin" '[ "$(named git@example.com:acme/thing-a.git)" = thing-a ]'
t "https 形式、没有 .git、末尾斜杠" '[ "$(named https://example.com/acme/thing-b/)" = thing-b ]'
bash "$SETUP" --worktree "$T/plain" --profile '../evil' >/dev/null 2>&1
t "配置名不能跳出目录" '[ $? = 64 ] && [ ! -e "$DEVFLOW_CONFIG_DIR/evil" ]'
new_repo shady
git -C "$T/shady" update-ref 'refs/remotes/origin/$(touch-x)' HEAD
git -C "$T/shady" symbolic-ref refs/remotes/origin/HEAD 'refs/remotes/origin/$(touch-x)'
bash "$SETUP" --worktree "$T/shady" >/dev/null 2>&1
t "分支名里的特殊字符不写进会被 source 的文件" 'grep -qx "DEVFLOW_BASE_REF=" "$DEVFLOW_CONFIG_DIR/profiles/shady/profile.env"'
bash "$SETUP" --worktree "$T/remotes" >/dev/null 2>&1; t "不是 git 工作区：66" '[ $? = 66 ]'
bash "$SETUP" --nope >/dev/null 2>&1; t "未知参数：64" '[ $? = 64 ]'

# --- link-skill.sh
SK="$HOME/.agents/skills/dev-flow"; CL="$HOME/.claude/skills/dev-flow"
bash "$LS" >/dev/null 2>&1; t "注册成功" '[ $? = 0 ] && [ -f "$SK/SKILL.md" ]'
t "  第一行是 frontmatter，名字对" '[ "$(head -n 1 "$SK/SKILL.md")" = "---" ] && grep -qx "name: dev-flow" "$SK/SKILL.md"'
t "  路径已填成本仓库的绝对路径" 'grep -qF "$FLOW/install/setup.sh" "$SK/SKILL.md" && ! grep -q "{{" "$SK/SKILL.md"'
t "  Claude Code 的目录能读到同一份" '[ -L "$CL" ] && [ "$(readlink "$CL")" = "../../.agents/skills/dev-flow" ] && [ -f "$CL/SKILL.md" ]'
t "  skill 用 flow-start 开工" 'grep -qF "$FLOW/scripts/flow-start.sh" "$SK/SKILL.md"'
t "  模型不能自己触发 skill" 'sed -n "2,5p" "$SK/SKILL.md" | grep -qx "disable-model-invocation: true"'
bash "$LS" >/dev/null 2>&1; t "  重跑没问题" '[ $? = 0 ] && [ -f "$CL/SKILL.md" ]'
DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/shop" 2>&1)"
t "  doctor 认得已注册的 skill" 'printf "%s" "$DOC" | grep -q "^OK   dev-flow skill"'
echo stale >> "$SK/SKILL.md"
DOC="$(bash "$FLOW/install/doctor.sh" --worktree "$T/shop" 2>&1)"
t "  skill 内容过期时 doctor 提醒重跑" 'printf "%s" "$DOC" | grep -q "^WARN dev-flow skill"'
bash "$LS" >/dev/null 2>&1
bash "$LS" --remove >/dev/null 2>&1; t "--remove 撤销两处" '[ ! -e "$SK" ] && [ ! -L "$CL" ]'

mkdir -p "$SK"; printf 'somebody else\n' > "$SK/SKILL.md"
bash "$LS" >/dev/null 2>&1; RC=$?
t "目录被别人占了：拒绝，不改" '[ "$RC" = 65 ] && [ "$(cat "$SK/SKILL.md")" = "somebody else" ] && [ ! -e "$CL" ]'
bash "$LS" --remove >/dev/null 2>&1; t "  --remove 也不动别人的" '[ "$(cat "$SK/SKILL.md")" = "somebody else" ]'
mv "$SK" "$T/skill-aside"
mkdir -p "$(dirname "$CL")"; ln -s /somewhere/else "$CL"
bash "$LS" >/dev/null 2>&1; RC=$?
t "链接位置被别人占了：拒绝，什么都不写" '[ "$RC" = 65 ] && [ "$(readlink "$CL")" = /somewhere/else ] && [ ! -e "$SK" ]'
bash "$LS" --remove >/dev/null 2>&1; t "  --remove 也不动别人的链接" '[ "$(readlink "$CL")" = /somewhere/else ]'
rm -f "$CL"; mkdir -p "$T/real-skill"; printf 'x install/link-skill.sh\n' > "$T/real-skill/SKILL.md"; ln -s "$T/real-skill" "$SK"
bash "$LS" >/dev/null 2>&1; t "目录是符号链接：不穿过它写" '[ $? = 65 ] && [ "$(cat "$T/real-skill/SKILL.md")" = "x install/link-skill.sh" ]'

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
