#!/usr/bin/env python3
"""Append one *outcome* row per reviewer-dispatch attempt (any transport).

Why this exists (2026-09-05 第 6 期复盘, old flow): the ledger only had codex-leg rows
written by codex-review-dispatch.py (old flow; removed here), with exit_code but no error text, and the
omp leg wrote nothing at all. Three "chain exhausted" events that period could not
be diagnosed afterwards — one turned out to be our own 600s watchdog killing a live
omp run, one was recorded as "402 余额不足" with no evidence (balance was fine).
So review-dispatch.sh now records every attempt it makes, with the classification
it applied and the first 300 chars of stderr, into the same ledger file.

Row shape (schema_version 2, kind "outcome"; codex-review-dispatch.py rows stay
schema 1 without `kind`, so both coexist and retro queries filter on `kind`):

  {"schema_version": 2, "kind": "outcome", "timestamp": "...Z", "task": ..., "role": ...,
   "transport": "omp|agy|claude|chain" (old rows may say codex), "model": ..., "attempt": N,
   "outcome": "success|timeout|quota|silent-retry|silent-dead|transient|other|exhausted",
   "exit_code": N|null, "duration_ms": N,
   "error_excerpt": "<原始 stderr 前 300 字符，换行/tab 换成空格，**尾部换行不保留**（shell 命令替换天然去掉）；成功行也带（py/codex 的非致命告警）>",
   "worktree": ...,
   "snapshot": "<分支>",            # 只在代码审查成功、且派发时的内容快照已落盘时出现（2026-12-12）
   "fallback_from": "<原候选>"}   # 只在这次尝试用的是本机替补表追加的同厂商替补时出现（2026-12-05）

`transient`（2026-10-14 新增）是**处理动作**标签，不是根因结论：它表示「本次尝试命中
TRANSIENT_RE（omp 腿专用）并因此启动了同通道的第二次尝试」。所以持续命中该类的失败会记成
`transient`(attempt 1) + `other`(attempt 2) + `exhausted`，第二行记 `other` 是正确行为而非漏记。

Contract: never raises to the caller (review-dispatch.sh wraps it in `|| true`);
appends under fcntl lock; unknown outcome names are
rejected so the vocabulary stays fixed for retro aggregation.
"""

import argparse
import datetime as dt
import fcntl
import json
import sys
from pathlib import Path

OUTCOMES = {"success", "timeout", "quota", "silent-retry", "silent-dead", "transient", "other", "exhausted"}
EXCERPT_MAX = 300


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--ledger", required=True)
    ap.add_argument("--task", required=True)
    ap.add_argument("--role", required=True)
    ap.add_argument("--transport", required=True)
    ap.add_argument("--model", required=True)
    ap.add_argument("--attempt", type=int, required=True)
    ap.add_argument("--outcome", required=True)
    ap.add_argument("--rc", default="")
    ap.add_argument("--duration-ms", type=int, default=0)
    ap.add_argument("--error-excerpt", default="")
    ap.add_argument("--worktree", default="")
    ap.add_argument("--fallback-from", default="")
    ap.add_argument("--snapshot", default="")
    a = ap.parse_args()
    if a.outcome not in OUTCOMES:
        print(f"dispatch-ledger: 未知 outcome {a.outcome!r}，允许值 {sorted(OUTCOMES)}", file=sys.stderr)
        return 64
    # 调用方按字节裁过的 stderr 可能在多字节字符中间断开；Python 用 surrogateescape 解码 argv，
    # 直接 json.dumps(ensure_ascii=False) 会 UnicodeEncodeError → 这一行丢失。
    # 先把代理字符替换成 U+FFFD，再按**字符**截到 300。
    raw = a.error_excerpt.encode("utf-8", "surrogateescape").decode("utf-8", "replace")
    # 契约是「原始 stderr 的前 300 个字符」：先截再把换行/tab 换成空格，不折叠、不 strip
    # （先 split 再截会把第 300 字符之后的内容挪进来，无法还原原文）。
    excerpt = raw[:EXCERPT_MAX].replace("\n", " ").replace("\t", " ")
    row = {
        "schema_version": 2,
        "kind": "outcome",
        "timestamp": dt.datetime.now(dt.timezone.utc).isoformat().replace("+00:00", "Z"),
        "task": a.task,
        "role": a.role,
        "transport": a.transport,
        "model": a.model,
        "attempt": a.attempt,
        "outcome": a.outcome,
        "exit_code": int(a.rc) if a.rc.strip().lstrip("-").isdigit() else None,
        "duration_ms": max(a.duration_ms, 0),
        "error_excerpt": excerpt,
        "worktree": a.worktree,
    }
    if a.fallback_from:
        row["fallback_from"] = a.fallback_from
    if a.snapshot:
        row["snapshot"] = a.snapshot
    path = Path(a.ledger)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as f:
        fcntl.flock(f.fileno(), fcntl.LOCK_EX)
        try:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")
            f.flush()
        finally:
            fcntl.flock(f.fileno(), fcntl.LOCK_UN)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # 旁路记录，绝不让派发因它失败
        print(f"dispatch-ledger: {exc}", file=sys.stderr)
        sys.exit(1)
