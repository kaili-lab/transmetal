#!/usr/bin/env python3
"""Changed-path manifest used by suite-ack.sh (same algorithm as visible-ack.sh).

usage: path_manifest.py ROOT BASE_REF MODE REV PATHSPEC...

Prints sorted "path<TAB>mode<TAB>blob" lines for the paths matching PATHSPEC that
changed between merge-base(BASE_REF, REV) and REV. MODE=rev reads blobs from REV;
MODE=worktree reads the tracked working-tree content (REV is ignored and HEAD is
used for the merge-base), so an unchanged commit of that state yields the same
lines. Renames are split into delete + add. Exit 1 when it cannot be computed.
"""
import os
import subprocess
import sys


def main() -> int:
    if len(sys.argv) < 6:
        return 1
    root, base_ref, mode, rev = sys.argv[1:5]
    specs = sys.argv[5:]

    def git(*a, inp=None):
        return subprocess.run(["git", "-C", root, *a], check=True, capture_output=True, input=inp).stdout

    try:
        if mode == "rev":
            git("rev-parse", "--verify", rev + "^{commit}")
        base = git("merge-base", base_ref, rev if mode == "rev" else "HEAD").strip().decode()
        args = ["diff", "--name-only", "-z", "--no-renames", base]
        if mode == "rev":
            args.append(rev)
        raw = git(*args, "--", *specs)
    except subprocess.CalledProcessError:
        return 1
    out = []
    for p in sorted({p for p in raw.split(b"\0") if p}):
        name = os.fsdecode(p)
        try:
            if mode == "rev":
                ls = git("ls-tree", "-z", rev, "--", name).rstrip(b"\0")
                if ls and b" blob " in ls.split(b"\t", 1)[0]:
                    meta = ls.split(b"\t", 1)[0].split(b" ")
                    fmode, blob = meta[0].decode(), meta[2].decode()
                else:
                    fmode, blob = "-", "missing"
            else:
                full = os.path.join(root, name)
                if os.path.islink(full):
                    fmode = "120000"
                    blob = git("hash-object", "--stdin", inp=os.fsencode(os.readlink(full))).strip().decode()
                elif os.path.isfile(full):
                    fmode = "100755" if os.stat(full).st_mode & 0o100 else "100644"
                    blob = git("hash-object", "--", name).strip().decode()
                else:
                    fmode, blob = "-", "missing"
        except (subprocess.CalledProcessError, OSError):
            return 1
        out.append(name + "\t" + fmode + "\t" + blob)
    sys.stdout.write("".join(line + "\n" for line in out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
