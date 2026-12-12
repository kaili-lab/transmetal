#!/bin/bash
# Run every test suite. Any failure, missing suite or unregistered suite fails the run.
#
# Suites are registered explicitly: a `for t in test-*.sh` loop prints "all
# passed" when a suite is deleted (no match, no iteration) — the test
# infrastructure giving a false green (old flow, 2026-08-11). The reverse is
# checked too: an unregistered test-*.sh fails the run.
set -u
# macOS bash 3.2 swallows the first byte of a multi-byte character right after
# `$var` under a non-UTF-8 locale; pin UTF-8 so tests are stricter than the
# loosest real environment (old flow, 2026-09-23).
export LANG=zh_CN.UTF-8 LC_ALL=zh_CN.UTF-8
DIR="$(cd "$(dirname "$0")" && pwd)"
REQUIRED=(test-ship-gate.sh test-review-dispatch.sh test-req-index.sh test-install.sh test-setup.sh test-pr-wrapper.sh test-task-cleanup.sh test-metrics.sh test-session-cost.sh test-omp-adapter.sh test-agy-adapter.sh test-refs.sh test-gh-get.sh test-pr-aftermath.sh test-eval-run.sh test-visible-ack.sh test-suite-ack.sh test-ship-preflight.sh test-ui-diff-surface.sh test-export-public.sh test-temp-worktree.sh)
STATUS=0
for name in "${REQUIRED[@]}"; do
  t="$DIR/$name"
  if [ ! -f "$t" ]; then echo "### $name — MISSING"; STATUS=1; continue; fi
  echo "### $name"
  if bash "$t" < /dev/null; then echo; else STATUS=1; echo "^^^ FAILED"; echo; fi
done
for t in "$DIR"/test-*.sh; do
  n="$(basename "$t")"
  case " ${REQUIRED[*]} " in *" $n "*) ;; *) echo "### $n — NOT REGISTERED in tests/run.sh"; STATUS=1 ;; esac
done
[ "$STATUS" -eq 0 ] && echo "all suites passed" || echo "SOME SUITES FAILED"
exit "$STATUS"
