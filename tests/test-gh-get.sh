#!/bin/bash
# gh-get.sh: always GET, refuses anything that could write or read local files.
# A fake `gh` on PATH records its arguments; nothing reaches the network.
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
GG="$FLOW/scripts/gh-get.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/devflow-ghget.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/argv"\n' "$T" > "$T/bin/gh"
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"
PASS=0; FAIL=0
check() { [ "$2" = "$3" ] && { echo "  ok   $1"; PASS=$((PASS+1)); } || { echo "  not ok  $1 (got $2, want $3)"; FAIL=$((FAIL+1)); }; }
run() { rm -f "$T/argv"; bash "$GG" "$@" >/dev/null 2>&1; echo $?; }
called() { [ -f "$T/argv" ] && echo 1 || echo 0; }
argv() { tr '\n' ' ' < "$T/argv"; }

check "读取放行" "$(run user -q .login)" 0
check "  强制 GET" "$(argv)" "api --method GET user -q .login "
check "字段在 GET 下放行" "$(run 'repos/{owner}/{repo}/pulls' -f state=closed --paginate)" 0
check "  原样转发" "$(argv)" "api --method GET repos/{owner}/{repo}/pulls -f state=closed --paginate "
check "Accept 头放行" "$(run user -H 'accept: application/json')" 0

for bad in "user -X POST" "user --method=DELETE" "graphql -f query=x" "/GraphQL" \
           "user --input f" "user --hostname evil.example" "user -H X-HTTP-Method-Override:DELETE" \
           "user -F a=@/etc/passwd" "user --field=a=@x" "https://evil.example/x" "user extra" "user --verbose"; do
  # shellcheck disable=SC2086  # word-split on purpose: each case is an argv
  check "拒绝：$bad" "$(run $bad)" 2
  check "  未调用 gh" "$(called)" 0
done
check "无参数拒绝" "$(run)" 2

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
