#!/usr/bin/env python3
"""Split stage time into where it went (2026-12-05).

    stage-split.py --worktree PATH [--branch KEY] [--ledger FILE]
                   [--session ID ...] [--session-file FILE ...] [--json]

In one task the review stage measured 52 minutes while the dispatch ledger summed
to 5.4. Nothing said whether the rest was fixing, waiting or running suites. This
reads three logs the scripts already write, so nobody records anything by hand:

  $GIT_DIR/dev-flow/stage-marks.log      stage-mark.sh, one line per stage entry
  $GIT_DIR/dev-flow/suite-runs.log       suite-ack.sh run, one line per full-suite run
  $DEVFLOW_STATE_DIR/reviewer-dispatches.jsonl   review-dispatch.sh, one row per attempt

Prints per stage: wall minutes; for review, the reviewer-model time inside it
(dispatch attempts of this worktree, clipped to the stage) and the remainder
(fixing / waiting); full-suite minutes and their share of the task's wall time.
`--json` prints the timing fields metrics-append.py accepts: `wall_min`, `agent_min`,
`wait_min`, `away_min`, `stages`, `review_model_min`, `suite_min`; null when not measurable.

agent / wait / away split the same wall time by who it was spent on (core/metrics.md), read
from the session record (default: this shell's session; lib/session_log.py says which tools
have one). Pass every session of a relayed task. They are null when the record does not
cover the whole task: the uncovered part would silently count as agent time.

A stage ends at the next stage mark; the last one ends at the latest event seen
(mark, dispatch, suite run). Only marks of one branch are used (default: the
worktree's current branch), so earlier tasks in a long-lived worktree are skipped.
Exception: a task branch is cut after intake, so the intake (and solution) marks right
before the branch's first mark sit on whatever branch was checked out then; they are
this task's and are included, back to the nearest intake.
"""
import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
from session_log import SessionNotFound, current_session, find_session_file, human_gaps  # noqa: E402

AWAY_SEC = 15 * 60   # a longer gap means the user was away, not thinking (the old flow's threshold)
COVER_SEC = 60       # slack between a command's own log line and its session record
MARK = re.compile(r"^\[stage-mark\] (\S+) (\S+) branch=(\S+)")
SUITE = re.compile(r"^\[suite-run\] (\S+) start=(\S+) secs=(\d+) rc=(\S+) branch=(\S+)")


def ts(s):
    try:
        return dt.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def git(root, *a):
    return subprocess.run(["git", "-C", root, *a], check=True, capture_output=True, text=True).stdout.strip()


def overlap(a0, a1, b0, b1):
    return max(0.0, min(a1, b1) - max(a0, b0))


