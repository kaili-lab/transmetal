"""Python twin of lib/devflow.sh: the same config layers, read the same way.

Environment variables always win; then the project profile; then the
workstation file; then defaults. The env files are plain KEY=VALUE lines
(optionally quoted, `$HOME` and `~` expanded); anything fancier belongs in the
shell scripts.
"""

from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path

HOME = Path.home()
CONFIG_DIR = Path(os.environ.get("DEVFLOW_CONFIG_DIR") or HOME / ".config" / "dev-flow")


def _read_env(path: Path) -> dict:
    out: dict = {}
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return out
    for line in text.splitlines():
        m = re.match(r"^\s*(?:export\s+)?([A-Z_][A-Z0-9_]*)=(.*)$", line)
        if not m:
            continue
        val = m.group(2).strip()
        if len(val) >= 2 and val[0] == val[-1] and val[0] in "\"'":
            val = val[1:-1]
        val = val.replace("${HOME}", str(HOME)).replace("$HOME", str(HOME))
        if val.startswith("~/"):
            val = str(HOME) + val[1:]
        out[m.group(1)] = val
    return out


def git_dir(cwd: str | Path | None = None) -> Path | None:
    r = subprocess.run(["git", "-C", str(cwd or os.getcwd()), "rev-parse", "--absolute-git-dir"],
                       capture_output=True, text=True)
    return Path(r.stdout.strip()) if r.returncode == 0 and r.stdout.strip() else None


def state_dir(cwd=None) -> Path | None:
    g = git_dir(cwd)
    return g / "dev-flow" if g else None


def profile_name(cwd=None) -> str:
    s = state_dir(cwd)
    try:
        return (s / "enabled").read_text(encoding="utf-8").splitlines()[0].strip() if s else ""
    except (OSError, IndexError):
        return ""


def settings(cwd=None) -> dict:
    """Merged settings for the workspace at cwd (env > profile > workstation)."""
    merged = _read_env(CONFIG_DIR / "workstation.env")
    name = profile_name(cwd)
    if name:
        merged.update(_read_env(CONFIG_DIR / "profiles" / name / "profile.env"))
    merged.update({k: v for k, v in os.environ.items() if k.startswith("DEVFLOW_")})
    merged.setdefault("DEVFLOW_STATE_DIR", str(HOME / ".local" / "state" / "dev-flow"))
    merged["DEVFLOW_PROFILE"] = name
    return merged


def artifact_root(cwd=None) -> Path | None:
    """Where this project's cards live. Unset means the project has no
    file-backed cards configured; callers must say so, not guess."""
    v = settings(cwd).get("DEVFLOW_ARTIFACT_ROOT")
    return Path(v) if v else None
