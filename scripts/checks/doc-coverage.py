#!/usr/bin/env python3
"""文档搬移/拆分重构的覆盖 oracle：旧版每一句在新文件并集里还能不能找到。

**只出候选，不判失败。** 措辞改写必然打碎 shingle，机器分不出「合理改写」和「规则弱化」，
最终裁决是人工逐条过（2026-09-06 两次实用：分层 80→60KB 找回 6 处被压掉的规则半句，
模板搬迁 60→53.8KB 唯一低分句即故意改写的指针）。**有效输入下退出码恒 0**（候选多少都不算失败）；
输入错误——提交不存在、旧文件在该提交里不存在、新文件缺失——退出码 2 并说明，不静默。
新文件并集用 `\x00` 分隔后再归一化：shingle 不会跨文件边界拼出「前半在 a.md、后半在 b.md」的假命中。

用法：
    python3 scripts/checks/doc-coverage.py --old-rev HEAD~1 --old core/workflow.md \
        --new core/workflow.md core/review.md core/workflow-rationale.md
    python3 scripts/checks/doc-coverage.py --old-file /path/old.md --new a.md b.md
选项：--k 8（shingle 字长）--threshold 0.85（低于则列出）--min-len 15（忽略过短句）
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

NORM = re.compile(r'[\s*`_#|>\-—–:：;；,，.。()（）\[\]「」"“”？！?!]+')
# 切句：全角句末标点（。？！）后直接切（中文不带空格）；半角 .?! 只在后跟空白时切
# （否则 workflow.md 这类文件名会被切开）；换行也切。
SPLIT = re.compile(r'(?<=[。？！])|(?<=[.?!])\s+|\n')


def norm(s: str) -> str:
    return NORM.sub("", s).lower()


def coverage(sent: str, corpus: str, k: int) -> float:
    n = norm(sent)
    if len(n) <= k:
        return 1.0 if n in corpus else 0.0
    shingles = [n[i:i + k] for i in range(len(n) - k + 1)]
    return sum(1 for x in shingles if x in corpus) / len(shingles)


def main() -> int:
    ap = argparse.ArgumentParser()
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--old-rev", help="旧版所在 git 提交（与 --old 配合，在 --root 下 git show）")
    src.add_argument("--old-file", help="旧版文件路径（不走 git）")
    ap.add_argument("--old", default="core/workflow.md", help="旧版在仓库内的路径，默认 core/workflow.md")
    ap.add_argument("--new", nargs="+", required=True, help="新文件并集")
    ap.add_argument("--root", default=str(Path(__file__).resolve().parents[2]))
    ap.add_argument("--k", type=int, default=8)
    ap.add_argument("--threshold", type=float, default=0.85)
    ap.add_argument("--min-len", type=int, default=15)
    args = ap.parse_args()

    root = Path(args.root).resolve()
    if args.old_file:
        op = Path(args.old_file)
        if not op.is_file():
            print(f"doc-coverage: 旧文件不存在：{op}", file=sys.stderr)
            return 2
        old = op.read_text(encoding="utf-8", errors="replace")
        old_label = args.old_file
    else:
        r = subprocess.run(["git", "show", f"{args.old_rev}:{args.old}"],
                           cwd=root, capture_output=True, text=True)
        if r.returncode != 0:
            print(f"doc-coverage: git show {args.old_rev}:{args.old} 失败：{r.stderr.strip()}", file=sys.stderr)
            return 2
        old = r.stdout
        old_label = f"{args.old_rev}:{args.old}"

    new_texts = []
    for p in args.new:
        fp = Path(p) if Path(p).is_absolute() else root / p
        if not fp.is_file():
            print(f"doc-coverage: 新文件不存在：{fp}", file=sys.stderr)
            return 2
        new_texts.append(fp.read_text(encoding="utf-8", errors="replace"))
    # 文件之间放一个归一化不会删掉的分隔符：跨边界的 shingle 会含 \x00，永远匹配不上旧句
    corpus = norm("\x00".join(new_texts))

    sents = [s.strip() for s in SPLIT.split(old) if len(norm(s.strip())) > args.min_len]
    rows = sorted((coverage(s, corpus, args.k), s) for s in sents)
    low = [(c, s) for c, s in rows if c < args.threshold]

    print(f"# doc-coverage：{old_label} → {len(args.new)} 个新文件")
    print(f"旧句 {len(sents)}；{args.k} 字 shingle 覆盖率 < {args.threshold:.0%} 的 {len(low)} 条"
          f"（候选，逐条人工判「合理改写 / 规则弱化」；本脚本不判失败）")
    for c, s in low:
        one = " ".join(s.split())
        print(f"{c:.2f} | {one[:140]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
