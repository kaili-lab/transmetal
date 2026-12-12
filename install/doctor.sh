#!/bin/bash
# Check that dev-flow is installed and wired correctly in one worktree.
#
#   install/doctor.sh [--worktree <path>]       default: current directory
#
# Only reads. Prints OK / WARN / FAIL lines; exit 1 if any FAIL. Each check
# looks at the actual file the tool will load, not at whether a file exists
# somewhere (old flow, 2026-09-13: eight worktrees ran a whole day without the
# personal instructions because a link had silently changed).
set -u
# shellcheck source=../scripts/lib/devflow.sh
. "$(cd "$(dirname "$0")/../scripts/lib" && pwd -P)/devflow.sh"

WT="$PWD"
[ "${1:-}" = "--worktree" ] && WT="${2:-$PWD}"
ROOT="$(git -C "$WT" rev-parse --show-toplevel 2>/dev/null)" || { echo "FAIL $WT 不是 git 工作区"; exit 1; }
FAILS=0
ok()   { echo "OK   $1"; }
warn() { echo "WARN $1"; }
fail() { echo "FAIL $1"; FAILS=$((FAILS+1)); }

devflow_enabled "$ROOT" || { fail "没有安装标记 \$GIT_DIR/dev-flow/enabled（先跑 install/install.sh）"; exit 1; }
devflow_load_profile "$ROOT"
STATE="$(devflow_state "$ROOT")"
PDIR="$DEVFLOW_CONFIG_DIR/profiles/${DEVFLOW_PROFILE:-?}"
ok "已启用，项目配置 ${DEVFLOW_PROFILE}"

[ -f "$PDIR/profile.env" ] && ok "profile.env" || fail "缺 $PDIR/profile.env"
# Placeholders come from the template itself, so the check cannot drift from it. <flow> is
# the one the rules really use.
LEFT="$(grep -oE '<[^<>]+>' "$DEVFLOW_HOME/profiles/example/profile.md" | grep -vx '<flow>' | grep -F -f - "$PDIR/profile.md" 2>/dev/null | head -n 1 | cut -c1-60)"
if [ ! -f "$PDIR/profile.md" ]; then fail "缺 $PDIR/profile.md"
elif [ -n "$LEFT" ]; then fail "profile.md 还是模板：${PDIR}/profile.md（比如这一行：${LEFT}）"
else ok "profile.md"; fi
if [ -n "${DEVFLOW_ARTIFACT_ROOT:-}" ] && [ -d "$DEVFLOW_ARTIFACT_ROOT" ]; then ok "卡片根目录 $DEVFLOW_ARTIFACT_ROOT"
else fail "卡片根目录未配置或不存在（DEVFLOW_ARTIFACT_ROOT）"; fi
BASE="$(devflow_base_ref "$ROOT")" && ok "上游基准 $BASE" || fail "解析不了上游基准：门禁和指纹会 fail-open"

# Every hook parses its input with this interpreter and allows on a parse failure, so
# without it the gates are silently off.
"$DEVFLOW_PY" -c 'import json' 2>/dev/null && ok "python3（${DEVFLOW_PY}）" || fail "python3（${DEVFLOW_PY}）跑不起来：门禁解析不了输入，会一律放行（macOS 先装 Xcode Command Line Tools；或在 $DEVFLOW_CONFIG_DIR/workstation.env 里用 DEVFLOW_PY 指定）"

# The project review is declared twice: profile.md tells the model, profile.env tells
# flow-start.sh. They must say the same thing.
PR_ROLE="${DEVFLOW_PROJECT_REVIEW_ROLE:-}"
PR_SECTION="$(awk '/^## /{on=($0 ~ /^## 项目审查/)} on' "$PDIR/profile.md" 2>/dev/null)"
if [ -n "$PR_ROLE" ]; then
  if [ "$PR_ROLE" = code-reviewer ] || [ -f "$DEVFLOW_HOME/core/roles/$PR_ROLE.md" ]; then
    fail "DEVFLOW_PROJECT_REVIEW_ROLE=${PR_ROLE} 与本流程的角色重名，派发时会附上本流程的角色说明：换个名字"
  elif ! printf '%s' "$PR_SECTION" | grep -qF -- "$PR_ROLE"; then
    warn "profile.env 声明了项目审查角色 ${PR_ROLE}，但 profile.md「项目审查」一节没提到它：两处要一致"
  else ok "项目审查 ${PR_ROLE}（profile.env 和 profile.md 一致）"; fi
elif [ -n "$PR_SECTION" ] && ! printf '%s' "$PR_SECTION" | grep -q '无'; then
  warn "profile.md「项目审查」一节像是声明了项目审查，但 profile.env 的 DEVFLOW_PROJECT_REVIEW_ROLE 是空的：开工回执会写 code-reviewer。没有项目审查就在该节写「无」"
fi

for s in scripts/hooks/mcp-gate.sh scripts/review-diff.sh scripts/hooks/ship-gate.sh scripts/hooks/active-card-context.sh scripts/hooks/session-start.sh scripts/hooks/project-hook.sh scripts/review-ack.sh scripts/review-dispatch.sh adapters/agy/hook.py; do
  [ -x "$DEVFLOW_HOME/$s" ] || fail "$s 不可执行"
done

# Claude: the settings the tool will actually load must point at this flow's hooks.
S="$ROOT/.claude/settings.local.json"
if [ -f "$S" ] && ! devflow_has_tool "$ROOT" claude; then
  warn "没装 Claude 接入层（.claude/settings.local.json 不是本流程写的）"
elif [ -f "$S" ]; then
  if "$DEVFLOW_PY" - "$S" "$DEVFLOW_HOME" <<'PY'
