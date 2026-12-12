#!/usr/bin/env bash
# review-dispatch.sh — the one entry point for dispatching a named reviewer.
#
# Freezes "command assembly + quota fallback" into code so no session
# hand-assembles a reviewer command. The script has no default reviewer model:
# every dispatch carries the models to try (core/review.md decides who picks
# them: the user's named model, or, when none was named, the same-vendor
# one-tier-lower model the session picks from the fallback table, 2026-12-05):
#   --prefer <cand>[,...]  tried in order; the machine-local fallback table
#       $DEVFLOW_CONFIG_DIR/review-fallback.conf appends each candidate's
#       same-vendor one-tier-lower model to the end (deduplicated), so a named
#       model that is gone, renamed or throttled does not stop the task
#   --chain  <cand>[,...]  exactly these, no fallback appended; for the
#       panel-review A/B seats, where the model's identity is itself the requirement
# Neither given -> exit 64 before anything runs.
# Each attempt echoes "transport:model" for the handoff's transport line. When
# the chain is exhausted the script exits 2 and reports the review as not done;
# it never falls back to the author's own tool or to self-review.
#
# A candidate is omp:<provider/model>, agy:<model-id> (2026-11-28, user: Gemini
# via the user's own Antigravity subscription, not through omp) or claude:<model>
# (2026-12-05, user: Claude models run on the Claude CLI, not on omp's cursor provider).
#   omp: omp -p --no-session --no-extensions --config <review-overlay.yml> --tools read,grep,glob @dispatch.md
#        The overlay turns omp's cross-session memory off: --no-session only stops
#        writing a session file, it does not stop recall (the old flow
#        observed memory contamination). core/adapter-contract.md §6.
#   agy: (cd <worktree>; HOME=<throwaway> agy --model <id> --settings <deny rules>
#        --disable-slash-commands --output-format json --print-timeout <s> -p=@dispatch.md)
#        Read-only comes from the session-only deny rules (write_file / command /
#        url / mcp), verified 2026-11-28: a prompt asking to create, edit and touch
#        files, or delete one, left `git status` unchanged. NOT `--mode plan`: headless
#        it expanded the /plan command and once hung > 6 min, once ended after a
#        one-line preamble. Web search (Google grounding) cannot be denied this way;
#        it reads, never writes. `exec` keeps agy within the watchdog's kill depth. The model
#        id carries the effort (gemini-4-neon-high); passing --effort as well is
#        rejected by agy. Each run gets a throwaway HOME (only Library/Keychains
#        linked back, for the sign-in): nothing lands in the user's ~/.gemini and
#        no earlier conversation can be recalled; see agy_run.
#   claude: (cd <worktree>; claude -p --model <m> --effort <e> --safe-mode --tools Read,Grep,Glob
#        --strict-mcp-config --no-session-persistence < dispatch.md)
#        Measured 2026-12-05 (claude 2.1.337): without --safe-mode the reviewer gets
#        the user's global CLAUDE.md and auto-memory, fires the worktree's hooks
#        (dev-flow SessionStart / UserPromptSubmit / Stop write worktree state), and
#        can call every MCP tool (--tools only limits built-in tools), including
#        work-item writes. --setting-sources "" drops hooks, CLAUDE.md and MCP but still
#        loads the memory index. --safe-mode drops all of them; the reviewer can still
#        Read the project's instruction files. Left on: the built-in `advisor` tool
#        (cannot be denied by name). --no-session-persistence leaves no transcript.
#
# Failure classes (decision order = code order):
#   1. timeout   -> watchdog writes a marker; move to the next candidate
#   2. quota     -> same candidate at most twice; balance exhausted (402) -> next
#                   candidate at once
#   3. silent    -> stdout and stderr both empty: log a diagnosis, send one
#                   minimal probe; retry the same candidate only if the probe
#                   answers, otherwise treat the channel as dead
#   4. transient -> first attempt only, when TRANSIENT_RE matches: retry once
#   5. other     -> stderr has real error text: next candidate
#
# Usage:
#   review-dispatch.sh --role <role> --worktree <abs-path> \
#     --task-key <key> --prompt-file <file> \
#     (--prefer <cand>[,...] | --chain <cand>[,...])   cand = omp:<provider/model> | agy:<model-id> | claude:<model>
#     [--continue-after-rounds "<用户原话>"]   同一任务同一角色成功派发满 6 次后，用户同意继续时才带
#
# The prompt file follows core/review.md's dispatch-prompt hard format. This
# script transports it, appending the role brief core/roles/<role>.md in full
# when one exists. omp and agy both inline @file, so the prompt is copied to
# $DEVFLOW_STATE_DIR/transport/<worktree-key>/<task-key>/<role>.<rand>/dispatch.md;
# this script removes that copy and its directory when it exits.

set -u

ROLE="" WT="" TASK_KEY="" PROMPT_FILE="" CHAIN_OVERRIDE="" PREFER="" CONTINUE_ROUNDS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --role) ROLE="$2"; shift 2 ;;
    --worktree) WT="$2"; shift 2 ;;
    --task-key) TASK_KEY="$2"; shift 2 ;;
    --prompt-file) PROMPT_FILE="$2"; shift 2 ;;
    --chain) CHAIN_OVERRIDE="$2"; shift 2 ;;
    --prefer) PREFER="$(printf '%s' "$2" | tr -d '[:space:]')"; shift 2 ;;
    --continue-after-rounds) CONTINUE_ROUNDS="$(printf '%s' "$2" | tr '\t\n' '  ')"; shift 2 ;;
    *) echo "[review-dispatch] 未知参数: $1" >&2; exit 64 ;;
  esac
done
if [ -n "$CHAIN_OVERRIDE" ] && [ -n "$PREFER" ]; then
  echo "[review-dispatch] --prefer 与 --chain 只能给一个" >&2; exit 64
