# Review 阶段（代码审查 / Reviewer 派发契约）

`workflow.md` 步骤 7 的规范性扩展，也是**五个具名审查角色派发的单一契约**（intake 第 5 步的卡审 / 补盲、步骤 4 的方案审、步骤 7 的代码审都从这里读）。`（理由 §x）` 指 `<flow>/core/workflow-rationale.md` 的 §7 / §R。

## 步骤 7 · 代码审查（每个任务只有一种审查者）

**项目配置声明了项目审查就只跑项目审查，没有声明才跑本流程的 `code-reviewer`，两者不同时跑（2026-11-08；理由 §7.14）。** 都在 handoff 前、对当前任务 diff 跑，通过后记指纹。「只有一种」说的是审查者，不是轮数：修完有效发现后的重派、CI 修复后的 delta 复审都照常跑。commit 后不再审查：push / PR 时 ship 门禁核对指纹，证明提交的内容就是审过的那份。开工回执和项目规则（`CLAUDE.md` / `AGENTS.md`）对 review 的要求不一致时（规定了 review 却回执写 `code-reviewer`，或规定已取消却回执写项目审查），本次仍按回执跑，在 handoff 报告里提醒用户更新项目配置。

- **`code-reviewer` (no project review declared; pre-handoff, gates push/PR).** Read-only AI review of the task diff at the tier's depth. Build the prompt file per the Reviewer invocation contract, the dispatch-prompt hard format, and `templates/review-prompt.md` (a **pre-generated diff** — always the output of `<flow>/scripts/review-diff.sh --worktree <target> [--paths <file>]`, never a hand-typed `git diff`: the review runs before the commit, and plain `git diff` leaves out new untracked files while the fingerprint covers them, 2026-11-10 — never a scope for the reviewer to rediscover; 理由 §7.1; the prompt also carries the task tier, the High-risk trigger words and the raw request verbatim, so the reviewer can question the tier and the criteria; Standard / High-risk also carry the solution card, inline by default — Standard has no solution review, so this review is the card's only independent reader, 2026-11-08), then dispatch `code-reviewer` via `<flow>/scripts/review-dispatch.sh`. Read-only stays physical: the reviewer process only gets file-reading tools — never widen it to "help" the reviewer. On wrapper exit 2, follow the Failure rule in the Transport section. Treat findings as expert advice: fix valid blocking ones, rerun review when fixes change the diff, and record residual risks. Do not broaden to full-repo review without concrete higher-risk evidence or 用户's ask.
- **零 diff 任务不写 n/a**（理由 §7.2）：调研/演练/审计类任务的交付物若是结论清单，把「结论清单全文 + 每条的证据与代码锚点」作为 inline 工件送 `code-reviewer`（项目审查只管代码和配置改动），输出逐条「维持/改判 + 理由」，Critical 级改判修完才准 handoff。
- **复盘执行核对（2026-10-11）**：复审材料须明确上轮被审版本、本轮改动、逐条处置及同成因受影响路径；实际只核一处时，不写“同类已全部覆盖”。允许 reviewer 在任务受影响范围内读取未改上下文；不因纯措辞偏好启动新轮次，有效问题未解决则不能以重复或轮数为由通过。静态审查与 UI 验证绑定同一版本，改码后旧结论只证明旧版，修复及其影响须复核。
- **Batch the fix loop**（理由 §7.3）：一轮 review 的全部有效 findings 集中修完、且每个 finding 修复前先把它所属的「类」扫干净，然后才重派一轮——禁止修一个 finding 就重派一轮。「类」按新增物划定：**新增下发字段** → 该字段的全部消费点（搜**同对象既有兄弟字段**的读取点，中间层视图模型自身还没有新字段、按新字段名搜恒为零命中）；**在既有判定函数加分支** → 该函数全部现存分支与新分支的顺序关系；**新增用户可见文案** → 文案提到的每个**动作**在**各视角**（不同角色的用户）下的全部路径，不按变量名扫；**文档 / 结论清单类工件** → 按「断言的证据层级」划类（理由 §7.4）——一条被判成把外部事实写成代码事实，就 grep「已 / 实测 / 当前 / 线上 / 登记」把全文同层级断言一次扫完。
- **复审默认只审 delta**（理由 §7.13）：首轮交完整任务 diff；批量修复后的重派，prompt 必须给出「上轮被审基线 → 当前」的可执行代码 delta、上轮 finding 的逐条处置和受影响的同类路径，要求 reviewer 重验这些内容而非重读未变文件。只有新增公开契约、状态流转/顺序语义、跨模块控制流，或 用户 明确要求，才交完整当前 diff。第二轮后只有新出现且属于不同缺陷类的 Critical / Warning 才值得第三轮；否则按 Loop exit 或通过收口，Suggestion 仍不构成理由。
- **派发等待期**（单轮 2–5 分钟）用于记账、卡片回填、handoff/PR 草稿，不空等；**但不改被审工件本身**（理由 §7.5）——要补的先记在别处，返回后连同 findings 一起改再重派。
- **Loop exit**（理由 §7.6）：reviewer 在同一 finding 方向上第二次加码、且上一轮已给出书面拒绝理由时——典型对象是可以无限加维度的防护——停止重派：把该防护/行为的覆盖边界写进代码注释，争点、双方论据与残余风险按 handoff 残留风险格式记录交 用户 终裁。
- **Suggestion 不触发重派**（理由 §7.7）：只有 Critical / Warning 进入「修 → 重派」循环；Suggestion 默认记进 handoff 的残留风险、不改。唯一例外是它与本任务的交付物同质（本次交付的就是那类东西），那种情况并入「把类扫干净」、在同一轮修完，不单独起一轮。正确形状：「1 轮 review → 批量修同类 → 重派 1 轮确认 → 停」。
- **UI 验证可与代码审查并行**（理由 §7.8）：代码定稿且 pytest/覆盖率完成后即可派审查，dispatch prompt 的 Verification already run 如实写「UI 验证进行中」；派发等待期跑项目配置里的 UI 路径。任一侧发现问题都照常回修 + 重派。**仅 UI 验证这一项可并行**——pytest、覆盖率、lint/typecheck 必须先于派发完成。
- **Review ack.** After the final passing review, run `<flow>/scripts/review-ack.sh --worktree <target-worktree> record`. `record` refuses when a readable ledger has no successful code review for this worktree, when this branch has none and the latest one was for another branch, or when a file differs from the snapshot `review-dispatch.sh` took as that review was dispatched (it lists the files; 理由 §7.15). It knows the review finished, not its verdict, so never record after an incomplete review or with open blocking findings. **注释级 delta 出口**（理由 §7.12）：审后改动的每一行都是注释、docstring 或文档时不重派，用 `record --unreviewed-delta "<理由>"`，并在 handoff 写明；有一行可执行代码就重派，不走这个出口。 Only when 用户 explicitly agreed to ship without a review, rerun with `DEVFLOW_ACK_ALLOW_UNREVIEWED=1`. At push / PR time the gate also requires the reviewed paths to be committed (a reviewed fix left in the working tree would ship the pre-fix commit). **If the worktree carries unrelated uncommitted changes, pass `--paths <file>` listing exactly the paths the reviewer saw** — the same file given to `review-diff.sh` (one worktree-relative path per line); without it the ack covers the whole worktree and any later edit to an unrelated file invalidates it. The ack is stored **per branch** (`$GIT_DIR/dev-flow/review-ack/<branch>`): a hotfix on its own branch no longer erases an in-progress task's fingerprint (old flow lost it twice that way; 理由 §7.9). Everything else about the fingerprint (what the ship gate verifies, what `--paths` does and does not cover, fail posture) lives in `design-principles.md` §7–§8.
- **项目审查（项目配置声明时，取代 `code-reviewer`）.** 按项目配置写的角色名、规则文件和模型，用同一个派发脚本跑。角色名不能用 `code-reviewer`，否则脚本会附上本流程的角色说明。prompt 给**预生成的当前任务 diff**（同样用 `review-diff.sh` 生成；Standard / High-risk 同时带方案卡，默认内联：Standard 没有方案审，这次审查是方案卡唯一的独立读者），要求审查者读项目配置列出的规则文件，按那些规则的检查项、严重度、结论和输出格式审；`templates/review-prompt.md` 和深度档位不适用。**prompt 还必须带：原始诉求逐字原文、任务目标、验收标准、非目标、任务档位、High-risk 触发词。** 角色名等于项目配置的 `DEVFLOW_PROJECT_REVIEW_ROLE` 时，派发脚本自动在末尾附上 `templates/project-review-addendum.md`（判据对照原始诉求、方案卡对照 diff、档位有没有定低）；返回里缺 `## dev-flow 附加项` 一节算 `partial`。审查进程只读；不要声称调用了工具的原生 agent。本节的批量修、delta 复审、Loop exit、Suggestion 不重派、Review ack 照常适用。
- **Reuse rules.** If the diff has not changed since the last passed review, reuse the recorded conclusion at PR time; rerun only when the diff changed (post-review fixes, conflict resolution, or a staged set that differs materially from the reviewed diff). "Unchanged" is not a judgment call **within the reviewed paths** — the ship gate verifies those against the `review-ack.sh` fingerprint at push/PR time and blocks when it disagrees. Outside them it verifies nothing: a scoped ack does not check whether something beyond the reviewed paths is being shipped alongside (`design-principles.md` §8). After any rerun, `record` again. 注释级 delta 走 Review ack 那条的出口。
- **Handoff report.** Record the review's verdict at handoff; the same verdict goes into the PR body's `AI Review 结果`.

