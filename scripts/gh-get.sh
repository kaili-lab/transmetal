#!/bin/bash
# Read-only wrapper around `gh api`: always GET, arguments go through an allow list.
#
#   gh-get.sh <endpoint> [-q|--jq EXPR] [--paginate] [-f|-F key=value] [-H 'Accept: ...'] ...
#
# Why it exists: `gh api` can send POST/PATCH/DELETE, so the Claude adapter keeps
# `Bash(gh api *)` in `ask` and every read pops a permission prompt that interrupts
# the user. This script sits under `{{FLOW}}/scripts/*`, which the adapter allows.
# Its safety comes from the checks below, not from the caller choosing to behave.
#
# Guarantees:
#   - `--method GET` is always passed; under GET, gh turns -f/-F fields into query
#     parameters, never a request body.
#   - The graphql endpoint is refused (gh always POSTs to it, and it accepts mutations).
#   - -X/--method, --input, --hostname, full URLs, and any flag not listed here are refused.
#   - -H accepts only Accept headers (an X-HTTP-Method-Override style header could
#     change the method).
#   - -F values starting with @ are refused (gh would read a local file into the request).
#
# Writes and graphql stay on plain `gh api` and keep prompting; do not widen this
# list to avoid a prompt.
set -u -o pipefail

die() { echo "gh-get.sh: $*" >&2; exit 2; }

[ $# -ge 1 ] || die "用法: gh-get.sh <endpoint> [-q expr] [--paginate] [-f k=v] ..."

ARGS=()
ENDPOINT=""

while [ $# -gt 0 ]; do
  a="$1"; shift
  case "$a" in
    --paginate|--slurp|-i|--include|--silent)
      ARGS+=("$a") ;;
    -q|--jq|-t|--template|--cache|-p|--preview|-f|--raw-field)
      [ $# -ge 1 ] || die "$a 缺少值"
      ARGS+=("$a" "$1"); shift ;;
    --jq=*|--template=*|--cache=*|--preview=*|--raw-field=*)
      ARGS+=("$a") ;;
    -F|--field)
      [ $# -ge 1 ] || die "$a 缺少值"
      case "${1#*=}" in @*) die "$a 的值不能以 @ 开头（会读本地文件）" ;; esac
      ARGS+=("$a" "$1"); shift ;;
    --field=*)
      case "${a#--field=}" in *=@*) die "--field 的值不能以 @ 开头（会读本地文件）" ;; esac
      ARGS+=("$a") ;;
    -H|--header)
      [ $# -ge 1 ] || die "$a 缺少值"
      case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        accept:*) ARGS+=("$a" "$1"); shift ;;
        *) die "只允许 Accept 头：$1" ;;
      esac ;;
    -*)
      die "不允许的参数：${a}（只读白名单外；写操作直接用 gh api，会正常弹窗）" ;;
    *)
      [ -z "$ENDPOINT" ] || die "只能有一个 endpoint，多余：$a"
      ENDPOINT="$a" ;;
  esac
done

[ -n "$ENDPOINT" ] || die "缺少 endpoint"
case "$(printf '%s' "${ENDPOINT#/}" | tr '[:upper:]' '[:lower:]')" in
  graphql|graphql\?*) die "不支持 graphql 端点（gh 固定用 POST）" ;;
  *://*) die "endpoint 只能是路径，不能是完整 URL" ;;
esac

# ${ARGS[@]+...}: macOS bash 3.2 errors on an empty array under set -u.
exec gh api --method GET "$ENDPOINT" ${ARGS[@]+"${ARGS[@]}"}