fi
CHAIN="${PREFER:-$CHAIN_OVERRIDE}"
# 脚本没有默认审查模型：谁来定见 core/review.md「Authority split」（2026-12-05 用户：用户点名优先，
# 没点名时执行模型按本机替补表选自己同厂商低一档的模型，如实申报）。
[ -n "$CHAIN" ] || { echo "[review-dispatch] 没有传审查模型，未派发。用户点名了就用点名的；没点名就按 core/review.md 查本机替补表 \$DEVFLOW_CONFIG_DIR/review-fallback.conf，选你自己（执行模型）同厂商低一档的模型，在 handoff 里申报「同厂商」和实际型号；用 --prefer omp:<provider/model>、agy:<model-id> 或 claude:<型号>（可逗号连写多个）传入。" >&2; exit 64; }
# shellcheck source=lib/devflow.sh
. "$(cd "$(dirname "$0")" && pwd -P)/lib/devflow.sh"
OVERLAY="${DEVFLOW_REVIEW_OVERLAY:-$DEVFLOW_HOME/adapters/omp/review-overlay.yml}"
[ -n "$ROLE" ] && [ -n "$WT" ] && [ -n "$TASK_KEY" ] && [ -n "$PROMPT_FILE" ] \
  || { echo "[review-dispatch] --role/--worktree/--task-key/--prompt-file 均必填" >&2; exit 64; }
[ -f "$PROMPT_FILE" ] || { echo "[review-dispatch] prompt 文件不存在: $PROMPT_FILE" >&2; exit 66; }
[ -d "$WT" ] || { echo "[review-dispatch] worktree 不存在: $WT" >&2; exit 66; }
GIT_DIR="$(git -C "$WT" rev-parse --absolute-git-dir 2>/dev/null)" \
  || { echo "[review-dispatch] $WT 不是 git worktree" >&2; exit 66; }

# Pre-review check (code review roles only). One task: 15 review rounds
# never saw that a renamed helper broke test collection; CI did, after the PR.
# Reviewers read diffs, they do not run the project. The profile may set
# DEVFLOW_PRE_REVIEW_CHECK to a fast command (run with the worktree root as $1,
# e.g. a test-collection pass); non-zero exit refuses the dispatch with 65 so
# the break is fixed before anyone reviews.
devflow_load_profile "$WT"
if [ -n "${DEVFLOW_PRE_REVIEW_CHECK:-}" ] \
   && { [ "$ROLE" = "code-reviewer" ] || [ "$ROLE" = "${DEVFLOW_PROJECT_REVIEW_ROLE:-}" ]; }; then
  WT_ROOT="$(git -C "$WT" rev-parse --show-toplevel)"
  echo "[review-dispatch] 审查前检查: $DEVFLOW_PRE_REVIEW_CHECK $WT_ROOT"
  # shellcheck disable=SC2086  # the profile value is a command line by design
  if ! pre_out="$($DEVFLOW_PRE_REVIEW_CHECK "$WT_ROOT" 2>&1)"; then
    printf '%s\n' "$pre_out" | tail -n 40 >&2
    echo "[review-dispatch] 审查前检查失败，未派发。先修好再审（审查者只读 diff，不跑项目）。" >&2
    exit 65
  fi
fi

# 代码审查：派发前给每个改动文件存一份哈希，审查成功后按分支落盘，review-ack.sh record 据此
# 拒绝「派发之后又改过」的内容（2026-12-12；理由 workflow-rationale §7.15）。取在审查进程启动
# 之前，审查期间的改动也算改过。取不到快照不挡派发，record 会提示没有快照。
SNAP="" SNAP_BRANCH="" SNAP_KEY=""
if [ "$ROLE" = "code-reviewer" ] || [ "$ROLE" = "${DEVFLOW_PROJECT_REVIEW_ROLE:-}" ]; then
  SNAP_BRANCH="$(devflow_branch_key "$WT")"
  if ! SNAP="$(DEVFLOW_BASE_REF="$(devflow_base_ref "$WT")" "$DEVFLOW_PY" "$DEVFLOW_HOME/scripts/review-fingerprint.py" \
                 --snapshot "$(git -C "$WT" rev-parse --show-toplevel)")"; then
    SNAP=""; echo "[review-dispatch] 取不到改动内容的快照，这次审查和指纹不绑定" >&2
  fi
fi
save_snapshot() { # 审查成功后调用；写不进去就连旧快照一起删，免得拿更早的审查来比
  local f
  [ -n "$SNAP_BRANCH" ] || return 0
  f="$GIT_DIR/dev-flow/review-ack/$SNAP_BRANCH.reviewed"
  if [ -n "$SNAP" ] && mkdir -p "$(dirname "$f")" 2>/dev/null && printf '%s\n' "$SNAP" 2>/dev/null > "$f"; then
    SNAP_KEY="$SNAP_BRANCH"
  else
    rm -f "$f"
  fi
}

# Attempt output stays with the worktree, so a killed run leaves it where
# task-cleanup.sh finds it. Worktrees not under dev-flow use the system temp folder.
DISPATCH_TMP="${TMPDIR:-/tmp}"
if [ -d "$GIT_DIR/dev-flow" ] && mkdir -p "$GIT_DIR/dev-flow/tmp" 2>/dev/null && [ -w "$GIT_DIR/dev-flow/tmp" ]; then
  DISPATCH_TMP="$GIT_DIR/dev-flow/tmp"
fi

TRANSPORT_TEMP_ROOT="${DEVFLOW_TRANSPORT_DIR:-$DEVFLOW_STATE_DIR/transport}"