import json, sys
s, flow = sys.argv[1], sys.argv[2]
h = json.load(open(s, encoding="utf-8")).get("hooks", {})
cmds = [x.get("command", "") for ev in h.values() for m in ev for x in m.get("hooks", [])]
need = ["ship-gate.sh", "mcp-gate.sh", "active-card-context.sh", "session-start.sh"]
missing = [n for n in need if not any(c.startswith(flow) and n in c for c in cmds)]
stale = [c for c in cmds if any(n in c for n in need) and not c.startswith(flow)]
if missing or stale:
    print("missing:", missing, "old-flow hooks:", stale); sys.exit(1)
PY
  then ok "Claude hooks 指向本流程"; else fail "Claude hooks 不对（见上一行）：重跑 install/setup.sh"; fi
else
  warn "没有 .claude/settings.local.json（没装 Claude 接入层）"
fi
# Rules load when the skill starts a task; nothing may load them every session.
for f in CLAUDE.local.md DEVFLOW.local.md; do
  if grep -qs 'dev-flow（本工作区）' "$ROOT/$f"; then fail "${f} 是旧版的默认入口（重跑 install/setup.sh）"; fi
done
if [ -e "$ROOT/CLAUDE.local.md" ] && ! grep -qs 'dev-flow（本工作区）' "$ROOT/CLAUDE.local.md"; then
  warn "有 CLAUDE.local.md：每次会话都会加载，确认它不是另一套流程的入口"
fi
# The generated copy carries this repository's path, so it can go stale.
if [ -f "$HOME/.claude/skills/dev-flow/SKILL.md" ] && sed "s|{{FLOW}}|$DEVFLOW_HOME|g" "$DEVFLOW_HOME/install/SKILL.md.tmpl" | cmp -s - "$HOME/.agents/skills/dev-flow/SKILL.md"; then ok "dev-flow skill"
else warn "dev-flow skill 没注册或不是最新，没法用它开工：运行 $DEVFLOW_HOME/install/link-skill.sh"; fi

# omp
if [ -f "$ROOT/.omp/config.yml" ] && ! devflow_has_tool "$ROOT" omp; then
  warn "没装 omp 接入层（.omp/config.yml 不是本流程写的）"
elif [ -f "$ROOT/.omp/config.yml" ]; then
  if grep -q 'DEVFLOW.local.md' "$ROOT/.omp/config.yml"; then fail "omp 项目配置还在默认加载入口（重跑 install/setup.sh）"; fi
  grep -qF "$DEVFLOW_HOME/adapters/omp/dev-flow.ts" "$ROOT/.omp/config.yml" && ok "omp 扩展指向本流程" || fail "omp 扩展没有指向本流程（重跑 install/setup.sh）"
  command -v omp >/dev/null 2>&1 || warn "PATH 里没有 omp"
else
  warn "没有 omp 项目配置（没装 omp 接入层）"
fi

# agy
AGY_H="$ROOT/.agents/hooks.json"
if [ -f "$AGY_H" ] && ! devflow_has_tool "$ROOT" agy; then
  warn "没装 agy 接入层（.agents/hooks.json 不是本流程写的）"
elif [ -f "$AGY_H" ]; then
  if "$DEVFLOW_PY" - "$AGY_H" "$DEVFLOW_HOME" <<'PY'
import json, os, shlex, subprocess, sys
p, flow = sys.argv[1], sys.argv[2]
data = json.load(open(p, encoding="utf-8"))
df = data.get("dev-flow") if isinstance(data, dict) else None
if not isinstance(df, dict):
    print("missing dev-flow block in .agents/hooks.json"); sys.exit(1)
bridge = os.path.join(flow, "adapters/agy/hook.py")
cmds = []
for ev, entries in df.items():
    if not isinstance(entries, list):
        continue
    for item in entries:
        if not isinstance(item, dict):
            continue
        if "hooks" in item and isinstance(item["hooks"], list):
            for h in item["hooks"]:
                if isinstance(h, dict) and isinstance(h.get("command"), str):
                    cmds.append(h["command"])
        elif isinstance(item.get("command"), str):
            cmds.append(item["command"])
need = ["session-start", "pre-tool", "pre-invocation"]
missing = [n for n in need if not any(bridge in c and n in c for c in cmds)]
stale = [c for c in cmds if "adapters/agy/hook.py" in c and bridge not in c]
if missing or stale:
    print("missing:", missing, "old-flow hooks:", stale); sys.exit(1)
# The interpreter was written into the file at install time, so it can differ from DEVFLOW_PY now.
for py in sorted({shlex.split(c)[0] for c in cmds if bridge in c}):
    try: ok = subprocess.run([py, "-c", "import json"], capture_output=True).returncode == 0
    except OSError: ok = False
    if not ok:
        print("hook interpreter does not run:", py); sys.exit(1)
PY
  then ok "agy hooks 指向本流程"; else fail "agy hooks 不对（见上一行）：重跑 install/setup.sh"; fi
else
  warn "没有 .agents/hooks.json（没装 agy 接入层）"
fi

# Receipt: proof that a session actually ran the session-start hook here.
if [ -f "$STATE/receipt" ]; then ok "最近一次回执：$(cut -f1,2 "$STATE/receipt" | cut -c1-140)"
else warn "还没有回执：在这个工作区开一次会话后再跑 doctor"; fi

# Git hooks path: a team tool (husky, lefthook) changing it would silently disable any git hook.
HP="$(git -C "$ROOT" config --get core.hooksPath 2>/dev/null || true)"
[ -n "$HP" ] && ok "core.hooksPath = ${HP}（记下；被改掉时 git hook 会整个失效）" || ok "core.hooksPath 未设置"

[ "$FAILS" -eq 0 ] && echo "doctor: 全部通过" || echo "doctor: $FAILS 项失败"
[ "$FAILS" -eq 0 ]
