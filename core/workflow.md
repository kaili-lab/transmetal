# Dev flow 规则主干

AI 辅助开发的规则主干，适用于任何已安装 dev-flow 的项目工作区。**每个实现任务开工时通读本文件。** 路由表里的文件是各领域的规范性扩展，可以定本领域的规则，不得与本文件冲突；冲突时改它们。

## 路径记号与三层

规则里出现的三个记号，由开工回执（`flow-start.sh` 的输出）给出绝对路径：

| 记号 | 是什么 | 例子 |
|---|---|---|
| `<flow>` | 本仓库（核心 + 接入层 + 脚本） | `<flow>/scripts/stage-mark.sh` |
| `<cards>` | 本项目的卡片根目录（项目配置的 `DEVFLOW_ARTIFACT_ROOT`），同一项目所有工作区共用 | `<cards>/requirements/2026/<ID>-<slug>/` |
| `<project>` | 本项目的项目配置目录（`profile.md` 所在处） | `<project>/profile.md` |

- **核心**（本文件和 `<flow>/core/`）：与模型、Agent 工具、项目都无关的规则。
- **项目配置**（`<project>/profile.md`）：本项目的 High-risk 触发词、验证命令、数据边界、业务基线、造数方式、运行时资源、项目审查。本文件说「按项目配置」的地方，都去那里读。**开工时和本文件一起读。**
- **接入层**（`<flow>/adapters/<工具>/`）：本工具怎么挂门禁、怎么注入、怎么派审查，以及**本工具不支持哪些保证**。开工回执里列着。

规则后面的 `（理由 §x.y）` 指向 `<flow>/core/workflow-rationale.md`（每条规则由哪次事故、哪天拍板而来）。只在争议、改规则或复盘时读。

**主干只写「做什么 + 指针」**：细则落各阶段文件、模板、脚本或项目配置。要加一句，先问它能不能落在别处（`core/design-principles.md`）。

## Task tiers

按风险定档：风险 = 不可逆程度 × 影响面，不看改动行数。实现或审查中出现更高风险的证据时立刻升档，并报告升档。

- **Light** — 改动局部，不碰敏感流程、不跨模块契约、不加新依赖、验收无歧义。例：文案和样式微调、复现清楚的孤立 bug。**只改样式（间距、颜色、布局、文案）、不改行为、数据、判定条件或接口的，一律 Light**，不论跨几个文件或几个界面，也不论界面属于哪个领域（理由 §T.7）。
- **Standard** — 一个领域内的多文件改动（纯样式除外，见 Light）、新的 UI 交互、非敏感的 API 或行为变化。
- **High-risk** — 碰到项目配置列出的 **High-risk 触发词**（没有配置时默认：鉴权、支付、通知、状态流转、数据迁移或删除、部署、跨栈契约、引入生产依赖）。

**定档三条（理由 §T.1–§T.4）：**
- **Light 反例句**：改动只落在文档、开发辅助脚本、本地工具、测试夹具，且产物不进生产运行路径、不进部署与 CI 配置 → Light。部署目录、CI 配置、数据迁移脚本**不适用**此句，仍按 High-risk。「存在一个需要判断的点」不构成升档理由——判断点直接问或自行定，档位只看风险面。
- **先核触发词再写档位**：定档前把 High-risk 触发词逐个对本次要改的文件核一遍；核不掉的写成**独立裁决项**问用户，不要把档位当已知量塞进别的选项描述。核的是**这次改动会改变什么**，不是界面或文件属于哪个领域：只改间距、颜色、布局、文案，不改该流程的行为、数据、判定条件或接口，就不算碰到触发词（理由 §T.7）。实现中发现样式和这些逻辑分不开时，按开头那句立刻升档。
- **开工首条消息显式报档位与理由**，一行，例：「档位：Standard，理由：跨两个模块、非敏感流程」。

