#!/bin/bash
# req-index.py --next-id --claim 的原子占号（2026-09-05 第 6 期复盘）。
#
# 为什么值得有这套：2026-09-01 两个并行会话同一分钟各自 --next-id，都拿到同一个编号，
# 两张卡的编号都进了 master 业务代码。--next-id 是纯读取、没有占位；修法是取号后立刻
# mkdir 一个与 slug 无关的占位目录 <year>/.claims/REQ-<year>-NNNN，mkdir 在同一文件系统
# 上原子，撞车方看到 EEXIST 顺延下一号。这里钉住的是「占位目录会被下一次取号看到」与
# 「两个不同 slug 争同一个号只有一个成功」——后者正是直接 mkdir 卡目录做不到的。
#
# 隔离：--req-dir 指向 mktemp 目录并只扫它，不碰真实 requirements/ 与其它 worktree。
set -u
FLOW="$(cd "$(dirname "$0")/.." && pwd -P)"
IDX="$FLOW/scripts/req-index.py"
PASS=0; FAIL=0; TMP=""
[ -f "$IDX" ] || { echo "not ok  脚本不存在: $IDX"; exit 1; }
command -v /usr/bin/python3 >/dev/null 2>&1 || { echo "SKIP: 无 /usr/bin/python3"; exit 0; }

