#!/usr/bin/env python3
"""agy-result.py — unwrap one `agy --output-format json` run.

Usage: agy-result.py <json-file> <agy-exit-code>

Prints the reviewer's text to stdout only when agy exited 0 with status
SUCCESS and a non-empty answer, then exits with agy's code (1 when agy said 0
but gave no answer), so review-dispatch.sh classifies the attempt exactly as it
does for omp: success = rc 0 and non-empty stdout. agy's own error text stays on
its stderr, which the caller already captures.
"""
import json
import sys


def main():
    path, rc = sys.argv[1], int(sys.argv[2])
    try:
        with open(path, encoding="utf-8") as f:
            data = json.loads(f.read() or "{}")
    except (OSError, ValueError):
        data = {}
    response = data.get("response") or ""
    if rc == 0 and data.get("status") == "SUCCESS" and response.strip():
        sys.stdout.write(response)
        return 0
    if data.get("error"):
        print(f"[agy-result] {data['error']}", file=sys.stderr)
    return rc or 1


if __name__ == "__main__":
    sys.exit(main())
