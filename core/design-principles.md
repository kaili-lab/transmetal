# Dev flow 设计原则

本文件是 flow 仓库门禁、脚本、agent 编排的**设计意图**。改动 §9 列出的任何一项前先读本文件（清单只在 §9 维护一份）。

写这份文件是因为 2026-07-22 那轮加固里，某模型为一个从未发生过的事故写了 515 行解析器和 32 项对抗性回归——它诊断的问题大部分是真的，但执法强度错配。以下原则的目的是让下一轮改动少走这条路。

---

## 1. 分层与定位

三条独立防线，不要混用：

| 防线 | 管什么 | 由谁执行 |
| --- | --- | --- |
| **危险操作防护** | sudo、rm -rf、curl、装软件、修改系统设置 | 各 Agent 工具自己的权限规则（Claude 的 deny/ask 列表、omp 的 `bash.patterns`），由接入层配置 |
| **流程不变量** | 出货前必须审查通过；diff 改了必须重审才能 push/PR | ship-gate + review-ack |
| **代码质量** | 正确性、边界、集成、架构 | 审查角色（项目审查，或项目未声明时的 `code-reviewer`，只跑一个） |

**ship-gate 只管第二层**。它不是安全沙箱，不该防"AI 蓄意用嵌套 shell 绕开"这种对抗性场景——那种场景由第一层拦（危险动作本身早在 deny 列表），能力上也堵不住（`make ship` / `git rebase --exec` / 临时 npm script 都是现成的洞）。

## 2. 威胁模型

- **AI 是助手，不是对手。** 无意的违规都是用平铺直叙的命令写的，简单匹配就能接住；真有对抗意图的话，随便找一个未被匹配的路径就能绕，复杂规则也堵不住。
- **主要风险来自 AI"顺手做了不该做的事"**（提前 commit、忘了重审就 push），不是"AI 精心策划绕过审批"。前者概率高、代价小，后者概率极低。
- **对抗性防御的代价落在每天的真实命令上**。加一条对抗性规则前，先算这笔账：它防的事故量 × 后果，vs 它每天误伤的命令数 × 摩擦成本。

## 3. 加规则前的自检清单

新增或加固任何 hook / 门禁 / 校验前，回答：

1. **这个问题真发生过吗？** 翻 `<cards>/metrics/flow-defects.md` 找证据。零事故就先记录、不加机制。
2. **不加会怎样？** 后果可逆吗？外向吗？本地能撤销的事故不值得预防成本。
3. **加了每天要付什么？** 会误伤哪些真实命令？维护多少行代码？fail 姿态怎样？出故障时整个工作流会不会停摆？
4. **能只在最外沿的一层加吗？** 不可逆或外向动作（push/PR/merge）加门禁，可逆本地动作（commit/edit/read）放开。分级按不可逆性和外向性，不按动词类别或行数。

事故驱动加固，不是想象驱动加固。找不出真实事故就不加。

## 4. Fail 姿态

- **fail-open 是默认**：门禁自身故障时，非破坏性动作放行 + 留一行审计日志（`$DEVFLOW_STATE_DIR/ship-gate-audit.log`）。一个能把全部 worktree 一起锁死的单点故障，代价高于它防的问题。
- **fail-closed 只用在"这条命令一定是外向且不可逆"的时候**，例如 PR merge：接入层检查 merge 时自己出错就拦下（`adapter-contract.md` §2）。merge 本身不由门禁拒绝，由客户端逐次请人确认（`workflow-rationale.md` §9.3）。
- 事后复盘时：如果审计日志里"绕过形态"次数持续为零，证明简单规则够用；真出现了再收紧，有数据撑腰。
- **推论**：加校验时，先写放行分支和 fail-open 退路，再写 deny 分支。反过来（像那轮加固那样一切未知都 deny）会让门禁本身成为故障源。

## 5. 工具之间的对称