## Reviewer invocation contract

Every named reviewer receives one complete, worktree-bound input package. It may be passed in the dispatch prompt or through the temporary bundle when an artifact does not yet have a permanent path. The package always names:

- review stage and named reviewer;
- target worktree root;
- the raw request verbatim (the card's "Raw Feedback"; for Light the user's own words), then task goal, acceptance criteria, and non-goals — re-read from the requirement card file at dispatch time, never paraphrased from conversation memory（理由 §R.1）;
- the artifact itself, **pre-generated**: diff or card bundle inline by default, or an exact file path when inlining is impractical — never a scope for the reviewer to resolve; plus exact source-evidence paths;
- verified facts plus known unknowns;
- checks already run and their results, or `not run + reason`;
- required output sections, and whether the role returns a verdict or leaves disposition status for the caller to compute.

**轮次记录（懒建、纯记录、不构成门禁；理由 §R.2）.** 同一 `task`+`role` 的**第 3 次有效派发**返回时起一份 `review-register.md`，之后每轮追加。「有效派发」= `exit_code` 为 0 且有可读输出；失败派发不计入轮次。落点：有需求卡目录的任务落该目录，Light 任务落 handoff 报告的同名小节。每条 finding 一行：轮次 · role · 严重度 · 一句话断言 · 处置（`修了` / `未修+理由` / `交裁`）· 证据锚点；`交裁` 的裁决结果仍按 handoff 残留风险格式记录，本行只留引用。它不触发任何停派、封闭或升级动作——那些仍由步骤 4 与步骤 7 的 loop-exit 规则和 用户 裁决决定。适用本流程的四个 role（`card-reviewer` / `card-gapfinder` / `solution-reviewer` / `code-reviewer`）；项目审查不进本记录。**术语**：「派发次数」是跨 role 的成本口径，「轮次」专指同一 role 的序号，两者不可混用。

