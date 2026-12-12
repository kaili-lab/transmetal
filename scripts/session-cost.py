#!/usr/bin/env python3
"""统计一次会话的 token 数，并按阶段折算成 API 标价美元。

只读 Claude Code 和 omp 自己写的会话记录（位置和格式见 lib/session_log.py）。
其它工具没有这类记录：--json 输出全 null、退出码 1，照抄进 timing 即可（core/metrics.md）。

用法：
  session-cost.py                       当前会话（PI_SESSION_ID，没有再取 CLAUDE_CODE_SESSION_ID）
  session-cost.py --session <uuid>      指定会话
  session-cost.py --file <path.jsonl>   直接指定会话记录
  两个参数都可以重复给，结果相加：一个任务分在几个会话里做（接力）时，
  把这几个会话一起传进来；每个会话按它自己的打点切阶段。
  --since / --until <ISO 时间>           只算这段时间（一个会话里做了几个任务时用）
  --as-model <模型 ID>                   全部请求改按这个模型的价格算。用来比较不同时期的任务：
                                        例如旧任务跑在 Opus 5 上，要和 Opus 5.5 时期比，就用
                                        --as-model claude-opus-5-5 把它换成同一价目
  --json                                只输出 timing 的 token 和成本字段（一行 JSON）

口径：
  - 每个 API 请求按 requestId 去重；同一请求的多行取数字最大的那一行。
  - advisor 调用和被拒后换模型重跑（fallback）的花费只在 usage.iterations 里，
    逐项按各自的模型计价；顶层 usage 只用来算上下文大小。
  - 价格是 API 标价（2026-11-03 的价目），只用来横向比较，不等于订阅额度的扣法。
    缓存写按输入价的 1.25 倍（5 分钟）或 2 倍（1 小时）计；fast 模式按 2 倍计。
  - 阶段边界取会话记录里的打点命令：`stage-mark.sh <阶段>`；旧流程的
    oracle / implement / verify 并入 build；另外认两个隐式打点：派发
    代码审查角色（code-reviewer / team-reviewer，含旧流程带前缀的 <前缀>-code-reviewer）的
    `review-dispatch.sh` 算 review，`pr-with-cleanup.sh` 算 ship；卡审、方案审的派发不算。
    第一个打点之前的请求归 unmarked。子代理的请求按时间归到主会话当时的阶段。
  - 有任何请求的模型不在价目表里，cost_usd 写 null（不估）；token 数照常给。
  - omp 的请求按 responseId 去重（分叉出来的会话会带着原会话的记录），压缩、起标题这类
    辅助调用也算；omp 的用量不带 API 标价，成本一律 null，要比较时用 --as-model。
"""

import argparse
import json
import os
import re
import statistics
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
from session_log import (SessionNotFound, current_session, find_session_file, is_assistant,  # noqa: E402
                         parse_ts, read_jsonl, subagent_files, tool_calls)

# (输入, 缓存读, 输出) 美元 / 百万 token。按前缀匹配，长的先匹配。
PRICES = {
    "claude-fable-5-2": (8, 0.2, 40),
    "claude-mythos-5-2": (8, 0.2, 40),
    "claude-fable-5-1": (10, 1.0, 50),
    "claude-mythos-5-1": (10, 1.0, 50),
    "claude-fable-5": (10, 1.0, 50),
    "claude-opus-5-5": (4, 0.2, 20),
    "claude-opus-5": (5, 0.5, 25),
    "claude-opus-4-8": (5, 0.5, 25),
    "claude-opus-4-7": (5, 0.5, 25),
    "claude-opus-4-6": (5, 0.5, 25),
    "claude-sonnet-5-5": (2, 0.1, 10),
    "claude-sonnet-5": (2, 0.2, 10),
    "claude-sonnet-4-6": (3, 0.3, 15),
    "claude-haiku-5-5": (0.1, 0.01, 0.5),
    "claude-haiku-4-5": (1, 0.1, 5),
}
HAIKU_55_LONG = (0.5, 0.05, 2.5)  # Haiku 5.5 提示超过 10 万 token 时的价
STAGES = ("intake", "solution", "build", "review", "ship")
LEGACY_BUILD = ("oracle", "implement", "verify")
SEGMENT_RE = re.compile(r"\n|&&|\|\||;|\|")
REVIEW_ROLES = ("code-reviewer", "team-reviewer")


def price_for(model, prompt_tokens):
    model = (model or "").split("[")[0]
    for key in sorted(PRICES, key=len, reverse=True):
        if model.startswith(key):
            if key == "claude-haiku-5-5" and prompt_tokens > 100_000:
                return HAIKU_55_LONG
            return PRICES[key]
    return None