- **声明「某工具没有 X」前，查官方文档和本机版本，并实测**——转述过时结论会让整套对称性溃烂（旧流程 2026-07-22 的报告断言某工具没有 PreToolUse hook，实际早已有）。
- 一个接入层加机制时，先想清楚另一个接入层能否做等价的事。做不到就写进该接入层的能力清单（`adapters/<工具>/capabilities.md`）：缺什么、影响什么、谁来补；不要装作两端一致。`workflow.md`「工具能力不够时」规定了缺流程保证时的处理。
- **「同一语义」不等于交互一样**：一端是硬拒（deny + 报错），另一端可能是弹窗要用户审批——语义等价（都是「push / PR 前必须经过检查」），交互路径不同。改门禁时要意识到：如果一端从「必须停」变成「自动过」，另一端也要同步。
- **硬门禁不经过格式转换层**（`adapter-contract.md` §3）：判断脚本用「退出码 2 + stderr」表达拒绝，各工具都认。接入层只把工具的调用信息转成脚本输入，不翻译拒绝结果；否则转换层一出错，所有工具的门禁一起失效。

## 6. 简单规则 + 事后审计 > 复杂规则 + 事前拦截

- 规则的清晰度和维护成本 vs 它防的具体事故量，要成比例。
- 一段几十行的正则匹配 + 审计日志，和几百行 shell-quoting-aware 解析器，防的是同一批"AI 无意提前提交/push"，事后维护成本差一个数量级。
- 复杂规则的隐藏成本：每次改这个仓库都会有人绕开或误改，规则漂移比事故本身更常发生。
- 具体到 ship-gate：不要写"能识别 `env -S` / `GIT_EXEC_PATH` / GraphQL mutation 变体"这类对抗性解析。要写的是"我认得这三种平铺直叙的 push/PR 写法，认不出的按 fail-open 处理"。

## 7. 现行门禁范围（对照此文件维护）

Enforcement 一列区分两种级别:**hook**（`ship-gate.sh` 拦下,exit 2,AI 看到报错立即停）· **prose**（只在 `workflow.md` / `ship.md` 里写"按第 8、9 步判断授权和停点",不由脚本强制,AI 不听话也不会被拦）。