| 阶段 | Light | Standard | High-risk |
| --- | --- | --- | --- |
| 需求卡 | 在对话里写：目标 + 验收标准 + 验证点，写代码之前；然后跑 `<flow>/scripts/active-card.sh light`，把固定的 Light 清单挂上每轮注入——Light 没有卡目录，这是它唯一的每轮载体 | 按 `core/requirement-intake.md` 建文件卡 | 文件卡；敏感流程点名写出 |
| 卡审 | 跳过，由实现审查覆盖 | 跳过（理由 §T.6） | `card-reviewer` + `card-gapfinder` 并行（intake 第 5 步），并标出敏感流程风险 |
| 计划 | 简短工作清单，直接执行 | 动手前给 `[PLAN]`（文件、受影响行为、验证），写完直接做 | 同左；需求原文没有明确要求的敏感行为不进 `[PLAN]`，按 intake 第 6 步定档（「要裁决」进决策文件） |
| 设计稿（`core/design-mock.md`） | 跳过 | 有审批闸门时需要（判据见该文件）；否则只在用户点名时做 | 同左 |
| 方案卡 | 写在 `[PLAN]` 里（根因 + 一句话方案） | 文件方案卡（第 4 步；各档内容要求在 `core/templates/solution.md`） | 同左，填模板里的 High-risk 附加项 |
| 方案审 | 跳过，由代码审查覆盖 | 跳过（理由 §T.6） | 方案卡写完立刻派 `solution-reviewer`（第 4 步），复核敏感流程的归属 |
| 失败 oracle | bug：先复现红；功能：测试可随实现一起落 | bug：先红；功能：关键验收标准先写失败测试 | Standard + 敏感面的专项测试 |
| 验证 | 最窄的相关检查 | 按改动面，见 `core/verification.md` 和项目配置 | 全部相关套件 + 跨栈检查 |
| 审查深度 | Correctness | Correctness + Integration | Correctness + Integration + Architecture |
| 交接报告 | 短格式（改动 · Oracle · 验证 · 审查 · 质量） | 完整模板 | 完整模板 |

深度定义只写一处：`core/templates/review-prompt.md`（它必须对审查者自包含）。

## 主模型

主模型由用户在启动会话时选，流程不规定型号、不按阶段要求换模型，也不在开工时对照检查（2026-11-03 用户拍板；此前的「判断段最强档、执行段降一档」表执行率低，换模型的提醒和裁决本身成了开销）。

- handoff 和度量里记实际用的模型（拿不到可靠值就写 null），复盘时据此看模型和结果的关系。
- 实现或验证中出现根因被反复推翻、审查连续两轮阻塞、High-risk 面意外浮现、跨模块契约超出方案卡预期时，在下一次回复里告诉用户，由他决定要不要换模型；不停下等待。
- 审查角色不用主模型。用户点名了就用点名的；没点名就按本机替补表选主模型同厂商低一档的模型，在 handoff 里申报，不停下问（2026-12-05 用户；`core/review.md`）。
- 接力停点（第 4 步末，用户开工时要求才停）换的是会话，不是模型：新会话用什么模型仍由用户选。

## 工具能力不够时

各工具能做到的保证不一样，开工回执列出了本工具**不支持**的项。遇到其中属于流程保证的（出货前核对审查指纹、merge 需人确认、危险命令拦截、每轮看到 checklist、会话开始自检、个人规则已加载、独立审查）：

- 不降级继续，也不假装做到了。
- 在该做的时点停下，告诉用户本工具缺这一项、需要他人工补哪一步（例如「本工具不会在 push 前自动核对指纹，请你确认指纹后再让我 push」）。
- handoff 的「工具与流程」一行写明缺了哪项、谁补的（Light 短格式没有这一行，照旧写在「质量」一行）。

只影响体验的项（如计时）缺了就记一条，不停。

## 停点

（2026-11-06 用户拍板）只在下列情况停下等用户，其余一律写出来就继续：

- **回源后仍要用户裁决的问题**：写决策文件，暂停（`core/requirement-intake.md` 第 6 步）。
- **接力停点**（第 4 步末，Standard / High-risk）：默认不停；用户开工时要求停在红 oracle 才停，请他开新会话接着做，做法见该步。
- **handoff 停点**（第 8 步）：默认不停，条件见该步。
- **具体阻塞**：本工具缺流程保证（上节）、数据边界分不清、复现不了、审查循环出口的未决项和盲审面板对账。

「要做什么 / 影响面 / 改动点 / 怎么验」这类陈述——开工简报、`[PLAN]`、方案卡——发出后直接往下做，不以「请确认」收尾，不等「批准」，任何档位都一样。任务来源工具或技能自带的「出简报后等确认」同样不是停点（项目配置点名具体是哪个）。理由：陈述里没有要用户做的决定，用户也无从独立核对影响面，等来的批准只是盖章。敏感面的把关不靠这一步：需求原文明确要求的敏感行为直接做，以「请知悉」告知；原文没有要求的，按 `core/requirement-intake.md` 第 6 步定档，只有「要裁决」档进决策文件。