**Transport.** 所有审查角色都经 `<flow>/scripts/review-dispatch.sh` 派发，不按驱动工具或工件作者换模型。用什么模型见下面的 Authority split：用户点名优先，没点名时由执行模型选自己同厂商低一档的模型（2026-12-05 用户，取代 2026-11-27 的「没有默认、没点名就停下问」）；核心不写型号，型号只出现在本机替补表里。候选有三种写法，都不得依赖工具的默认模型：`omp:<provider/model>`（全限定）、`agy:<model-id>`（2026-11-28 用户：Gemini 走用户自己的 Antigravity 订阅，不经 omp；`<model-id>` 是 `agy models` 第一列，档位写在型号里，如 `gemini-4-neon-high`），或 `claude:<型号>`（2026-12-05 用户：Claude 模型走 Claude CLI，不经 omp 的 cursor；型号是 `claude --model` 接受的别名或全名，如 `claude:sonnet`）。**claude 通道**：`claude -p` 默认会加载全局 CLAUDE.md 和自动记忆、触发工作区的 hook（dev-flow 的会话开始 / 每轮注入会写工作区状态）、给出全部 MCP 工具（`--tools` 只限内置工具，MCP 里有写工作项的接口）——2026-12-05 实测；`--setting-sources ""` 仍加载记忆索引。脚本用 `--safe-mode` 把这些全部关掉，审查者仍能用 Read 读项目的规则文件；关不掉的是内置的 `advisor` 工具（按名字拒绝会报找不到）。`--no-session-persistence` 实测不留会话记录。审查模型与工件作者同一厂商时（没点名时的默认就是这样），在 handoff 传输行如实申报「同厂商」和实际型号，不自动换模型。**独立性的硬要求**是：另开上下文 + 只读工具 + 关掉跨会话记忆 + 失败不退回自审；跨厂商是加分项，记进 handoff，不是门槛。**agy 通道的条款依据**（2026-12-02 核实 antigravity.google/terms 第 6 节与 FAQ）：允许把**未改动**的 agy 当工具或子代理从别的 harness 调用、允许 headless `agy -p`；禁止把 agy 的登录凭据交给第三方软件、改动或绕过它的运行时、把它当只收提示回文本的纯模型代理。所以 deny 规则只拒写、跑命令、读网页和 MCP，读文件工具必须留着。11-28 停用是按当时的条款，12-02 用户据新条款恢复。**agy 通道**：只读靠会话级 deny 规则（写文件、跑命令、读网页、MCP 全拒；2026-11-28 实测要求它新建、修改、删除、`touch` 文件，全被拒，`git status` 不变），不靠 `--mode plan`（无头运行时它展开了 `/plan` 命令，实测一次挂住 6 分钟以上、一次只说一句开场就结束）。上网搜索（Google 自带的检索）关不掉，它只读不写，审查材料本来就发给了 Google。**无痕调用**（2026-11-28 用户：审查不能留在 agy 的对话列表里）：agy 没有「不保存」也没有改数据目录的开关，数据全在 `$HOME/.gemini` 下、登录在系统钥匙串里，所以脚本每次给 agy 一个临时 HOME（只把 `Library/Keychains` 指回真实位置），对话、摘要、日志都落在临时目录，跑完整个删掉。事后去真实目录删记录行不通：开着的 agy 交互窗口会把删掉的摘要整批写回去（实测）。同一个机制让每次审查都从全新的 agy 数据目录开始，本机一侧不存在跨会话记忆，也不加载用户的 agy 插件和全局规则；Google 服务端按订阅条款保存什么，本机管不到。被看门狗杀掉的那次，临时 HOME 留在派发临时目录，不进用户的 agy。