| 命令 | 是否拦 | Enforcement | 依据 |
| --- | --- | --- | --- |
| `git commit` / `git add` / `git rebase` / `git amend` | 不拦 | prose | 本地可逆；fingerprint 是 commit 无关的，**已审路径上**的漏审改动会在 push/PR 时刻被 review-ack 挡住（scoped 时不覆盖已审路径之外被一并提交的内容，见第 8 节）。AI 提前 commit 无实质外向后果 |
| `git push`（含 `/usr/bin/git push` 这类绝对路径写法） | 拦 | hook | 外向；HEAD 触及项目声明的 UI 路径（`DEVFLOW_UI_PATHS`）时还要 visible-ack 记录与 HEAD 的 UI 内容一致（2026-11-26，`verification.md`「两种比较」；起因是三起事故，理由 `workflow-rationale.md` §V），visible-ack 无法计算时放行；记录结果可以是 `diff-audited`（2026-12-05，Light UI 轻量通道：记录时核对 Light 原文文件、审查指纹和审查看过的新增可见项清单，`verification.md`「两种比较」；门禁对它和其它结果一视同仁，只核对 UI 内容指纹）；HEAD 改了项目声明的技术栈源码（`DEVFLOW_SUITES`）时还要 suite-ack 全量通过记录与 HEAD 的源码一致（2026-12-03，`verification.md`「全量回归」；起因是一次漏跑全量的事故，理由 `workflow-rationale.md` §T），无法计算时放行；要求**当前分支**的 review-ack 指纹匹配、已审路径上没有未提交的内容（指纹算的是工作区，push 送出去的是提交；2026-11-10 实测：审后的修复留在工作区没提交，门禁放行了修复前的提交），且该工作区没有 `ship.sh block` 写下的封锁标记。目标工作区按 `git -C` → 工具调用的 `cwd` 参数 → 会话目录的顺序确定，目标不是会话所在工作区时拒绝。（旧流程的令牌层 2026-09-18 已摘除，理由 §9.2。） |
| `gh pr create/edit` 或 `gh api POST/PATCH /pulls` | 拦 | hook | 外向；且 raw `gh` 被拒，必须走 `pr-with-cleanup.sh --worktree`（后者做 repo/head/PR-number 固定，并复查 review-ack、visible-ack 与 suite-ack；HEAD 与上次推送的 `origin/<分支>` 不一致时拒绝） |
| `gh pr merge` / `gh api /pulls/<n>/merge` / GraphQL `mergePullRequest` | 门禁放行，**客户端逐次请人确认** | Claude 权限规则 `ask`（`gh pr merge *`、`gh api *`）；omp `bash.patterns` 的 `prompt`；omp eval 里按文本拦（eval 不弹窗） | 不可逆 + 外向 |
| 代码托管 MCP 工具的 PR 写、往分支写文件（`create_pull_request`、`push_files` 等）和 merge（MCP 合并没有逐次确认，合并只走 shell） | 拦 | hook（`mcp-gate.sh`，按工具名匹配；Claude 接入层挂载） | 不经过 shell，ship-gate 看不到；与 omp 侧整个拦掉 `github` 工具对称 |
| 其它（read、edit、cd、test、build、`gh pr view/list/checks/comment`、`gh-get.sh`） | 全放行 | — | 与 ship 无关。裸 `gh api` 只要路径含 `/pulls` 就按 PR 写入拒（`gh api` 带 `-f` 字段时默认就是 POST，按方法区分靠不住）；读 PR 用 `gh pr view` 或 `gh-get.sh`（强制 GET） |

**关于 prose-only 的 commit**：signals 表里「继续提交 = commit」是文字约束；AI 提前 commit 不构成事故，审查在 commit 之前已经做过，误 commit 用 `git reset --soft` 回退即可。

改这份清单前，回到第 3 节走一遍自检。

## 8. 已知不覆盖形态（有意不加代码识别）

以下形态理论上能绕开 push/PR 门禁,但真实 AI 命令流里几乎不出现;加代码识别的成本 > 事故风险。审计日志（`$DEVFLOW_STATE_DIR/ship-gate-audit.log`，默认 `~/.local/state/dev-flow/`）会记下能命中松边界的可疑形态,如果它们真开始出现,再评估是否收紧。

