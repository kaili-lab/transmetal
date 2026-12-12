#!/usr/bin/env python3
"""需求卡索引工具 — 从各卡 frontmatter 重新生成 <artifact-root>/requirements/INDEX.md。

卡片目录来自项目配置 DEVFLOW_ARTIFACT_ROOT（同一项目的所有 worktree 共用一个根目录），
编号前缀来自 DEVFLOW_CARD_PREFIX（默认 REQ）。

用法（在任一启用了 dev-flow 的 worktree 内运行）：
  req-index.py            重新生成 INDEX.md 并输出摘要 + 校验警告
  req-index.py --check    只解析与校验，不写文件
  req-index.py --next-id  输出当年下一个可用编号（如 <PREFIX>-2026-0002）——只读，并行会话可能抢走
  req-index.py --next-id --claim <slug>
                          原子占号 + 创建 <id>-<slug>/ 卡目录（开卡用这个）

INDEX.md 是视图不是真相（README.md 的规则）；本脚本让"刷新索引/分配编号"
不再依赖人工扫描。frontmatter 解析为简单 key: value（够用，不引第三方依赖）。
"""

from __future__ import annotations  # 系统 Python（macOS /usr/bin/python3）是 3.9：`Path | None` 注解需要它

import argparse
import datetime
import os
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
import devflow  # noqa: E402

PREFIX = devflow.settings().get("DEVFLOW_CARD_PREFIX") or "REQ"

VALID = {
    "type": {"bug", "feature", "ux", "tech-debt"},
    "status": {"待确认", "已确认", "开发中", "待 CI", "已完成", "已作废"},
    "priority": {"P0", "P1", "P2", "P3"},
}

HEADER = """# 需求索引

> 本表由各需求卡 `requirement.md` 的 frontmatter 汇总而来，是**视图不是真相**；
> 增改需求后刷新本表（用 dev-flow 的 `scripts/req-index.py` 重新生成）。
> 目录规则见 [README.md](README.md)。

| 编号 | 标题 | 类型 | 状态 | 角色 | 优先级 | 创建日期 | 关联 PR |
|------|------|------|------|------|--------|----------|---------|
"""


def repo_root() -> Path:
    out = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True
    )
    if out.returncode != 0:
        sys.exit("req-index.py: 当前目录不是 git 仓库")
    return Path(out.stdout.strip())


def parse_frontmatter(path: Path) -> dict:
    text = path.read_text(encoding="utf-8")
    m = re.match(r"^---\s*\n(.*?)\n---\s*\n", text, re.DOTALL)
    if not m:
        return {}
    data = {}
    for line in m.group(1).splitlines():
        if ":" not in line or line.lstrip().startswith("#"):
            continue
        key, _, value = line.partition(":")
        data[key.strip()] = value.strip().strip("\"'")
    return data


def pr_cell(pr: str) -> str:
    if not pr or pr.startswith("<"):
        return "-"
    m = re.search(r"/pull/(\d+)", pr)
    return f"[#{m.group(1)}]({pr})" if m else pr


def collect(req_dir: Path):
    cards, warnings = [], []
    for card in sorted(req_dir.glob(f"[0-9][0-9][0-9][0-9]/{PREFIX}-*/requirement.md")):
        fm = parse_frontmatter(card)
        rel = card.relative_to(req_dir)
        if not fm.get("id"):
            warnings.append(f"{rel}: 缺少 id，已跳过")
            continue
        for field, allowed in VALID.items():
            v = fm.get(field, "")
            if v and v not in allowed and not v.startswith("<"):
                warnings.append(f"{rel}: {field}=「{v}」不在合法枚举 {sorted(allowed)}")
        for field in ("title", "status", "created"):
            if not fm.get(field) or fm[field].startswith("<"):
                warnings.append(f"{rel}: 字段 {field} 为空或未填")
        cards.append((fm, rel))
    return cards, warnings


def render(cards) -> str:
    rows = []
    for fm, rel in cards:
        rows.append(
            "| [{id}]({path}) | {title} | {type} | {status} | {role} | {priority} | {created} | {pr} |".format(
                id=fm.get("id", "?"),
                path=rel.as_posix(),
                title=fm.get("title", "?"),
                type=fm.get("type", "?"),
                status=fm.get("status", "?"),
                role=fm.get("role", "?"),
                priority=fm.get("priority", "?"),
                created=fm.get("created", "?"),
                pr=pr_cell(fm.get("pr", "")),
            )
        )
    return HEADER + "\n".join(rows) + ("\n" if rows else "")


CLAIMS_DIR = ".claims"  # 年目录下的占位目录：<year>/.claims/<PREFIX>-<year>-NNNN
# 新流程只有一个卡片根目录（项目配置的 DEVFLOW_ARTIFACT_ROOT），所以占位就放在它下面；
# 旧流程要扫描每个 worktree，是因为卡片分散在各处。


def _roots(req_dir: Path, isolated: bool) -> set[Path]:
    return {req_dir}


def _claims_dir(req_dir: Path, isolated: bool, override: Path | None) -> Path:
    if override is not None:
        return override
    return req_dir / str(datetime.date.today().year) / CLAIMS_DIR


