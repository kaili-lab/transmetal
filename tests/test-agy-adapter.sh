#!/bin/bash
# Unit tests for adapters/agy/hook.py with stubbed core hook scripts.
# No model and no real agy process here; real agy verification is run separately.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-agy.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT

H="$T/flow/scripts/hooks"
mkdir -p "$H"

cat > "$H/session-start.sh" <<SH
#!/bin/sh
cat > "$T/session-input"
printf '【dev-flow 回执】v1 · 工具 agy · 本工具不支持：x\n'
SH

cat > "$H/active-card-context.sh" <<'SH'
#!/bin/sh
cat >/dev/null
echo CHECKLIST
SH

cat > "$H/ship-gate.sh" <<SH
#!/bin/sh
IN="\$(cat)"
printf '%s\n' "\$IN" >> "$T/ship-inputs"
if printf '%s' "\$IN" | grep -qE 'git push|gh pr merge'; then
  echo "gate-said-no" >&2
  exit 2
fi
exit 0
SH

cat > "$H/mcp-gate.sh" <<SH
#!/bin/sh
IN="\$(cat)"
printf '%s\n' "\$IN" >> "$T/mcp-inputs"
if printf '%s' "\$IN" | grep -qE '__(merge_pull_request|create_pull_request|push_files)"'; then
  echo "mcp-said-no" >&2
  exit 2
fi
exit 0
SH

cat > "$H/project-hook.sh" <<SH
#!/bin/sh
EVENT="\$1"
IN="\$(cat)"
printf '%s\t%s\n' "\$EVENT" "\$IN" >> "$T/project-hooks"
if [ "\$EVENT" = "stop" ]; then
  echo "leftover server" >&2
  exit 2
fi
exit 0
SH