# 候选写法校验（omp 必须全限定 provider/model；agy 是 agy models 第一列）。
cand_ok() { # $1=候选；合法返回 0
  local t="${1%%:*}" m="${1#*:}"
  case "$t" in
    omp) [ -n "$m" ] && [ "$m" != "$t" ] && [ "$m" != "@default" ] && [[ "$m" == */* ]] ;;
    agy) [ -n "$m" ] && [ "$m" != "$t" ] && [ "$m" != "@default" ] && [[ "$m" != */* ]] ;;
    claude) [ -n "$m" ] && [ "$m" != "$t" ] && [ "$m" != "@default" ] && [[ "$m" != */* ]] && [[ "$m" != *[[:space:]]* ]] ;;
    *) return 0 ;;   # 未知通道在派发循环里跳过，这里不拦
  esac
}

# 同厂商低一档替补（2026-12-05 用户；理由 workflow-rationale §R.16）：上期 500 次派发 84 次失败，
# 12-03 有任务因点名型号下线（`gpt-5.6-sol not found`）停了近 10 分钟等人重选。本机替补表每行
# 「<点名候选的 glob> <替补候选>」，只写同厂商；点名的每个候选按第一条匹配的规则把替补追加到链尾、
# 去重，失败时复用下面的逐个换道逻辑。只对 --prefer 生效：--chain 的型号身份本身就是要求。
# 表缺失或某行写错都不挡派发：缺失 = 不追加；写错的替补跳过并提示（design-principles §4 fail-open）。
# 整个额度池耗尽时替补同样失败，链耗尽 exit 2，照 Failure rule 停；不跨厂商保底。
FALLBACK_CONF="${DEVFLOW_REVIEW_FALLBACK_CONF:-$DEVFLOW_CONFIG_DIR/review-fallback.conf}"
FALLBACK_OF=""   # 每行「替补<TAB>原候选」
if [ -n "$PREFER" ] && [ -f "$FALLBACK_CONF" ]; then
  IFS=',' read -r -a NAMED <<< "$PREFER"
  for cand in "${NAMED[@]}"; do
    while read -r pat fb _rest; do
      case "$pat" in ''|'#'*) continue ;; esac
      [ -n "$fb" ] || continue
      # shellcheck disable=SC2254  # pat is a glob by design
      case "$cand" in $pat) ;; *) continue ;; esac
      if ! cand_ok "$fb"; then
        echo "[review-dispatch] 替补表 ${FALLBACK_CONF} 里「${pat} ${fb}」的替补写法不对，跳过" >&2
      else
        case ",$CHAIN," in
          *",$fb,"*) ;;
          *) CHAIN="$CHAIN,$fb"; FALLBACK_OF="${FALLBACK_OF}${fb}	${cand}
" ;;
        esac
      fi
      break
    done < "$FALLBACK_CONF"
  done
fi
fallback_origin() { # $1=候选；它是替补时打印原候选
  printf '%s' "$FALLBACK_OF" | awk -F '\t' -v c="$1" '$1 == c { print $2; exit }'
}
echo "[review-dispatch] 审查模型（按顺序互为后备）: ${CHAIN}"
[ -z "$FALLBACK_OF" ] || echo "[review-dispatch] 其中 $(printf '%s' "$FALLBACK_OF" | cut -f1 | paste -sd, -) 是本机替补表追加的同厂商低一档替补"

QUOTA_RE='429|403|402|Too Many Requests|限额|quota|rate.?limit|Concurrency limit|usage limit|limit reached|hit your .{0,20}limit'   # hit your … limit：Claude CLI 的 5 小时额度，台账原文「You've hit your 5-hour limit · resets 8:50pm (Asia/Singapore)」，此前落进 other（2026-12-12）； usage limit / limit reached：Claude CLI 与 Cursor 的额度文案（2026-12-05）； 2026-09-18：OpenAI「Concurrency limit exceeded」是 429 同类，此前落进 other 让复盘失败分类失真（第 7 期 13 次 other 里 4 次是它）
# **该正则对某中转渠道的样本已确认（2026-10-14）**：台账里一行的
# 原文是「Concurrency limit exceeded for user, please retry later
# (gateway_concurrency_limit)」，命中既有的 `Concurrency limit` 分支、记为 quota。注意这只
# 证明**该样本**命中，不等于该渠道的全部额度/限流文案都已校准。2026-09-19 那条「已换 Grok、
# 尚无样本」的免责说明到此结束，未决项收敛为「其它限流文案待样本」。
#
# TRANSIENT_RE（2026-10-14 新增，只钉已取证的一类）：显式报错文本只证明对面还在应答，
# 不证明它会一直失败。台账里某中转渠道的 `401 Invalid API key (type=INVALID_API_KEY)`
# 在 24 小时内出现 4 起、共 7 次失败尝试（其中 3 起各同时打死
# 该任务的两个并行卡审角色，另一起只有一次代码审）；已记录的 duration_ms 为
# 4000–5000，即 4–5 秒返回，故多给一次同通道尝试的代价很小。**未验证项**：台账里没有任何一次
# 「401 之后立即重试」的样本（同一任务后来成功是 43 分钟后），
# 所以「重试到底救不救得回来」目前无法从数据证明。本档是用户 2026-10-14 拍板的策略选择（代价有上界、收益待观察），同时充当
# 测量器：它会让台账第一次产出 `transient → success|other` 的真实样本。
# 最坏情形下多出的这一次尝试仍受 OMP_TIMEOUT（默认 1200s）看门狗约束，不是 4 秒封顶。
TRANSIENT_RE='Invalid API key|INVALID_API_KEY'
QUOTA_RESETS=""   # 最后一次额度错误里写明的恢复时间
# 余额耗尽：只认明确的文案，不认正文里任意「402」子串。样本（台账 2026-11-03，某中转渠道）：
# 「402 [code=insufficient_balance] Coding Plan quota is exhausted and wallet balance is insufficient」。
# 其它通道的 402 文案没有样本，命中不了就按普通额度错误处理（同模型再试一次）。不收
# 「Payment Required」：那是 HTTP 402 的通用状态短语，不说明余额耗尽（2026-11-08 审查）。
BALANCE_RE='insufficient_balance|balance is insufficient|insufficient (balance|credits|funds)'
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# 墙钟超时（2026-08-27）：旧流程里 omp 两次无声挂住，
# 一次 20 分钟、一次 1 小时，期间没有任何输出可判断进度。超时按**普通失败**处理 →
# 换下一候选，不中止整条链（design-principles §4 的 fail-open 方向：门禁/派发自身
# 故障时要让流程继续走，不要变成单点停摆）。
# 环境变量可覆盖，tests/run.sh 用秒级值验证行为，不必真等 20 分钟。
# omp 600→1200（用户 2026-09-05 拍板，第 6 期复盘）：本期三次成功 omp 耗时 2 / 4.5 /
# 9.5 分钟，600s 压在正常区间上沿；一次方案审首轮的「omp 超时」经日志实证是看门狗在第
# 600 秒杀掉了还在干活的 omp（最后一行 MCP reconnecting）。
OMP_TIMEOUT="${DEVFLOW_REVIEW_OMP_TIMEOUT:-1200}"      # 20 分钟
# agy：自己的 --print-timeout 先到点（干净退出、rc=3、stderr 有「print timeout after」），
# 看门狗晚 60 秒作兜底，防它自己的超时失灵。
AGY_TIMEOUT="${DEVFLOW_REVIEW_AGY_TIMEOUT:-1200}"
CLAUDE_TIMEOUT="${DEVFLOW_REVIEW_CLAUDE_TIMEOUT:-1200}"
CLAUDE_EFFORT="${DEVFLOW_REVIEW_CLAUDE_EFFORT:-high}"   # 与 omp 的 --thinking high 对齐；探活用 low
# 审查员的只读边界（会话级、不落盘）：写文件、跑命令、读网页、MCP 一律拒。
AGY_SETTINGS='{"permissions":{"deny":["write_file(/)","command(*)","read_url(*)","execute_url(*)","mcp(*)"]}}'
PROBE_TIMEOUT="${DEVFLOW_REVIEW_PROBE_TIMEOUT:-60}"    # 探活上限（2026-08-29）
# omp 的 thinking：默认显式使用 high。
# 单次覆盖用 DEVFLOW_REVIEW_OMP_THINKING=<档位>。探活仍硬钉 --thinking low，不跟随派发档位。
# 非法档位由 omp 自己拒绝，这里不二次校验。
OMP_THINKING="${DEVFLOW_REVIEW_OMP_THINKING:-high}"
# 诊断日志与 outcome 台账落本机状态目录（复盘要读，见 core/metrics.md「记在哪」）
DIAG_LOG="${DEVFLOW_DISPATCH_DIAG_LOG:-$DEVFLOW_STATE_DIR/dispatch-diag.log}"
LEDGER="${DEVFLOW_DISPATCH_LEDGER:-$DEVFLOW_STATE_DIR/reviewer-dispatches.jsonl}"

# 轮次上限（2026-12-01 第 1 期复盘）：同一任务、同一审查角色已成功派发 ROUND_CAP 次后，
# 不再自动派发，停下把每轮的发现交给用户决定继续、收窄还是接受残留。依据：一个任务审了 15 轮仍漏错、
# 另两个任务各 17～20 次；本期其余任务都在 5 次以内。用户同意继续时带 --continue-after-rounds "<原话>"。
ROUND_CAP="${DEVFLOW_REVIEW_ROUND_CAP:-6}"
if [ -f "$LEDGER" ]; then
  rounds_seen="$("$DEVFLOW_PY" -I - "$LEDGER" "$TASK_KEY" "$ROLE" <<'PY' 2>/dev/null
import json, sys
ledger, task, role = sys.argv[1:4]
hits = []
for line in open(ledger, encoding="utf-8", errors="replace"):
    try:
        r = json.loads(line)
    except ValueError:
        continue
    if r.get("task") == task and r.get("role") == role and r.get("outcome") == "success":
        hits.append(f"{r.get('timestamp', '')[:16]}  {r.get('model', '')}")
print(len(hits))
for h in hits:
    print("  " + h)
PY
)" || rounds_seen=""
  rounds_n="$(printf '%s\n' "$rounds_seen" | head -n 1)"
  case "$rounds_n" in ''|*[!0-9]*) rounds_n=0 ;; esac
  if [ "$rounds_n" -ge "$ROUND_CAP" ]; then
    if [ -z "${CONTINUE_ROUNDS// /}" ]; then
      {
        echo "[review-dispatch] 任务 $TASK_KEY 的 $ROLE 已成功派发 $rounds_n 次（上限 ${ROUND_CAP}），未派发。"
        printf '%s\n' "$rounds_seen" | tail -n +2
        echo "停下，给用户一张表：每轮新增、与前轮重复、被驳回的意见各几条，以及还没收敛的是哪类问题；请用户选继续、收窄审查范围，还是把剩余意见记为残留风险。用户同意继续时带 --continue-after-rounds \"<用户原话>\" 重跑。"
      } >&2
      exit 64
    fi
    mkdir -p "$(dirname "$DIAG_LOG")" 2>/dev/null \
      && printf '%s continue-after-rounds task=%s role=%s rounds=%s 用户原话：%s\n' "$(date -u +%FT%TZ)" "$TASK_KEY" "$ROLE" "$rounds_n" "$CONTINUE_ROUNDS" >> "$DIAG_LOG" 2>/dev/null || true
    echo "[review-dispatch] 已超过 $ROUND_CAP 轮，用户同意继续（已记 ${DIAG_LOG}）。"
  fi
fi

# macOS 没有 GNU coreutils 的 `timeout`（本机实测 `command not found: timeout`），
# 所以自己写一层：后台跑命令 + 看门狗 sleep，到点先 TERM 再 KILL。
#
# **为什么不只 `kill $cmd_pid`**：`"$@" &` 起的是一个跑着 try_omp 的子 shell，
# 真正联网的 python3 / omp 是它的子进程。只杀子 shell 会把联网进程变成孤儿继续跑 ——
# 那正是本次要修的挂住形态。
#
# **为什么杀两级 —— omp 的真实进程树是三个节点（实测，非推断）**：
#   子shell(cmd_pid) → omp → node_repl
# omp 那一层的 `node_repl`（ChatGPT.app 里的 node 运行时）是 **2026-08-27 实测出来的**：
# 对一次真实派发连采 5 次 `pgrep -P`，它稳定存在、不是瞬时工具进程；再对它采 3 次
# `pgrep -P` 确认**没有第四层**。首版注释写的「omp 二进制、无中间层」是错的（由
# code-reviewer 点出「这是断言未验证」，验证后发现断言确实错，但实现恰好够）。
# 所以 `cmd_pid + kids + grandkids` 三个节点刚好全覆盖；再深一层就漏，但 omp 没有。
#
# 首版只 `pkill -P $cmd_pid`（一级）时自测立刻抓到孤儿：假 omp 是个 shell 脚本，
# `sh` 被杀而它的 `sleep 60` 活了下来 —— 那个 stub 的树深度（子shell → sh → sleep）
# 与真实 omp 相同，所以套件里的「无孤儿」断言测的就是这个深度。
# 不做无限层遍历（design-principles §6：简单规则优先）；万一将来出现第四层，
# 套件的孤儿断言会红，而不是静默挂住。
#
# **两条踩过的坑（自测抓到，不是想象）**：
#
# 1. **先杀子进程会让父 shell 继续往下跑**。首版的看门狗拆除写成
#    `pkill -P $watchdog_pid`（先收 sleep）再 `kill $watchdog_pid`，结果 sleep 一死，
#    看门狗子 shell 就接着执行下一行 `echo timeout >"$marker"` —— 于是毫秒级失败的命令
#    也被判成超时。这与 design-principles §9 记载的「bash 里自定义 TERM handler 返回后
#    会继续往下执行」是同一类。**修法：SIGKILL 先打在子 shell 本身**（KILL 不可屏蔽，
#    它没有机会再执行任何一行），再回收先前枚举好的子进程 PID。
#
# 2. **必须先枚举再杀**。父进程一死，`pgrep -P <父>` 就查不到孩子了（它们改挂 launchd）。
#    所以超时路径上先把两级 PID 全枚举下来，再连父带子一起杀（树形见上方实测记录）。
#
# **重定向在函数内部做**，不在调用处：bash 的作业状态行（「Killed: 9  sleep」）由外层 shell
# 打印，若重定向挂在调用处就会落进 err_file，把下面「stdout/stderr 双空 = 静默失败」的判据
# 打成永久非空。放进来之后作业噪音走脚本自己的 stderr，err_file 只装被派发命令的输出。
run_with_timeout() { # $1=秒数 $2=超时标记 $3=stdout 文件 $4=stderr 文件；其余=要跑的命令
  local secs="$1" marker="$2" outf="$3" errf="$4"
  shift 4
  "$@" >"$outf" 2>"$errf" &
  local cmd_pid=$!
  (
    sleep "$secs"
    local kids grandkids k
    kids="$(pgrep -P "$cmd_pid" 2>/dev/null | tr '\n' ' ')"
    grandkids=""
    for k in $kids; do
      grandkids="$grandkids $(pgrep -P "$k" 2>/dev/null | tr '\n' ' ')"
    done
    echo timeout >"$marker"
    kill -TERM "$cmd_pid" $kids $grandkids 2>/dev/null
    sleep 5
    kill -KILL "$cmd_pid" $kids $grandkids 2>/dev/null
  ) &
  local watchdog_pid=$!
  wait "$cmd_pid"
  local rc=$?
  local wdkids
  wdkids="$(pgrep -P "$watchdog_pid" 2>/dev/null | tr '\n' ' ')"
  kill -KILL "$watchdog_pid" 2>/dev/null          # 先打父：KILL 后它执行不到 echo
  [ -n "${wdkids// /}" ] && kill -KILL $wdkids 2>/dev/null
  wait "$watchdog_pid" 2>/dev/null
  return $rc
}

try_omp() { # $1=显式 provider/model；个人审查不可依赖 omp 默认角色
  local model="$1" dispatch_file="$DISPATCH_FILE"
  if [ -z "$model" ] || [ "$model" = "@default" ] || [[ "$model" != */* ]]; then
    echo "[review-dispatch] omp 候选必须显式指定 --model（API key 通道不支持 @default）" >&2
    return 64
  fi
  # --no-extensions keeps the worktree's dev-flow adapter (auto-loaded from .omp/) out of
  # the reviewer's process.
  omp -p --no-session --no-extensions --config "$OVERLAY" --cwd "$WT" --model "$model" --thinking "$OMP_THINKING" \
    --tools read,grep,glob "@$dispatch_file" < /dev/null
}

