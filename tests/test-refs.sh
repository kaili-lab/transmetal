#!/bin/bash
# Every file a rule or adapter doc points at must exist, and the core must not
# name a specific project, machine path or excluded tool.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
/usr/bin/python3 - "$FLOW" <<'PY'
import re, sys
from pathlib import Path
flow = Path(sys.argv[1])
# the public entry documents, English and Chinese; a missing one fails instead of being skipped
entry = [flow / n for n in ("README.md", "README.zh-CN.md", "DESIGN.md", "DESIGN.zh-CN.md")]
# the example guides get the same link check; the artifacts they introduce are another project's records
guides = [flow / "examples" / n for n in ("README.md", "README.zh-CN.md")]
docs = list((flow / "core").rglob("*.md")) + list((flow / "adapters").rglob("*.md")) + entry + guides + list((flow / "docs").rglob("*.md"))
fail = 0
# entry documents link with Markdown links, which the backtick patterns below do not see
link = re.compile(r"\]\((?!https?://|mailto:|#)([^)\s#]+)(?:#[^)\s]*)?\)")
assert [m.group(1) for m in link.finditer("[a](core/x.md#s) [b](https://e.com/y) [c](#z)")] == ["core/x.md"], "positive control failed (link)"
for d in entry + guides:
    name = d.relative_to(flow)
    if not d.exists():
        print(f"  not ok  缺对外文档 {name}"); fail += 1
        continue
    links = [(i, m.group(1)) for i, line in enumerate(d.read_text(encoding="utf-8").splitlines(), 1) for m in link.finditer(line)]
    if not links:
        print(f"  not ok  {name} 里一条相对链接都没读到"); fail += 1
    for i, p in links:
        if not (d.parent / p).exists():
            print(f"  not ok  {name}:{i} -> {p} 不存在"); fail += 1
# agents/ and a bare metrics/ are the old flow's layout; listing them here makes any such
# leftover path fail, because neither directory exists in this repository.
ref = re.compile(r"`(?:<flow>/)?((?:core|scripts|adapters|install|profiles|tests|docs|agents|metrics)/[A-Za-z0-9_./-]+)`")
assert ref.search("`agents/card-gapfinder.md`") and ref.search("`metrics/flow-defects.md`") and not ref.search("`<cards>/metrics/flow-defects.md`"), "positive control failed (ref)"
for d in docs:
    if not d.exists():
        continue
    for i, line in enumerate(d.read_text(encoding="utf-8").splitlines(), 1):
        for m in ref.finditer(line):
            p = m.group(1).split("::")[0].rstrip(".")
            if any(ch in p for ch in "<*{"):
                continue
            if not (flow / p).exists():
                print(f"  not ok  {d.relative_to(flow)}:{i} -> {p} 不存在"); fail += 1
# any `<flow>/<path>` must exist, whatever its top directory (catches a dropped `core/`,
# e.g. `<flow>/requirement-template.md`, which the directory-prefixed pattern above skips)
flow_ref = re.compile(r"`<flow>/([^`\s]+)")
assert flow_ref.search("`<flow>/requirement-template.md`").group(1) == "requirement-template.md", "positive control failed (flow_ref)"
for d in docs:
    if not d.exists():
        continue
    for i, line in enumerate(d.read_text(encoding="utf-8").splitlines(), 1):
        for m in flow_ref.finditer(line):
            p = m.group(1).split("::")[0].rstrip(".,;:)")
            if any(ch in p for ch in "<*{$"):
                continue
            if not (flow / p).exists():
                print(f"  not ok  {d.relative_to(flow)}:{i} -> <flow>/{p} 不存在"); fail += 1
# bare sibling references inside core/ (e.g. `review.md`)
for d in (flow / "core").rglob("*.md"):
    for i, line in enumerate(d.read_text(encoding="utf-8").splitlines(), 1):
        for m in re.finditer(r"`([a-z][a-z0-9-]+\.md)`", line):
            name = m.group(1)
            if name in ("CLAUDE.md", "AGENTS.md", "README.md", "profile.md", "capabilities.md", "requirement.md", "solution.md", "checklist.md", "handoff.md", "flow-defects.md", "retro-notes.md", "user-feedback.md", "review-register.md", "adjudication.md", "brief.md", "verdict-a.md", "verdict-b.md", "dispatch.md", "CLAUDE.local.md"):
                continue
            if not any((flow / "core" / sub / name).exists() for sub in ("", "templates", "roles")):
                print(f"  not ok  {d.relative_to(flow)}:{i} -> {name} 在 core/ 下找不到"); fail += 1
