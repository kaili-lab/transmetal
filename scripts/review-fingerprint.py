#!/usr/bin/env python3
"""Compute a stage-independent fingerprint of the current worktree diff.

    review-fingerprint.py WORKTREE [PATHS_FILE]
    review-fingerprint.py --snapshot WORKTREE
    review-fingerprint.py --changed-since SNAPSHOT_FILE WORKTREE [PATHS_FILE]

The base is merge-base(DEVFLOW_BASE_REF, HEAD); review-ack.sh resolves
DEVFLOW_BASE_REF from the project profile (default origin/HEAD, main, master).

Without PATHS_FILE the path set is every path changed since the merge-base plus
every untracked file — the original, unscoped behavior. With PATHS_FILE the path
set is read from that file instead (one worktree-relative path per line, blank
lines ignored), so unrelated dirty files in a long-lived worktree neither enter
the fingerprint nor invalidate it when they change. review-ack.sh owns which of
the two is used; see its --paths option.

--snapshot prints one hash per changed path (JSON), taken by review-dispatch.sh
when a code review starts. --changed-since lists, one per line, the paths whose
change is no longer the one in that snapshot; review-ack.sh refuses to record
them. Per path, so a scoped record can be checked against an unscoped dispatch
and the refusal can name the files. Each hash covers both sides of the change
(the merge-base entry and the current content): a rebase that leaves a file's
own change alone keeps its hash, while upstream changing the same file does not.
Exit: 0 same, 1 some paths changed, 2 cannot tell.
"""

import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import sys


def git(root, *args):
    return subprocess.run(
        ["git", "-C", str(root), *args],
        check=True,
        capture_output=True,
    ).stdout


def add_field(digest, value):
    digest.update(len(value).to_bytes(8, "big"))
    digest.update(value)


def changed_paths(root, base, paths_file):
    if paths_file is None:
        # --no-renames: otherwise committing an untracked move drops the old path
        # from the list and the same change gets another fingerprint.
        changed = git(root, "diff", "--no-renames", "--name-only", "-z", os.fsdecode(base))
        untracked = git(root, "ls-files", "--others", "--exclude-standard", "-z")
        raw = changed.rstrip(b"\0").split(b"\0") + untracked.rstrip(b"\0").split(b"\0")
    else:
        raw = [
            os.fsencode(line)
            for line in paths_file.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
    return sorted(path for path in set(raw) if path)


def add_path(digest, root, raw_path):
    """Feed one path and its current content into digest."""
    path = root / os.fsdecode(raw_path)
    add_field(digest, raw_path)
    try:
        metadata = path.lstat()
    except FileNotFoundError:
        add_field(digest, b"missing")
        return

    if stat.S_ISLNK(metadata.st_mode):
        add_field(digest, b"symlink")
        add_field(digest, os.fsencode(os.readlink(path)))
    elif stat.S_ISREG(metadata.st_mode):
        add_field(digest, b"file")
        add_field(digest, b"executable" if metadata.st_mode & stat.S_IXUSR else b"regular")
        file_digest = hashlib.sha256()
        with path.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                file_digest.update(chunk)
        add_field(digest, file_digest.digest())
    elif stat.S_ISDIR(metadata.st_mode):
        # A changed directory path is normally a gitlink. Include its exact
        # HEAD and dirty status; ordinary untracked directories are expanded
        # into files by git ls-files and never reach this branch.
        add_field(digest, b"directory")
        add_field(digest, git(path, "rev-parse", "HEAD").strip())
        add_field(digest, git(path, "status", "--porcelain", "-z"))
    else:
        add_field(digest, b"special")
        add_field(digest, str(metadata.st_mode).encode("ascii"))


def snapshot(root, base, paths):
    """{path: hash of (merge-base entry, current content)}"""
    before = {}
    for entry in git(root, "ls-tree", "-r", "-z", "--full-tree", os.fsdecode(base)).split(b"\0"):
        meta, _, name = entry.partition(b"\t")
        before[name] = meta
    result = {}
    for raw_path in paths:
        digest = hashlib.sha256()
        add_field(digest, before.get(raw_path, b"absent"))
        add_path(digest, root, raw_path)
        result[os.fsdecode(raw_path)] = digest.hexdigest()
    return result


def main():
    args = sys.argv[1:]
    mode = old = None
    if args and args[0] == "--snapshot":
        mode, args = "snapshot", args[1:]
    elif len(args) > 1 and args[0] == "--changed-since":
        mode, old, args = "changed-since", Path(args[1]), args[2:]
    if len(args) not in ((1,) if mode == "snapshot" else (1, 2)):
        print(
            "usage: review-fingerprint.py [--snapshot | --changed-since FILE] WORKTREE [PATHS_FILE]",
            file=sys.stderr,
        )
        return 2

    root = Path(args[0]).resolve()
    paths_file = Path(args[1]) if len(args) == 2 else None
    try:
        base_ref = os.environ.get("DEVFLOW_BASE_REF") or "origin/HEAD"
        base = git(root, "merge-base", base_ref, "HEAD").strip()
        paths = changed_paths(root, base, paths_file)

        if mode == "snapshot":
            print(json.dumps(snapshot(root, base, paths)))
            return 0

        if mode == "changed-since":
            then = json.loads(old.read_text(encoding="utf-8"))
            now = snapshot(root, base, paths)
            # Scoped: only the listed paths are judged. Unscoped: a path that left
            # the change set since the review (a reverted file) counts as changed.
            names = now if paths_file else {**then, **now}
            changed = sorted(name for name in names if then.get(name) != now.get(name))
            for name in changed:
                sys.stdout.buffer.write(os.fsencode(name) + b"\n")
            return 1 if changed else 0

        digest = hashlib.sha256()
        add_field(digest, b"base")
        add_field(digest, base)
        for raw_path in paths:
            add_path(digest, root, raw_path)
    except (OSError, ValueError, AttributeError, subprocess.CalledProcessError):
        return 2

    print(digest.hexdigest())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
