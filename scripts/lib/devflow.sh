# shellcheck shell=bash
# Shared configuration for dev-flow shell scripts. Source it; it never exits.
#
# Three layers (see README.md):
#   core       this repository; DEVFLOW_HOME is derived from this file's location
#   workstation  $DEVFLOW_CONFIG_DIR/workstation.env (machine paths; never committed)
#   project      $DEVFLOW_CONFIG_DIR/profiles/<name>/profile.env (per-project settings)
#
# A workspace (repository or linked worktree) is under dev-flow only when the
# installer wrote $GIT_DIR/dev-flow/enabled. Scripts decide scope from that
# marker, never from path patterns, so the core knows no project paths.

DEVFLOW_HOME="${DEVFLOW_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd -P)}"
DEVFLOW_CONFIG_DIR="${DEVFLOW_CONFIG_DIR:-$HOME/.config/dev-flow}"
if [ -f "$DEVFLOW_CONFIG_DIR/workstation.env" ]; then
  # shellcheck disable=SC1091
  . "$DEVFLOW_CONFIG_DIR/workstation.env"
fi
DEVFLOW_STATE_DIR="${DEVFLOW_STATE_DIR:-$HOME/.local/state/dev-flow}"

# Interpreter and hash tool. Prefer /usr/bin/python3 (system Python on macOS, not
# shadowed by a project virtualenv on PATH); elsewhere fall back to python3 on PATH.
# Scripts must stay compatible with Python 3.9. Override with DEVFLOW_PY.
if [ -z "${DEVFLOW_PY:-}" ]; then
  if [ -x /usr/bin/python3 ]; then DEVFLOW_PY=/usr/bin/python3
  else DEVFLOW_PY="$(command -v python3 2>/dev/null || printf python3)"; fi
fi
# sha256 in `shasum -a 256` output format (shasum on macOS, sha256sum on most Linux).
devflow_sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$@"; else sha256sum "$@"; fi
}

# Folder name for one worktree under a shared directory. The name alone is not
# unique: two worktrees with the same name in different parents would share it.
devflow_worktree_key() {
  local root
  root="$(git -C "${1:-$PWD}" rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ -n "$root" ] || return 1
  printf '%s-%s' "$(basename "$root")" "$(printf '%s' "$root" | cksum | cut -d' ' -f1)"
}

# Absolute git dir of the workspace at $1 (default $PWD); empty on failure.
devflow_git_dir() {
  git -C "${1:-$PWD}" rev-parse --absolute-git-dir 2>/dev/null
}

# Per-workspace state directory: $GIT_DIR/dev-flow. Lives with the worktree,
# never inside the project's tracked files.
devflow_state() {
  local g
  g="$(devflow_git_dir "${1:-$PWD}")" || return 1
  [ -n "$g" ] || return 1
  printf '%s/dev-flow' "$g"
}

devflow_enabled() {
  local s
  s="$(devflow_state "${1:-$PWD}")" || return 1
  [ -f "$s/enabled" ]
}

# Profile name recorded at install time (first line of the marker).
devflow_profile_name() {
  local s
  s="$(devflow_state "${1:-$PWD}")" || return 1
  head -n 1 "$s/enabled" 2>/dev/null
}

# Load the workspace's project profile into the environment. Missing profile is
# not an error: every setting has a default below.
devflow_load_profile() {
  local name
  name="$(devflow_profile_name "${1:-$PWD}")" || name=""
  if [ -n "$name" ] && [ -f "$DEVFLOW_CONFIG_DIR/profiles/$name/profile.env" ]; then
    # shellcheck disable=SC1090
    . "$DEVFLOW_CONFIG_DIR/profiles/$name/profile.env"
  fi
  DEVFLOW_PROFILE="${name:-}"
}

# The upstream ref that review fingerprints and branch checks compare against.
# Profile may pin it (DEVFLOW_BASE_REF); otherwise origin/HEAD, then main, master.
devflow_base_ref() {
  local root="${1:-$PWD}" ref
  if [ -n "${DEVFLOW_BASE_REF:-}" ]; then
    printf '%s' "$DEVFLOW_BASE_REF"; return 0
  fi
  ref="$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" || ref=""
  if [ -n "$ref" ]; then printf '%s' "$ref"; return 0; fi
  for ref in origin/main origin/master; do
    git -C "$root" rev-parse -q --verify "$ref" >/dev/null 2>&1 && { printf '%s' "$ref"; return 0; }
  done
  return 1
}

# File-name-safe key for the current branch; detached HEAD gets its short SHA.
devflow_branch_key() {
  local root="${1:-$PWD}" b
  b="$(git -C "$root" symbolic-ref -q --short HEAD 2>/dev/null)" || b=""
  if [ -z "$b" ]; then
    b="detached-$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  fi
  printf '%s' "$b" | tr '/ ' '__'
}

# Whether install.sh has set up a tool here: it leaves a backup entry for every file it takes over.
# The tool's config file alone proves nothing, it may be the project's or the user's own.
devflow_has_tool() { # <worktree> claude|omp|agy
  local n b
  devflow_enabled "$1" || return 1
  case "$2" in claude) n=settings.local.json ;; omp) n=omp-config.yml ;; agy) n=agy-hooks.json ;; *) return 1 ;; esac
  b="$(devflow_state "$1")/backup/$n"
  [ -e "$b" ] || [ -e "$b.link" ] || [ -e "$b.absent" ]
}

# Records that a session has this workspace's gates: one file per session id, its mtime is when.
# flow-start.sh compares it with the install marker. [keep]: do not refresh an existing record,
# for callers that fire in the middle of a session and so do not prove a reload.
devflow_mark_loaded() { # <state> <session-id> [keep]
  case "$2" in ""|.*|*[!A-Za-z0-9._-]*) return 0 ;; esac
  mkdir -p "$1/loaded" 2>/dev/null || return 0
  if [ "${3:-}" = keep ] && [ -e "$1/loaded/$2" ]; then return 0; fi
  : > "$1/loaded/$2" 2>/dev/null || return 0
}

# Which agent tool is calling. Never a gate decision: inherited variables mislabel nested
# launches (e.g. Claude started inside omp). Used for attribution, for setup.sh's default
# --tools, and by flow-start.sh to notice a tool that gives no session id.
devflow_caller() {
  # An adapter that knows who it is says so explicitly; that wins over inherited variables.
  if [ -n "${DEVFLOW_CALLER:-}" ]; then echo "$DEVFLOW_CALLER"
  elif [ -n "${CURSOR_VERSION:-}" ]; then echo cursor
  elif [ -n "${OMPCODE:-}" ]; then echo omp
  elif [ -n "${CLAUDECODE:-}" ]; then echo claude
  else echo "?"
  fi
}
