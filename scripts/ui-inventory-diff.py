#!/usr/bin/env python3
"""Compare two ui-inventory captures (scripts/ui-inventory.js).

    ui-inventory-diff.py BEFORE.json AFTER.json

Prints what a user can see or operate that was added, removed or changed between
the captures, coarse to fine, so the reconciliation judges a short list instead of
a raw diff (2026-11-26 pilot on a real page: a line diff of the table showed 17 changed
lines; column and control level showed the two real additions):

  + 列 / - 列           table columns added / removed (unit suffixes such as
                         「（分钟）」 are ignored)
  + 控件 / - 控件        in a table column: controls of a role added / removed;
                         outside tables: a control identified by role + name
  ~ 状态                 same controls, different states (disabled, checked, ...)
  · 名称                 same column and role, only the accessible name differs;
                         usually an added label, listed last, low priority

Exit 0 = no difference, 1 = differences printed, 2 = unreadable input.
"""
import json
import re
import sys
from collections import Counter


def norm(s):
    s = re.sub(r"\s+", " ", s or "").strip()
    return re.sub(r"[（(][^）)]*[）)]$", "", s).strip()


def load(path):
    try:
        data = json.load(open(path, encoding="utf-8"))
    except (OSError, ValueError) as exc:
        print(f"ui-inventory-diff: cannot read {path}: {exc}", file=sys.stderr)
        sys.exit(2)
    if data.get("kind") != "ui-inventory/1":
        print(f"ui-inventory-diff: {path} is not a ui-inventory/1 capture", file=sys.stderr)
        sys.exit(2)
    return data


def columns(inv):
    return Counter(norm(h) for t in inv["tables"] for h in t["headers"])


def groups(inv):
    """key -> list of (name, states). In a table column the key is column + role;
    elsewhere it is role + name, since the name is what identifies the control."""
    out = {}
    for c in inv["controls"]:
        col = norm(c.get("column", ""))
        key = ("列「%s」" % col, c["role"]) if col else ("页面", c["role"] + " 「%s」" % norm(c["name"]))
        out.setdefault(key, []).append((norm(c["name"]), tuple(sorted(c.get("states", [])))))
    return out


def main():
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    before, after = load(sys.argv[1]), load(sys.argv[2])
    lines = []
    cb, ca = columns(before), columns(after)
    for h in sorted(ca - cb):
        lines.append(f"+ 列 「{h}」")
    for h in sorted(cb - ca):
        lines.append(f"- 列 「{h}」")
    gb, ga = groups(before), groups(after)
    names = []
    for key in sorted(set(gb) | set(ga)):
        b, a = gb.get(key, []), ga.get(key, [])
        where, what = key
        if len(a) > len(b):
            lines.append(f"+ 控件 {where} {what} ×{len(a) - len(b)}")
        elif len(b) > len(a):
            lines.append(f"- 控件 {where} {what} ×{len(b) - len(a)}")
        sb, sa = Counter(s for _, s in b), Counter(s for _, s in a)
        # When the names are the same on both sides, a state belongs to a named
        # control: two buttons swapping which one is disabled is a change even
        # though the column still has one disabled button.
        if Counter(n for n, _ in b) == Counter(n for n, _ in a) and Counter(b) != Counter(a):
            sb, sa = Counter((n, s) for n, s in b), Counter((n, s) for n, s in a)
        if len(a) == len(b) and sb != sa:
            def fmt(c):
                out = []
                for e in sorted(c.elements()):
                    if e and isinstance(e[0], str) and (len(e) == 2 and isinstance(e[1], tuple)):
                        out.append(f"{e[0] or '（无名）'}:{','.join(e[1]) or '（无）'}")
                    else:
                        out.append(",".join(e) or "（无）")
                return "; ".join(out)
            lines.append(f"~ 状态 {where} {what}：{fmt(sb)} → {fmt(sa)}")
        nb, na = Counter(n for n, _ in b), Counter(n for n, _ in a)
        if where != "页面" and nb != na:
            names.append(f"· 名称 {where} {what}：{sorted(nb.elements())} → {sorted(na.elements())}")
    lines += names
    print("\n".join(lines) if lines else "无差异")
    return 1 if lines else 0


if __name__ == "__main__":
    sys.exit(main())
