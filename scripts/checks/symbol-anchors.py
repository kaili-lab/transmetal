#!/usr/bin/env python3
"""卡 / 方案卡定稿前批量核验符号锚点——自带阳性对照（2026-09-18 第 7 期复盘）。

为什么有它：两周 4 起「检索工具静默少匹配 → 反向结论」（`git grep -E` 不支持 `\\b` `\\s`、
BSD grep 不支持 `\\s`、git 中文路径八进制转义）。一次性命令零命中时分不清「符号不存在」还是
「我的正则语法错了」；脚本可以先拿一个已知存在的符号自检——自检不过就报「工具坏了」（exit 3），
而不是报「符号不存在」。一张卡里三个函数名全是推出来的、reviewer 只抓到一个，是它的
直接起因。

用法：
  symbol-anchors.py <card.md> [<more.md> ...] --repo <项目工作区> [--rev <基准>]
                    [--control <symbol>] [--paths <目录> ...] [--min-len 4]

  默认值都来自项目配置，核心不写任何项目的目录或符号：--rev 取 DEVFLOW_BASE_REF（没有则
  origin/HEAD）；--paths 取 DEVFLOW_SYMBOL_PATHS（空格分隔，没有则查整棵树）；--control 不给时
  从同一 rev、同一范围里自动挑一个有定义形态命中的名字做阳性对照。

  从 markdown 里抽反引号包裹的标识符（含 `_` 或 CamelCase，或以 `(` 结尾，或形如 `Class.method`
  取最后一段），在 `git grep` 的 <rev> 树里找定义或任何出现；对每个符号报 定义 / 仅出现 / 零命中。
  只读，不改任何文件。退出码：0 全部有命中；1 存在零命中；3 阳性对照失败（工具或 rev 不可用，
  结论作废）；64 用法错误。

边界（有意不做）：不判断「这个词是不是符号」的语义——常见英文词会被过滤；宁多报「零命中」
让人回查，不漏。零命中 ≠ 编造：可能是新增符号（卡写的是目标态）——脚本在输出里提醒，
判断留给人。
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
import devflow  # noqa: E402

IDENT = re.compile(r"`([A-Za-z_][A-Za-z0-9_.]*)\(?`")
DEF_PREFIX = r"(def|class|async def|function|const|let|var|type|interface|enum|export (default )?(function|class|const|type|interface))[[:space:]]+"
# 排除：纯小写英文单词、纯大写短词、常见命令与文件名片段
SKIP_EXACT = {"true", "false", "null", "none", "None", "True", "False", "id", "TODO", "n/a", "ok"}
CAMEL = re.compile(r"[a-z][A-Z]")


def looks_like_symbol(tok: str) -> bool:
    if tok in SKIP_EXACT or len(tok) < 3:
        return False
    last = tok.rsplit(".", 1)[-1]
    return "_" in last or bool(CAMEL.search(last)) or last[:1].isupper() and len(last) > 4


def _esc(name: str) -> str:
    return re.sub(r"([.^$*+?()\[\]{}|\\])", r"\\\1", name)


def boundary_pattern(name: str) -> str:
    # POSIX ERE：不用 \b；用非标识符字符做边界
    return f"(^|[^A-Za-z0-9_]){_esc(name)}([^A-Za-z0-9_]|$)"


def def_pattern(name: str) -> str:
    # 定义形态：关键字 + 空白 + 名字 + 非标识符字符（名字前不能再要边界，空白就是边界）
    return DEF_PREFIX + _esc(name) + "([^A-Za-z0-9_]|$)"


PATHS: list = []  # 由 main() 按 --paths / 项目配置设定；空 = 整棵树


def git_grep(repo: str, rev: str, pattern: str, extra=()):
    cmd = ["git", "-C", repo, "-c", "core.quotepath=false", "grep", "-I", "-l", "-E", *extra, pattern, rev, "--", *PATHS]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode not in (0, 1):
        raise RuntimeError(r.stderr.strip() or f"git grep exit {r.returncode}")
    return [l.split(":", 1)[-1] for l in r.stdout.splitlines() if l.strip()]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="+")
    ap.add_argument("--repo", required=True)
    ap.add_argument("--rev", default=None, help="默认取项目配置的 DEVFLOW_BASE_REF，没有则 origin/HEAD")
    ap.add_argument("--control", default=None, help="已知存在的符号，用作阳性对照；不给就自动挑一个")
    ap.add_argument("--paths", nargs="+", default=None, help="只查这些目录；默认取项目配置的 DEVFLOW_SYMBOL_PATHS，没有则整棵树")
    ap.add_argument("--min-len", type=int, default=4)
    a = ap.parse_args()
    cfg = devflow.settings(a.repo)
    a.rev = a.rev or cfg.get("DEVFLOW_BASE_REF") or "origin/HEAD"
    PATHS[:] = a.paths if a.paths is not None else cfg.get("DEVFLOW_SYMBOL_PATHS", "").split()
    if a.control is None:
        # 自动对照：在同一 rev、同一范围里找任意一个定义形态的名字，再用下面同一种查询去命中它。
        r = subprocess.run(["git", "-C", a.repo, "-c", "core.quotepath=false", "grep", "-I", "-h", "-o", "-E",
                            DEF_PREFIX + "[A-Za-z_][A-Za-z0-9_]{3,}", a.rev, "--", *PATHS],
                           capture_output=True, text=True)
        names = [l.split()[-1] for l in r.stdout.splitlines() if l.strip()]
        if not names:
            print(f"[symbol-anchors] 阳性对照失败：在 {a.rev} 里找不到任何定义形态（{r.stderr.strip() or '零命中'}）——工具、rev 或 --paths 不可用，本次结论作废", file=sys.stderr)
            return 3
        a.control = names[0]

    # 阳性对照：同一条查询形态先打一个已知存在的目标
    try:
        hits = git_grep(a.repo, a.rev, boundary_pattern(a.control))
    except RuntimeError as e:
        print(f"[symbol-anchors] 阳性对照失败：{e}（rev={a.rev}）——工具或 rev 不可用，本次结论作废", file=sys.stderr)
        return 3
    if not hits:
        print(f"[symbol-anchors] 阳性对照零命中：`{a.control}` 在 {a.rev} 里应当存在——工具坏了或 --control 选错，本次结论作废", file=sys.stderr)
        return 3

    symbols = {}
    for f in a.files:
        try:
            text = open(f, encoding="utf-8").read()
        except OSError as e:
            print(f"[symbol-anchors] 读不到 {f}: {e}", file=sys.stderr)
            return 64
        for m in IDENT.finditer(text):
            tok = m.group(1).rstrip(".")
            if len(tok) < a.min_len or not looks_like_symbol(tok):
                continue
            symbols.setdefault(tok, set()).add(f)

    if not symbols:
        print("[symbol-anchors] 没抽到任何符号锚点（反引号包裹、含 _ 或 CamelCase）")
        return 0

    zero = []
    print(f"[symbol-anchors] 阳性对照通过（`{a.control}` 命中 {len(hits)} 文件）；核 {len(symbols)} 个符号 @ {a.rev}")
    for tok in sorted(symbols):
        name = tok.rsplit(".", 1)[-1]
        try:
            defs = git_grep(a.repo, a.rev, def_pattern(name))
            anys = defs or git_grep(a.repo, a.rev, boundary_pattern(name))
        except RuntimeError as e:
            print(f"  ?  {tok}  查询失败：{e}")
            zero.append(tok)
            continue
        if defs:
            print(f"  ok 定义  {tok}  → {defs[0]}" + (f" (+{len(defs)-1})" if len(defs) > 1 else ""))
        elif anys:
            print(f"  ~  仅出现 {tok}  → {anys[0]}（无定义形态命中：可能是字段/枚举值/外部库）")
        else:
            print(f"  !! 零命中 {tok}  ← {', '.join(sorted(symbols[tok]))}")
            zero.append(tok)
    if zero:
        print(f"[symbol-anchors] {len(zero)} 个零命中，逐个回查：是新增符号（卡写的是目标态）就在卡里标「新增」，否则是编造/拼错")
        return 1
    print("[symbol-anchors] 全部有命中")
    return 0


if __name__ == "__main__":
    sys.exit(main())