def next_id(req_dir: Path, isolated: bool = False, claims_dir: Path | None = None) -> str:
    # 全局发号（2026-07-27 复盘）：旧流程的卡片目录不进 git、每个 worktree 各一份，
    # 只扫当前 worktree 会长出六套独立编号（07-26 已实际撞号）。历史撞号不追溯。
    # 2026-09-05 起同时扫占位目录（见 claim_id），否则刚占到号、还没建卡目录的会话会被
    # 下一个 --next-id 无视。
    year = datetime.date.today().year
    seq = 0
    pat = re.compile(rf"{re.escape(PREFIX)}-{year}-(\d{{4}})")
    cdir = _claims_dir(req_dir, isolated, claims_dir)
    candidates = list(cdir.glob(f"{PREFIX}-{year}-*"))
    for root in _roots(req_dir, isolated):
        candidates += list((root / str(year)).glob(f"{PREFIX}-{year}-*"))
    for d in candidates:
        m = pat.match(d.name)
        if m:
            seq = max(seq, int(m.group(1)))
    return f"{PREFIX}-{year}-{seq + 1:04d}"


def claim_id(req_dir: Path, slug: str, isolated: bool = False, claims_dir: Path | None = None) -> tuple[str, Path]:
    """取号并**原子占位**，返回 (id, 已创建的卡目录)。

    2026-09-01 两个并行会话在同一分钟各自 --next-id，都拿到同一个号（纯读取、无占位）。
    修法（用户 2026-09-05 拍板，第 6 期复盘）：取号后立刻 mkdir 一个**与 slug 无关**
    的占位目录 <claims_dir>/REQ-<year>-NNNN —— 同一文件系统上 mkdir 是原子的，两个
    会话只有一个能建成，输家看到 FileExistsError 就顺延下一号重试。占位目录与 slug 无关
    是关键：直接 mkdir 卡目录（带 slug）的话，两个不同 slug 会各自成功、编号照样撞。
    占位目录在卡片根目录的年目录下（见上）；永久保留（几十字节），
    next_id 扫它。历史撞号不追溯。
    """
    year = datetime.date.today().year
    ydir = req_dir / str(year)
    ydir.mkdir(parents=True, exist_ok=True)
    cdir = _claims_dir(req_dir, isolated, claims_dir)
    cdir.mkdir(parents=True, exist_ok=True)
    for _ in range(1000):
        rid = next_id(req_dir, isolated, claims_dir)
        try:
            (cdir / rid).mkdir()
        except FileExistsError:
            continue
        card_dir = ydir / f"{rid}-{slug}"
        card_dir.mkdir(exist_ok=True)
        return rid, card_dir
    raise RuntimeError("claim_id: 1000 次占位均撞车，放弃")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="只校验不写 INDEX.md")
    ap.add_argument("--next-id", action="store_true", help="输出当年下一个编号（只读，可能被并行会话抢走）")
    ap.add_argument("--claim", metavar="SLUG", help="与 --next-id 合用：原子占号并创建 <id>-<SLUG>/，stdout 输出 id，stderr 输出目录")
    ap.add_argument("--req-dir", metavar="DIR", help="测试用：指定 requirements 目录并只扫它（不扫其它 worktree）")
    ap.add_argument("--claims-dir", metavar="DIR", help="测试用：占位目录位置（默认：隔离模式在 --req-dir 下，正常模式在 flow 仓库共享目录）")
    args = ap.parse_args()
    claims_dir = Path(args.claims_dir) if args.claims_dir else None

    if args.req_dir:
        req_dir = Path(args.req_dir)
        isolated = True
    else:
        repo_root()
        root = devflow.artifact_root()
        if root is None:
            sys.exit("req-index.py: 项目配置里没有 DEVFLOW_ARTIFACT_ROOT（卡片根目录）；见 profiles/example/profile.env")
        req_dir = root / "requirements"
        req_dir.mkdir(parents=True, exist_ok=True)
        isolated = False
    if not req_dir.is_dir():
        sys.exit(f"req-index.py: 目录不存在 {req_dir}")

    if args.claim and not args.next_id:
        sys.exit("req-index.py: --claim 必须与 --next-id 合用")
    if args.next_id:
        if args.claim:
            if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", args.claim):
                sys.exit("req-index.py: --claim 的 slug 只能是小写字母、数字、短横线")
            rid, card_dir = claim_id(req_dir, args.claim, isolated, claims_dir)
            print(card_dir, file=sys.stderr)
            print(rid)
        else:
            print(next_id(req_dir, isolated, claims_dir))
        return

    cards, warnings = collect(req_dir)
    for w in warnings:
        print(f"警告: {w}", file=sys.stderr)

    if args.check:
        print(f"解析 {len(cards)} 张卡，{len(warnings)} 条警告（未写文件）")
        return

    index = req_dir / "INDEX.md"
    index.write_text(render(cards), encoding="utf-8")
    print(f"已重新生成 {index}（{len(cards)} 张卡，{len(warnings)} 条警告）")


if __name__ == "__main__":
    main()