# `X.md`「节名」 must name a heading or a leading bold label (`- **Reuse rules.**`) in X.md
sec = re.compile(r"`(?:<flow>/)?(?:core/)?((?:templates/|roles/|light/)*[a-z][a-z0-9-]*\.md)`((?:「[^」]+」)+)")
lead_bold = re.compile(r"^\s*(?:[-*]|\d+\.)?\s*\*\*([^*]+)\*\*")
def labels(text):
    out = []
    for l in text.splitlines():
        if l.startswith("#"):
            out.append(l)
        m = lead_bold.match(l)
        if m:
            out.append(m.group(1))
    return out
ctl = labels("# T\n## 复盘\n- **Reuse rules.** x\n正文里的「复盘输入清单」\n")
assert any("复盘" in h for h in ctl) and any("Reuse rules" in h for h in ctl) and not any("复盘输入清单" in h for h in ctl), "positive control failed (labels)"
assert sec.search("见 `metrics.md`「复盘输入清单」「规则误读」").group(2) == "「复盘输入清单」「规则误读」", "positive control failed (sec)"
for d in list((flow / "core").rglob("*.md")) + list((flow / "adapters").rglob("*.md")):
    for i, line in enumerate(d.read_text(encoding="utf-8").splitlines(), 1):
        for m in sec.finditer(line):
            target = next((flow / "core" / sub / m.group(1) for sub in ("", "templates", "roles") if (flow / "core" / sub / m.group(1)).exists()), None)
            if target is None:
                continue
            have = labels(target.read_text(encoding="utf-8"))
            for s in re.findall(r"「([^」]+)」", m.group(2)):
                if not any(s in h for h in have):
                    print(f"  not ok  {d.relative_to(flow)}:{i} -> {m.group(1)}「{s}」 不是该文件的标题或加粗条目"); fail += 1
# the core must stay neutral. Fixed patterns: machine paths, real-looking task ids,
# the dropped Codex executor. This machine's own project names,
# user name and review models are read from the local config at test time, so they
# are never written into the repository. Limitation: a user name that is an ordinary
# word ("dev", "admin") will report false hits; revisit if that ever happens.
import os
def word(w):
    return r"(?<![A-Za-z0-9])" + re.escape(w) + r"(?![A-Za-z0-9])"
fixed = [r"/Users/[^/\s]+/", r"/home/[^/\s]+/", r"codex exec", r"REQ-20\d\d-\d{4}"]
cfg = Path(os.environ.get("DEVFLOW_CONFIG_DIR") or Path.home() / ".config" / "dev-flow")
local = set()
if (cfg / "profiles").is_dir():
    local |= {x.name for x in (cfg / "profiles").iterdir() if x.is_dir() and not (flow / "profiles" / x.name).exists()}
local.add(os.environ.get("USER", ""))
chain = Path(os.environ.get("DEVFLOW_REVIEW_CHAIN_CONF") or cfg / "review-chain.conf")
if chain.is_file():
    for m in re.finditer(r"omp:([^\s,#]+)", chain.read_text(encoding="utf-8")):
        local |= {m.group(1), m.group(1).rsplit("/", 1)[-1]}
local = sorted(w for w in local if len(w) >= 3)
bad = re.compile("|".join(fixed + [word(w) for w in local]), re.IGNORECASE)
scan = [x for d0 in ("core", "scripts", "adapters", "install", "tests", "docs", "profiles/example") for x in (flow / d0).rglob("*")]
for d in scan + [x for x in entry if x.exists()]:
    if d.is_dir() or d.suffix not in (".md", ".sh", ".py", ".ts", ".js", ".tmpl", ".yml", ".json", ".conf", ".env") or "__pycache__" in d.parts or d.name == "test-refs.sh":
        continue
    for i, line in enumerate(d.read_text(encoding="utf-8").splitlines(), 1):
        if bad.search(line):
            print(f"  not ok  {d.relative_to(flow)}:{i} 含项目或机器专有内容：{line.strip()[:100]}"); fail += 1