# 无痕调用（2026-11-28 用户：审查不能留在 agy 的对话列表里，否则影响单独使用 agy）。
# agy 没有「不保存」的开关，也没有改数据目录的开关；它的数据全在 $HOME/.gemini 下，登录在
# 系统钥匙串里。所以每次给它一个临时 HOME：里面只有指回真实钥匙串的 Library/Keychains，
# 对话、摘要、日志全落在临时目录，跑完整个删掉。事后去真实目录删记录行不通：开着的 agy
# 交互窗口会把删掉的摘要整批写回去（2026-11-28 实测）。
# 顺带效果：每次都是全新的 agy 数据目录，不加载用户的 agy 插件、全局规则，本机这一侧也就
# 不可能有跨会话记忆。被看门狗杀掉的那次，临时 HOME 留在 ${DISPATCH_TMP}，不进用户的 agy。
# 输出用 JSON，agy-result.py 取出正文（成功判据不变）。
agy_run() { # $1=型号 $2=print-timeout 秒数 $3=-p 的值
  local json rc home
  home="$(mktemp -d "$DISPATCH_TMP/agy-home.XXXXXX")" || return 70
  json="$home.json"
  mkdir -p "$home/Library" && ln -s "$HOME/Library/Keychains" "$home/Library/Keychains" || { rm -rf -- "$home"; return 70; }
  ( cd "$WT" && HOME="$home" exec agy --model "$1" --settings "$AGY_SETTINGS" --disable-slash-commands \
      --output-format json --print-timeout "${2}s" -p="$3" < /dev/null ) > "$json"
  rc=$?
  "$DEVFLOW_PY" "$SCRIPT_DIR/agy-result.py" "$json" "$rc"
  rc=$?
  rm -rf -- "$home" "$json"
  return $rc
}