## Execution loop

**阶段打点（理由 §E.1–§E.3）：** 进入每个阶段时，单独一条 shell 调用跑 `<flow>/scripts/stage-mark.sh <stage>`——阶段：`intake`（定形/卡）`solution`（方案卡 + 审）`build`（oracle → implement → verify，连续动作合成一桶）`review`（审查循环）`ship`（commit → PR → 收尾）。重新进入同一阶段再打一次。打点后看一眼输出里的 `[stage-mark] <stage>` 回执行；脚本同时把这一行记进工作区的状态目录，复盘按它切阶段，与工具无关。

1. **Classify.** 讨论或设计探讨 → 停在讨论模式：不改文件、不建分支、不跑大范围检查。审查请求 → 先给发现和文件/行号。实现 → 第 2–10 步。

2. **Shape verifiable scope.** 按档位矩阵产出需求卡（卡的形状：`core/requirement-template.md`；intake 流程：`core/requirement-intake.md`）。范围写清目标、受影响的用户和行为、非目标、可观察的验收标准。搜索 / 筛选类行为，编码前钉死匹配语义（清单在 `core/requirement-template.md`）。截图类或用户报告的 UI bug，可见的 UI 路径本身就是一条验收标准——接口、单测、lint 证据只能支持它，不能替代它。验收需要特定数据状态时，按项目配置的造数方式（seed）准备，不依赖共享库里碰巧存在的记录（`core/verification.md`「造数」）。缺的信息先回源（`core/requirement-intake.md` 第 6 步），回源后按该步定档，只有「要裁决」档写进决策文件一次问完；代码能回答的不问。问用户「现有某条路径的行为该不该改」时，先在问题里列出那条路径的实际分支（理由 §2.1）。**每一批要用户裁决的问题，按 `core/requirement-intake.md` 第 6 步的逐项格式写——Light 的对话内提问也一样**；字段以该文件为唯一权威（理由 §2.2）。

   - **先读业务基线，再对代码核实**（理由 §2.3）。项目配置列出了业务基线时，任务碰到对应领域就**先**读基线，再去搜索重建事实；项目配置规定了基线的读取方式（例如只按任务读概念和决定）时照它读。但**每一条要写进卡的基线事实，都要用符号检索在代码里复核**。基线覆盖不到或说错的地方，按项目配置的方式处理。
   - **负向断言要有完整检索证据**（理由 §2.4）。「代码里没有 X」「X 只有一处调用」「X 做不到」，没有检索命令和**未截断**的输出，不得进卡、`[PLAN]` 或结论。**零命中先过阳性对照**（理由 §2.9）：同一 pattern 换一个已知存在的目标能命中，才准把零命中写成「没有」；写自己的结论和否决别人的结论同样适用。卡和方案卡定稿前用 `<flow>/scripts/checks/symbol-anchors.py <file> --repo <worktree>` 核全部符号锚点（自带阳性对照）。
   - **四类「写之前必须实测」的断言**（理由 §2.5），同样适用于卡、`[PLAN]`、方案卡和代码注释：负向断言（上条）；**第三方库行为**——先跑一行看结果再写；**「响应含 / 不含 X」**——一路跟到**组装响应的那个函数**，停在查询条件上不许写「已核实」；**问用户「要不要防 X」之前先证 X 可达**——在当前 UI 或调用路径里真造出 X，造不出就不问。
   - **先对齐代码树再读**（理由 §2.6）。读现有代码确认「现状行为」之前，`git fetch` 上游基准分支（项目配置的 `DEVFLOW_BASE_REF`，默认 `origin/HEAD`），再 `git log --oneline HEAD..<base> -- <目标路径>`；非空说明读的是旧代码——改用 `git show <base>:<path>` 读，或先对齐。每条写进卡的「现状行为」都带读取时的基准 SHA；fetch 失败或基准解析不了时，标「未对基准核实」。**不要用日期直觉代替这条命令。**
   - **先复现再定形**（理由 §2.7）——仅限截图类或用户报告的 UI bug。复现之前先打 `intake` 点（PR 后清理按它判断哪些浏览器截图属于本任务）。在报告来源的环境里走一遍报告的路径，拿到 `before` 证据，**然后**才写卡、派卡审或问用户。复现不了，或看到的行为和报告不同，停下来说明，不进 intake。

