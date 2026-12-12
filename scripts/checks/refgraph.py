#!/usr/bin/env python3
"""扫描 dev flow 指令文件之间的交叉引用，报告断链、退役候选、环和孤儿文件。

只读，不修改任何文件。本脚本是报告型工具、不是失败型门禁（旧流程里故意不叫 check_*.py，
免得被它的 run-all.sh 自动当门禁跑；本仓库没有 run-all.sh，按 design-principles.md §9 手动跑）。
接入门禁前须先决定「哪些断链算可接受基线」（否则首跑全红然后被忽略）。

用法：
    python3 scripts/checks/refgraph.py                     # 全量报告
    python3 scripts/checks/refgraph.py --repo <项目工作区>   # 同时解析跨仓引用
    python3 scripts/checks/refgraph.py --since <commit>    # 只看该提交以来改过的文件
    python3 scripts/checks/refgraph.py --fail-on-dangling  # 有真断链则退出码 1

两类 typed edge（2026-09-06，workflow.md 分层后加）：
  H. 理由锚点 ——「（理由 §x.y）」是 workflow.md 与 workflow-rationale.md 的连接契约。
     只把同一行含「理由」或「workflow-rationale」的 §x.y 当作锚点引用（其它文档自己的
     §2.1 不算）；区间 §T.1–§T.4 展开。未定义 = 悬空（计入 --fail-on-dangling）；
     附录里定义了却无人引用 = 孤儿（只报；按全仓计算，**不受 --since 过滤**——
     「有没有人指向它」本来就是全仓性质，按改动文件过滤没有意义）。
  I. workflow.md 稳定名称 —— 其它文件写「workflow.md 步骤 N / step N」「`workflow.md`
     Reviewer invocation contract」这类锚点。步骤号越界 = 悬空（计入 --fail-on-dangling）；
     紧跟 workflow.md 之后的英文/「」短语对不上任何 H2 节名或段首加粗短语 = 低置信（只报）。

断链 vs 退役候选：一条引用指向不存在的文件时，若同一行既有退役措辞
（已退役 / 已删除 / 并入 / merger of the former ...）**又**给出了能解析的替代落点，
归为「退役候选」单独列出、不算断链；只说「已并入」却不给替代落点的仍算断链
（fail-open：分不清就报）。
"""
import argparse
import os
import re
import sys
from collections import defaultdict
from pathlib import Path

# 扫描范围内要跳过的目录：第三方依赖、临时产物、运行记录
SKIP_DIRS = {
    "node_modules", ".git", "tmp", ".results",
    "solutions", "archive", "__pycache__",
}
CARD_DIRS = {"requirements"}

# 引用形态一：反引号里的文件名，允许后跟参数（`seed.sh verify`）
RE_BACKTICK = re.compile(r"`([^`\n]+)`")
# 引用形态二：markdown 链接
RE_MDLINK = re.compile(r"\]\(([^)\s]+)\)")
# 引用形态三：@import
RE_AT = re.compile(r"(?<![\w`])@([~./][^\s,)、）'\"]+)")

FILE_TOKEN = re.compile(r"^[\w./~-]+\.(md|sh|html|json|jsonl|toml|py|mjs|ts|tsx)$")
# 引用形态四：正文里裸写的文件名（HTML 正文与 py 注释都这么写，反引号规则抓不到）
# 例：《附录》（借阅规则-附录.md）
RE_BARE = re.compile(r"(?<![\w/`])((?:~/|\./|/)?[.\w一-鿿][\w一-鿿.~-]*"
                     r"(?:/[.\w一-鿿-]+)*"
                     r"\.(?:md|sh|html|json|jsonl|toml|py|mjs|ts|tsx))(?![\w])")
# 扫描源类型：md/sh 之外，html 与脚本正文同样承载路径引用
SRC_EXTS = (".md", ".sh", ".html", ".py", ".toml", ".ts", ".mjs")
RE_TAG = re.compile(r"<[^>]+>")
RE_HREF = re.compile(r"""(?:href|src)\s*=\s*["']([^"']+)["']""", re.I)
# 退役措辞：只是必要条件，还需同一行给出可解析的替代落点才算退役候选
RE_RETIRED = re.compile(r"已退役|退役|已删除|已移除|已并入|并入|已合并|已迁"
                        r"|merger of the former|retired|已随[^，。]*删除")