try_agy() { # $1=agy 型号 ID（带档位后缀，如 gemini-4-neon-high）
  agy_run "$1" "$AGY_TIMEOUT" "@$DISPATCH_FILE"
}

# Claude CLI 审查进程（2026-12-05 用户；参数取舍见文件头的实测记录）。提示从标准输入进，
# exec 让 claude 进程留在看门狗的杀进程深度内。
claude_run() { # $1=型号 $2=effort；标准输入=提示
  ( cd "$WT" && exec claude -p --model "$1" --effort "$2" --safe-mode --tools Read,Grep,Glob \
      --strict-mcp-config --no-session-persistence )
}

try_claude() { # $1=型号（claude --model 接受的别名或全名）
  claude_run "$1" "$CLAUDE_EFFORT" < "$DISPATCH_FILE"
}

# 连通性探活（2026-08-29 第 5 期复盘，用户拍板）：静默失败后先花一次最小调用问
# 「对面的 AI 还有响应吗」——有响应才值得重派完整 dispatch（约 2.5 分钟量级），
# 没响应直接换道，把盲重试省下来。探活同样走 run_with_timeout（PROBE_TIMEOUT）。
# 判活标准与派发一致：rc=0 且 stdout 非空。
# 探活的思考档位刻意压到最低（low），**不跟随派发档位**：
# 探活问的是「链路通不通」，判据里没有一个字看答案质量，升档只是让判活更慢更贵。
# 2026-09-19 omp 派发档位升到 xhigh 时复核过这一条，不是漏改。
probe_transport() { # $1=transport $2=model
  case "$1" in
    omp)   omp -p --no-session --no-extensions --config "$OVERLAY" --cwd "$WT" --model "$2" --thinking low \
             --tools read "连通性探活，请只回复:OK" < /dev/null ;;
    agy)   agy_run "$2" "$PROBE_TIMEOUT" '连通性探活，请只回复:OK' ;;
    claude) claude_run "$2" low <<< '连通性探活，请只回复:OK' ;;   # 不用管道：管道会多一层子 shell，超出看门狗的杀进程深度
    *) return 70 ;;
  esac
}

