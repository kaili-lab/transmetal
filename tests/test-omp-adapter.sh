#!/bin/bash
# The omp adapter's own logic (adapters/omp/dev-flow.ts), loaded under node with a fake `pi`.
# No model and no omp here: whether omp really routes calls through it is a separate
# manual check against a real omp (adapters/omp/capabilities.md records the result).
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
command -v node >/dev/null 2>&1 || { echo "  skip  没有 node"; echo "PASS=0 FAIL=0"; exit 0; }
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-omp.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
H="$T/flow/scripts/hooks"; mkdir -p "$H"
cat > "$H/session-start.sh" <<SH
#!/bin/sh
cat > "$T/session-input"
printf '【dev-flow 回执】v1 · 工具 omp · 本工具不支持：x\n'
SH
cat > "$H/active-card-context.sh" <<SH
#!/bin/sh
cat > "$T/inject-input"
echo CHECKLIST
SH
printf '#!/bin/sh\ncat >/dev/null\necho gate-said-no >&2\nexit 2\n' > "$H/ship-gate.sh"
chmod +x "$H"/*.sh
cat > "$T/run.mts" <<TS
import ext from "$FLOW/adapters/omp/dev-flow.ts";
import { readFileSync } from "node:fs";
let pass = 0, fail = 0;
const t = (n: string, c: boolean) => { console.log((c ? "  ok   " : "  not ok  ") + n); c ? pass++ : fail++; };
const h: Record<string, any> = {};
ext({ on: (e: string, f: any) => { h[e] = f; } });
const notes: string[] = [];
const ctx = { cwd: "$T", sessionManager: { getSessionId: () => "sess-1" }, ui: { setStatus: (_k: string, m: string) => notes.push(m) } };
const ev = (code: string) => h.tool_call({ toolName: "eval", input: { language: "js", code } }, ctx)?.block === true;
for (const [n, c] of [
  ["shell 文本 git push", "await Bun.\$\`git push origin x\`"],
  ["git -C 目录 push", "sh('git -C /a/b push origin x')"],
  ["数组 git push", "Bun.spawnSync(['git','push','origin','x'])"],
  ["数组带 -C 的 git push", "Bun.spawnSync(['git','-C',d,'push'])"],
  ["双引号数组 git push", 'subprocess.run(["git", "push"])'],
  ["execFile 形式 git push", "execFileSync('git',['push','origin','x'])"],
  ["包装函数 git push", "await flowGit(['push','origin','x'])"],
  ["内层 bash 的 gh pr create", "await tool.bash({command:'gh pr create --fill'})"],
  ["数组 gh pr create", "Bun.spawnSync(['gh','pr','create','--fill'])"],
  ["数组 gh pr merge", "Bun.spawnSync(['gh','pr','merge','1'])"],
  ["带 -R 的 gh pr merge", "sh('gh -R a/b pr merge 1')"],
  ["带 -R 的数组 gh pr merge", "Bun.spawnSync(['gh','-R','a/b','pr','merge','1'])"],
  ["gh api 写 pulls", "sh('gh api repos/a/b/pulls -f title=x')"],
  ["mergePullRequest", "call('mergePullRequest')"],
] as [string, string][]) t("eval 拦：" + n, ev(c));
for (const [n, c] of [
  ["git show 加数组 push", "Bun.spawnSync(['git','show','HEAD']); list.push(1)"],
  ["浏览器加数组 push", "await browser.open({url:'http://x'}); list.push(1)"],
  ["提示词里的 push 字样", "const p = 'git 只读，未授权 push'; print(p)"],
  ["git diff 和 gh pr view", "sh('git diff HEAD'); sh('gh pr view 1')"],
] as [string, string][]) t("eval 放行：" + n, !ev(c));
t("bash 交给 ship-gate，退出码 2 就拦", h.tool_call({ toolName: "bash", input: { command: "git push" } }, ctx)?.reason === "gate-said-no");
t("github 工具整个拦掉", h.tool_call({ toolName: "github", input: {} }, ctx)?.block === true);
h.session_start({}, ctx);
t("会话开始在状态栏显示回执，去掉不支持项", notes.length === 1 && notes[0] === "【dev-flow 回执】v1 · 工具 omp");
const a = h.before_agent_start({}, ctx)?.message;
t("把会话 id 传给 session-start，恢复的会话才认得出来", JSON.parse(readFileSync("$T/session-input", "utf8")).session_id === "sess-1");
t("回执不进模型上下文，第一轮也只注入清单", a?.content === "CHECKLIST");
t("每轮注入也带上会话 id，只给定卡的会话注入", JSON.parse(readFileSync("$T/inject-input", "utf8")).session_id === "sess-1");
const b = h.before_agent_start({}, ctx)?.message;
t("后面几轮只注入清单", b?.content === "CHECKLIST");
console.log("PASS=" + pass + " FAIL=" + fail);
process.exit(fail ? 1 : 0);
TS
DEVFLOW_HOME="$T/flow" node --experimental-strip-types --no-warnings "$T/run.mts"