# 替代落点也可能是「本文件/本节」而非另一个文件（盲区登记就是并入 README 自身）
RE_SELF_ALT = re.compile(r"本文件|本文|本节|此处|就地")
# 前向引用：盲区登记表的「弥补动作」列会写「新建」+ 一个尚不存在的文档名，
# 这类指向未来产出，既不是断链也不是退役
RE_PLANNED = re.compile(r"新建|待建|计划新建|拟新建")
# 明显不是具体引用的：通配、尖括号占位、路径里的 ... 省略号、纯后缀，
# 以及命名模板里的版本/编号占位（`决策文件-vN.html`、`runbooks/REQ-xxx.spec.ts`）
PLACEHOLDER = re.compile(r"[*<>{}]|\.\.\.|^\.\w+$|-vN\.|(?:^|[-/])x{3,}|REQ-x")

# ---- typed edge H：理由锚点 §<节>.<序号>（workflow.md ⇄ workflow-rationale.md）----
RATIONALE = "core/workflow-rationale.md"
TRUNK = "workflow.md"            # 文中引用的写法（「workflow.md 步骤 7」），按它匹配
TRUNK_PATH = "core/workflow.md"  # dev-flow 里主干文件的实际位置（2026-11-08）
RE_ANCHOR = re.compile(r"§([0-9A-Z]{1,2})\.(\d{1,3})")
RE_ANCHOR_RANGE = re.compile(r"§([0-9A-Z]{1,2})\.(\d{1,3})\s*[–\-~]\s*§\1\.(\d{1,3})")
RE_ANCHOR_DEF = re.compile(r"^\s*-\s+\*\*§([0-9A-Z]{1,2})\.(\d{1,3})\b")
RE_ANCHOR_LINE = re.compile(r"理由|workflow-rationale")
# typed edge H/I 不扫这些前缀：knowledge/ 基线有自己的 § 节号体系（「§11.2」+「理由」同行很常见），
# scripts/tests/ 里是夹具文本不是引用。
TYPED_SKIP_PREFIXES = ("knowledge/", "scripts/tests/")
# ---- typed edge I：workflow.md 的稳定名称（步骤号 / H2 节名 / 段首加粗短语）----
RE_TRUNK_STEP = re.compile(r"workflow\.md`?[^\n]{0,60}?(?:步骤|step)\s*(\d{1,2})", re.I)
RE_TRUNK_NAME = re.compile(r"workflow\.md`?\s*(?:的\s*|'s\s+)?(?:[\"“「']\s*)?"
                           r"([A-Z][A-Za-z\-]+(?:\s+[A-Za-z\-]+){1,4}|「[^」]{3,40}」)")
RE_H2 = re.compile(r"^## (.+?)\s*$")
RE_FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
RE_STEP_DEF = re.compile(r"^(\d{1,2})\. \*\*")
RE_BOLD_LEAD = re.compile(r"^\s*(?:\d+\.\s+|-\s+)?\*\*([^*\n]{3,80}?)\*\*")


def anchor_refs(text: str):
    """返回 [(锚点, 行号)]。只认同一行含「理由」/「workflow-rationale」的 §x.y；区间展开。"""
    out = []
    for lineno, line in enumerate(text.splitlines(), 1):
        if not RE_ANCHOR_LINE.search(line):
            continue
        covered = []
        for m in RE_ANCHOR_RANGE.finditer(line):
            sec, a, b = m.group(1), int(m.group(2)), int(m.group(3))
            out.extend((f"§{sec}.{n}", lineno) for n in range(min(a, b), max(a, b) + 1))
            covered.append(m.span())
        for m in RE_ANCHOR.finditer(line):
            if any(s <= m.start() < e for s, e in covered):
                continue
            out.append((f"§{m.group(1)}.{m.group(2)}", lineno))
    return out


def anchor_defs(text: str):
    """附录里 `- **§x.y …**` 形态的定义 → {锚点: 行号}。"""
    out = {}
    for lineno, line in enumerate(text.splitlines(), 1):
        m = RE_ANCHOR_DEF.match(line)
        if m:
            out[f"§{m.group(1)}.{m.group(2)}"] = lineno
    return out


