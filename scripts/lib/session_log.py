"""Read the session records Claude Code and omp write themselves.

    Claude Code  ~/.claude/projects/<slug>/<id>.jsonl      + <id>/subagents/*.jsonl
    omp          ~/.omp/agent/sessions/<slug>/<time>_<id>.jsonl + the folder of the
                 same name, one .jsonl per subagent (nested ones included)

Neither format is documented; both were read off real files (omp 19.0.0 and
Claude Code, 2026-12-12). Shared by session-cost.py (tokens, money) and
stage-split.py (who the time was spent on). Other tools have no such record.
"""

from __future__ import annotations

import glob
import json
import os
from datetime import datetime

# Tools that block until the user answers.
ASK_TOOLS = {"AskUserQuestion", "ExitPlanMode", "ask"}


class SessionNotFound(Exception):
    pass


def current_session():
    """This shell's session id, or None. Both ids are present when omp was started from a
    Claude Code shell; the Claude one is then inherited, so omp's wins (as in active-card.sh)."""
    return os.environ.get("PI_SESSION_ID") or os.environ.get("CLAUDE_CODE_SESSION_ID") or None


def find_session_file(session_id):
    sid = glob.escape(session_id)
    hits = (glob.glob(os.path.expanduser(f"~/.claude/projects/*/{sid}.jsonl"))
            + glob.glob(os.path.expanduser(f"~/.omp/agent/sessions/*/*_{sid}.jsonl")))
    if not hits:
        raise SessionNotFound(f"找不到会话 {session_id} 的记录")
    return max(hits, key=os.path.getmtime)


def subagent_files(main_path):
    return sorted(glob.glob(glob.escape(main_path[: -len(".jsonl")]) + "/**/*.jsonl", recursive=True))


def parse_ts(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def read_jsonl(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                rec = json.loads(line)
            except ValueError:
                continue
            if isinstance(rec, dict):
                yield rec


def blocks(record):
    content = (record.get("message") or {}).get("content")
    return [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []


def is_assistant(record):
    return (record.get("type") == "assistant"                                     # Claude Code
            or (record.get("message") or {}).get("role") == "assistant")           # omp


def tool_calls(record):
    """(call id, tool name, input) of every tool call in an assistant record."""
    out = []
    for b in blocks(record):
        if b.get("type") == "tool_use":
            out.append((b.get("id"), b.get("name"), b.get("input") or {}))
        elif b.get("type") == "toolCall":
            out.append((b.get("id"), b.get("name"), b.get("arguments") or {}))
    return out


def tool_results(record):
    """Ids of the calls this record answers."""
    msg = record.get("message") or {}
    if msg.get("role") == "toolResult":
        return [msg.get("toolCallId")]
    return [b.get("tool_use_id") for b in blocks(record) if b.get("type") == "tool_result"]


def _text(record):
    content = (record.get("message") or {}).get("content")
    if isinstance(content, str):
        return content
    return next((b.get("text") or "" for b in blocks(record) if b.get("type") == "text"), "")


def is_human(record):
    """A message the user sent, as opposed to one the tool injected under the user role."""
    msg = record.get("message") or {}
    if msg.get("role") != "user":
        return False
    if record.get("type") == "message":                                            # omp
        return msg.get("attribution", "user") == "user"
    origin = record.get("origin")
    if isinstance(origin, dict) and origin.get("kind") != "human":                 # task notifications, peers
        return False
    return not (record.get("isMeta") or record.get("isSidechain") or record.get("isCompactSummary")
                or tool_results(record))


def human_gaps(paths):
    """(gaps, first, last): the stretches spent waiting for the user, as (start, end) epoch
    seconds, and when the records begin and end (None, None when they hold no events).

    A gap runs from the agent stopping (a reply without a tool call, or an interruption) to
    the user's next message, or from a question tool's call to its answer. A permission prompt
    leaves no trace of its own, so that wait counts as agent time. Sessions are merged into
    one timeline: between two relayed sessions the gap is the user's too. Gaps of sessions that
    ran side by side may overlap; the caller must not add those up twice.
    """
    events = []
    for path in paths:
        for rec in read_jsonl(path):
            if not rec.get("timestamp") or not isinstance(rec.get("message"), dict):
                continue
            try:
                events.append((parse_ts(rec["timestamp"]).timestamp(), rec))
            except (TypeError, ValueError):
                continue
    if not events:
        return [], None, None
    events.sort(key=lambda e: e[0])
    gaps, asked, stopped = [], {}, None
    for t, rec in events:
        if is_assistant(rec):
            calls = tool_calls(rec)
            stopped = None if calls else t
            asked.update({cid: t for cid, name, _ in calls if name in ASK_TOOLS})
        elif is_human(rec):
            if _text(rec).startswith("[Request interrupted by user"):
                stopped = t
                continue
            if stopped is not None:
                gaps.append((stopped, t))
            stopped = None
        else:
            for cid in tool_results(rec):
                stopped = None
                if cid in asked:
                    gaps.append((asked.pop(cid), t))
    return gaps, events[0][0], events[-1][0]