3. **Branch.** 改代码的任务在从最新上游基准切出的任务分支上做（流程，含 lockfile 漂移检查：`core/ship.md`）。**归属自检先于一切改动**（理由 §3.1）：动代码前跑 `git log --oneline <base>..HEAD`——非空且那些提交不属于本任务，说明落在别人任务的分支上，先从基准开新分支。长期工作区会带着无关的未提交改动——不碍事就别碰，永远不要提交它们。**卡片类任务（Standard / High-risk）的硬闸**（理由 §3.2）：卡还是 `status: 待确认`，或「Open Questions」还有未决项时，拒绝建分支、拒绝开始 `[PLAN]`，停下问用户。**一个任务一个分支**：审查指纹、活动卡都按分支存，插队的 hotfix 开自己的分支，不和进行中的任务共用。**分支就位、动代码前**（不分档位）运行 `<flow>/scripts/visible-ack.sh --worktree <目标> start` 记开工提交：之后命中 `core/verification.md`「两种比较」时，改前取证要靠它才登记得上；项目没声明 UI 路径时它也无害。

4. **Plan → solution card → solution review → failing oracle.** 都按档位矩阵把关；Light 把卡和卡审收进对话内的 `[PLAN]` 推理。
   - **Plan** 在第一次改文件（含测试）前落在对话里，写完直接动手，不等批准（见「停点」）。Light 若要新增业务概念或设计抽象，`[PLAN]` 用一句话说明现有概念为何表达不了、这个抽象如何降低复杂度。Standard / High-risk 由方案卡的「概念 / 抽象检查」承载。
   - **设计稿**（`core/design-mock.md`；理由 §4.1）：凡需要用户审批或裁决的任务（`core/panel-review.md` 拆分方案、问题涉及界面形态的决策文件，或用户任何档位点名）都欠一份，随该审批件或决策文件一起交。触发看「有没有审批闸门」，不看档位。
   - **方案卡**（Standard / High-risk；理由 §4.2）：oracle 之前，从 `core/templates/solution.md` 建 `<cards>/solutions/<year>/<ID>-<slug>/solution.md`——模板管各档的内容要求。方案卡回答「为什么是这个根因、为什么这么修」。
   - **方案审**（High-risk）：卡写完立刻派 `solution-reviewer`，给目标工作区根目录 + 方案卡精确路径 + 需求卡精确路径。修有效的阻塞项，卡有实质改动就重派，把结论和已处理 / 跳过（+原因）写进卡的 `solution_review:` frontmatter。**范围守卫**：会把方案推到需求卡范围之外的意见记为 `越界`，永不阻塞——这个审查者只防实现走偏或过度，不扩需求。**循环出口**：改了**两**轮还是 `阻塞`，停止派发，把未决意见按 `core/requirement-intake.md` 第 6 步的逐项格式交用户裁决；停下不等于通过，卡在他裁决前保持 `阻塞`（理由 §4.3）。
   - **失败 oracle**，按档位矩阵（理由 §4.4）。后端：一个因为正确原因失败的测试——逐行对照失败输出和预期的错误值（红的断言也可能是错的红：辅助函数坏了、夹具不对）；转绿后，故意把实现弄坏一次，确认同一个测试重新变红。oracle 钉的是**行为，不是实现**（理由 §4.5）：断言只读调用方能观察到的结果（响应、落库的行、发出的通知或事件、可见的 UI 状态），绝不读调用次数、调用参数或走了哪个内部分支——方案卡的「Oracle 定位」自检就是回答这个的。Standard / High-risk 的行为改动要覆盖卡的失败场景下限（枚举规则在 `core/requirement-template.md`「Test Scenarios」）。UI bug：走项目配置里的 UI 红→绿闸门。保留红证据——交接模板要求原文。
   - **接力停点**（Standard / High-risk；理由 §4.7）：**默认不停**，一路做到底。只有用户开工时明确要求停在红 oracle（如「停在红 oracle」「做到红 oracle 停」「接力」），才在 oracle 红对了之后、写实现之前停下，第 5–10 步交给新会话做。是否要求只看用户的话，模型不自行判断任务大小来决定停不停。停之前做完三件事：① 红证据原文（失败输出或 before 截图路径）存进卡目录 `assets/oracle-red.txt`，handoff 要原文，新会话看不到这段对话；② 本会话里用户说过、还没写进 `requirement.md` 的裁决或改口，现在写进去；③ 卡的 `checklist.md` 把阶段改成 `build`，下一道门写「实现让 oracle 变绿」，再加一行 `接力前会话：<本会话 ID>`（Claude Code 取环境变量 `CLAUDE_CODE_SESSION_ID`，handoff 算花费时要用）。然后只回一句：「接力点：请在本工作区开新会话（模型自选），运行 dev-flow，说『接着做 <卡片编号>』。」新会话按开工回执里的活动卡接上：先读 `checklist.md`、需求卡、方案卡和 `assets/oracle-red.txt`，再打 `build` 点往下做。新会话做完第 5–10 步（含审查和建 PR）就结束，不回原会话复核。