- **`cd ../别的工作区 && git push`（cd 跨工作区）**：门禁只静态解析 `git -C` 和工具调用自带的 `cwd` 参数，不解析命令里的 `cd`。会按当前会话的指纹放行邻居工作区的 push。靠「一个任务一个分支、一个工作区一个会话」的纪律兜住。
- **shell 包装的 ship 词(`bash -c 'git push'`、`sh -c "gh pr create ..."`)**:主匹配用 shell 分隔符做左边界,单引号/双引号内的 ship 词不匹配。落到 audit 分支(用 `\b` 边界)记日志然后放行。AI 直接 `git push` 是常态,包装写法极少。
- **`git -C` 后面跟带引号的路径或命令替换（`git -C "/a b" push`、`git -C $(pwd) push`）**：目标目录按不含空白和分隔符的一段提取，提取失败时 fail-open 放行。
- **dashed 可执行文件(`/path/git-push`、`/path/git-commit`)**:主匹配要求 git 和子命令之间有空格。AI 不这么调 git。
- **`review-ack.sh` 或 `review-fingerprint.py` 内部错误**:fail-open,只有 status=1(明确 mismatch)才 deny。目的是不让 ack 工具自身故障锁死 push。
- **接入层盖不住的调用入口**：门禁只在工具把命令交给接入层时运行。工具若有别的执行入口（例如 omp 的 `eval` 工具里直接调 git、`github` 工具直接写 PR），那条入口不经过门禁。各接入层的 `capabilities.md` 列出已知盖不住的入口；按 `workflow.md`「工具能力不够时」由用户补。
- **门禁核对的是当前分支的指纹，不是被推分支的**：`git push origin 别的分支` 时，门禁仍按当前分支的指纹判断。平铺直叙的推送永远是推当前分支；要按被推送的提交核对，得加 pre-push 层，目前没做。
- **scoped review-ack 不校验「出货集 ⊆ 已审集」**(2026-08-11 落地 `record --paths` 时有意留下的一半):`--paths` 让指纹只覆盖 reviewer 实际看过的路径,治的是**误伤**——长期 worktree 按设计带着无关未提交改动(步骤 3),不 scope 时它们一变就使 ack 失效、逼着在没动过的任务 diff 上重跑代码审查(旧流程的长期工作区里常驻一个与任务无关的未提交文件,就是常态实例)。**反方向没做**:把无关文件一并 commit 再 push,指纹照样匹配,这批没人审过的内容就出了机器。要堵它得在 push 时算 `merge-base..HEAD` 的路径集、要求它是已 ack 集的子集。按第 3 节自检:`flow-defects.md` 里该形态**零事故**,且触发它要先违反另外两条规则(步骤 3 不提交无关改动 + `ship.md` diff 卫生),因此先记录、不加。**另一个已知洞**:`--paths` 少写路径(把本该审的排除掉)机器判不出来,只能靠 prose 约束,加上事后翻 `$GIT_DIR/dev-flow/review-ack/<分支>.paths` 复核——清单落盘正是为此。
- **指纹证明「送审之后没改过」，不证明「审好了」**（2026-11-10；2026-12-12 收紧）：`review-dispatch.sh` 派发代码审查时给每个改动文件存哈希，审查成功后落到 `$GIT_DIR/dev-flow/review-ack/<分支>.reviewed`；`review-ack.sh record` 逐个文件核对，改过就拒绝并列出文件，当前分支没有快照、而最近一次审的是别的分支时也拒绝。只有 `code-reviewer` 和项目声明的项目审查角色算代码审查。出口两个：注释级 delta 写 `--unreviewed-delta "<理由>"`（理由和文件名留在指纹文件里）；用户同意不审时 `DEVFLOW_ACK_ALLOW_UNREVIEWED=1`（整段核对跳过，指纹文件里写明）。台账缺失、快照取不到或读不了时只警告（第 4 节）。**仍不覆盖**：派发提示里的 diff 和快照是否一致（提示由执行模型组装，delta 复审本来就只给 delta）；审查结论是什么、意见有没有处理；`--unreviewed-delta` 的理由是否属实。按第 3 节自检，「审后、记录前又改」零事故，原定先不加；用户 2026-12-12 在对外文档冷读后决定补上（理由 `workflow-rationale.md` §7.15）。
- **MCP 门禁只认常见的工具名**：`mcp-gate.sh` 按 `create_pull_request`、`merge_pull_request`、`push_files` 这类平铺直叙的名字匹配，换了命名的服务器认不出。
- **visible-ack 只查本地 HEAD**（2026-11-26）：不向托管平台查远端提交。另一个工作区往同一分支推了新提交、本地跟踪分支过期时，按本地 HEAD 判断；`edit` 改 PR 的 base 时不重算合并基点；UI 路径下的子模块按删除处理。三者都要先违反「一个任务一个分支一个工作区」或项目里根本不存在（触发这次改动的项目，UI 路径下没有子模块），按第 3 节零事故先不加。当时一度做成经 gh 查远端 SHA、查不到就拒，收回的理由见 `workflow-rationale.md` §V.5。
- **审计日志无 rotation**:攒到明显变大再手动归档或加 rotate,现在不动。
- **commit message 里出现 ship 词字面文本会被误拦**:hook 检查整条 Bash 命令行,不理解 `git commit -m "只拦 gh pr merge / git push"` 里 ship 词只是 `-m` 参数文本。任何 Layer 1 merge 词命中就 fail-closed(merge 无 fail-open 出路)。**workaround**:改动 hook / ship-gate 相关的 commit,message 里如需引用命令,一律用 `git commit -F <file>` 从文件读入。这类 commit 少,不加代码识别。此文件本身的 commit 就撞过一次(2026-07-23)。