def mark_of(segment):
    """命令段首词是打点脚本时返回阶段，否则 None。

    只认段首词：命令里只是提到脚本名（grep、heredoc 里的文字）不算打点。
    """
    words = segment.split()
    if words and words[0] in ("bash", "sh"):
        words = words[1:]
    if not words:
        return None
    head = os.path.basename(words[0])
    if head == "stage-mark.sh" and len(words) > 1:
        stage = "build" if words[1] in LEGACY_BUILD else words[1]
        return stage if stage in STAGES else None
    # 旧流程的代码审查角色名带项目前缀（<前缀>-code-reviewer），新流程叫 code-reviewer / team-reviewer
    if head == "review-dispatch.sh":
        roles = [words[i + 1] for i, w in enumerate(words[:-1]) if w == "--role"]
        return "review" if any(r.endswith(REVIEW_ROLES) for r in roles) else None
    if head == "pr-with-cleanup.sh":
        return "ship"
    return None


def marks_in(record):
    """一条 assistant 记录里的打点（按出现顺序）。"""
    out = []
    for _, _, args in tool_calls(record):
        cmd = args.get("command") if isinstance(args, dict) else None
        if not isinstance(cmd, str):
            continue
        for segment in SEGMENT_RE.split(cmd.replace("\\\n", " ")):
            stage = mark_of(segment)
            if stage:
                out.append(stage)
    return out


def collect(main_path, requests, since=None, until=None):
    """把一个会话（主记录 + 子代理）的请求并入 requests，按本会话自己的打点定阶段。"""
    marks = []      # (ts, stage)
    added = []
    for path, is_sub in [(main_path, False)] + [(p, True) for p in subagent_files(main_path)]:
        for rec in read_jsonl(path):
            aux = rec.get("type") == "model_usage"  # omp 的辅助调用，用量直接挂在记录上
            if not (aux or is_assistant(rec)) or not rec.get("timestamp"):
                continue
            ts = parse_ts(rec["timestamp"])
            if not is_sub:
                marks.extend((ts, s) for s in marks_in(rec))
            msg = rec if aux else rec.get("message") or {}
            usage = msg.get("usage")
            model = msg.get("model") or ""
            if not usage or "synthetic" in model:
                continue
            if "cacheRead" in usage:  # omp：加上供应商前缀，使它对不上价目表（成本写 null）
                model = f"{msg.get('provider') or 'omp'}/{model}"
            rid = (rec.get("requestId") or msg.get("responseId") or msg.get("id") or rec.get("uuid")
                   or (path, rec.get("id")))
            # 顶层 usage 只含主模型自己的消息；advisor 调用、被拒后换模型重跑的
            # 那次（fallback）只出现在 iterations 里，各自带 model。有 iterations
            # 就逐项按各自的模型计价，否则用顶层。
            iterations = usage.get("iterations") or []
            items = ([(it.get("model") or model, token_fields(it)) for it in iterations]
                     if iterations else [(model, token_fields(usage))])
            size = sum(sum(f.values()) for _, f in items)
            cur = requests.get(rid)
            if cur is None:
                if (since and ts < since) or (until and ts > until):
                    continue
                requests[rid] = {"ts": ts, "model": model, "sub": is_sub, "aux": aux,
                                 "fast": usage.get("speed") == "fast",
                                 "prompt": prompt_of(token_fields(usage)),
                                 "items": items, "size": size}
                added.append(requests[rid])
            elif size > cur["size"]:
                # 同一请求的多行是流式过程中的快照，取数字最大的那一行
                cur.update(items=items, size=size,
                           prompt=max(cur["prompt"], prompt_of(token_fields(usage))))
    marks.sort()
    for r in added:
        r["stage"] = stage_at(marks, r["ts"])


def token_fields(usage):
    if "cacheRead" in usage:  # omp；input 不含缓存读写（四项之和 = totalTokens）
        return {"in": usage.get("input") or 0, "cw": usage.get("cacheWrite") or 0, "cw1h": 0,
                "cr": usage.get("cacheRead") or 0, "out": usage.get("output") or 0}
    cc = usage.get("cache_creation") or {}
    return {
        "in": usage.get("input_tokens") or 0,
        "cw": usage.get("cache_creation_input_tokens") or 0,
        "cw1h": cc.get("ephemeral_1h_input_tokens") or 0,
        "cr": usage.get("cache_read_input_tokens") or 0,
        "out": usage.get("output_tokens") or 0,
    }


def prompt_of(f):
    return f["in"] + f["cw"] + f["cr"]


def stage_at(marks, ts):
    stage = "unmarked"
    for mts, s in marks:
        if mts > ts:
            break
        stage = s
    return stage


