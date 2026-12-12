#!/usr/bin/env python3
"""List the user-visible items a UI diff adds, and pick the visible-change channel.

    ui-diff-surface.py --root DIR --base-ref REF --ui-paths "<pathspecs>"
                       [--tier Light|Standard|High-risk] [--prototype]

Called by `visible-ack.sh surface` (which loads the profile). Compares the tracked
working tree plus untracked files under the UI paths against merge-base(REF, HEAD),
the same state `review-diff.sh` hands to the reviewer. Line-level regexes, no AST
(2026-12-05, user: light scan; it only has to give the reviewer a short list).

Output 1, 新增用户可见项 (from `+` lines; comments skipped):
  文案      new CJK text
  元素      new JSX / WXML element tags (opening tags only)
  提示      new toast / message / notification / Modal / Alert / confirm calls
  条件渲染  new conditional render (`&& <`, `? <`, `: <`, wx:if / v-if)

Output 2, the channel (last line `通道: diff-audited` or `通道: runtime`):
  diff-audited  Light, no prototype / design comparison asked for, and the diff
                removes no existing element, form item or column and rewrites no
                whole component. The list goes into the code review instead of a
                runtime before/after capture.
  runtime       anything else; the reasons are listed. Use the before/after
                capture (`visible-ack.sh before` / `record --after`).

Exit 0 = diff-audited, 1 = runtime, 2 = cannot compute.
"""
import argparse
import os
import re
import subprocess
import sys
from collections import Counter

CJK = re.compile(r"[㐀-鿿！-～　-〿][^\n'\"`<>{}]*")
TAG = re.compile(r"<([A-Za-z][\w.\-]*)")
PROMPT = re.compile(r"\b(toast|Toast|message|notification|Modal|Alert|alert|confirm|showToast|showModal|Dialog|Snackbar)\b\s*[.(]")
COND = re.compile(r"(&&|\?|:)\s*\(?\s*<[A-Za-z]|\b(wx:if|wx:elif|v-if|v-else-if|v-show)\s*=")
FORM = re.compile(r"\b(Form\.Item|FormItem|form-item)\b|<(input|select|textarea|Input|Select|Picker|picker|Switch|switch|Checkbox|Radio)\b")
COLUMN = re.compile(r"\b(dataIndex|accessorKey|prop)\s*[:=]")
COMMENT = re.compile(r"^\s*(//|/\*|\*|\{/\*|<!--|#)")
REWRITE_MIN_REMOVED = 20     # a rewrite removes at least this many lines ...
REWRITE_SHARE = 0.6          # ... and at least this share of the old file


def git(root, *args):
    return subprocess.run(["git", "-C", root, *args], check=True, capture_output=True).stdout


def scan(lines):
    """Visible items in a list of code lines (comments skipped)."""
    items = []
    for ln in lines:
        if COMMENT.match(ln):
            continue
        for m in CJK.finditer(ln):
            text = m.group(0).strip()
            if text:
                items.append(("文案", text[:60]))
        for m in TAG.finditer(ln):
            items.append(("元素", "<" + m.group(1) + ">"))
        for m in PROMPT.finditer(ln):
            items.append(("提示", m.group(1)))
        if COND.search(ln):
            items.append(("条件渲染", ln.strip()[:80]))
    return items