**Standard dispatch path: `<flow>/scripts/review-dispatch.sh`. Authority split:**

- **审查模型怎么定**（2026-12-05 用户，取代 2026-11-27 的「没点名就停下问」；理由 §R.16）：
  - **用户开工时点名了**（重大任务由用户点名）：用点名的。点了几个就按顺序互为后备。
  - **没点名**：不停下问。执行模型查本机替补表 `$DEVFLOW_CONFIG_DIR/review-fallback.conf`（默认 `~/.config/dev-flow/review-fallback.conf`），找匹配自己（主模型）的那一行，用它的替补作本任务的审查模型；在开工回执后的第一条回复和 handoff 传输行都写明「同厂商 + 实际型号」。表里没有匹配自己的行时，才停下问用户。
  - 定下的模型记进卡 `checklist.md` 的「审查模型」一行，接力的新会话照它用。本任务的每次派发都传 `--prefer <候选>[,…]`（候选为 `omp:<provider/model>`、`agy:<model-id>` 或 `claude:<型号>`，可混写）。不同角色用不同模型，就各传各的。
  - **点名型号失效时自动降级**：替补表是用户授权的同厂商降级后备，不是隐藏的默认模型。派发脚本按表把每个 `--prefer` 候选的同厂商低一档替补追加到链尾（去重）；点名型号下线、改名或单型号限流时自动换到替补，中途不停，成功行和台账写 `降级替补=是（原=X → 实=Y）`。High-risk 的方案审或复杂架构审触发了降级，只在 handoff 风险栏标明，不停。
  - **唯一停点**：同厂商整个额度池耗尽（402、月额度用光）时，替补也会失败，链耗尽 exit 2，按下面的 Failure rule 报未完成。**不做跨厂商自动保底。**
  - `--chain` 只用于模型身份本身就是要求的场合（`panel-review.md` 的 A/B 位）：只试给的那几个，不追加替补。`--prefer` 与 `--chain` 都不给时脚本 exit 64、不派发。