# 诊断日志：静默失败自身零信息，把当场能拿到的周边事实追加进诊断日志。
# 永不失败、永不阻塞派发——诊断是旁路，不是新的故障点。
diag_log() { # $1=一行诊断
  mkdir -p "$(dirname "$DIAG_LOG")" 2>/dev/null || return 0
  printf '%s\t%s\n' "$(date '+%F %T')" "$1" >> "$DIAG_LOG" 2>/dev/null || true
}

# outcome 台账（2026-09-05）：每次尝试一行，旁路、永不阻塞派发。变量 transport/model/
# attempt/rc/dur_ms/excerpt 由循环体设置；exhausted 行 transport=chain、model=整条链。
# 写入本身也套 10s 看门狗（flock 无超时，ledger 被别的进程长期持锁或路径是
# FIFO 时会把派发卡死）；到点就放弃这一行，派发照常返回。「${excerpt}」经命令替换已去掉
# 末尾换行——契约就是「前 300 字符、尾部换行不保留」（审查后的书面结论，不再追）。
LEDGER_TIMEOUT="${DEVFLOW_DISPATCH_LEDGER_TIMEOUT:-10}"
ledger_outcome() { # $1=outcome
  local lo le lt
  lo="$(mktemp "$DISPATCH_TMP/review-ledger.XXXXXX")"; le="$(mktemp "$DISPATCH_TMP/review-ledger-err.XXXXXX")"; lt="$(mktemp "$DISPATCH_TMP/review-ledger-tmo.XXXXXX")"
  run_with_timeout "$LEDGER_TIMEOUT" "$lt" "$lo" "$le" \
    "$DEVFLOW_PY" "$SCRIPT_DIR/dispatch-ledger.py" --ledger "$LEDGER" \
      --task "$TASK_KEY" --role "$ROLE" --transport "${transport:-chain}" --model "${model:-$CHAIN}" \
      --attempt "${attempt:-0}" --outcome "$1" --rc "${rc:-}" --duration-ms "${dur_ms:-0}" \
      --error-excerpt "${excerpt:-}" --worktree "$WT" --fallback-from "${fallback_from:-}" --snapshot "$SNAP_KEY" || true
  [ -s "$lt" ] && echo "[review-dispatch] 台账写入超时（${LEDGER_TIMEOUT}s），本行放弃：$LEDGER" >&2
  rm -f "$lo" "$le" "$lt"
}

IFS=',' read -r -a CANDIDATES <<< "$CHAIN"
# 先校验整条链，非法输入不落盘审查材料。
for cand in "${CANDIDATES[@]}"; do
  cand_ok "$cand" && continue
  case "${cand%%:*}" in
    omp) echo "[review-dispatch] omp 候选必须写为 omp:<provider/model>，不可依赖默认模型: $cand" >&2 ;;
    claude) echo "[review-dispatch] claude 候选必须写为 claude:<型号>（如 claude:sonnet、claude:claude-sonnet-5-5），不可依赖默认模型: $cand" >&2 ;;
    *)   echo "[review-dispatch] agy 候选必须写为 agy:<model-id>（agy models 第一列，如 gemini-4-neon-high），不可依赖默认模型: $cand" >&2 ;;
  esac
  exit 64
done