def trunk_anchors(text: str):
    """workflow.md 的稳定名称：(H2 节名列表, 段首加粗短语列表, 步骤号集合)。代码块内不算。"""
    heads, bolds, steps = [], [], set()
    fence = None   # 当前围栏标记（``` 或 ~~~，允许 ≤3 空格缩进）；None = 不在代码块内
    for line in text.splitlines():
        m = RE_FENCE.match(line)
        if m:
            mark = m.group(1)[0] * 3
            if fence is None:
                fence = mark
            elif mark == fence:
                fence = None
            continue
        if fence is not None:
            continue
        m = RE_H2.match(line)
        if m:
            heads.append(m.group(1).strip())
            continue
        m = RE_STEP_DEF.match(line)
        if m:
            steps.add(int(m.group(1)))
        m = RE_BOLD_LEAD.match(line)
        if m:
            bolds.append(m.group(1).strip().rstrip(".:：（(").strip())
    return heads, bolds, steps


def trunk_refs(text: str, known_lower, steps):
    """其它文件对 workflow.md 的稳定名称引用 → (步骤越界列表, 节名低置信列表)。"""
    bad_steps, lowconf = [], []
    for lineno, line in enumerate(text.splitlines(), 1):
        if TRUNK not in line:
            continue
        for m in RE_TRUNK_STEP.finditer(line):
            n = int(m.group(1))
            if n not in steps:
                bad_steps.append((lineno, n))
        for m in RE_TRUNK_NAME.finditer(line):
            phrase = m.group(1).strip("「」").strip()
            pl = phrase.lower()
            if any(pl in k or k in pl for k in known_lower):
                continue
            lowconf.append((lineno, phrase))
    return bad_steps, lowconf


def iter_files(root: Path, include_cards: bool, exts=SRC_EXTS, skip_paths=()):
    """遍历 flow 根下的文件。exts=None 表示所有类型（用于解析目标索引）。"""
    skip = set(SKIP_DIRS) if include_cards else set(SKIP_DIRS) | CARD_DIRS
    for dirpath, dirnames, filenames in os.walk(root):
        # 点目录默认跳过；.runs 例外：有的项目把产物放在那里，文档会引用
        dirnames[:] = [d for d in dirnames
                       if d not in skip and (not d.startswith(".") or d == ".runs")]
        for fn in filenames:
            fp = Path(dirpath) / fn
            # 基线表逐行列着「已知不存在的目标」，扫它自己只会得到一堆自造断链。
            # 按解析后的完整路径排除，不按文件名 —— 否则别处的同名文件会被静默跳过。
            if fp.resolve() in skip_paths:
                continue
            if exts is None or fn.endswith(exts):
                yield fp


def extract_refs(text: str, is_html: bool = False, bare: str = ""):
    """返回 (raw_token, 行号, 是否裸名, 原行文本) 列表。"""
    out = []
    for lineno, raw_line in enumerate(text.splitlines(), 1):
        line = raw_line
        cands = []
        loose = []
        if is_html:
            cands += [m.group(1) for m in RE_HREF.finditer(line)]
            line = RE_TAG.sub(" ", line)
        for m in RE_BACKTICK.finditer(line):
            # 反引号内容可能带参数或说明，取第一个 token
            cands.append(m.group(1).strip().split()[0] if m.group(1).strip() else "")
        cands += [m.group(1) for m in RE_MDLINK.finditer(line)]
        cands += [m.group(1) for m in RE_AT.finditer(line)]
        # 裸名（无反引号/链接包裹）在所有源类型都提取，但标记为 loose：
        # 解析成功才记为引用边；解析失败不当断链（散文提及代码文件名太常见），
        # 只进低置信段供人工看 —— 既不膨胀噪音，也不静默丢弃。
        for m in RE_BARE.finditer(line):
            tok = m.group(1)
            prev = line[m.start() - 1] if m.start() else ""
            if prev in "${":            # $DIR/x.md、${TMP}/y.json：运行时路径
                continue
            head = tok.split("/", 1)[0]
            if re.fullmatch(r"[A-Z_][A-Z0-9_]*", head):   # DIR/ ROOT/ TMP/
                continue
            loose.append(tok)
        for c in cands:
            c = c.strip().rstrip(".,;:，。、")
            if not c or PLACEHOLDER.search(c):
                continue
            if not FILE_TOKEN.match(c):
                continue
            out.append((c, lineno, False, raw_line))
        for c in loose:
            c = c.strip().rstrip(".,;:，。、")
            if c and not PLACEHOLDER.search(c) and FILE_TOKEN.match(c):
                out.append((c, lineno, True, raw_line))
    return out