5. **Implement narrowly.** 驱动工具从头到尾负责这个任务；实现、诊断、第二意见都不跨工具派（用户点名的一次性除外）。常设例外：具名审查角色由审查派发配备（`core/review.md`）；`core/panel-review.md` 的盲审面板审拆分方案——永远不审实现。优先用现有的模块、辅助函数、API 客户端、store、schema 和设计 token。不做超出所需行为的重构。除非任务明确要改，保留公开 API、鉴权、支付、通知等语义。
   - **命令形态**（理由 §5.3）：一次一个主要操作；能用目录参数就不写 `cd <dir> && <cmd>`；不为省调用把测试、检查、提交、推送串成一条。脚本同样受数据边界、工具权限和 ship 门禁约束，不得借子进程绕过。
   - **复诵卡片**（理由 §5.1）：实现写完、进入验证之前，从卡文件（不是凭记忆）重读需求卡的验收标准和非目标，拿 diff 对照非目标。
   - **复诵的第二半——查完整**（理由 §5.2）：对本次每个新增物（下发字段、判定分支、用户可见文案），按第 7 步「类」的定义先扫一遍消费点、兄弟分支、视角路径，清单核销后才进验证和代码审查——不要等审查者抓到第一个实例才触发第 7 步的批量修复规则。

6. **Verify by changed surface.** 从 `core/verification.md` 和项目配置选检查。卡片类任务另外逐行核销卡的「Test Scenarios」——每行以 pass / fail / skip+原因 收尾，写回卡里和 handoff 的验证行。运行时资源（浏览器、dev server、本地库）按 `core/runtime.md`（时机和归属）和项目配置（怎么起停）。报告确切的命令、结果、跳过的检查和原因。截图类 UI bug 修完后，同一条可见路径通过才算验证。缺场景数据就造数或报告阻塞——绝不「反正验过了」。

7. **代码审查（只有一种审查者）.** 细则全部在 **`core/review.md`**，进入审查阶段先读它；本步只留骨架：
   - **handoff 前审一次，把关 push / PR**：项目配置声明了项目审查就只跑项目审查，没有声明才跑 `<flow>/scripts/review-dispatch.sh --role code-reviewer`（按档位深度审当前完整任务 diff），两者不同时跑；物理只读。diff 一律用 `<flow>/scripts/review-diff.sh` 生成（含未跟踪的新文件）。一轮的有效 Critical / Warning **集中修完、修前扫完同「类」**再重派一轮，Suggestion 记残留风险不重派；通过后 `<flow>/scripts/review-ack.sh --worktree <target> record`（工作区带无关未提交改动时加 `--paths`）。delta 只落在注释、docstring、文档，没有可执行行变化时不重派，`record --unreviewed-delta "<理由>"`（§7.12）。
   - handoff 和 PR 的「AI Review 结果」记这一次审查的结论，只记结果不记过程。

8. **Handoff checkpoint.** 写 handoff 报告（`core/templates/handoff.md`），运行时资源按 `core/runtime.md` 收好（浏览器已关；dev server 已停——报告里附一行重启命令）。**三档默认不停（`直通 PR`），直接进第 9 步，不等批准**，完整报告在 PR 建好后交（理由 §9.1）。**用户运行 dev-flow 命令（Claude Code 是 `/dev-flow <任务>`，omp 是 `/skill:dev-flow <任务>`），就是对本任务 commit、push、建或更新 PR 的明确授权**：这个命令模型不能自己触发，只能由用户输入；它授权的是把这个任务走到 PR，不只是修改代码，所以满足「commit / push 要逐次明确授权」「修改授权不包含后续交付」这类规则。不含 merge、tag、发布。只有这些情况才停下交报告、不 push、不建或改 PR，报告第一行写明原因：验证有 fail，或验收标准对应的检查被 skip（卡片任务由 `pr-with-cleanup.sh` 按活动卡机检：承接验收清单、写了「对应 A1」这类编号的场景结果是 skip 就拒绝建 / 改 PR；环境或工具不可用时请用户准备，不预写「不可用则 skip」；用户看过并接受缺口时加 `--accept-skip "<用户原话>"`）；审查没通过或指纹没记上；还有要用户裁决的问题；用户说了「做完停一下」或同义的话。push / PR 由 ship 门禁按审查指纹把关（接入层挂载；本工具不支持时见「工具能力不够时」）；commit 只靠本条文字约束（理由 §8.1）。执行中的里程碑（分支建好、服务起来、一项检查通过）是进度更新，不是停点（「停点」）。