# examples/ holds real records of a public project: its name, its card ids and the review model
# belong there. Machine paths, e-mail addresses, session ids and this user's name do not.
user = os.environ.get("USER", "")
private = re.compile("|".join(fixed[:2] + [r"[\w.+-]+@[\w-]+\.[\w.]+", r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"] + ([word(user)] if len(user) >= 3 else [])), re.IGNORECASE)
assert all(private.search(x) for x in ("/Users/someone/x", "a.b@example.com", "01234567-89ab-cdef-0123-456789abcdef")) and not private.search("REQ-2026-0001 claude:sonnet @ v0.1"), "positive control failed (examples)"
shown = [d for d in sorted((flow / "examples").rglob("*")) if d.is_file() and d.name != ".DS_Store"]
for d in shown:
    for i, line in enumerate(d.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        if private.search(line):
            print(f"  not ok  {d.relative_to(flow)}:{i} 含机器路径、邮箱、会话号或用户名：{line.strip()[:100]}"); fail += 1
print(f"  examples/：已扫 {len(shown)} 个文件")
# Publish denylist: words that must never reach the public copy (employer, product and
# tracker names, real ids). The list lives outside the repository for the same reason as
# above. Unlike the scan above it covers every file type and every path, this one included.
# No list (anyone but the maintainer) = said out loud, not failed; scripts/export-public.sh
# refuses to run without one.
def deny_words(text):
    return [l.strip() for l in text.splitlines() if l.strip() and not re.match(r"\s*#(?!\d)", l)]
def deny_re(words):
    edge = lambda w: ("(?<![A-Za-z0-9])" if re.match(r"[A-Za-z0-9]", w) else "") + re.escape(w) + ("(?![A-Za-z0-9])" if re.search(r"[A-Za-z0-9]$", w) else "")
    return re.compile("|".join(edge(w) for w in words), re.IGNORECASE)
ctl = deny_re(deny_words("# note\n\n#12\nacme\n甲乙\nx/\n"))
assert all(ctl.search(s) for s in ("PR #12。", "ACME_two", "在甲乙丙", "x/y")) and not any(ctl.search(s) for s in ("#123", "acmeist", "note", "甲")), "positive control failed (denylist)"
deny_file = cfg / "publish-denylist"
words = deny_words(deny_file.read_text(encoding="utf-8")) if deny_file.is_file() else []
if not words:
    print(f"  公开词表：未检查（{deny_file} 不存在或为空）")
else:
    deny, seen = deny_re(words), 0
    assert all(deny.search(w) for w in words), "positive control failed (denylist words)"
    for d in sorted(flow.rglob("*")):
        rel = d.relative_to(flow)
        if d.is_dir() or rel.parts[0] == "private" or {".git", "__pycache__"} & set(rel.parts) or d.name == ".DS_Store":
            continue
        seen += 1
        if deny.search(str(rel)):
            print(f"  not ok  {rel} 路径含公开词表里的词"); fail += 1
        for i, line in enumerate(d.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            m = deny.search(line)
            if m:
                print(f"  not ok  {rel}:{i} 含公开词表里的词「{m.group(0)}」"); fail += 1
    assert seen, "denylist scan read no file"
    print(f"  公开词表：{len(words)} 个词，已扫 {seen} 个文件")
# bash 3.2 under a UTF-8 locale swallows the first byte of a multi-byte character
# written right after `$var` (old flow, 2026-09-23); always brace such variables.
mb = re.compile(r"\$[A-Za-z_][A-Za-z0-9_]*(?=[^\x00-\x7f])")
assert mb.search("echo $" + "ROOT（x）") and not mb.search("echo ${ROOT}（x）"), "positive control failed (mb)"
for d in list(flow.rglob("*.sh")):
    if ".git" in d.parts:
        continue
    for i, line in enumerate(d.read_text(encoding="utf-8").splitlines(), 1):
        if mb.search(line):
            print(f"  not ok  {d.relative_to(flow)}:{i} 变量后紧跟多字节字符，改成 ${{VAR}}：{line.strip()[:80]}"); fail += 1
# positive control: the neutrality regex must catch known-bad strings, and every
# word read from this machine must really be in it
assert bad.search("/Users/someone/x") and bad.search("/home/someone/x") and bad.search("Codex exec -m") and bad.search("REQ-2026-0041"), "positive control failed"
assert re.search(word("acme"), "ACME-two", re.I) and re.search(word("acme"), "x/acme_y", re.I) and not re.search(word("acme"), "acmeist", re.I) and re.search(word("p/m-1.2"), "omp:p/m-1.2,x"), "positive control failed (word)"
assert all(bad.search(w) for w in local), "positive control failed (local words)"
print(f"  本机专有词 {len(local)} 个（项目配置名、用户名、审查模型），已并入中立性检查")
print(f"PASS={'1' if fail == 0 else '0'} FAIL={fail}")
sys.exit(1 if fail else 0)
PY