class Resolver:
    REPO_SKIP = {"node_modules", ".git", ".next", ".venv", "venv", "__pycache__",
                 "dist", "build", ".pytest_cache", ".mypy_cache"}

    def __init__(self, root, repo, include_cards=False):
        self.root = root
        self.repo = repo
        # 解析目标索引要覆盖所有文件类型（.py/.jsonl/.spec.ts 都被引用过），
        # 只有「扫描源」才限定 .md/.sh。
        self.by_basename = defaultdict(list)
        self.flow_paths = []
        for p in iter_files(root, include_cards=include_cards, exts=None):
            self.by_basename[p.name].append(p)
            self.flow_paths.append(str(p.relative_to(root)))
        # 仓库侧索引：基线文档常用简写路径（loans/services.py 实为
        # server/app/loans/services.py），所以按「路径后缀」匹配。
        self.repo_paths = []
        if repo:
            # followlinks：项目里的文档目录可能是指向别处的 symlink
            seen_dirs = set()
            for dirpath, dirnames, filenames in os.walk(repo, followlinks=True):
                real = os.path.realpath(dirpath)
                if real in seen_dirs:
                    dirnames[:] = []
                    continue
                seen_dirs.add(real)
                dirnames[:] = [d for d in dirnames if d not in self.REPO_SKIP]
                for fn in filenames:
                    self.repo_paths.append(
                        str(Path(dirpath).relative_to(repo) / fn))
        self.repo_by_basename = defaultdict(list)
        for rp in self.repo_paths:
            self.repo_by_basename[rp.rsplit("/", 1)[-1]].append(rp)

    def repo_match(self, token):
        """token 作为路径后缀在仓库里找。返回命中列表。"""
        base = token.rsplit("/", 1)[-1]
        cands = self.repo_by_basename.get(base, [])
        if "/" not in token:
            return cands
        suffix = "/" + token
        return [c for c in cands if ("/" + c).endswith(suffix)]

    def resolve(self, token: str, src: Path):
        """返回 (kind, path)。kind ∈ internal / repo / external / dangling / ambiguous"""
        t = token[2:] if token.startswith("./") else token
        if t.startswith("~"):
            p = Path(os.path.expanduser(t))
            return ("external" if p.exists() else "dangling", p)
        if t.startswith("/"):
            p = Path(t)
            return ("external" if p.exists() else "dangling", p)

        # 1. 相对引用文件所在目录
        p = (src.parent / t).resolve()
        if p.exists():
            return ("internal" if self._under_root(p) else "external", p)
        # 2. 相对 flow 根
        p = (self.root / t).resolve()
        if p.exists():
            return ("internal", p)
        # 3. flow 根下按路径后缀 / basename 匹配（引用方常省略目录前缀）
        hits = [self.root / p for p in self.flow_paths
                if p == t or ("/" + p).endswith("/" + t)]
        if len(hits) == 1:
            return ("internal", hits[0])
        if len(hits) > 1:
            return ("ambiguous", hits)
        # 4. 项目仓库：按路径后缀匹配，容忍 server/app 这类省略的前缀
        if self.repo:
            hits = self.repo_match(t)
            if hits:
                return ("repo", hits[0])
        return ("dangling", t)

    def _under_root(self, p: Path):
        try:
            p.relative_to(self.root)
            return True
        except ValueError:
            return False


