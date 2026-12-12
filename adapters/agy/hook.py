#!/usr/bin/env python3
"""dev-flow adapter for Antigravity (agy).

install.sh writes `<worktree>/.agents/hooks.json`, pointing Antigravity's
lifecycle hooks at this bridge script. The user's global `~/.gemini/config/`
is untouched.

Events (core/adapter-contract.md):
  session-start   -> scripts/hooks/session-start.sh --tool agy;
                     renders receipt via metadata.user_markdown with empty
                     systemMessage so the model never reads it.
  pre-tool        -> run_command -> scripts/hooks/ship-gate.sh (exit 2 -> deny);
                     mcp_* / call_mcp_tool -> scripts/hooks/mcp-gate.sh, plus
                     ship-gate.sh for MCP tools carrying shell commands
                     (e.g. run_checks.commands, apply_edits.verify).
  pre-invocation  -> scripts/hooks/active-card-context.sh on invocationNum == 1.
  post-tool       -> scripts/hooks/project-hook.sh post-tool.
  stop            -> scripts/hooks/project-hook.sh stop (exit 2 -> continue).

Fail posture: internal errors fail open ({"decision": "allow"} for pre-tool,
{} otherwise) so a broken adapter never locks up work (merge/push enforcement
lives inside ship-gate.sh / mcp-gate.sh).
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path
from typing import Any

FLOW = os.environ.get("DEVFLOW_HOME") or str(Path(__file__).resolve().parent.parent.parent)
HOOKS = os.path.join(FLOW, "scripts", "hooks")
GATE_TIMEOUT_S = 15.0
PRE_TOOL_BUDGET_S = 15.0  # < install.sh's 20s host timeout so JSON always flushes
INJECT_TIMEOUT_S = 10

MCP_MERGE_ACTIONS = (
    "merge_pull_request",
    "merge_merge_request",
    "accept_merge_request",
    "enable_pull_request_auto_merge",
    "enable_auto_merge",
)

_GH_MERGE_RE = re.compile(r"(^|[;&|\s])gh\s+pr\s+merge(\s|$)")
_GH_API_MERGE_RE = re.compile(r"(^|[;&|\s])gh\s+api(\s+\S+)*\s+\S*/pulls/[0-9]+/merge([\s?]|$)")
_GH_GQL_RE = re.compile(r"(^|[;&|\s])gh\s+api\s+graphql(\s|$)")
_GH_GQL_MERGE_RE = re.compile(r"(mergePullRequest|enablePullRequestAutoMerge)")

# Plain action names checked by scripts/hooks/mcp-gate.sh.
# Antigravity names eager MCP tools with single underscores (mcp_<server>_<tool>),
# whereas mcp-gate.sh splits on `__`. Matching these suffixes lets us normalize
# into `mcp__<server>__<action>` and reuse mcp-gate.sh's audit + deny contract.
MCP_GATED_ACTIONS = (
    "merge_pull_request",
    "merge_merge_request",
    "accept_merge_request",
    "enable_pull_request_auto_merge",
    "enable_auto_merge",
    "create_pull_request_with_copilot",
    "create_pull_request",
    "update_pull_request_branch",
    "update_pull_request",
    "create_merge_request",
    "update_merge_request",
    "save_merge_request",
    "push_files",
    "create_or_update_file",
    "delete_file",
    "add_commit",
)


def read_stdin_json() -> dict[str, Any]:
    try:
        raw = sys.stdin.read()
        if not raw.strip():
            return {}
        obj = json.loads(raw)
        return obj if isinstance(obj, dict) else {}
    except Exception:
        return {}


def resolve_cwd(data: dict[str, Any]) -> str:
    cwd = data.get("cwd")
    if isinstance(cwd, str) and cwd:
        return cwd
    ws = data.get("workspacePaths")
    if isinstance(ws, list) and ws and isinstance(ws[0], str) and ws[0]:
        return ws[0]
    return os.getcwd()


def run_hook(script: str, args: list[str], payload: dict[str, Any], cwd: str, timeout: float) -> tuple[int | None, str, str]:
    if timeout <= 0.2:
        return None, "", "adapter budget exhausted"
    env = os.environ.copy()
    env["DEVFLOW_HOME"] = FLOW
    env["DEVFLOW_CALLER"] = "agy"
    try:
        r = subprocess.run(
            [os.path.join(HOOKS, script), *args],
            input=json.dumps(payload, ensure_ascii=False),
            text=True,
            capture_output=True,
            cwd=cwd if os.path.isdir(cwd) else None,
            env=env,
            timeout=timeout,
        )
        return r.returncode, r.stdout or "", r.stderr or ""
    except Exception:
        return None, "", ""


def is_merge_command(cmd: str) -> bool:
    if not cmd:
        return False
    if _GH_MERGE_RE.search(cmd) or _GH_API_MERGE_RE.search(cmd):
        return True
    return bool(_GH_GQL_RE.search(cmd) and _GH_GQL_MERGE_RE.search(cmd))


def is_merge_mcp(mcp_name: str) -> bool:
    if not mcp_name.startswith("mcp__"):
        return False
    action = mcp_name.rsplit("__", 1)[-1].lower()
    return action in MCP_MERGE_ACTIONS


def audit_gate_error(decision: str, cwd: str, detail: str) -> None:
    state_dir = os.environ.get("DEVFLOW_STATE_DIR") or os.path.expanduser("~/.local/state/dev-flow")
    audit_log = os.environ.get("DEVFLOW_SHIP_GATE_AUDIT_LOG") or os.path.join(state_dir, "ship-gate-audit.log")
    try:
        os.makedirs(os.path.dirname(audit_log), exist_ok=True)
        flat = detail.replace("\n", " ").replace("\t", " ")
        ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        with open(audit_log, "a", encoding="utf-8") as f:
            f.write(f"{ts}\t{decision}\t{cwd or '?'}\t{flat}\tagy\n")
    except Exception:
        pass


def emit(obj: dict[str, Any]) -> int:
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    return 0


def handle_session_start(data: dict[str, Any]) -> int:
    cwd = resolve_cwd(data)
    payload: dict[str, Any] = {"cwd": cwd}
    sid = data.get("conversationId")
    if isinstance(sid, str) and sid:
        payload["session_id"] = sid
    model = data.get("modelName")
    if isinstance(model, str) and model:
        payload["model"] = model
    _, stdout, _ = run_hook("session-start.sh", ["--tool", "agy"], payload, cwd, INJECT_TIMEOUT_S)
    line = stdout.strip()
    if not line:
        return emit({})
    # Empty systemMessage + metadata.user_markdown renders inline for the user
    # without sending any text to the model (core/adapter-contract.md §5).
    return emit({
        "injectSteps": [
            {
                "systemMessage": {
                    "systemMessage": "",
                    "metadata": {"user_markdown": line},
                }
            }
        ]
    })


def normalize_mcp_name(name: str, args: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    if name == "call_mcp_tool":
        server = str(args.get("ServerName") or "unknown")
        tool = str(args.get("ToolName") or "")
        inner = args.get("Arguments")
        return f"mcp__{server}__{tool}", inner if isinstance(inner, dict) else {}
    if name.startswith("mcp__"):
        return name, args
    if name.startswith("mcp_"):
        lower = name.lower()
        for action in MCP_GATED_ACTIONS:
            suffix = "_" + action
            if lower.endswith(suffix):
                prefix = name[4 : -len(suffix)] or "agy"
                return f"mcp__{prefix}__{action}", args
        return "mcp__" + name[4:], args
    return name, args


def extract_mcp_shell_commands(args: dict[str, Any]) -> list[tuple[str, str]]:
    out: list[tuple[str, str]] = []
    default_cwd = args.get("cwd") if isinstance(args.get("cwd"), str) else ""
    cmds = args.get("commands")
    if isinstance(cmds, list):
        for item in cmds:
            if isinstance(item, dict) and isinstance(item.get("command"), str) and item["command"].strip():
                item_cwd = item.get("cwd") if isinstance(item.get("cwd"), str) else default_cwd
                out.append((item["command"], item_cwd))
    verify = args.get("verify")
    if isinstance(verify, str) and verify.strip():
        out.append((verify, default_cwd))
    return out


def gate_shell_command(cmd: str, call_cwd: str, session_cwd: str, deadline: float) -> dict[str, Any] | None:
    tool_input: dict[str, Any] = {"command": cmd}
    if call_cwd:
        tool_input["cwd"] = call_cwd
    payload = {
        "hook_event_name": "PreToolUse",
        "tool_name": "Bash",
        "tool_input": tool_input,
        "cwd": session_cwd,
    }
    rc, _, stderr = run_hook("ship-gate.sh", [], payload, session_cwd, deadline - time.monotonic())
    if rc == 2:
        return {"decision": "deny", "reason": stderr.strip() or "dev-flow ship-gate: denied"}
    if rc != 0:
        if is_merge_command(cmd):
            audit_gate_error("deny:adapter-merge-error", session_cwd, cmd)
            return {"decision": "deny", "reason": "dev-flow agy adapter: ship-gate 检查出错，按契约拒绝 merge 操作"}
        audit_gate_error("allow:adapter-gate-error", session_cwd, cmd)
    return None


def _looks_like_merge_payload(data: dict[str, Any]) -> tuple[bool, str]:
    tc = data.get("toolCall")
    if not isinstance(tc, dict):
        return False, ""
    name = str(tc.get("name") or "")
    args = tc.get("args") if isinstance(tc.get("args"), dict) else {}
    if name == "run_command":
        cmd = args.get("CommandLine") if "CommandLine" in args else args.get("command", "")
        if isinstance(cmd, str) and is_merge_command(cmd):
            return True, cmd
    if name == "call_mcp_tool" or name.startswith("mcp_"):
        mcp_name, mcp_args = normalize_mcp_name(name, args)
        if is_merge_mcp(mcp_name):
            return True, mcp_name
        for cmd, _ in extract_mcp_shell_commands(mcp_args):
            if is_merge_command(cmd):
                return True, cmd
    return False, ""


def handle_pre_tool(data: dict[str, Any]) -> int:
    deadline = time.monotonic() + PRE_TOOL_BUDGET_S
    cwd = resolve_cwd(data)
    tc = data.get("toolCall")
    if not isinstance(tc, dict):
        return emit({"decision": "allow"})
    name = str(tc.get("name") or "")
    args = tc.get("args") if isinstance(tc.get("args"), dict) else {}

    if name == "run_command":
        cmd = args.get("CommandLine") if "CommandLine" in args else args.get("command", "")
        call_cwd = args.get("Cwd") or args.get("cwd") or ""
        if isinstance(cmd, str) and cmd:
            denied = gate_shell_command(cmd, str(call_cwd) if call_cwd else "", cwd, deadline)
            if denied:
                return emit(denied)
        return emit({"decision": "allow"})

    if name == "call_mcp_tool" or name.startswith("mcp_"):
        mcp_name, mcp_args = normalize_mcp_name(name, args)
        rc, _, stderr = run_hook("mcp-gate.sh", [], {"tool_name": mcp_name, "cwd": cwd}, cwd, deadline - time.monotonic())
        if rc == 2:
            return emit({"decision": "deny", "reason": stderr.strip() or "dev-flow mcp-gate: denied"})
        if rc != 0:
            if is_merge_mcp(mcp_name):
                audit_gate_error("deny:adapter-merge-error", cwd, mcp_name)
                return emit({"decision": "deny", "reason": f"dev-flow agy adapter: mcp-gate 检查出错，按契约拒绝 merge 工具（{mcp_name}）"})
            audit_gate_error("allow:adapter-gate-error", cwd, mcp_name)
        for cmd, call_cwd in extract_mcp_shell_commands(mcp_args):
            denied = gate_shell_command(cmd, call_cwd, cwd, deadline)
            if denied:
                return emit(denied)
        return emit({"decision": "allow"})

    return emit({"decision": "allow"})


def handle_pre_invocation(data: dict[str, Any]) -> int:
    # PreInvocation fires before every model call within a turn (invocationNum 1, 2, ...).
    # Inject once per turn to match Claude's UserPromptSubmit / omp's before_agent_start.
    inv = data.get("invocationNum")
    if inv is not None and inv != 1:
        return emit({})
    cwd = resolve_cwd(data)
    _, stdout, _ = run_hook("active-card-context.sh", [], {"cwd": cwd}, cwd, INJECT_TIMEOUT_S)
    content = stdout.strip()
    if not content:
        return emit({})
    return emit({
        "injectSteps": [
            {
                "systemMessage": {
                    "systemMessage": content,
                }
            }
        ]
    })


def handle_post_tool(data: dict[str, Any]) -> int:
    cwd = resolve_cwd(data)
    tc = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else {}
    payload = {
        "cwd": cwd,
        "tool_name": tc.get("name") or "",
        "tool_input": tc.get("args") if isinstance(tc.get("args"), dict) else {},
    }
    run_hook("project-hook.sh", ["post-tool"], payload, cwd, INJECT_TIMEOUT_S)
    return emit({})


def handle_stop(data: dict[str, Any]) -> int:
    if data.get("continuationActive"):
        return emit({})
    if data.get("terminationReason") in ("USER_CANCELED", "ERROR"):
        return emit({})
    cwd = resolve_cwd(data)
    rc, stdout, stderr = run_hook("project-hook.sh", ["stop"], {"cwd": cwd, "stop_hook_active": False}, cwd, GATE_TIMEOUT_S)
    if rc == 2:
        reason = stderr.strip() or stdout.strip()
        if reason:
            return emit({"decision": "continue", "reason": reason})
    return emit({})


HANDLERS = {
    "session-start": handle_session_start,
    "pre-tool": handle_pre_tool,
    "pre-invocation": handle_pre_invocation,
    "post-tool": handle_post_tool,
    "stop": handle_stop,
}


def main() -> int:
    if len(sys.argv) < 2 or sys.argv[1] not in HANDLERS:
        return emit({})
    event = sys.argv[1]
    data = read_stdin_json()
    try:
        return HANDLERS[event](data)
    except Exception:
        if event == "pre-tool":
            is_merge, detail = _looks_like_merge_payload(data)
            if is_merge:
                audit_gate_error("deny:adapter-merge-error", resolve_cwd(data), detail)
                return emit({"decision": "deny", "reason": "dev-flow agy adapter: 内部异常，按契约拒绝 merge 操作"})
            audit_gate_error("allow:adapter-exception", resolve_cwd(data), str(data.get("toolCall") or ""))
            return emit({"decision": "allow"})
        return emit({})


if __name__ == "__main__":
    raise SystemExit(main())
