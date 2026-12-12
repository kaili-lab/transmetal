// dev-flow adapter for omp (oh-my-pi).
//
// install.sh names this file in <worktree>/.omp/config.yml (`extensions:`), so omp loads it
// in that worktree only. The user's global omp config is untouched.
//
// What it does (core/adapter-contract.md):
//   tool_call(bash)      -> feed the call to scripts/hooks/ship-gate.sh in the Claude
//                           PreToolUse JSON shape, including the bash tool's own `cwd`
//                           parameter; exit 2 -> block with the gate's own stderr.
//   tool_call(eval)      -> block when the code mentions push / PR / merge commands:
//                           eval runs outside the gate (seen in the old flow).
//   tool_call(github)    -> block: its PR operations would bypass the local gate.
//   session_start        -> write the receipt and show its first line in the omp footer.
//   before_agent_start   -> inject the per-turn checklist, once this session has started the flow.
//   session_stop         -> forward to the project's stop hook; exit 2 -> ask the
//                           agent to continue with the hook's message.
//   tool_result          -> forward to the project's post-tool hook (activity stamps).
//
// Fail posture: if a script cannot be run at all, allow (the gate itself is
// fail-open except merge; a broken adapter must not lock up work). Every script
// is spawned synchronously with a timeout; omp's own extension timeout does not
// fire while spawnSync blocks (seen in the old flow), so the timeout here is the
// real bound.
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const FLOW = process.env.DEVFLOW_HOME || join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const HOOKS = join(FLOW, "scripts", "hooks");
const GATE_TIMEOUT_MS = 20000;
const INJECT_TIMEOUT_MS = 10000;
// eval runs outside ship-gate.sh, so ship commands in its code are refused by text. Two
// shapes matter: shell text (`git -C dir push`) and argv arrays (['git','push'],
// execFile('git',['push'])). 2026-11-08 replay of 6063 real eval calls: the earlier
// "git anywhere, then push anywhere" pattern mostly hit `git show` + `list.push(x)`, and
// missed the array form of `gh pr create` and `gh pr merge`.
const Q = "['\"`]";
const SHIP_PATTERNS = [
  /\bgit(?:\s+(?:-[Cc]\s+\S+|--?[\w-]+(?:=\S+)?))*\s+push\b/,
  new RegExp(`${Q}git${Q}\\s*,\\s*\\[?(?:[^\\]]*?,\\s*)?${Q}push${Q}`),
  new RegExp(`\\w*git\\w*\\s*\\(\\s*\\[?\\s*${Q}push${Q}`, "i"),
  /\bgh(?:\s+(?:-R\s+\S+|--repo[=\s]\S+))*\s+pr\s+(?:create|edit|merge)\b/,
  new RegExp(`${Q}gh${Q}\\s*,\\s*\\[?(?:[^\\]]*?,\\s*)?${Q}pr${Q}\\s*,\\s*${Q}(?:create|edit|merge)${Q}`),
  /\bgh\s+api\b[^\n;]*\/pulls/,
  new RegExp(`${Q}gh${Q}\\s*,\\s*\\[?\\s*${Q}api${Q}[^\\]]*\\/pulls`),
  /mergePullRequest/,
];

function run(script: string, args: string[], payload: object, cwd: string, timeout: number) {
  try {
    const r = spawnSync(join(HOOKS, script), args, {
      input: JSON.stringify(payload),
      encoding: "utf8",
      cwd,
      env: { ...process.env, DEVFLOW_HOME: FLOW, DEVFLOW_CALLER: "omp" },
      timeout,
    });
    return { status: r.status, stdout: r.stdout || "", stderr: r.stderr || "", error: r.error };
  } catch (e) {
    return { status: null, stdout: "", stderr: "", error: e };
  }
}

// Same value omp puts in its bash tool's env as PI_SESSION_ID (measured 2026-12-02), which
// active-card.sh records as the card's owner.
function sessionId(ctx: any): string | undefined {
  try { return ctx?.sessionManager?.getSessionId?.() ?? ctx?.sessionId; } catch { return undefined; }
}

export default function (pi: any) {
  // The receipt is written at session start so doctor.sh and flow-start.sh can confirm the
  // adapter loaded. It goes to the footer only: with it in the model's context, the model
  // started the flow unasked (measured 2026-11-09). notify() this early is dropped because
  // the UI is not drawing yet (measured 2026-11-08).
  pi.on("session_start", (_event: any, ctx: any) => {
    const cwd = ctx?.cwd || process.cwd();
    // The event does not say whether this is a resume, but a resumed session keeps its id (measured
    // 2026-11-09). No id: treated as a new session.
    const session_id = sessionId(ctx);
    const text = run("session-start.sh", ["--tool", "omp"], { cwd, session_id }, cwd, INJECT_TIMEOUT_MS).stdout.trim();
    if (text) ctx?.ui?.setStatus?.("dev-flow", text.split("\n")[0].split(" · 本工具不支持")[0]);
  });

  pi.on("tool_call", (event: any, ctx: any) => {
    const sessionCwd = ctx?.cwd || process.cwd();
    const name = event?.toolName;
    if (name === "bash") {
      const input = event.input || {};
      const payload = {
        hook_event_name: "PreToolUse",
        tool_name: "Bash",
        tool_input: { command: String(input.command ?? ""), cwd: input.cwd ? String(input.cwd) : undefined },
        cwd: sessionCwd,
      };
      const r = run("ship-gate.sh", [], payload, sessionCwd, GATE_TIMEOUT_MS);
      if (r.status === 2) return { block: true, reason: r.stderr.trim() || "dev-flow ship-gate: denied" };
      return;
    }
    if (name === "eval") {
      const input = event.input ?? "";
      const code = typeof input?.code === "string" ? input.code : JSON.stringify(input).replace(/\\"/g, '"');
      if (SHIP_PATTERNS.some((p) => p.test(code))) {
        return { block: true, reason: "dev-flow: eval 工具里的 push / PR / merge 不经过 ship 门禁，被拦下。请改用 bash 工具执行，门禁会正常检查。" };
      }
      return;
    }
    if (name === "github") {
      return { block: true, reason: "dev-flow: github 工具的 PR 操作不经过 ship 门禁，本流程不用它。读 PR 用 bash 里的 gh pr view；写 PR 用 <flow>/scripts/pr-with-cleanup.sh。" };
    }
  });

  pi.on("before_agent_start", (_event: any, ctx: any) => {
    const cwd = ctx?.cwd || process.cwd();
    const c = run("active-card-context.sh", [], { cwd, session_id: sessionId(ctx) }, cwd, INJECT_TIMEOUT_MS).stdout.trim();
    if (!c) return;
    return { message: { customType: "dev-flow-context", content: c, display: false } };
  });

  pi.on("session_stop", (event: any, ctx: any) => {
    if (event?.stop_hook_active) return;
    const cwd = ctx?.cwd || process.cwd();
    const r = run("project-hook.sh", ["stop"], { cwd, stop_hook_active: false }, cwd, GATE_TIMEOUT_MS);
    if (r.status === 2) {
      const reason = (r.stderr.trim() || r.stdout.trim());
      if (reason) return { decision: "block", reason };
    }
  });

  pi.on("tool_result", (event: any, ctx: any) => {
    const cwd = ctx?.cwd || process.cwd();
    run("project-hook.sh", ["post-tool"], { cwd, tool_name: event?.toolName, tool_input: event?.input ?? {} }, cwd, INJECT_TIMEOUT_MS);
  });
}
