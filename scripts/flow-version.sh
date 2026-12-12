#!/bin/bash
# Print the version of dev-flow itself: <VERSION>+<short SHA>[-dirty], e.g. v0.1+fe986c2.
#
# The one implementation behind the start receipt (flow-start.sh) and the
# flow_version key metrics-append.py writes; core/metrics.md defines the format.
# VERSION is bumped by hand for milestones; the SHA follows every commit; -dirty
# means uncommitted changes, new files included, so the SHA alone is not what ran.
#
# Exit 1 and print nothing when either half is unavailable (a copy without .git,
# no VERSION). Callers then record null, never half a key.
set -u
# This file's own repository, not $DEVFLOW_HOME: the version must describe the code that runs.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 1
VERSION="$(head -n 1 "$ROOT/VERSION" 2>/dev/null | tr -d '[:space:]')"
printf '%s\n' "$VERSION" | grep -qE '^v[0-9]+\.[0-9]+(\.[0-9]+)?$' || exit 1
# Without this, a copy placed inside another repository would report that repository's SHA.
[ -e "$ROOT/.git" ] || exit 1
SHA="$(git -C "$ROOT" rev-parse --short=7 HEAD 2>/dev/null)" || exit 1
CHANGES="$(GIT_OPTIONAL_LOCKS=0 git -C "$ROOT" status --porcelain --untracked-files=normal 2>/dev/null)" || exit 1
printf '%s+%s%s\n' "$VERSION" "$SHA" "${CHANGES:+-dirty}"