## 9. 触发条件（改这些文件之前必读本文档）

- `scripts/hooks/*`（ship-gate、每轮注入等 hook）
- `scripts/review-ack.sh`、`scripts/review-fingerprint.py`
- `scripts/pr-with-cleanup.sh`、`scripts/ship.sh`
- `workflow.md` 的「Execution loop」步骤 7–10；`review.md`；`runtime.md` 与项目配置的运行时规则；`ship.md`「Ship gate mechanics」
- 各接入层的挂载（`adapters/<工具>/`）和能力清单

在这些文件里工作前，先读本文档；如果你的改动违反上面某条原则，要么说服 用户 更新本文档，要么放弃这个改动方向。

**改完之后（2026-08-11 新增；2026-09-18 用户 收窄）**:上列文件里的**脚本**(`scripts/**`,含 `hooks/`)改完后,先跑 `tests/run.sh`(隔离 mktemp 仓库,不碰真实 worktree;**跑全套,不要只跑改动对应的那一个 `test-*.sh`**——2026-11-26 一次任务里三次把中文字符紧贴在 `$VAR` 后,中文 locale 下报 unbound variable,只跑单个测试漏掉,其中两次是全套里的 `test-refs.sh` 抓到的;变量后紧跟非 ASCII 字符一律写 `${VAR}`),再派 `code-reviewer` 审当前 diff(transport 见 `review.md` Reviewer invocation contract)——**只派一轮**,有 Critical 修掉即止,不循环、撞额度不等。**flow 文档改动（含搬迁 / 拆分）不派独立审**:用户 2026-09-18「仅仅是修改 Dev flow 文档，没有必要搞那么复杂，改好了做一下检查、commit、写 changelog 就行，review 好几轮没有意义」——检查 = 下一段的 doc-coverage + refgraph + `tests/run.sh`。

**flow 文档的搬移 / 拆分类重构**(把一份文件的内容挪进别的文件,不是措辞修订;2026-09-06 另一家族模型审后定,2026-09-18 用户 去掉第 ③ 步):前两步必做,第 ③ 步不再做。① 对旧版本跑 `scripts/checks/doc-coverage.py --old-rev <改前提交> --old <文件> --new <新文件并集>`,列出的低覆盖句逐条人工判「合理改写 / 规则弱化」——脚本只出候选不判失败;② 跑 `scripts/checks/refgraph.py --repo <任一项目工作区>`,看三处:H1 悬空 § 锚点与 I1 步骤号越界必须为 0,A 段只看本次改动**新增**的条目(不传 `--repo` 时业务基线里指向项目仓库的上千条路径全算断链,`--fail-on-dangling` 因此不能当门禁用,这是 refgraph 的既有形态);~~③ 派一轮独立审~~（2026-09-18 退役：第 7 期搬迁那轮独立审给出 4 条 Warning 全是指针残留与措辞，doc-coverage + refgraph 已覆盖同类问题的大半）。依据:2026-09-06 三次重构(80→60→53.8→54.2KB),①两次共找回 6 处被压掉的规则半句,②对应的 63 个 § 指针此前零检查、唯一孤儿是 reviewer 顺手抓的,③抓到「Reviewer 契约在 intake 步骤 5 即生效」这类静态检查抓不到的权威冲突。