def human_time(a, start, last):
    """(wait seconds, away seconds) inside [start, last], or (None, reason)."""
    try:
        paths = a.session_file + [find_session_file(s) for s in a.session]
        if not paths:
            sid = current_session()
            if not sid:
                return None, "拿不到会话标识"
            paths = [find_session_file(sid)]
        gaps, first, end = human_gaps(paths)
    except (SessionNotFound, OSError) as exc:
        return None, str(exc)
    if first is None or first > start + COVER_SEC or end < last - COVER_SEC:
        return None, "会话记录没有覆盖整个任务（接力的任务要用 --session 把每个会话都传进来）"
    wait = away = 0.0
    counted = start   # gaps of parallel sessions can overlap; count each minute once
    for g0, g1 in sorted(gaps):
        inside = overlap(counted, last, g0, g1)
        counted = max(counted, g1)
        if g1 - g0 > AWAY_SEC:
            away += inside
        else:
            wait += inside
    return (wait, away), None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--worktree", required=True)
    ap.add_argument("--branch")
    ap.add_argument("--ledger")
    ap.add_argument("--session", action="append", default=[])
    ap.add_argument("--session-file", action="append", default=[])
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    try:
        root = git(a.worktree, "rev-parse", "--show-toplevel")
        state = os.path.join(git(a.worktree, "rev-parse", "--absolute-git-dir"), "dev-flow")
        branch = a.branch or (git(root, "symbolic-ref", "-q", "--short", "HEAD") or "").replace("/", "_").replace(" ", "_")
    except subprocess.CalledProcessError:
        print("stage-split: 不是 git 工作区", file=sys.stderr)
        return 2
    ledger = a.ledger or os.path.join(
        os.environ.get("DEVFLOW_STATE_DIR", os.path.expanduser("~/.local/state/dev-flow")), "reviewer-dispatches.jsonl")

    logged, marks = [], []
    try:
        for line in open(os.path.join(state, "stage-marks.log"), encoding="utf-8", errors="replace"):
            m = MARK.match(line)
            if m and ts(m.group(2)) is not None:
                logged.append((ts(m.group(2)), m.group(1), m.group(3)))
    except OSError:
        pass
    logged.sort(key=lambda x: x[0])
    first = next((i for i, x in enumerate(logged) if x[2] == branch), None)
    if first is not None:
        marks = [(t, name) for t, name, b in logged if b == branch]
        while marks[0][1] != "intake" and first > 0 and logged[first - 1][1] in ("intake", "solution"):
            first -= 1
            marks.insert(0, logged[first][:2])
    if not marks:
        print(f"stage-split: 分支 {branch} 没有阶段打点（stage-marks.log），算不了", file=sys.stderr)
        if a.json:
            print(json.dumps(dict.fromkeys(("wall_min", "agent_min", "wait_min", "away_min",
                                            "stages", "review_model_min", "suite_min"))))
        return 1
    start = marks[0][0]

    suites = []
    try:
        for line in open(os.path.join(state, "suite-runs.log"), encoding="utf-8", errors="replace"):
            m = SUITE.match(line)
            if m and m.group(5) == branch and ts(m.group(2)) is not None and ts(m.group(2)) >= start:
                t0 = ts(m.group(2))
                suites.append((t0, t0 + int(m.group(3)), m.group(1), m.group(4)))
    except OSError:
        pass

    dispatches = []
    ledger_ok = os.path.exists(ledger)
    if ledger_ok:
        for line in open(ledger, encoding="utf-8", errors="replace"):
            try:
                r = json.loads(line)
            except ValueError:
                continue
            if r.get("kind") != "outcome" or r.get("transport") == "chain":
                continue
            wt = r.get("worktree") or ""
            try:
                same = wt and os.path.samefile(wt, root)
            except OSError:
                same = os.path.normpath(wt) == os.path.normpath(root)
            end = ts(r.get("timestamp", ""))
            if not same or end is None or end < start:
                continue
            dispatches.append((end - (r.get("duration_ms") or 0) / 1000.0, end, r.get("role", "?")))

    last = max([marks[-1][0]] + [s[1] for s in suites] + [d[1] for d in dispatches])
    spans = []
    for i, (t, name) in enumerate(marks):
        spans.append((name, t, marks[i + 1][0] if i + 1 < len(marks) else last))

    stages = {}
    review_wall = review_model = review_suite = 0.0
    for name, t0, t1 in spans:
        stages[name] = stages.get(name, 0.0) + (t1 - t0)
        if name == "review":
            review_wall += t1 - t0
            review_model += sum(overlap(t0, t1, d0, d1) for d0, d1, _ in dispatches)
            review_suite += sum(overlap(t0, t1, s0, s1) for s0, s1, _, _ in suites)
    wall = last - start
    suite_total = sum(s1 - s0 for s0, s1, _, _ in suites)
    mins = lambda sec: int(round(sec / 60.0))
    human, why = human_time(a, start, last)
    wait_min = away_min = agent_min = None
    if human:  # capped and derived after rounding, so the three always add up to wall_min
        away_min = min(mins(human[1]), mins(wall))
        wait_min = min(mins(human[0]), mins(wall) - away_min)
        agent_min = mins(wall) - away_min - wait_min

    if a.json:
        print(json.dumps({
            "wall_min": mins(wall), "agent_min": agent_min, "wait_min": wait_min, "away_min": away_min,
            "stages": {k: mins(v) for k, v in stages.items()},
            "review_model_min": mins(review_model) if ledger_ok and "review" in stages else None,
            "suite_min": mins(suite_total),
        }, ensure_ascii=False))
        return 0
    print(f"[stage-split] 分支 {branch}，墙钟 {mins(wall)} 分钟（首个打点到最后一个事件）")
    if human:
        print(f"  其中 agent 在跑 {agent_min} 分钟，等用户 {wait_min} 分钟（单次 ≤ 15 分钟），用户离开 {away_min} 分钟")
    else:
        print(f"  等人时间算不了：{why}")
    for k, v in stages.items():
        print(f"  {k}: {mins(v)} 分钟")
    if "review" in stages:
        if ledger_ok:
            print(f"  review 拆解：审查模型实际耗时 {mins(review_model)} 分钟，修复 / 等待 {mins(max(review_wall - review_model, 0))} 分钟"
                  f"（其中与全量回归重叠 {mins(review_suite)} 分钟；全量可以和审查同时跑，两者不相减）")
        else:
            print(f"  review 拆解：没有派发台账 {ledger}，算不了")
    share = f"，占墙钟 {suite_total / wall * 100:.0f}%" if wall > 0 else ""
    print(f"  全量回归：{len(suites)} 次，共 {mins(suite_total)} 分钟{share}")
    for s0, s1, name, rc in suites:
        print(f"    {name} {mins(s1 - s0)} 分钟 rc={rc}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