def summarize(reqs, as_model=None):
    stages = {}
    unpriced = 0
    models = []
    ctx_main = []
    total = sub_total = 0.0
    parts = {"cache_read": 0.0, "cache_write": 0.0, "output": 0.0, "input": 0.0}
    tokens = {"in": 0, "cw": 0, "cr": 0, "out_main": 0, "out_sub": 0}
    for r in sorted(reqs, key=lambda x: x["ts"]):
        for _, f in r["items"]:
            for k in ("in", "cw", "cr"):
                tokens[k] += f[k]
            tokens["out_sub" if r["sub"] else "out_main"] += f["out"]
        if not r["sub"] and not r["aux"]:
            ctx_main.append(r["prompt"])
        st = stages.setdefault(r["stage"], {"usd": 0.0, "turns": 0})
        if not r["sub"] and not r["aux"]:
            st["turns"] += 1
        mult = 2 if r["fast"] else 1
        priced = True
        for item_model, f in r["items"]:
            if item_model not in models:
                models.append(item_model)
            p = price_for(as_model or item_model, prompt_of(f))
            if p is None:
                priced = False
                continue
            pin, pcr, pout = p
            cw5 = max(0, f["cw"] - f["cw1h"])
            c = {
                "input": f["in"] * pin,
                "cache_write": cw5 * pin * 1.25 + f["cw1h"] * pin * 2,
                "cache_read": f["cr"] * pcr,
                "output": f["out"] * pout,
            }
            cost = sum(c.values()) * mult / 1e6
            for k, v in c.items():
                parts[k] += v * mult / 1e6
            st["usd"] += cost
            total += cost
            if r["sub"]:
                sub_total += cost
        if not priced:
            unpriced += 1
    return {
        "stages": stages, "unpriced": unpriced, "models": models, "total": total,
        "sub_total": sub_total, "parts": parts, "tokens": tokens, "requests": len(reqs),
        "ctx_p50": statistics.median(ctx_main) if ctx_main else None,
    }


NO_DATA = dict.fromkeys(("in_ktok", "cache_write_ktok", "cache_read_ktok", "out_ktok", "sub_ktok",
                         "cost_usd", "stage_cost_usd", "ctx_ktok_p50"))


def timing_fields(s):
    if s["requests"] == 0:
        return dict(NO_DATA)
    complete = s["unpriced"] == 0
    t = s["tokens"]
    return {
        "in_ktok": round(t["in"] / 1000),
        "cache_write_ktok": round(t["cw"] / 1000),
        "cache_read_ktok": round(t["cr"] / 1000),
        "out_ktok": round(t["out_main"] / 1000),
        "sub_ktok": round(t["out_sub"] / 1000),
        "cost_usd": round(s["total"], 2) if complete else None,
        "stage_cost_usd": {k: round(v["usd"], 2) for k, v in s["stages"].items()} if complete else None,
        "ctx_ktok_p50": round(s["ctx_p50"] / 1000) if s["ctx_p50"] is not None else None,
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--session", action="append", default=[])
    ap.add_argument("--file", action="append", default=[])
    ap.add_argument("--since")
    ap.add_argument("--until")
    ap.add_argument("--as-model", help="把全部请求按这个模型的价格重算（比较不同时期的任务时用）")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    if a.as_model and price_for(a.as_model, 0) is None:
        sys.exit(f"session-cost: --as-model {a.as_model} 不在价目表里")

    try:
        since = parse_ts(a.since) if a.since else None
        until = parse_ts(a.until) if a.until else None
    except ValueError as exc:
        sys.exit(f"session-cost: 时间格式不对（要 ISO 8601，带时区）：{exc}")
    if (since and since.tzinfo is None) or (until and until.tzinfo is None):
        sys.exit("session-cost: --since/--until 必须带时区，例如 2026-11-17T09:00:00+08:00")

    try:
        paths = list(a.file) + [find_session_file(sid) for sid in a.session]
        if not paths:
            sid = current_session()
            if not sid:
                raise SessionNotFound("没有 --session/--file，环境里也没有 PI_SESSION_ID / CLAUDE_CODE_SESSION_ID")
            paths = [find_session_file(sid)]
        requests = {}
        for path in paths:
            collect(path, requests, since, until)
    except (SessionNotFound, OSError) as exc:
        # 少一个会话（找不到或读不了）就整体写 null：只加出一部分的数会被当成全部。
        if a.json:
            print(json.dumps(NO_DATA))
        sys.exit(f"session-cost: {exc}")

    s = summarize(list(requests.values()), a.as_model)
    fields = timing_fields(s)
    if a.json:
        print(json.dumps(fields, ensure_ascii=False))
        return 0

    for path in paths:
        print(f"会话记录: {path}")
    print(f"请求 {s['requests']} 个 · 模型 {' + '.join(s['models']) or '无'}")
    if s["unpriced"]:
        print(f"⚠ {s['unpriced']} 个请求的模型不在价目表里，总价写 null")
    print(f"合计 ${s['total']:.2f}（其中子代理 ${s['sub_total']:.2f}）"
          + (f" · 主会话上下文中位数 {s['ctx_p50'] / 1000:.0f}K" if s["ctx_p50"] else ""))
    t = s["tokens"]
    print(f"token（千）: 输入 {t['in'] / 1000:.0f} · 缓存写 {t['cw'] / 1000:.0f} · 缓存读 {t['cr'] / 1000:.0f}"
          f" · 主会话输出 {t['out_main'] / 1000:.0f} · 子代理输出 {t['out_sub'] / 1000:.0f}")
    if s["total"]:
        print("构成: " + " · ".join(f"{k} {v / s['total']:.0%}" for k, v in s["parts"].items()))
    order = ["unmarked", *STAGES]
    for name in order:
        if name in s["stages"]:
            st = s["stages"][name]
            share = st["usd"] / s["total"] if s["total"] else 0
            print(f"  {name:9s} ${st['usd']:7.2f} {share:5.0%}  主会话 {st['turns']} 轮")
    print("timing 字段: " + json.dumps(fields, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