# 在父进程冻结本次输入；诊断不能混入模型 stderr，否则会破坏静默失败分类。
DISPATCH_FILE="" prompt_dir="" SURFACE_FP=""
# 本次运行建的副本和独占目录，结束时（成功或链耗尽）由本脚本删掉（2026-11-08）。
# 只删自己 mktemp 出来的那一个目录：并行派发（卡审 + 补盲）共用父目录，清空父目录会
# 删掉别的审查正在读的提示。副本只是调用方提示文件的复制品，删了不丢信息；调用方的
# 原文件不动。被 SIGKILL 时来不及删，残留目录无害。
cleanup_transport() {
  [ -n "$DISPATCH_FILE" ] && rm -f "$DISPATCH_FILE"
  [ -n "$prompt_dir" ] && rmdir "$prompt_dir" 2>/dev/null
  return 0
}
case ",$CHAIN," in
  *,omp:*|*,agy:*|*,claude:*)
    prompt_parent="$TRANSPORT_TEMP_ROOT/$(devflow_worktree_key "$WT")/$TASK_KEY"
    mkdir -p "$prompt_parent" || exit 70
    prompt_dir="$(mktemp -d "$prompt_parent/${ROLE}.XXXXXX")" || exit 70
    DISPATCH_FILE="$prompt_dir/dispatch.md"
    if ! cp "$PROMPT_FILE" "$DISPATCH_FILE"; then
      cleanup_transport
      exit 70
    fi
    # 角色说明全文附在提示末尾（2026-11-08）：11-03 的提示只给了路径并写「如存在」，审查员
    # 报告没读到。附上全文后不再依赖审查员自己去读工作区外的文件。只附 core/roles/ 里有
    # 同名文件的角色；项目审查、盲审面板等没有这个文件，原样不动。
    BRIEF="$DEVFLOW_HOME/core/roles/$ROLE.md"
    if [[ "$ROLE" != */* ]] && [ -f "$BRIEF" ]; then
      if ! { printf '\n\n---\n\n## 角色说明（%s，全文；由派发脚本附上，不用再去读这个文件）\n\n' "$ROLE"; cat "$BRIEF"; } >> "$DISPATCH_FILE"; then
        cleanup_transport
        exit 70
      fi
      echo "[review-dispatch] 已附上角色说明: $BRIEF" >&2
    fi
    # 项目审查按项目自己的规则审，那些规则不知道需求卡、方案卡和档位；不附这一段，声明了
    # 项目审查的项目就没有任何独立检查去看判据、方案卡和档位（2026-11-10）。角色名来自
    # 项目配置的 DEVFLOW_PROJECT_REVIEW_ROLE，和开工回执打印的是同一个值。
    devflow_load_profile "$WT"
    ADDENDUM="$DEVFLOW_HOME/core/templates/project-review-addendum.md"
    if [ -n "${DEVFLOW_PROJECT_REVIEW_ROLE:-}" ] && [ "$ROLE" = "$DEVFLOW_PROJECT_REVIEW_ROLE" ] && [ -f "$ADDENDUM" ]; then
      if ! { printf '\n\n---\n\n'; cat "$ADDENDUM"; } >> "$DISPATCH_FILE"; then
        cleanup_transport
        exit 70
      fi
      echo "[review-dispatch] 项目审查：已附上 dev-flow 附加项: $ADDENDUM" >&2
    fi
    # 发现的证据标准附给每一次派发，不分角色（2026-11-25，理由 workflow-rationale §V.4）：
    # 审查者「为了找问题而提问题」的一处成因是证据要求只散在个别角色说明里。放在最后，
    # 和前面任何措辞冲突时以它为准（标准里写明）。文件缺失时不能悄悄派出不带标准的审查。
    STANDARD="${DEVFLOW_FINDING_STANDARD:-$DEVFLOW_HOME/core/templates/finding-standard.md}"
    if [ ! -s "$STANDARD" ] || ! { printf '\n\n---\n\n'; cat "$STANDARD"; } >> "$DISPATCH_FILE"; then
      echo "[review-dispatch] 附不上发现的证据标准: $STANDARD" >&2
      cleanup_transport
      exit 70
    fi
    # Light UI 轻量通道（2026-12-05 用户；core/verification.md「两种比较」）：有 Light 原始需求文件、
    # 项目声明了 UI 路径时，代码审查附上原始需求原文和 UI diff 的新增可见项清单，要求逐项引原文。
    # 审查成功返回后把清单的哈希记下，visible-ack record --result diff-audited 据此确认审查看过当前清单。
    # 扫描失败不挡派发（fail-open）：只是这次审查没有清单，diff-audited 记不上，回到运行时对账。
    RAW_REQ="$GIT_DIR/dev-flow/light-raw-request.md"
    if { [ "$ROLE" = code-reviewer ] || [ "$ROLE" = "${DEVFLOW_PROJECT_REVIEW_ROLE:-}" ]; } \
       && [ -s "$RAW_REQ" ] && [ -n "${DEVFLOW_UI_PATHS:-}" ]; then
      surf_rc=0; SURF="$("$SCRIPT_DIR/visible-ack.sh" --worktree "$WT" surface 2>/dev/null)" || surf_rc=$?
      if [ "$surf_rc" -le 1 ] && [ -n "$SURF" ]; then
        if { printf '\n\n---\n\n'; cat "$DEVFLOW_HOME/core/templates/visible-surface-review.md"
             printf '\n### 原始需求（逐字，只追加）\n\n'; cat "$RAW_REQ"
             printf '\n\n### 新增用户可见项清单（ui-diff-surface.py）\n\n```\n%s\n```\n' "$SURF"; } >> "$DISPATCH_FILE"; then
          SURFACE_FP="$(printf '%s' "$SURF" | devflow_sha256 | awk '{print $1}')"
          echo "[review-dispatch] Light UI：已附上原始需求与新增可见项清单" >&2
        fi
      else
        echo "[review-dispatch] Light UI：扫描不了 UI diff（visible-ack surface ${surf_rc}），这次审查不附清单" >&2
      fi
    fi
    echo "[review-dispatch] 审查材料（本次结束时删除）: $DISPATCH_FILE" >&2
    ;;
esac

# Initialize per-attempt state before any failure branch can read it.  The
# assignment after run_with_timeout captures the actual command exit code.
transport=""; model=""; attempt=0; rc=0; dur_ms=0; excerpt=""; fallback_from=""
for cand in "${CANDIDATES[@]}"; do
  transport="${cand%%:*}"; model="${cand#*:}"
  fallback_from="$(fallback_origin "$cand")"
  [ -z "$fallback_from" ] || echo "[review-dispatch] 改用同厂商低一档替补：原=${fallback_from} → 实=${cand}"
  if [ -z "$model" ] || [ "$model" = "$transport" ] || [ "$model" = "@default" ]; then
    model="@default"
  fi
  for attempt in 1 2; do
    echo "[review-dispatch] 通道=$transport 模型=$model 角色=$ROLE 尝试=$attempt"
    out_file="$(mktemp "$DISPATCH_TMP/review-dispatch.XXXXXX")"
    err_file="$(mktemp "$DISPATCH_TMP/review-dispatch-err.XXXXXX")"
    tmo_file="$(mktemp "$DISPATCH_TMP/review-dispatch-tmo.XXXXXX")"
    t0="$(date +%s)"
    case "$transport" in
      omp)   run_with_timeout "$OMP_TIMEOUT"   "$tmo_file" "$out_file" "$err_file" try_omp   "$model" ;;
      agy)   run_with_timeout "$((AGY_TIMEOUT + 60))" "$tmo_file" "$out_file" "$err_file" try_agy "$model" ;;
      claude) run_with_timeout "$CLAUDE_TIMEOUT" "$tmo_file" "$out_file" "$err_file" try_claude "$model" ;;
      *) echo "[review-dispatch] 不认识的通道: ${transport}（跳过）" >&2; rm -f "$out_file" "$err_file" "$tmo_file"; continue 2 ;;
    esac
    rc=$?
    dur_ms=$(( ( $(date +%s) - t0 ) * 1000 ))
    # 失败原文先于任何 rm 采样：stderr 优先，空则取 stdout。
    # 这里只按字节粗裁到 2000 以约束 argv 长度；精确的 300 **字符**截断与非法 UTF-8 处理
    # 在 dispatch-ledger.py 里做（按字节裁会切开多字节字符）。
    excerpt="$(head -c 2000 "$err_file" 2>/dev/null)"
    [ -n "$excerpt" ] || excerpt="$(head -c 2000 "$out_file" 2>/dev/null)"
    # 成功判定只看 stdout；stderr 单独落 err_file，不会冒充成功输出
    if [ $rc -eq 0 ] && [ -s "$out_file" ]; then
      # 成功行同样保留 stderr 摘录（omp 的非致命报错等）——契约是「每行带 stderr
      # 前 300 字符」，不是「只有失败才记」。成功时 excerpt 只取 stderr，
      # 不回落到 stdout（那是 reviewer 正文）。
      excerpt="$(head -c 2000 "$err_file" 2>/dev/null)"; save_snapshot; ledger_outcome success
      if [ -n "${SURFACE_FP:-}" ]; then
        sr="$GIT_DIR/dev-flow/visible-ack/$(devflow_branch_key "$WT").surface-reviewed"
        mkdir -p "$(dirname "$sr")" 2>/dev/null && printf '%s\n' "$SURFACE_FP" > "$sr" 2>/dev/null || true
      fi
      fb_note=""; [ -z "$fallback_from" ] || fb_note=" 降级替补=是（原=${fallback_from} → 实=${cand}）"
      echo "[review-dispatch] 成功 通道=${transport} 模型=${model}${fb_note}（把这一行抄进 handoff 传输行）"
      cat "$out_file"; rm -f "$out_file" "$err_file" "$tmo_file"
      cleanup_transport
      exit 0
    fi
    # 超时判定排在最前：标记文件由看门狗写，是「到点被我们杀掉」的确证，
    # 不靠 rc=143/137 猜（外部 kill 也会给同样的码）。超时不重试同通道 ——
    # 它不是抖动，等下去只会再赔一个超时窗口。
    # agy 自己的 --print-timeout 到点同样算超时。
    if [ -s "$tmo_file" ] || { [ "$transport" = agy ] && grep -q 'print timeout after' "$err_file"; }; then
      limit="$OMP_TIMEOUT"; [ "$transport" = agy ] && limit="$AGY_TIMEOUT"; [ "$transport" = claude ] && limit="$CLAUDE_TIMEOUT"
      echo "[review-dispatch] $transport:$model 超时被终止（上限 ${limit}s，rc=${rc}），直接换下一候选" >&2
      ledger_outcome timeout
      tail -5 "$err_file" >&2; tail -3 "$out_file" >&2; rm -f "$out_file" "$err_file" "$tmo_file"
      break
    fi
    if grep -qiE "$QUOTA_RE" "$err_file" "$out_file"; then
      ledger_outcome quota
      # 余额耗尽（402）等多久都不会恢复，不在同一模型上再试（2026-11-08）。
      if grep -qiE "$BALANCE_RE" "$err_file" "$out_file"; then
        echo "[review-dispatch] $transport:$model 余额耗尽（rc=${rc}），不重试，直接换下一候选" >&2
        tail -3 "$err_file" >&2; rm -f "$out_file" "$err_file" "$tmo_file"
        break
      fi
      echo "[review-dispatch] $transport:$model 第 $attempt 次撞额度（rc=${rc}）" >&2
      resets="$(grep -ohiE 'resets .{1,60}' "$err_file" "$out_file" 2>/dev/null | head -n 1)"
      [ -z "$resets" ] || QUOTA_RESETS="$transport:$model $resets"
      tail -3 "$err_file" >&2; tail -3 "$out_file" >&2; rm -f "$out_file" "$err_file" "$tmo_file"
      continue   # 同通道最多两次（2026-08-21「两次 429 即降级」规则的机器化）
    fi
    # 静默失败（stdout 与 stderr 双空）：先记病历，再探活决定重试还是换道
    # （2026-08-29 第 5 期复盘）。原规则「静默即盲重试一次」对瞬时抖动有效
    # （2026-08-27 实测：同 prompt 立即重跑 rc=0），但对持续性故障是纯空转
    # （同日旧 codex 通道连续 4 次「静默→重试→静默→降级」无一成功）。
    # 探活 = 一次最小调用问 AI 是否有响应：有响应 → 值得重派；无响应 → 通道判死。
    if [ "$rc" -ne 0 ] && [ "$attempt" -eq 1 ] && [ ! -s "$err_file" ] && [ ! -s "$out_file" ]; then
      login_state="n/a"
      p_out="$(mktemp "$DISPATCH_TMP/review-probe.XXXXXX")"
      p_err="$(mktemp "$DISPATCH_TMP/review-probe-err.XXXXXX")"
      p_tmo="$(mktemp "$DISPATCH_TMP/review-probe-tmo.XXXXXX")"
      run_with_timeout "$PROBE_TIMEOUT" "$p_tmo" "$p_out" "$p_err" probe_transport "$transport" "$model"
      prc=$?
      if [ $prc -eq 0 ] && [ -s "$p_out" ]; then
        diag_log "silent-fail transport=$transport model=$model task=$TASK_KEY rc=$rc probe=alive login=${login_state}"
        excerpt="silent; probe=alive login=${login_state}"; ledger_outcome silent-retry
        echo "[review-dispatch] $transport:$model 第 1 次静默失败（rc=${rc}，stdout/stderr 皆空），探活有响应 → 同通道重试" >&2
        rm -f "$out_file" "$err_file" "$tmo_file" "${p_out:-}" "${p_err:-}" "${p_tmo:-}"
        continue
      fi
      diag_log "silent-fail transport=$transport model=$model task=$TASK_KEY rc=$rc probe=dead(prc=$prc,timeout=$([ -s "$p_tmo" ] && echo yes || echo no)) login=${login_state}"
      excerpt="silent; probe=dead(prc=$prc) login=${login_state}"; ledger_outcome silent-dead
      echo "[review-dispatch] $transport:$model 静默失败且探活无响应（probe rc=${prc}）→ 通道判死，直接换下一候选（病历已记 ${DIAG_LOG}）" >&2
      rm -f "$out_file" "$err_file" "$tmo_file" "${p_out:-}" "${p_err:-}" "${p_tmo:-}"
      break
    fi
    # 瞬时失败（2026-10-14）：与静默失败分开——静默是「对面没应答」，这里是「对面应答了、
    # 但可能是抖动」。限定 omp：2026-10-14 的证据全部来自 omp。
    # 不先用探活：通道 401 时「rc=0 且 stdout 非空」的判据必然不成立，而既然已经决定给一次
    # 重试，直接重派成功就同时产出审查结果，不必多花一次调用。
    if [ "$transport" = omp ] && [ "$attempt" -eq 1 ] && grep -qiE "$TRANSIENT_RE" "$err_file" "$out_file"; then
      echo "[review-dispatch] $transport:$model 第 ${attempt} 次瞬时失败（rc=${rc}，命中瞬时类），同通道重试一次" >&2
      ledger_outcome transient
      tail -3 "$err_file" >&2; rm -f "$out_file" "$err_file" "$tmo_file"
      continue
    fi
    echo "[review-dispatch] $transport:$model 非额度失败（rc=${rc:-unknown}），直接换下一候选" >&2
    ledger_outcome other
    tail -5 "$err_file" >&2; tail -3 "$out_file" >&2; rm -f "$out_file" "$err_file" "$tmo_file"
    break
  done
done

transport="chain"; model="$CHAIN"; attempt=0; rc=""; dur_ms=0; excerpt="all candidates failed"; fallback_from=""
ledger_outcome exhausted
cleanup_transport
echo "[review-dispatch] 候选链已全部耗尽: $CHAIN" >&2
[ -z "$QUOTA_RESETS" ] || echo "[review-dispatch] 额度恢复时间（通道原文）：${QUOTA_RESETS}；报告未完成时一并告诉用户" >&2
echo "[review-dispatch] 审查未完成；按 core/review.md 的 Failure rule 报告，不自动回退原生 agent 或自审。只有用户明确指定时才覆盖模型。" >&2
exit 2