def find_sccs(edges):
    """Tarjan 强连通分量。返回大小 > 1 的分量（即互相可达的文件簇）。

    文档之间互相「参见」本来就成环，逐条列基本环没有信息量；
    分量才说明「这些文件是一坨、没有阅读顺序」。
    """
    index = {}
    low = {}
    on_stack = {}
    stack = []
    counter = [0]
    out = []
    nodes = set(edges) | {v for vs in edges.values() for v in vs}

    def strongconnect(v):
        # 显式栈，避免文件多时递归超限
        work = [(v, iter(sorted(edges.get(v, ()))))]
        index[v] = low[v] = counter[0]; counter[0] += 1
        stack.append(v); on_stack[v] = True
        while work:
            u, it = work[-1]
            advanced = False
            for w in it:
                if w not in index:
                    index[w] = low[w] = counter[0]; counter[0] += 1
                    stack.append(w); on_stack[w] = True
                    work.append((w, iter(sorted(edges.get(w, ())))))
                    advanced = True
                    break
                elif on_stack.get(w):
                    low[u] = min(low[u], index[w])
            if advanced:
                continue
            work.pop()
            if work:
                low[work[-1][0]] = min(low[work[-1][0]], low[u])
            if low[u] == index[u]:
                comp = []
                while True:
                    w = stack.pop(); on_stack[w] = False
                    comp.append(w)
                    if w == u:
                        break
                if len(comp) > 1:
                    out.append(sorted(comp))

    for n in sorted(nodes):
        if n not in index:
            strongconnect(n)
    return sorted(out, key=len, reverse=True)


def load_baseline(path: Path):
    """读可接受基线表，返回 {(源文件, 目标): (类别, 理由)}。

    键不含行号 —— 行号随编辑漂移，基线不该因无关编辑失效。
    表格式见 refgraph-baseline.md 头部说明。
    """
    out = {}
    if not path.exists():
        return out
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.startswith("|") or line.startswith("| ---") or "| 源文件 " in line:
            continue
        cols = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cols) < 4:
            continue
        src, tok, cat, why = (c.strip("`") for c in cols[:4])
        out[(src, tok)] = (cat, why)
    return out


def changed_since(root: Path, commit: str):
    """该提交以来改动过的源文件（含未提交改动）。返回 None 表示不过滤。"""
    import subprocess
    paths = set()
    for cmd in (["git", "diff", "--name-only", commit],
                ["git", "diff", "--name-only", "--cached", commit],
                ["git", "ls-files", "--others", "--exclude-standard"]):
        r = subprocess.run(cmd, cwd=root, capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"--since 无法解析 {commit}：{r.stderr.strip()}")
        paths.update(x for x in r.stdout.splitlines() if x)
    return paths