依据是一次实测,不是预防性想象。2026-08-11 那轮(旧流程)改了 14 个文件(含当时的检查总入口脚本),而在那之前**本仓库自身的改动没有任何 review 机制**。四轮 review 共 14 条发现,全部有效,收敛序列 6 → 3 → 3 → 0。决定性的是发现的**类型**:第 1 轮抓的是跨文件矛盾(自查也能发现那一类),第 2、3 轮抓的全是执行细节——`git diff --name-only` 会把非 ASCII 路径八进制转义(本仓库满地中文文件名,新功能对它们直接不可用)、bash 里自定义 `INT`/`TERM` handler 返回后**会继续往下执行**、文档里的 `<task paths>` 占位符被 shell 当成重定向(读 `task`、截断 `paths`)。**其中一条是在修另一条的过程中新引进的。** 这类缺陷读代码读不出来,而它们恰好落在门禁与验证脚本上,代价是之后每一次 handoff 的判定。

按第 3 节自检:① 真发生过——就是上面那四轮;② 不加的后果——门禁脚本带着"读着对、跑起来错"的缺陷生效,且无人复核;③ 每天的成本——只在改本节文件时触发,不是每个任务都付;④ 加在最外沿——只约束这一小组文件,不扩到全仓库文档。

## 10. 主干体积预算（2026-09-18 第 7 期复盘）

`workflow.md` 是每个实现任务开工必读的主干。它只写「这一步做什么 + 细则在哪」；事故叙事在 `<flow>/core/workflow-rationale.md`，阶段细则在该阶段自己的文件（`requirement-intake.md` / `review.md` / `ship.md` / `verification.md`）和项目配置，规则的机制化落点是脚本、hook、模板、派发词。

- **加一句之前的三问**：它能不能落在阶段文件 / 模板 / 项目配置 / 脚本 / 派发词？它是「某时刻做某动作」还是「先想一想」——后者进主干也挡不住（第 7 期复盘按两周缺陷逐条对照的结论），要么换成机制、要么别加。它追溯到哪次事故？追溯不到就是噪音（Osmani：「每多一条规则，每条规则都更不被看见」）。
- **度量**：每期复盘的总账表报「每任务开工读入字节」= 开工回执 + `workflow.md` + 项目配置 `profile.md` + `requirement-intake.md` + 两份 checklist 模板 + `checklist-rules.md` 的字节和，与上期对照。基线取 2026-09-18 搬迁后的实测值；此后只许持平或下降，加一句就得在同层减一句。数字来源是 `wc -c`，不建台账。
- **为什么不设 KB 阈值**：用户 2026-09-02 的原则——阈值说不出来源就别提。这里的「基线」是实测值，方向约束（不增）比数字约束更不会被凑数绕过。
- **业界依据**：Anthropic 官方 best practices「对每一行问：删掉它 Claude 会不会出错？不会就删」「臃肿的 CLAUDE.md 会让 Claude 忽略你真正的指令」；HumanLayer 的 AGENTS.md 控制在 60 行内；arXiv 2602.14690 归纳 harness 维护四大病：过时、臃肿、自相矛盾、效果不明——前三项本仓已有工具（refgraph、doc-coverage、退役盘点），第四项由复盘拍板表的「预测指标」列承担。

## 11. 参考事件

- **2026-07-22 加固过度**（旧流程）:某模型为零事故的场景写了 515 行 parser + fail-closed + 32 项对抗性回归。诊断的问题（worktree 归属、指纹漏 untracked、staged 夹带、PR 目标可篡改）是真的，但执法强度错配。2026-07-23 回退到简化版：commit 放开、push/PR 简单匹配、fail-open 回归。教训:**诊断问题 ≠ 加复杂门禁**；同一个诊断可以用小得多的机制解决。
- **2026-07-22 之前的 fail-open 契约**（ship-gate.sh 早期）:值得保留的设计——"broken hook 永不锁死无关工作"。回归到这个契约。