chmod +x "$H"/*.sh

DEVFLOW_HOME="$T/flow" /usr/bin/python3 - "$FLOW/adapters/agy/hook.py" "$T" <<'PY'
import json
import os
import subprocess
import sys

bridge, tmp = sys.argv[1], sys.argv[2]
passed = 0
failed = 0


def t(name: str, cond: bool) -> None:
    global passed, failed
    print(("  ok   " if cond else "  not ok  ") + name)
    if cond:
        passed += 1
    else:
        failed += 1


def call(event: str, payload) -> dict:
    raw = payload if isinstance(payload, str) else json.dumps(payload, ensure_ascii=False)
    r = subprocess.run(
        ["/usr/bin/python3", bridge, event],
        input=raw,
        text=True,
        capture_output=True,
    )
    assert r.returncode == 0, f"unexpected rc={r.returncode} stderr={r.stderr}"
    return json.loads(r.stdout)


# 1. SessionStart
out = call("session-start", {
    "cwd": tmp,
    "conversationId": "conv-42",
    "modelName": "gemini-test",
})
steps = out.get("injectSteps") or []
sm = (steps[0].get("systemMessage") or {}) if steps else {}
t("session-start 通过 user_markdown 显示回执且 systemMessage 为空",
  sm.get("systemMessage") == "" and "【dev-flow 回执】" in (sm.get("metadata") or {}).get("user_markdown", ""))
si = json.loads(open(os.path.join(tmp, "session-input"), encoding="utf-8").read())
t("session-start 传递 conversationId 和 modelName",
  si.get("session_id") == "conv-42" and si.get("model") == "gemini-test" and si.get("cwd") == tmp)

# 2. PreToolUse: run_command
out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {"name": "run_command", "args": {"CommandLine": "git push origin main"}},
})
t("pre-tool run_command 命中 ship-gate 返回 deny 并透传原因",
  out.get("decision") == "deny" and out.get("reason") == "gate-said-no")

out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {"name": "run_command", "args": {"CommandLine": "git status"}},
})
t("pre-tool run_command 放行时返回 decision=allow（交还默认策略，不越权 auto_approve）", out == {"decision": "allow"})

# 3. PreToolUse: MCP tools (call_mcp_tool and eager mcp_* naming)
out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {
        "name": "call_mcp_tool",
        "args": {"ServerName": "github", "ToolName": "merge_pull_request", "Arguments": {}},
    },
})
t("pre-tool call_mcp_tool 拦 merge_pull_request",
  out.get("decision") == "deny" and out.get("reason") == "mcp-said-no")

out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {"name": "mcp_github_create_pull_request", "args": {}},
})
t("pre-tool 单下划线 mcp_github_create_pull_request 规范化后拦截",
  out.get("decision") == "deny" and out.get("reason") == "mcp-said-no")

out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {"name": "mcp_github_list_pull_requests", "args": {}},
})
t("pre-tool 只读 MCP 工具放行", out == {"decision": "allow"})

# 4. PreToolUse: MCP tools carrying shell commands (e.g. run_checks / apply_edits verify)
out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {
        "name": "mcp_local-batch_fast_run_checks",
        "args": {"commands": [{"command": "pytest"}, {"command": "git push origin feat"}]},
    },
})
t("pre-tool 携带 commands 的 MCP 工具逐条经 ship-gate 拦截",
  out.get("decision") == "deny" and out.get("reason") == "gate-said-no")

out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {
        "name": "mcp_local-batch_fast_apply_edits",
        "args": {"edits": [], "verify": "gh pr merge 12"},
    },
})
t("pre-tool 携带 verify 的 MCP 工具经 ship-gate 拦截",
  out.get("decision") == "deny" and out.get("reason") == "gate-said-no")

out = call("pre-tool", {
    "cwd": tmp,
    "toolCall": {
        "name": "mcp_local-batch_fast_run_checks",
        "args": {"commands": [{"command": "pytest"}]},
    },
})
t("pre-tool 携带普通命令的 MCP 工具放行", out == {"decision": "allow"})

# 5. PreInvocation
out1 = call("pre-invocation", {"cwd": tmp, "invocationNum": 1})
s1 = (out1.get("injectSteps") or [{}])[0].get("systemMessage", {}).get("systemMessage")
t("pre-invocation invocationNum=1 注入 checklist", s1 == "CHECKLIST")

out2 = call("pre-invocation", {"cwd": tmp, "invocationNum": 2})
t("pre-invocation invocationNum=2 不重复注入", out2 == {})

# 6. PostToolUse
out = call("post-tool", {
    "cwd": tmp,
    "toolCall": {"name": "run_command", "args": {"CommandLine": "npm test"}},
})
ph = open(os.path.join(tmp, "project-hooks"), encoding="utf-8").read()
t("post-tool 转发给 project-hook 并返回空对象", out == {} and "post-tool\t" in ph)

# 7. Stop
out = call("stop", {"cwd": tmp, "terminationReason": "NO_TOOL_CALL", "continuationActive": False})
t("stop 收到退出码 2 返回 continue 和原因",
  out.get("decision") == "continue" and out.get("reason") == "leftover server")

out = call("stop", {"cwd": tmp, "terminationReason": "NO_TOOL_CALL", "continuationActive": True})
t("stop continuationActive=true 时不再续跑防死循环", out == {})

out = call("stop", {"cwd": tmp, "terminationReason": "USER_CANCELED", "continuationActive": False})
t("stop USER_CANCELED 时不拦截", out == {})

# 8. Malformed JSON fails open
out = call("pre-tool", "not-json")
t("坏 JSON 输入 fail-open 返回 decision=allow", out == {"decision": "allow"})

# 9. Gate script error: normal command fails open + audit, merge fails closed + audit
audit_file = os.path.join(tmp, "audit.log")
broken_env = os.environ.copy()
broken_env["DEVFLOW_HOME"] = os.path.join(tmp, "missing-flow")
broken_env["DEVFLOW_SHIP_GATE_AUDIT_LOG"] = audit_file

def call_broken(payload) -> dict:
    r = subprocess.run(
        ["/usr/bin/python3", bridge, "pre-tool"],
        input=json.dumps(payload, ensure_ascii=False),
        text=True,
        capture_output=True,
        env=broken_env,
    )
    assert r.returncode == 0, f"unexpected rc={r.returncode} stderr={r.stderr}"
    return json.loads(r.stdout)

out = call_broken({"cwd": tmp, "toolCall": {"name": "run_command", "args": {"CommandLine": "git status"}}})
t("门禁脚本缺失时普通命令 fail-open 返回 allow", out == {"decision": "allow"})

out = call_broken({"cwd": tmp, "toolCall": {"name": "run_command", "args": {"CommandLine": "gh pr merge 12"}}})
t("门禁脚本缺失时 gh pr merge 保持 deny", out.get("decision") == "deny")

out = call_broken({"cwd": tmp, "toolCall": {"name": "mcp_github_list_pull_requests", "args": {}}})
t("门禁脚本缺失时只读 MCP fail-open 返回 allow", out == {"decision": "allow"})

out = call_broken({"cwd": tmp, "toolCall": {"name": "mcp_github_merge_pull_request", "args": {}}})
t("门禁脚本缺失时 merge MCP 保持 deny", out.get("decision") == "deny")

audit_text = open(audit_file, encoding="utf-8").read() if os.path.exists(audit_file) else ""
t("门禁异常路径写入审计（含 allow 与 merge deny）",
  "allow:adapter-gate-error" in audit_text and "deny:adapter-merge-error" in audit_text)

print(f"PASS={passed} FAIL={failed}")
sys.exit(1 if failed else 0)
PY
