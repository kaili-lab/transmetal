# Branch, Commit and PR

Git-facing procedure (merged from two earlier retired notes on branching and PR handling). The Branch section applies at task start; everything else applies once the task reaches the ship phase (by default right after step 8; after a ship signal if step 8 stopped) — the signal phrase list lives in `workflow.md` step 9 and only there; review-reuse rules live in `review.md`.

## Branch (task start)

- **工作区由用户指定，不由环境 cwd 授权。** 开工先核对用户指定的绝对路径与 `git rev-parse --show-toplevel`；目录名相同不代表同一工作区。用户只给简称且有多个候选时，列出绝对路径确认，不猜。工具允许给单条命令指定工作目录时，显式使用确认后的目录；不要在没有授权时让工具自己新建托管工作区。
- **Occupancy self-check at task start**: list processes whose cwd is this worktree (`lsof -a -d cwd +D <worktree> 2>/dev/null`, or the adapter's own check — `adapters/<tool>/capabilities.md`). Ask 用户 before touching branches when a dev server, test run or build you didn't start is running here (a branch switch changes the code under it), or when another agent session is open here and `git status --short` is not clean (those edits may be that session's work in progress). Another agent session with a clean worktree is not occupancy (用户 2026-12-02: a session that only discusses loses nothing when the branch changes): say in one line that it is open and will now see this task's branch, then go on. **This is a one-way signal only.** A hit proves a process is there; a miss proves nothing: some tools report cwd `/` for their processes (old flow, measured 2026-08-11). Never treat a miss as "nothing is running here".
- **Re-read branch state in the same shell call as every branch-mutating command** (checkout -b / merge / rebase / cherry-pick / commit / push): `git rev-parse --abbrev-ref HEAD && <command>` — in a shared worktree the branch can be switched under you between calls, and "I checked it out earlier" is memory, not evidence (2026-07-31).
- Inspect `git status --short --branch`. Existing uncommitted changes in a long-lived worktree are expected: if they don't affect the task, leave them untouched and continue — not a blocker, not something to ask about (unless another agent session is open here: the occupancy rule above). If branch switching would overwrite them, stop and report only the conflicting paths.
- Read-only or discussion tasks get no branch. Code-changing tasks run on a task branch based on the latest upstream base (the project configuration's `DEVFLOW_BASE_REF`; fetch first) unless the user explicitly provides a branch.
- Lockfile drift: after syncing to the latest base, check whether the project's lockfiles (listed in the project configuration) changed; if so run the matching install command before starting. Weird build/test errors right after a sync usually mean this step was skipped.
- Naming: follow the repository's branch convention (project configuration; default `<type>/<short-description>`, lowercase, hyphens). No tool-default prefixes.

## Conflict resolution (multi-author PRs)

- Never overwrite or rewrite other authors' code; both sides' features must survive. Picking one side wholesale silently drops the other side's feature or leaves broken halves (one side deleted a state declaration the other still uses).
- Understand both sides' intent first — commit messages, PR descriptions, call-site ownership — not just the conflicting lines.
- When behavior must merge, prefer "call their function + wrap your own logic": keep their function bodies, writes, migrations, and call sites untouched; rewrite only what your PR introduced.
- Verify both directions afterwards: your PR's tests AND checks covering the other side's feature.
- Merges touching product semantics / auth / payment / state transitions / data models: pause and give 用户 options before acting.

## Pre-flight conflict check (PR create/update)

Conflicts are dynamic — a PR clean at creation grows conflicts as others merge (it has bitten twice). Always check and report a conclusion:

1. GitHub authoritative state: `gh pr view <n> --json mergeable,mergeStateStatus`. `MERGEABLE` = clean; `CONFLICTING` = conflict; `BLOCKED` = branch protection (missing approval/CI), NOT a conflict — don't misreport it.
2. Local no-side-effect trial merge (most reliable when GitHub returns `UNKNOWN`; lists conflicting files): `git fetch` then `git merge-tree --write-tree --name-only <base> HEAD` — exit 0 clean, exit 1 conflicts + file list.

If conflicts exist, list the files and offer to rebase/merge the latest base after 用户 agrees, per Conflict resolution above.

## Commit

- **提交前先查上游交集（用户 2026-08-29 拍板，第 5 期复盘）**：`git fetch`，然后 `git log --oneline HEAD..<base> -- <本任务改动的文件>`（此形式天然排除自己的提交，只列上游新增且触及本卡文件的）。非空就停下评估——上游可能已合入同一修复或相邻改动（旧流程 2026-08-28：写码期间上游合入同一个修复，一段守卫+三个用例整体作废；那个提交的**作者日期早于分支基点**，「它比我老」的直觉判反，只有合并时间作数）。成本约 1–3 秒，每次提交前都跑。
- Stage only current-task files or hunks with explicit pathspecs — never `git add .` / `git add -A` in a dirty worktree. Before committing or touching a PR, verify `git diff --cached --name-only` and `git diff --cached` contain only this task's changes; leave unrelated or generated changes unstaged.
- "Current-task" is judged at **hunk** granularity, not file granularity: when a task file also carries another session's leftover changes, split with `git add -p` / `git apply --cached` and commit only the lines this task produced; if the hunks can't be separated cleanly, ask first (2026-08-07: a whole-file stage shipped another session's draft and forced a reset-and-redo).
- No lockfile changes unless dependency changes require them.
- Commit messages follow the repository convention (project configuration; default Conventional Commits with accurate scope, e.g. `fix(api): ...`). Keep the message focused on the behavior changed.

## Ship gate mechanics

- 每个任务会话留在被指派的工作区内。`git push` 和 `pr-with-cleanup.sh` 由 ship 门禁按**审查指纹**把关：目标工作区当前分支的 diff 必须等于最后一次通过的代码审查审过的那份（`review-ack.sh --worktree <target> record`），且已审路径上的内容都已提交（指纹算的是工作区，推出去的是提交；工作区带无关的未提交文件时用 `record --paths` 限定范围），否则拒绝。门禁在命令执行前检查，所以 commit 和 push 分两次调用。指纹按分支存。
- `ship.sh block` 写入 `$GIT_DIR/dev-flow/ship-block`，该工作区的 push / PR 写一律拒绝直到 `ship.sh unblock`——这是用户的临时封锁开关，不是 AI 的授权步骤。`ship.sh status` 看当前状态。
- 跨工作区 push 被拒（`git -C <别处>` 或工具调用的 `cwd` 参数指向别处）；PR merge 门禁不拦，由客户端逐次请你确认（代码托管 MCP 的合并工具仍拒，合并只走 shell）。`git commit` 不需要门禁（本地可逆）；第 8 步该不该停只靠文字判断（`workflow.md` 第 8 步）。
- **push 前先跑一次收尾预检**（2026-12-05）：commit 之后、push 之前运行 `<flow>/scripts/ship-preflight.sh --worktree <target>`。它只读，一次列出 push / 建 PR 会核对的全部项目（分支与封锁、审查指纹、可见变化对账、全量回归、活动卡的验收项 skip 与度量任务行），每处缺口带补救命令。退出码 0 就直接 push、再跑 `pr-with-cleanup.sh`；非 0 按它列的命令补齐后再跑一次，不要逐项手查。
- 门禁由接入层挂载；本工具挂不上或盖不住某些入口时，见接入层的 `capabilities.md` 和 `workflow.md`「工具能力不够时」。
- Review reuse（`review.md`「Reuse rules」是权威）：diff 自上次通过的审查后没变则复用结论；变了就重跑。任何重跑之后再 `record` 一次。

## PR

- The only PR-write path is the worktree-bound wrapper:
  `<flow>/scripts/pr-with-cleanup.sh --worktree <target> create|edit ...`. It verifies
  it was invoked from that same worktree, verifies the target branch/PR head,
  runs the `gh pr` command there, then runs the project's post-PR cleanup. Raw
  `gh pr create/edit` and PR-write API calls are blocked because they cannot
  prove which worktree owns the PR.
- Use `gh` CLI unless the user requests another path.
- PR titles follow the repository convention (project configuration; default: the commit's type/scope prefix + a one-line description in the repository's language).
- Body from the requirement card when one exists: card Background/Scope → summary and change scope; card type → PR type; card Test Scenarios results (incl. before/after UI evidence conclusions) → verification section. Then write the PR url back into the card's `pr:` frontmatter and regenerate INDEX.
- Use the repository PR template and fill at least: summary, PR type, change scope, verification run and result, known skipped checks with reasons, and `AI Review 结果` (the code review verdict, blocking-finding resolution, residual human risks — results only, no process diary).
- Unattended sessions (the user said nobody is watching, e.g. an overnight run): state 「无人值守会话产出」 in the PR summary.
- PR body content goes to `gh` via stdin: `--body-file -` (supported by `gh pr create` and `gh pr edit`, passes through the wrapper unchanged). If a file is truly unavoidable, use the tool's session scratchpad and delete it after the command; never write PR body files under `/tmp` or the flow's state directory.

## CI watch (post-PR)

**自动等待 CI 暂停（用户 2026-11-27 要求）。**

- PR 创建或更新成功后，完成既有清理和交付记录即可结束；默认不启动 `gh pr checks <number> --watch`，也不轮询 CI。
- CI 结论不再是任务 `已完成` 的前提。未观察到结论时，报告「CI 未等待，结果未验证」，不得写成通过；CI 本身、合并保护、人工合并以及原有本地验证和审查要求不变。
- 只有用户明确要求本次等待 CI 时才等待；已经发现的 CI 失败仍按下面的分支处理，不隐瞒失败。
- Failing and fixable here (missing unit tests, lint, changed-line coverage): fix through the standard loop — fix → code review (delta) → fingerprint → follow-up commit → push (`workflow.md` step 9).
- Failing but not fixable here (infra flake, needs a product/deploy decision, or a defect of the CI workflow itself — never contort the business PR to appease a broken gate; CI configuration changes need explicit review): notify 用户 explicitly and stop.