9. **Ship phase.** 第 8 步没停就直接执行；停了就等下面的信号。
   - 信号（唯一权威，其它文件指到这里）：`继续提交` / `提交` = 暂存本任务文件 + commit，不 push，不再审查。`继续到 PR` / `创建 PR` / `更新 PR` / `Ship` = commit + push + 按 `core/ship.md` 建或更新 PR。停下后收到疑似信号先重读原话——「别把误判的信号变成一次 push」只靠本条文字（理由 §9.2）。
   - 机制：push 和 PR 写由 ship 门禁按**审查指纹**把关（推出去的 diff 必须是审过的那份）；`<flow>/scripts/ship.sh block` 是用户的临时封锁开关；PR 写只走 `<flow>/scripts/pr-with-cleanup.sh`；跨工作区 push 拒绝；PR merge 门禁不拦，由客户端逐次请用户确认，代码托管 MCP 的合并工具仍拒（理由 §9.3）。审查复用、diff 卫生、冲突预检、PR 内容：`core/ship.md`。

10. **Post-PR cleanup, every mode.** `pr-with-cleanup.sh` 跑项目配置的 PR 后清理；完成既有交付记录并报告后结束。自动等待 CI 暂停，不轮询、不以 CI 结论阻塞收尾；细则见 `core/ship.md`（理由 §10.1）。

## Write boundaries

- 写项目仓库和下面这些路径以外的地方，先问用户（含 `/tmp`、主目录下的临时文件、桌面、下载、各工具的隐藏目录），除非某个必需的工具在内部写那里、且不暴露可配置的路径。
- **任务产物只有一个家：任务的卡目录** `<cards>/requirements/<year>/<ID>-<slug>/`（理由 §W.1；流程在 `core/requirement-intake.md` 第 4 步——目录在 intake 开始时建，不等用户回答）。决策文件、设计稿、截图和实测脚本（`assets/`）、审查材料副本都放这里；卡目录的 `checklist.md` 每轮注入（指针用 `<flow>/scripts/active-card.sh set <card-dir>` 设）。Light 没有卡，所以没有目录；它的每轮提醒是固定的 `core/templates/light/checklist.md`（`active-card.sh light` 挂上），任务契约留在对话里。
- 允许的临时位置（只放没有长期价值的东西）：工具会话自带的 scratchpad；`$GIT_DIR/dev-flow/tmp/`（工具没有 scratchpad 时手写的临时文件，以及审查派发的过程输出）；审查派发自己落的 `<state>/transport/`（脚本自己写、结束时自己删）；项目配置声明的造数目录和运行时文件。
- 每个有意建的临时文件，建之前先想好清理点；用完就删，保留就报告路径和原因。handoff、暂停或 PR 前检查临时位置。最好的清理是**不建文件**——消费方能吃 stdin 就别落盘。
- **任务结束的清理由 `<flow>/scripts/task-cleanup.sh --worktree <工作区>` 做，不要手工逐个删**（理由 §W.2）。`pr-with-cleanup.sh` 写 PR 后自动运行；没有 PR 的任务，只在用户明确要求清理时手动运行，先用 `--dry-run` 给用户看范围。
  - 清理范围固定三处，脚本不接受路径参数：`$GIT_DIR/dev-flow/tmp/`、工作区的 `.playwright-mcp/` 里本任务开始之后改过的文件（有活动卡时截图先移到卡目录 `assets/playwright/`；更早的分不出是谁的，脚本留下并列出，删不删由用户定）、`<state>/transport/` 下本工作区的目录。
  - 不属于任务临时文件，任何清理都不碰：卡目录、度量、`$GIT_DIR/dev-flow/` 下的其它状态（审查指纹、活动卡、阶段打点、回执）、`<state>/` 下的审计和派发台账、项目配置声明的运行时文件和钩子状态。
  - 脚本报告的 `/tmp`、`$TMPDIR` 残留是写错位置的文件。这些目录是共用的，脚本不删；把报告原样告诉用户，由用户决定。

