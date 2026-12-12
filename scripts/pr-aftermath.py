#!/usr/bin/env python3
"""合并后返工信号：PR 合进去之后，同一批文件上有没有修复 / 回滚提交，合并提交的 CI 是什么结果。

只读：经 gh-get.sh 读 GitHub（强制 GET），在本地克隆里跑 git log，不 fetch、不写任何文件。

为什么有它：度量里只有 PR 合并前的数（审查条数、追加提交），合并后出没出问题从来不对回任务
（workflow-rationale.md §T.6 自己写明的代价）。没有这个数，就说不清哪类任务已经可以放手、
哪类还不行。

用法：
  pr-aftermath.py --repo-dir <本地克隆> [--metrics <metrics.jsonl>] [--days 14] [--json]
  pr-aftermath.py --repo-dir <本地克隆> --pr <PR url> [--pr <PR url> ...]

不给 --pr 时读 metrics.jsonl 的 ship 行（默认取项目配置的卡片根目录下 metrics/metrics.jsonl）。
本地克隆用它的 origin/<base>：先自己 git fetch，脚本只在基线太旧时提醒。

结果是**候选**不是结论：同一文件上的修复提交可能修的是别的任务的问题，由人逐条确认后再记账。
已知局限：按合并提交号排除 PR 本身，fast-forward / rebase 方式合并的 PR 没有合并提交，它自己的提交
可能被算进「合并后」；check-run 只取第一页（100 条）。
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "lib"))
import devflow  # noqa: E402

GH_GET = HERE / "gh-get.sh"
PR_URL = re.compile(r"^https://github\.com/([^/]+)/([^/]+)/pull/(\d+)/?$")
# 修复 / 回滚类提交：约定式前缀 fix / revert / hotfix，或 git revert 的默认标题。只用于标出候选。
REWORK = re.compile(r"(?i)^(fix|hotfix|revert)\b|^Revert \"")


def gh(endpoint: str, paginate: bool = False):
    cmd = [str(GH_GET), endpoint] + (["--paginate"] if paginate else [])
    out = subprocess.run(cmd, capture_output=True, text=True)
    if out.returncode != 0:
        raise RuntimeError(f"gh-get.sh {endpoint}: {out.stderr.strip()}")
    text = out.stdout.strip()
    if not paginate:
        return json.loads(text or "null")
    # --paginate 把每页数组首尾相接输出（`[..][..]`，末页可能是 `[]`）：逐个解出来再合并
    dec, pos, items = json.JSONDecoder(), 0, []
    while pos < len(text):
        page, pos = dec.raw_decode(text, pos)
        items.extend(page if isinstance(page, list) else [page])
        while pos < len(text) and text[pos].isspace():
            pos += 1
    return items


def git(repo: Path, *args: str) -> str:
    out = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True)
    if out.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)}: {out.stderr.strip()}")
    return out.stdout


def parse_ts(s: str) -> dt.datetime:
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00"))


def ship_prs(metrics: Path) -> list[tuple[str, str]]:
    rows = []
    for line in metrics.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        rec = json.loads(line)
        if rec.get("stage") == "ship" and rec.get("pr"):
            rows.append((rec.get("task", ""), rec["pr"]))
    return rows


def recorded_commits(targets: list[tuple[str, str]]) -> dict[str, str]:
    """度量里记过的每个 PR 带进基线的提交号 → 任务名。同一系列里，后一个任务的提交常改到前一个任务
    的文件；不排除的话，它们会被当成前一个任务的返工（2026-11-19：一个任务的两个提交被算到
    同系列前两个任务头上）。squash 合并时基线上只有合并提交号，所以合并提交号也收进来。"""
    owned: dict[str, str] = {}
    for task, url in targets:
        m = PR_URL.match(url.strip())
        if not m:
            continue
        owner, name, num = m.groups()
        base = f"repos/{owner}/{name}"
        try:
            for c in gh(f"{base}/pulls/{num}/commits?per_page=100", paginate=True):
                owned[c["sha"]] = task or url
            sha = gh(f"{base}/pulls/{num}").get("merge_commit_sha")
            if sha:
                owned[sha] = task or url
        except (RuntimeError, KeyError, ValueError):
            continue
    return owned


def check_pr(repo: Path, task: str, url: str, days: int, now: dt.datetime,
             owned: dict[str, str] | None = None) -> dict:
    m = PR_URL.match(url.strip())
    if not m:
        return {"task": task, "pr": url, "error": "不是 GitHub PR 链接"}
    owner, name, num = m.groups()
    base = f"repos/{owner}/{name}"
    pr = gh(f"{base}/pulls/{num}")
    res = {"task": task, "pr": url, "merged_at": pr.get("merged_at")}
    if not pr.get("merged_at"):
        res["state"] = "未合并" if pr.get("state") == "open" else "已关闭未合并"
        return res
    merged = parse_ts(pr["merged_at"])
    until = merged + dt.timedelta(days=days)
    res["window_days"] = days
    res["window_complete"] = now >= until
    files = [f["filename"] for f in gh(f"{base}/pulls/{num}/files?per_page=100", paginate=True)]
    sha = pr.get("merge_commit_sha") or ""
    ref = f"origin/{pr['base']['ref']}"
    tip = parse_ts(git(repo, "log", "-1", "--format=%cI", ref).strip())
    res["base_tip"] = tip.isoformat()
    res["base_stale"] = tip < min(until, now) - dt.timedelta(days=1)
    log = git(repo, "log", ref, "--no-merges", f"--since={merged.isoformat()}", f"--until={until.isoformat()}",
              "--name-only", "--format=%x1e%H%x09%cI%x09%s", "--", *files) if files else ""
    fileset = set(files)
    later, other_tasks = [], []
    owned = owned or {}
    for block in log.split("\x1e"):
        lines = [x for x in block.splitlines() if x.strip()]
        if not lines:
            continue
        h, when, subject = lines[0].split("\t", 2)
        if sha and h.startswith(sha[:12]):
            continue
        if parse_ts(when) <= merged:
            continue
        overlap = sorted(fileset.intersection(lines[1:]))
        if h in owned and owned[h] != (task or url):
            # 排除但不丢弃：返工 PR 自己也记过 ship 行、或批量 --pr 时同在目标里，也会落到这里
            # （2026-11-26 核查时漏掉过两个修复 PR；第 1 期复盘）。标题是修复的单列，交给人确认。
            other_tasks.append({"sha": h[:12], "date": when[:10], "task": owned[h], "subject": subject,
                                "overlap": len(overlap), "rework_title": bool(REWORK.search(subject))})
            continue
        later.append({"sha": h[:12], "date": when[:10], "subject": subject,
                      "overlap": len(overlap), "overlap_files": overlap[:5],
                      "rework_candidate": bool(REWORK.search(subject))})
    res["later_commits_same_files"] = len(later)
    res["excluded_other_recorded_tasks"] = other_tasks
    res["files"] = len(files)
    # 重叠文件多的排前面：碰到的本 PR 文件越多，越可能是在修这个 PR
    res["rework_candidates"] = sorted((c for c in later if c["rework_candidate"]),
                                      key=lambda c: -c["overlap"])
    ci = None
    if sha:
        runs = gh(f"{base}/commits/{sha}/check-runs?per_page=100").get("check_runs", [])
        concl = [r.get("conclusion") or r.get("status") for r in runs]
        bad = sorted({r["name"] for r in runs if r.get("conclusion") in ("failure", "timed_out", "cancelled")})
        ci = {"runs": len(runs), "failed": bad,
              "summary": "无检查" if not runs else ("失败" if bad else
                         ("进行中" if any(c in ("queued", "in_progress") for c in concl) else "通过"))}
    res["merge_commit_ci"] = ci
    return res


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--repo-dir", required=True, type=Path)
    ap.add_argument("--metrics", type=Path)
    ap.add_argument("--pr", action="append", default=[])
    ap.add_argument("--days", type=int, default=14)
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()

    if a.pr:
        targets = [("", u) for u in a.pr]
    else:
        metrics = a.metrics
        if metrics is None:
            root = devflow.artifact_root(a.repo_dir)
            if root is None:
                print("pr-aftermath: 没给 --metrics，--repo-dir 也不是装了 dev-flow 的工作区（读不到项目配置）。"
                      "加 --metrics <卡片根目录>/metrics/metrics.jsonl，或把 --repo-dir 指向装了 dev-flow 的工作区",
                      file=sys.stderr)
                return 2
            metrics = root / "metrics" / "metrics.jsonl"
        if not metrics.is_file():
            print(f"pr-aftermath: 找不到 {metrics}", file=sys.stderr)
            return 2
        targets = ship_prs(metrics)

    now = dt.datetime.now(dt.timezone.utc)
    owned = recorded_commits(targets)
    results = []
    for task, url in targets:
        try:
            results.append(check_pr(a.repo_dir, task, url, a.days, now, owned))
        except (RuntimeError, KeyError, ValueError) as e:
            results.append({"task": task, "pr": url, "error": str(e)})

    if a.json:
        print(json.dumps(results, ensure_ascii=False, indent=2))
        return 0
    for r in results:
        head = f"{r['task'] or '-'}  {r['pr']}"
        if "error" in r:
            print(f"{head}\n  读取失败：{r['error']}")
            continue
        if not r.get("merged_at"):
            print(f"{head}\n  {r['state']}")
            continue
        ci = r["merge_commit_ci"] or {}
        flags = []
        if not r["window_complete"]:
            flags.append(f"观察期未满 {r['window_days']} 天")
        if r["base_stale"]:
            flags.append("本地基线太旧，先 git fetch")
        print(f"{head}\n  合并 {r['merged_at'][:10]}；合并提交 CI：{ci.get('summary', '-')}"
              + (f"（{', '.join(ci['failed'])}）" if ci.get("failed") else "")
              + f"；之后同文件提交 {r['later_commits_same_files']} 个，其中修复/回滚候选 {len(r['rework_candidates'])} 个"
              + (f"（另有 {len(r['excluded_other_recorded_tasks'])} 个属于度量里记过的其它任务，已排除）"
                 if r.get("excluded_other_recorded_tasks") else "")
              + (f"；{'；'.join(flags)}" if flags else ""))
        for c in r["rework_candidates"]:
            print(f"    重叠 {c['overlap']}/{r['files']}  {c['date']} {c['sha']} {c['subject']}")
        held = sorted((c for c in r.get("excluded_other_recorded_tasks", []) if c.get("rework_title")),
                      key=lambda c: -c["overlap"])
        if held:
            print("    已排除但标题是修复（属于另一条记录，也可能正是本 PR 的返工 PR，请人确认）：")
            for c in held:
                print(f"    重叠 {c['overlap']}/{r['files']}  {c['date']} {c['sha']} {c['subject']}（记在 {c['task']}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