cleanup() {
  [ -n "$TMP" ] && [ -d "$TMP" ] || return 0
  # ④c 会 git init 一个临时仓库（.git 下有文件）：先删文件再逐层 rmdir
  # （rm -rf 全局 deny，design-principles；其余用例只建空目录）
  find "$TMP" -type f -delete 2>/dev/null
  find "$TMP" -depth -type d -exec rmdir {} \; 2>/dev/null
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-req-index.XXXXXX")" || exit 1
YEAR="$(date +%Y)"
mkdir -p "$TMP/$YEAR/REQ-$YEAR-0001-seed"

check() { # $1=描述 $2=期望 $3=实得
  if [ "$2" = "$3" ]; then echo "  ok   $1"; PASS=$((PASS+1))
  else echo "  not ok  $1 — 期望 [$2] 实得 [$3]"; FAIL=$((FAIL+1)); fi
}

echo "=== ① 只读 --next-id 不占位 ==="
check "next-id 给 0002" "REQ-$YEAR-0002" "$(/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id)"
check "连问两次结果相同（纯读）" "REQ-$YEAR-0002" "$(/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id)"
[ -d "$TMP/$YEAR/.claims" ]; check "只读不建 .claims" 1 $?

echo "=== ② --claim 占号并建卡目录 ==="
OUT="$(/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id --claim first-card 2>"$TMP/err")"
check "claim 拿到 0002" "REQ-$YEAR-0002" "$OUT"
[ -d "$TMP/$YEAR/REQ-$YEAR-0002-first-card" ]; check "卡目录已建" 0 $?
[ -d "$TMP/$YEAR/.claims/REQ-$YEAR-0002" ]; check "占位目录已建" 0 $?
grep -q "REQ-$YEAR-0002-first-card" "$TMP/err"; check "stderr 输出卡目录路径" 0 $?

echo "=== ③ 占位被下一次取号看到（即使卡目录还没建）==="
mkdir "$TMP/$YEAR/.claims/REQ-$YEAR-0003"   # 模拟另一会话刚占了 0003、尚未建卡目录
check "next-id 跳过被占的 0003" "REQ-$YEAR-0004" "$(/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id)"
OUT="$(/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id --claim second-card 2>/dev/null)"
check "claim 也跳过 0003 拿 0004" "REQ-$YEAR-0004" "$OUT"

echo "=== ④ 两个不同 slug 并发争号，编号不重复 ==="
/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id --claim race-a >"$TMP/a" 2>/dev/null &
/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id --claim race-b >"$TMP/b" 2>/dev/null &
wait
A="$(cat "$TMP/a")"; B="$(cat "$TMP/b")"
[ -n "$A" ] && [ -n "$B" ] && [ "$A" != "$B" ]; check "两个会话拿到不同编号（$A / ${B}）" 0 $?
N="$(ls -d "$TMP/$YEAR"/REQ-"$YEAR"-* | sed -E 's/.*(REQ-[0-9]{4}-[0-9]{4}).*/\1/' | sort | uniq -d | wc -l | tr -d ' ')"
check "卡目录编号无重复" 0 "$N"

echo "=== ④b 两个不同 req-dir（模拟两个没装符号链接的 worktree）共用一个占位目录 → 不撞号 ==="
# 默认模式下占位目录固定在 flow 仓库共享目录、与调用方 worktree 无关；
# 这里用 --claims-dir 指到同一个临时目录复现该形态。**两个 req-dir 的最大编号故意相同**
# （都是 0001），于是两进程都会算出 0002 去抢同一个占位——若实现按各自 req-dir 占位、
# 共享目录形同虚设，两边都会拿到 0002（起点不同的版本天然不竞争，是假绿）。
mkdir -p "$TMP/wa/$YEAR/REQ-$YEAR-0001-x" "$TMP/wb/$YEAR/REQ-$YEAR-0001-y" "$TMP/shared-claims"
/usr/bin/python3 "$IDX" --req-dir "$TMP/wa" --claims-dir "$TMP/shared-claims" --next-id --claim wa-card >"$TMP/wa.out" 2>/dev/null &
/usr/bin/python3 "$IDX" --req-dir "$TMP/wb" --claims-dir "$TMP/shared-claims" --next-id --claim wb-card >"$TMP/wb.out" 2>/dev/null &
wait
WA="$(cat "$TMP/wa.out")"; WB="$(cat "$TMP/wb.out")"
[ -n "$WA" ] && [ -n "$WB" ] && [ "$WA" != "$WB" ]; check "同起点跨 req-dir 并发拿到不同编号（$WA / ${WB}）" 0 $?
SORTED="$(printf '%s\n%s\n' "$WA" "$WB" | sort | tr '\n' ' ')"
check "两个编号恰为 0002 与 0003（输家顺延一号）" "REQ-$YEAR-0002 REQ-$YEAR-0003 " "$SORTED"
check "共享占位目录恰有 2 个占位" 2 "$(ls "$TMP/shared-claims" | wc -l | tr -d ' ')"
check "wa 再取号跳过 wb 占的号" "REQ-$YEAR-0004" "$(/usr/bin/python3 "$IDX" --req-dir "$TMP/wa" --claims-dir "$TMP/shared-claims" --next-id)"

echo "=== ④c 默认模式（不带 --req-dir）：卡片根目录来自项目配置 ==="
mkdir -p "$TMP/cfg/profiles/p1" "$TMP/root/requirements/$YEAR/REQ-$YEAR-0007-theirs"
git init -q "$TMP/repo" 2>/dev/null
G="$(git -C "$TMP/repo" rev-parse --absolute-git-dir)"; mkdir -p "$G/dev-flow"; echo p1 > "$G/dev-flow/enabled"
printf 'DEVFLOW_ARTIFACT_ROOT=%s\n' "$TMP/root" > "$TMP/cfg/profiles/p1/profile.env"
DEF_ENV="DEVFLOW_CONFIG_DIR=$TMP/cfg"
check "默认模式读到配置里的根目录 → 0008" "REQ-$YEAR-0008" "$(cd "$TMP/repo" && env $DEF_ENV /usr/bin/python3 "$IDX" --next-id)"
OUT="$(cd "$TMP/repo" && env $DEF_ENV /usr/bin/python3 "$IDX" --next-id --claim default-card 2>/dev/null)"
check "默认模式 claim 拿 0008" "REQ-$YEAR-0008" "$OUT"
[ -d "$TMP/root/requirements/$YEAR/.claims/REQ-$YEAR-0008" ]; check "占位落在卡片根目录下" 0 $?
[ -d "$TMP/root/requirements/$YEAR/REQ-$YEAR-0008-default-card" ]; check "卡目录建在卡片根目录下" 0 $?
check "占位被下一次默认取号看到 → 0009" "REQ-$YEAR-0009" "$(cd "$TMP/repo" && env $DEF_ENV /usr/bin/python3 "$IDX" --next-id)"
printf 'DEVFLOW_ARTIFACT_ROOT=%s\nDEVFLOW_CARD_PREFIX=DF\n' "$TMP/root2" > "$TMP/cfg/profiles/p1/profile.env"
check "编号前缀可配" "DF-$YEAR-0001" "$(cd "$TMP/repo" && env $DEF_ENV /usr/bin/python3 "$IDX" --next-id)"
rm -f "$TMP/cfg/profiles/p1/profile.env"
(cd "$TMP/repo" && env $DEF_ENV /usr/bin/python3 "$IDX" --next-id >/dev/null 2>&1); check "没配根目录时明确报错退出" 1 $?

echo "=== ⑤ 参数校验 ==="
/usr/bin/python3 "$IDX" --req-dir "$TMP" --claim x >/dev/null 2>&1; check "--claim 单用被拒" 1 $?
/usr/bin/python3 "$IDX" --req-dir "$TMP" --next-id --claim 'Bad Slug' >/dev/null 2>&1; check "非法 slug 被拒" 1 $?

echo
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