def split_retired(dangling, line_kinds):
    """把断链拆成 (真断链, 退役候选, 计划产出)。

    退役候选需同时满足：同一行有退役措辞，**且**给出了去向 —— 去向可以是同一行
    另一个能解析的引用，也可以是「并入本文件/本节」这种自指。只说「已并入」
    却不说并到哪里的，仍算断链（fail-open：分不清就报）。

    计划产出是前向引用（「新建」+ 文档名），指向尚未创建的文档，单独一类。
    """
    real, retired, planned = [], [], []
    for src, lineno, token, line in dangling:
        others = [t for t, k in line_kinds.get((src, lineno), ())
                  if t != token and k in ("internal", "repo", "external")]
        # 「新建」须紧邻 token 才算计划产出，避免整行任意位置的该词误判
        idx = line.find(token)
        near = line[max(0, idx - 12):idx] if idx >= 0 else ""
        if RE_PLANNED.search(near):
            planned.append((src, lineno, token))
        elif RE_RETIRED.search(line) and (others or RE_SELF_ALT.search(line)):
            retired.append((src, lineno, token,
                            others[0] if others else "本文件/本节"))
        else:
            real.append((src, lineno, token, line))
    return real, retired, planned


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=str(Path(__file__).resolve().parents[2]),
                    help="flow 仓根，默认按本脚本位置推导")
    ap.add_argument("--repo", default=None, help="项目工作区根，用于解析 backend/CLAUDE.md 这类引用")
    ap.add_argument("--cards", action="store_true", help="把 requirements/ 下的需求卡也纳入扫描")
    ap.add_argument("--since", metavar="COMMIT",
                    help="只报告该提交以来改动过的源文件（含未提交改动）")
    ap.add_argument("--baseline", metavar="PATH",
                    help="可接受基线表路径，默认用脚本旁边的 refgraph-baseline.md（本仓库目前没有这张表，按空表处理）")
    ap.add_argument("--no-baseline", action="store_true",
                    help="忽略 refgraph-baseline.md，把已接受项也当断链报出")
    ap.add_argument("--fail-on-dangling", action="store_true",
                    help="存在真断链时退出码 1；退役候选与低置信项不影响退出码")
    args = ap.parse_args()

    root = Path(os.path.expanduser(args.root)).resolve()
    repo = Path(os.path.expanduser(args.repo)).resolve() if args.repo else None
    if not root.is_dir():
        sys.exit(f"flow 根不存在: {root}")

    baseline_path = (Path(os.path.expanduser(args.baseline)).resolve() if args.baseline
                     else (Path(__file__).resolve().parent / "refgraph-baseline.md"))
    skip_paths = frozenset() if args.no_baseline else frozenset({baseline_path})
    resolver = Resolver(root, repo, include_cards=args.cards)
    files = sorted(iter_files(root, args.cards, skip_paths=skip_paths))
    changed = changed_since(root, args.since) if args.since else None

    edges = defaultdict(set)          # internal md/sh -> internal
    indeg = defaultdict(set)
    dangling = []                     # (src, lineno, token, line)
    loose_unresolved = []             # 裸名且解析不出：低置信
    ambiguous = []
    repo_refs = defaultdict(set)
    ext_refs = defaultdict(set)
    line_kinds = defaultdict(list)    # (src, lineno) -> [(token, kind)]，退役判定用
    texts = {}                        # rel -> text，typed edge H/I 复用

    for f in files:
        try:
            text = f.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        texts[str(f.relative_to(root))] = text
        seen = set()
        for token, lineno, is_loose, line in extract_refs(text, is_html=f.suffix.lower() == ".html",
                                          bare=("" if f.suffix.lower() == ".md"
                                                else "prose" if f.suffix.lower() == ".html"
                                                else "code")):
            kind, target = resolver.resolve(token, f)
            line_kinds[(str(f.relative_to(root)), lineno)].append((token, kind))
            if is_loose and kind in ("dangling", "ambiguous"):
                loose_unresolved.append((str(f.relative_to(root)), lineno, token))
                continue
            # 去重键必须含行号：同一文件里两行引用同一目标是两处独立引用，
            # 其中一处可能日后变成真断链，合并上报会把它藏掉
            key = (lineno, token, kind)
            if kind == "internal":
                rel_s, rel_t = f.relative_to(root), target.relative_to(root)
                if rel_s != rel_t:
                    edges[str(rel_s)].add(str(rel_t))
                    indeg[str(rel_t)].add(str(rel_s))
            elif kind == "repo":
                repo_refs[str(f.relative_to(root))].add(token)
            elif kind == "external":
                ext_refs[str(f.relative_to(root))].add(token)
            elif kind == "ambiguous":
                if key not in seen:
                    ambiguous.append((str(f.relative_to(root)), lineno, token,
                                      [str(h.relative_to(root)) for h in target]))
            else:
                if key not in seen:
                    dangling.append((str(f.relative_to(root)), lineno, token, line))
            seen.add(key)

    print(f"# dev flow 引用图扫描")
    print(f"\nflow 根: {root}")
    if repo:
        print(f"项目仓库根: {repo}")
    ext_label = "/".join(e.lstrip(".") for e in SRC_EXTS)
    card_label = "含" if args.cards else "不含"
    print(f"扫描文件: {len(files)} 个（{ext_label}，{card_label} requirements/）")
    total_edges = sum(len(v) for v in edges.values())
    print(f"内部引用边: {total_edges} 条，涉及 {len(edges)} 个源文件")

    real_dangling, retired, planned = split_retired(dangling, line_kinds)
    baseline = {} if args.no_baseline else load_baseline(baseline_path)
    accepted = [(s_, l_, t_, baseline[(s_, t_)])
                for s_, l_, t_, _ in real_dangling if (s_, t_) in baseline]
    real_dangling = [r for r in real_dangling if (r[0], r[2]) not in baseline]
    if changed is not None:
        keep = lambda rows: [r for r in rows if r[0] in changed]
        real_dangling, retired = keep(real_dangling), keep(retired)
        planned, accepted = keep(planned), keep(accepted)
        loose_unresolved = keep(loose_unresolved)
        ambiguous = keep(ambiguous)
        print(f"\n（--since {args.since}：只报告改动过的 {len(changed)} 个文件）")

    print(f"\n## A. 断链（目标不存在，且同一行没有退役说明+替代落点）")
    if not real_dangling:
        print("无")
    else:
        for src, ln, tok, _line in sorted(real_dangling):
            print(f"- `{src}:{ln}` → `{tok}`")

    print(f"\n## A1. 已接受基线（{len(accepted)} 条，见 refgraph-baseline.md，不计入断链）")
    if not accepted:
        print("无")
    else:
        by_cat = defaultdict(list)
        for src, ln, tok, (cat, _why) in accepted:
            by_cat[cat].append(f"`{src}:{ln}` → `{tok}`")
        for cat in sorted(by_cat):
            print(f"- **{cat}**（{len(by_cat[cat])}）：{'; '.join(sorted(by_cat[cat]))}")
    stale = [k for k in baseline
             if k not in {(s_, t_) for s_, _l, t_, _ in accepted}]
    if stale:
        print(f"\n  ⚠ 基线表有 {len(stale)} 条已不再命中（目标已补齐或引用已删），可以摘掉：")
        for src, tok in sorted(stale):
            print(f"  - `{src}` → `{tok}`")

    print(f"\n## A2. 退役候选（{len(retired)} 条，同行已写明退役且给出去向，不算缺陷）")
    if not retired:
        print("无")
    else:
        for src, ln, tok, alt in sorted(retired):
            print(f"- `{src}:{ln}` → `{tok}`（同行去向：{alt}）")

    print(f"\n## A3. 计划产出（{len(planned)} 条，「新建」式前向引用，本就该不存在）")
    if not planned:
        print("无")
    else:
        for src, ln, tok in sorted(planned):
            print(f"- `{src}:{ln}` → `{tok}`")

    print("\n## B. 同名多处（引用方没写路径，flow 根下有多个同名文件）")
    if not ambiguous:
        print("无")
    else:
        for src, ln, tok, hits in sorted(ambiguous):
            print(f"- `{src}:{ln}` → `{tok}`，候选 {len(hits)}：{', '.join(hits)}")

    print("\n## C. 互相可达的文件簇（强连通分量，簇内没有阅读顺序）")
    sccs = find_sccs(edges)
    if not sccs:
        print("无（引用图是有向无环的）")
    else:
        for comp in sccs:
            print(f"\n- **{len(comp)} 个文件成一簇**：")
            for n in comp:
                print(f"  - `{n}`")

    print("\n## D. 被引用最多的文件（谁是枢纽）")
    for node, srcs in sorted(indeg.items(), key=lambda kv: -len(kv[1]))[:12]:
        print(f"- `{node}` ← {len(srcs)} 个文件")

    print("\n## E. 孤儿文件（flow 内没有任何 .md/.sh 引用它）")
    referenced = set(indeg)
    orphans = [str(f.relative_to(root)) for f in files
               if str(f.relative_to(root)) not in referenced]
    if not orphans:
        print("无")
    else:
        for o in sorted(orphans):
            print(f"- `{o}`")

    print(f"\n## G. 低置信裸名（无标记包裹且解析不出，{len(loose_unresolved)} 条）")
    print("散文里提到的代码文件名多落在这里，也可能藏着真断链——人工扫，不当失败。")
    for src, ln, tok in sorted(loose_unresolved)[:25]:
        print(f"- `{src}:{ln}` → `{tok}`")
    if len(loose_unresolved) > 25:
        print(f"- …… 另有 {len(loose_unresolved) - 25} 条")

    print("\n## F. 指向项目仓库的引用（跨仓边，随仓库演进会腐坏）")
    if not repo:
        print("（未传 --repo，跳过）")
    elif not repo_refs:
        print("无")
    else:
        for src, toks in sorted(repo_refs.items()):
            print(f"- `{src}` → {', '.join('`%s`' % t for t in sorted(toks))}")

    # ---- H. 理由锚点：workflow.md 等 ⇄ workflow-rationale.md ----
    defs = anchor_defs(texts.get(RATIONALE, ""))
    anchor_dangling, anchor_used = [], set()
    for rel, text in texts.items():
        if not rel.endswith(".md") or rel == RATIONALE or rel.startswith(TYPED_SKIP_PREFIXES):
            continue
        for tok, ln in anchor_refs(text):
            if tok in defs:
                anchor_used.add(tok)
            else:
                anchor_dangling.append((rel, ln, tok))
    anchor_orphans = sorted(set(defs) - anchor_used)
    if changed is not None:
        anchor_dangling = [r for r in anchor_dangling if r[0] in changed]
    print(f"\n## H. 理由锚点（§x.y ⇄ `{RATIONALE}`；只认同行含「理由」的引用）")
    if RATIONALE not in texts:
        print(f"（未找到 `{RATIONALE}`，跳过）")
    else:
        print(f"附录定义 {len(defs)} 条，被引用 {len(anchor_used)} 条")
        print(f"\n### H1. 悬空锚点（{len(anchor_dangling)} 条，引用了附录里不存在的编号——计入断链）")
        if not anchor_dangling:
            print("无")
        for src, ln, tok in sorted(anchor_dangling):
            print(f"- `{src}:{ln}` → `{tok}` 悬空")
        print(f"\n### H2. 附录孤儿（{len(anchor_orphans)} 条，定义了但正文无人指向——只报不判；按全仓计算，不受 --since 影响）")
        if not anchor_orphans:
            print("无")
        for tok in anchor_orphans:
            print(f"- `{tok}`（`{RATIONALE}:{defs[tok]}`）")

    # ---- I. workflow.md 稳定名称：步骤号 / 节名 ----
    step_dangling, name_lowconf = [], []
    if TRUNK_PATH in texts:
        heads, bolds, steps = trunk_anchors(texts[TRUNK_PATH])
        known_lower = [h.lower() for h in heads] + [b.lower() for b in bolds]
        for rel, text in texts.items():
            if rel == TRUNK_PATH or rel.startswith(TYPED_SKIP_PREFIXES):
                continue
            bad, low = trunk_refs(text, known_lower, steps)
            step_dangling += [(rel, ln, n) for ln, n in bad]
            name_lowconf += [(rel, ln, p) for ln, p in low]
        if changed is not None:
            step_dangling = [r for r in step_dangling if r[0] in changed]
            name_lowconf = [r for r in name_lowconf if r[0] in changed]
    print(f"\n## I. `{TRUNK}` 稳定名称引用（步骤号 / H2 节名 / 段首加粗短语）")
    if TRUNK_PATH not in texts:
        print(f"（未找到 `{TRUNK_PATH}`，跳过）")
    else:
        print(f"主干步骤 {sorted(steps)}，H2 节 {len(heads)} 个，段首加粗短语 {len(bolds)} 个")
        print(f"\n### I1. 步骤号越界（{len(step_dangling)} 条——计入断链）")
        if not step_dangling:
            print("无")
        for src, ln, n in sorted(step_dangling):
            print(f"- `{src}:{ln}` → 步骤 {n} 不存在")
        print(f"\n### I2. 节名低置信（{len(name_lowconf)} 条，紧跟 workflow.md 的短语对不上任何节名——人工看，不判）")
        if not name_lowconf:
            print("无")
        for src, ln, p in sorted(name_lowconf)[:30]:
            print(f"- `{src}:{ln}` → 「{p}」")
        if len(name_lowconf) > 30:
            print(f"- …… 另有 {len(name_lowconf) - 30} 条")

    hard = len(real_dangling) + len(anchor_dangling) + len(step_dangling)
    if args.fail_on_dangling and hard:
        print(f"\nFAIL: {len(real_dangling)} 条文件断链 + {len(anchor_dangling)} 条 § 悬空 + {len(step_dangling)} 条步骤越界")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main() or 0)