def structure(lines):
    """Counter of structural things whose removal upgrades to runtime."""
    c = Counter()
    for ln in lines:
        if COMMENT.match(ln):
            continue
        for m in TAG.finditer(ln):
            c["元素 <" + m.group(1) + ">"] += 1
        c["表单项"] += sum(1 for _ in FORM.finditer(ln))
        c["列定义"] += sum(1 for _ in COLUMN.finditer(ln))
    return c


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--base-ref", required=True)
    ap.add_argument("--ui-paths", required=True)
    ap.add_argument("--tier", default="Light")
    ap.add_argument("--prototype", action="store_true")
    a = ap.parse_args()
    specs = a.ui_paths.split()
    try:
        base = git(a.root, "merge-base", a.base_ref, "HEAD").strip().decode()
        diff = git(a.root, "-c", "core.quotePath=false", "diff", "-U0", "--no-renames", "--no-color", base, "--", *specs).decode("utf-8", "replace")
        untracked = [p for p in git(a.root, "-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard", "-z", "--", *specs).decode("utf-8", "replace").split("\0") if p]
    except subprocess.CalledProcessError as exc:
        print(f"ui-diff-surface: git 失败: {exc.stderr.decode('utf-8', 'replace').strip()}", file=sys.stderr)
        return 2

    files = {}   # path -> {"+": [...], "-": [...], "deleted": bool}
    cur, old, in_hunk = None, None, False
    for ln in diff.splitlines():
        if ln.startswith("diff --git "):
            cur, old, in_hunk = None, None, False
        elif ln.startswith("@@"):
            in_hunk = True
            if cur is None and old is not None:   # "+++ /dev/null": the whole file was deleted
                cur = files.setdefault(old, {"+": [], "-": [], "deleted": True})
        elif not in_hunk:
            if ln.startswith("--- a/"):
                old = ln[6:]
            elif ln.startswith("+++ b/"):
                cur = files.setdefault(ln[6:], {"+": [], "-": [], "deleted": False})
        elif cur is not None and ln.startswith("+"):
            cur["+"].append(ln[1:])
        elif cur is not None and ln.startswith("-"):
            cur["-"].append(ln[1:])
    for p in untracked:
        try:
            with open(os.path.join(a.root, p), encoding="utf-8", errors="replace") as f:
                files.setdefault(p, {"+": [], "-": [], "deleted": False})["+"].extend(f.read().splitlines())
        except OSError:
            continue

    reasons = []
    if a.tier != "Light":
        reasons.append(f"档位是 {a.tier}（只有 Light 可走轻量通道）")
    if a.prototype:
        reasons.append("需求带原型 / 设计图 / 截图对照要求")
    print("新增用户可见项（从 diff 的新增行抽取；清单不是全部，见下方提醒）：")
    total = 0
    for path in sorted(files):
        f = files[path]
        # An item also on a removed line of the same file already existed (a changed
        # attribute re-emits the tag and its text): only the surplus counts as new.
        left = Counter(scan(f["-"]))
        items = []
        for it in scan(f["+"]):
            if left[it] > 0:
                left[it] -= 1
            else:
                items.append(it)
        removed = structure(f["-"]) - structure(f["+"])
        if f["deleted"]:
            reasons.append(f"{path}：整个文件删除")
        elif removed:
            reasons.append(f"{path}：删除既有 " + "、".join(f"{k}×{v}" for k, v in sorted(removed.items())))
        if len(f["-"]) >= REWRITE_MIN_REMOVED and not f["deleted"]:
            try:
                old_n = len(git(a.root, "show", f"{base}:{path}").decode("utf-8", "replace").splitlines())
            except subprocess.CalledProcessError:
                old_n = 0
            if old_n and len(f["-"]) / old_n >= REWRITE_SHARE:
                reasons.append(f"{path}：删改了原文件 {len(f['-'])}/{old_n} 行，按整组件重写处理")
        if not items:
            continue
        print(f"  {path}")
        seen = set()
        for kind, text in items:
            if (kind, text) in seen:
                continue
            seen.add((kind, text))
            total += 1
            print(f"    [{kind}] {text}")
    if total == 0:
        print("  （无）")
    print("提醒：清单只抽新增行里的字面量、标签和调用；删掉显示条件、改默认值等让隐藏内容露出的变化不在清单里，审查时同样要报。")
    if reasons:
        print("需要运行时对账（visible-ack before / record --after）的原因：")
        for r in reasons:
            print(f"  - {r}")
        print("通道: runtime")
        return 1
    print("通道: diff-audited")
    return 0


if __name__ == "__main__":
    sys.exit(main())