- `review-dispatch.sh` owns **execution and failure semantics**: watchdog timeout, two attempts per candidate on quota errors, one probe after a silent failure, immediate advance otherwise; echoes `通道=X 模型=Y` per attempt (copy the success line into the handoff 传输 line). Exit 2 means the review did not complete; follow the failure rule below. Exit 64 without a model means none was passed: pick one per the bullet above (named, else your same-vendor one-tier-lower model from the fallback table) and dispatch again; exit 64 on a named candidate means it is malformed (the message says the expected form): rewrite it, do not pick another model; exit 64 saying the round cap is reached means stop and ask the user (「轮次上限」 below). Exit 65 means the profile's `DEVFLOW_PRE_REVIEW_CHECK` failed before any reviewer ran (code review roles only; it exists because 15 rounds of diff review once missed a test-collection break): fix what it printed, rerun verification, then dispatch again — it is a build break, not a review failure.
- 本节只定**契约**：谁审、申报什么、prompt 载体、各传输的命令形式（供 wrapper 坏了时参考）。**其它情况禁止手拼派发命令**（理由 §R.5）。

**Prompt vehicle:** the wrapper's `--prompt-file` is transport, not a reference for the reviewer to resolve — its content is inline delivery. Build it per the Dispatch-prompt hard format below; keep it in the tool's session scratchpad; the wrapper copies it to its own transport directory and prints that path. Usage:

```bash
<flow>/scripts/review-dispatch.sh \
  --role <role> --worktree <target-worktree-root> \
  --task-key <task-key> --prompt-file <prompt file> --prefer <候选>[,…]
```

各传输的命令形式（脚本组装，仅供脚本坏了时对照，不手拼）：

- `omp:`：`omp -p --no-session --no-extensions --config adapters/omp/review-overlay.yml --cwd <worktree> --model <provider/model> --thinking high --tools read,grep,glob @<dispatch.md>`
- `agy:`：在 `<worktree>` 里跑 `agy --model <model-id> --settings '{"permissions":{"deny":["write_file(/)","command(*)","read_url(*)","execute_url(*)","mcp(*)"]}}' --disable-slash-commands --output-format json --print-timeout 1200s -p=@<dispatch.md>`，`HOME` 设为一次性的临时目录（见上），输出交给 `scripts/agy-result.py` 取出正文。不加 `--effort`（与带档位的型号冲突，agy 直接报错），不加 `--mode plan`（见上）。
- `claude:`：在 `<worktree>` 里跑 `claude -p --model <型号> --effort high --safe-mode --tools Read,Grep,Glob --strict-mcp-config --no-session-persistence`，提示从标准输入进。

每次派发自动复制到独占子目录并回显实际材料路径；脚本结束时自己删掉这个子目录，调用方不用清理（2026-11-08）。

审查进程的形态（只读工具、关记忆的叠加配置）由脚本固定；并行卡审仍分别派发，职责正文共用 `<flow>/core/roles/<role>.md`。各工具自己的原生子代理不承担审查，也不作为自动 fallback。

- **Failure rule（唯一权威）。** 候选链（含替补表追加的同厂商替补）耗尽或返回不完整时，报告审查未完成及错误，不在链外另找审查者（不跨厂商保底），不以自审替代。按任务已有规则处理阻塞或明确允许的跳过；只有用户明确指定替代模型才覆盖。wrapper 故障时最多执行一次 60 秒的最小探活来定位链路；**禁止手拼无看门狗的完整审查命令**，应修复 wrapper 或报告该审查未完成。
- **No dual review at a single stage**（理由 §R.10）: 同一 pass 只派一个审查者。`panel-review.md` 的盲审面板是唯一的双审形式，它有 adjudicator；这个循环没有。

**Dispatch-prompt hard format**（理由 §R.11）:

- **The prompt opens with the output contract**: "全程不要输出任何中间文本消息；读完所需材料后，用一条最终消息完整输出全部必需小节；只输出骨架或空小节 = 未完成，整轮作废。" Cap the answer and specify the role's required sections.
- **Name the role immediately after the output contract**, e.g. 「角色：code-reviewer。角色说明全文附在本提示末尾。」 `review-dispatch.sh` appends `<flow>/core/roles/<role>.md` in full to every dispatch whose role has that file (2026-11-08: a prompt that only gave the path, hedged 「如存在」, came back unread). Do not tell the reviewer to go read the brief and never write 「如存在」. The project review reads whatever rule files the project configuration names; dispatch it under a role with no file in `core/roles/` (e.g. `team-reviewer`) so this flow's brief is not appended.
- **Always pass a pre-generated diff/artifact — never a scope for the reviewer to rediscover.** No reviewer runs git itself. *Pre-generated* is the requirement; **the channel is not.** Code diffs and card bundles go **inline by default** and move to a file only when inlining is impractical (step 7 and `requirement-intake.md` own that threshold). A reviewer must never treat an inline artifact as incomplete input（理由 §R.12）.
- **Declare both baselines**（旧流程 2026-09-10「reviewer 读哪个基准没规定」）. The bullet above governs the **diff scope**. It never covered the other read a reviewer actually makes — **verifying the artifact's `file:line` claims against the repo** — which card review does dozens of times per round and which is impractical to pre-generate. State both baselines in every prompt:
  - **被审工件**（需求卡 / 方案卡 / diff 文件）→ 工作区绝对路径。需求卡**不在项目的 git 里**（在 `<cards>/` 下），只能从文件系统读。
  - **代码现状锚点** → **上游基准**（项目配置的 `DEVFLOW_BASE_REF`；`git show <base>:<path>`），除非被审的正是本地未提交改动。写明该 worktree 落后多少提交。
  - **Require the reviewer to declare what it actually read**（上游基准 / 工作区 / 两者）in its output. The reviewer process has only file-reading tools, so it cannot run git: it reads the worktree only.
  - **Caller re-verifies**: any 现状 assertion from the reviewer is confirmed with `git show <base>:` before it is adopted **or rejected**. Never dispose of a finding on a stale basis.
- **「已验证事实」节只收有输出证据的条目**（2026-09-15；理由 §R.15）：每条标证据形式（命令 / 脚本输出 / 源码行）；「某分支会 / 不会被走到」「某异常会 / 不会传播到这里」这类调用链断言**不得进该节**——要么沿调用链实测，要么明写「未验证，请判定是否成立并给出证据」。该节等于告诉 reviewer「这些别查」，写错一条就把它的眼睛蒙在最需要看的地方。
- **不替被审工件辩护**（2026-11-30 用户）：派发提示只给原始诉求原文、工件本身和可核对的出处，不写作者为什么这样做是对的，不预先反驳可能的质疑，不复述对话的来龙去脉。这些话把作者的思路一并交给审查者，它只会顺着作者的框架找小问题，查不出「问题本身被理解偏了」。工件里本来就有的论证（例如方案卡的「支持证据」「弃 B 的理由」）照原样给，它们本身就是审查对象。
- **轮次上限**（2026-12-01 第 1 期复盘）：同一任务、同一审查角色成功派发满 6 次后，`review-dispatch.sh` 不再派发（exit 64）。停下给用户一张表：每轮新增、与前轮重复、被驳回的意见各几条，还没收敛的是哪类问题；用户选继续、收窄范围或记为残留风险。用户同意继续时带 `--continue-after-rounds "<用户原话>"`。起因：一个任务审了 15 轮仍漏掉收集错误，另两个任务各派发 17～20 次。
- **同一工件连派第二轮时，提示里列出上一轮结论并要求「重验而非复用」**（同上）：两轮通常是同一个点名模型，盲点会原样复制。
- **State explicit budgets**: read the provided diff/artifact once, keep extra context reads to a handful, and cap answer length (e.g. ≤ 60 lines) for large diffs.
- **Diffs over ~1k lines**（理由 §R.13）: exclude test files from the diff body, and attach `git diff --stat` for the excluded paths — not a bare path list (only per-file +/- counts make a deleted or shrunken test visible, and the review still owes a verdict on test coverage). State that the reviewer may read the excluded test files at their current state.

Never ask a reviewer to infer the target worktree, reconstruct raw feedback from chat history, or locate an artifact by ID/year glob. A return is `normal` only when all required sections (plus the terminal summary for verdict roles) are present. A truncated or missing section is `partial`; no usable return is `none`. On `partial/none`, repeat the same dispatch once with the missing sections named. If still incomplete, apply the Failure rule; do not substitute another reviewer. A required Standard/High-risk review that is still incomplete blocks progression and is reported explicitly. Verdict roles return `通过/有条件通过/阻塞`. `card-gapfinder` returns findings only; after merging them, the caller records its disposition.

## Review prompt template

派发代码审查时按 `templates/review-prompt.md` 逐占位符填好（含三档 Review Depth 的定义、Diff handling rules、「判据本身也在审查范围内」、严重度与 verdict 规则）——它是给 reviewer 的自包含件。卡审与方案审用 `roles/` 下各自的 canonical brief。