## Reviewer invocation contract

具名审查角色的输入包、传输和失败处理、派发词硬格式、轮次记录、返回 normal / partial / none 的处理——**全部在 `core/review.md`**，派任何审查角色（含 intake 第 5 步的卡审与补盲）之前读它。唯一入口 `<flow>/scripts/review-dispatch.sh`；审查模型按用户点名，没点名时选主模型同厂商低一档的模型；禁止手拼派发命令（理由 §R.5）。

## Data boundaries

本地可写、共享环境只读的边界由项目配置定义（哪些库、哪些环境）。**共享的测试库、预发、生产一律只读**，禁止任何 DML / DDL，禁止「临时改一下再改回来」。分不清就停下问用户。

## Handoff report template

模板和**收尾记账清单**都在 **`core/templates/handoff.md`**，handoff 时读它。Oracle 行必填，没有红证据就明说。

## Routing table

只在某一行适用时才打开对应文件。

| 情况 | 打开 |
| --- | --- |
| 写 handoff 报告（第 8 步） | `core/templates/handoff.md` |
| 进入审查阶段，或派**任何**具名审查角色（含 intake 第 5 步的卡审） | `core/review.md` + `core/templates/review-prompt.md` |
| 把原始反馈或截图定形成卡 | `core/requirement-intake.md` + `core/requirement-template.md` |
| 建分支、解冲突、暂存提交、PR 内容 | `core/ship.md` |
| 选验证命令；造数 | `core/verification.md` + 项目配置 |
| 起服务、开浏览器、用本地库；暂停；PR 后清理 | `core/runtime.md` + 项目配置 |
| 接入新项目；任务用到的验证手段、造数、本地服务在项目配置里没有 | `core/project-bootstrap.md` |
| 有审批闸门的任务要做设计稿 | `core/design-mock.md` |
| 大任务拆卡 | `core/task-split.md` + `core/panel-review.md` |
| 改任何 hook、脚本、门禁、审查接线 | `core/design-principles.md`（动手前读） |
| 卡住时找打法，或复杂任务收尾时收割经验 | `core/meta-methods.md` |
| 记 handoff 度量、做复盘 | `core/metrics.md` |
| 改 flow 本身：分诊问题、下沉成检查、建和跑回放用例 | `core/evals.md` |
| 项目领域知识、UI 检查、运行时资源、项目审查、领域陷阱 | `<project>/profile.md` 的路由表 |

脚本（确定性的一条命令动作，优先于手敲序列）：`active-card.sh`（活动卡指针）· `temp-worktree.sh`（在别的提交上临时跑或取证用的工作区，`add` / `remove`）· `stage-mark.sh`（阶段打点）· `req-index.py`（卡片索引，`--next-id --claim <slug>` 原子占号建卡目录）· `metrics-append.py`（度量唯一写入口）· `session-cost.py`（会话的 token 与花费，记账用）· `review-diff.sh`（生成给审查者的 diff，含新文件）· `review-dispatch.sh`（审查派发）· `review-ack.sh`（按分支记录和核对审查指纹）· `ship.sh`（block / unblock / status）· `pr-with-cleanup.sh --worktree <target>`（PR + 归属检查 + 项目清理）· `task-cleanup.sh --worktree <target>`（清本任务的临时文件） · `pr-aftermath.py`（合并后返工候选，复盘用）· `eval-run.sh`（跑回放用例）· `checks/symbol-anchors.py`（卡与方案卡的符号锚，自带阳性对照）· `visible-ack.sh`（可见变化对账：start / before / record，`core/verification.md`「两种比较」）· `suite-ack.sh`（全量回归：run 由脚本执行并读退出码，skip 需用户原话，`core/verification.md`「全量回归」）· `ui-inventory.js` + `ui-inventory-diff.py`（改前改后的页面业务项清单与比对）· `gh-get.sh`（只读 GitHub REST，强制 GET）· `hooks/`（各接入层挂载的门禁与注入）。改了任何脚本，跑 `<flow>/tests/run.sh`，再按 `core/design-principles.md` 派一轮审查。
