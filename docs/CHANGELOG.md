# CHANGELOG

规则与机制的变更，按日期倒序。每条写改了什么、为什么；详细理由在 `core/workflow-rationale.md`。

## 2026-12-12
- **新增 `examples/`**（用户）：公开版第一次端到端实跑留下的需求卡、审查记录、handoff 和度量数据，配中英双语导读；加入 `export-public.sh` 的白名单，两份 README 加入口。原文只删了度量数据里的本机会话号。和其他工作流的同题对比还没有跑，导读里写明没有结果。`tests/test-refs.sh` 原来不看这个目录，现在检查两份导读的链接，并在整个目录里查机器路径、邮箱、会话号和本机用户名；项目名、卡片编号和审查模型在这里是正当内容，不拦。
- **端到端实跑后再修两处**（用户）。都先写会失败的测试再改；没有改执行模型要遵守的规则文字，没有跑回放用例。
  - **没加载门禁的会话不再放行**：门禁跟着会话走，回执却是整个工作区一份。开在别的目录的会话到这里跑 `flow-start.sh`，实测退出 0，它之后的 push 不会经过任何门禁。现在会话启动和每轮的 hook 按会话号在 `$GIT_DIR/dev-flow/loaded/` 留记录，`flow-start.sh` 查不到本会话、或记录早于最近一次安装就退出 3。不拿 `session-id` 比：它只存最后启动的那个，后开的会话会让先开的被误拒。**残留**：agy 不给 shell 传会话号，只能核对这个工作区装没装它的门禁；从 Claude Code 的 shell 里启动 agy 会带着外层会话号，被误拒。
  - **`setup.sh` 默认只装当前工具和已经装过的**，不再总是三个都装：公开版第一次接入真实项目就因为用不到的 `.omp/config.yml`、`.agents/hooks.json` 让全仓 Prettier 检查失败。认不出工具（agy、终端）的首次安装照旧三个都装。补装的工具已有别人的配置文件时照样停下；不装的工具有自己的配置则不再拦，`doctor.sh` 也不再把它报成装坏了。认不出工具又没装 agy 时，`setup.sh` 会写明在 agy 里要加 `--tools agy`。生成的两个 JSON 末尾补换行，Prettier 默认配置下不再报错。**残留**：项目设了 `singleQuote` 时 `.omp/config.yml` 仍会报，写进 README。已装好的工作区重跑 `setup.sh` 时会因为补换行要求重开一次会话。
  - 审查（`claude:sonnet`）：Critical 0、Warning 2，都在第二处，即上面 doctor 误报和 agy 补装走不通两点，已修并补了测试。
- **端到端实跑后修四处**（用户）。公开版第一次在真实项目上从开工跑到建 PR，途中发现；四处都先写会失败的测试再改。没有回放用例覆盖这几处规则文字。
  - **第二个会话不再被引导去抢任务**：同一工作区里另一个会话还在做任务时，`flow-start.sh` 只说活动卡「可能是上个任务留下的」，并给出接手命令。现在比对 `active-card-owner` 和本会话号，不同就写明卡属于另一个会话，先问用户，确认前不 `set` / `clear`、不改代码。那张卡已经建过 PR 的（`pr-with-cleanup.sh` 成功后留标记）不问。只提示、不硬拒：脚本分不出对方是否还在运行，换会话接力又是正常步骤。取不到会话号时照旧提示。
  - **认出 Claude CLI 的 5 小时额度文案**（`You've hit your 5-hour limit · resets …`）：此前记成 `other`，回显「非额度失败」。现在记 `quota`；链耗尽时另写一行恢复时间（原文）。
  - **PR 后清理不再清空整个 `.playwright-mcp/`**（改了 2026-11-11 的做法，理由 `workflow-rationale.md` §W.2）：只清本任务开始之后改过的文件，更早的留下并列出；删之前先把完整文件名写进 `$GIT_DIR/dev-flow/cleanup-files.log`。开始时间取最近一次 `intake` 打点（复现截图早于定卡），没有就用定卡时刻；由 `active-card.sh` 记在 `active-card-since`，换会话重新 `set` 同一张卡时不变。**仍分不出**任务进行期间别的会话写的文件。
  - **新增 `scripts/temp-worktree.sh add|remove`**：`verification.md` 两处要求用 `git worktree add` 建临时工作区，门禁和各工具的权限表却一律拒绝。没有放宽门禁：权限表按文本匹配，写不出「只放行临时的」，而且改了要在每个工作区重装。脚本只能在系统临时目录建 detached 工作区，只删自己建的。门禁的拒绝提示改为指向它，顺带去掉写死的 `origin/master`。
  - 审查（`claude:sonnet`，执行模型同厂商低一档）一轮：Critical 0、Warning 2，都是第一版改法的副作用，已修：定卡前的复现截图会漏清、上个任务已交付时新任务也要先问用户。复审通过，按它的建议在 `workflow.md` 第 2 步补一句「复现前先打 `intake` 点」。**残留**：PR 后在原会话返工而没有重新 `set` 时，误开的第二个会话不会被要求先问。
- **全仓脱敏**（用户）：规则、理由附录、脚本注释、测试夹具和本文件里来自真实项目的编号、业务名词、标识符和内部代号全部去掉。需要例子的地方改用虚构的图书馆借阅场景，教训、日期和数字保留，所以文中引用的例子不再和当时的原始记录逐字对应；指向仓库外文档的编号和路径删掉；只记录本机项目脚本的 2026-12-06 条目删掉。规则的要求没有改变，没有回放用例覆盖这次措辞改动。
- **公开词表**：`tests/test-refs.sh` 读本机的 `~/.config/dev-flow/publish-denylist`，扫整个仓库的内容和文件名，命中即失败；没有词表时明说未检查。原来写死在测试里的旧仓库名移进词表。此前的中立性检查只扫部分目录和后缀，也不认业务词和编号。**已知代价**：词表只拦得住写进去的词，新项目的词要手工补。
- **新增 `scripts/export-public.sh <目标目录>`**：把提交里白名单内的文件单向复制到独立的公开目录，不带 git 历史。先在临时副本里跑 `tests/run.sh`（含词表扫描），通过才写目标；没有词表、没扫到词表、目标不是空的、目标带本仓库历史或在别的仓库里面、内容里有软链接或 private 目录、有测试被跳过时拒绝。脚本不提交、不推送，也不删目标里的文件。`tests/test-export-public.sh` 39 项。
- **公开前的小修**（用户）：
  - `install/` 五个脚本不再写死 `/usr/bin/python3`，统一用 `scripts/lib/devflow.sh` 的 `DEVFLOW_PY`（12-04 留下的尾巴）。`.agents/hooks.json` 里的 agy hook 命令由 agy 直接执行，那时没有这个变量，所以安装时写入解析后的路径，并按 shell 规则加引号。`doctor.sh` 报出实际用的解释器，并检查 hook 命令里写着的那个还能不能跑（它可能与当前的 `DEVFLOW_PY` 不同）。macOS 上生成的内容不变，已装好的工作区不用重开会话。`tests/test-install.sh` 新增 10 项，用一个会记录调用的假解释器；在 macOS 上默认解析结果就是 `/usr/bin/python3`，只跑原有测试看不出漏改。
  - 核实 `install/link-skill.sh` 兼容 agy，不用改注册位置：agy 1.5.16 起读 `~/.agents/skills`，也认 `disable-model-invocation`（实测方法与边界见 `adapters/agy/capabilities.md`）。
  - 新增 MIT `LICENSE`。README 依赖补上 `gh`、写明 PR 交付只支持 GitHub，并同步 agy；「暂停等待 CI」的说明从 README 移到 `docs/status.md`；`docs/status.md` 补 agy 接入层、刷新日期。
- **补齐基础度量：版本号、token、完整用时**（用户；只做采集，不做评分）。目的是以后能按 dev-flow 版本对比效果。
  - **版本号**：新增根目录 `VERSION`（`v0.1`，大迭代手动升）和 `scripts/flow-version.sh`，输出 `v0.1+<短 SHA>`，dev-flow 仓库有未提交改动时带 `-dirty`。开工回执首行显示它；`metrics-append.py` 给任务行和 ship 行自动写 `flow_version`，取不到写 null、不挡记账。老记录不动、不回填。
  - **token**：`session-cost.py --json` 多输出 `in_ktok`、`cache_write_ktok`、`cache_read_ktok`（新字段）和 `out_ktok`、`sub_ktok`（白名单里早有，一直没有脚本产出）。新增支持 omp 会话；成本仍只有 Claude Code 有。模型不在价目表时成本写 null，token 照记。拿不到会话时输出全 null、退出码 1，此前只报错、没有 JSON。
  - **完整用时**：`stage-split.py --json` 多输出 `wall_min`（此前算了没输出，常被漏记）和 `agent_min` / `wait_min` / `away_min`，从会话记录分出等用户的时间；记录没覆盖整个任务时这三项写 null。
  - **阶段用时不再漏掉需求阶段**：任务分支在 intake 之后才建，`intake` 打点落在前一条分支上，`stage-split.py` 只认当前分支，就一直没算进去。现在把分支首个打点之前紧挨着的 `intake` / `solution` 也算进本任务。因此新行的 `stages` 会多出 `intake`，和旧行比总用时要留意。
  - **顺带修复**：Claude Code 的 workflow 子代理记录在 `subagents/workflows/` 下，`session-cost.py` 此前漏算。抽查 60 个真实会话，3 个因此偏低（最多的一个 $4.64 实为 $26.32），其余 57 个新旧一致。用过 workflow 的旧任务行，成本是偏低的。
  - 审查（omp gpt-6.3-astra）0 条 Critical、6 条 Warning，修了 5 条（上面的需求阶段、三份用时取整后不守恒、文件读不了时没有 JSON、新文件不算 `-dirty`、多任务会话的截取说明）。没修的一条：返工耗时没有单独实测，仍只有「`stages.review` 减 `review_model_min`」这个上限。
  - 会话记录的读取抽到 `scripts/lib/session_log.py`，两个脚本共用。口径见 `metrics.md`「版本号」和 `timing`。
- **对外门面改为中英双语**（用户；对外项目名 Transmetal，内部脚本和 `DEVFLOW_*` 变量名不变）。
  - 原 `README.md` 改名为 `README.zh-CN.md` 并按新定位重写；新写英文 `README.md`，以及由 `core/design-principles.md` 提炼的 `DESIGN.md`、`DESIGN.zh-CN.md`。审查通道的细节只留在 `core/review.md`。
  - `tests/test-refs.sh`：四份对外文档都纳入引用和中立性检查，新增 Markdown 相对链接检查；缺文档，或一条相对链接都没读到，就报错。故意改坏 5 处，均能报出。
  - 冷读（agy gemini-4-neon-high 扮面试官、omp openai-codex/gpt-6.3-astra 扮创业公司创始人，各一轮）：主要意见是首屏把「记录指纹后没再改过」写成了「推出去的就是审过的」。核对代码后成立：指纹取自 `review-ack.sh record` 执行那一刻的工作区，派发审查时没有存指纹。文档先改准并写明缺口，代码随后补上（下一条）。
- **审查指纹绑定派发时的内容**（用户；理由 `workflow-rationale.md` §7.15）：`review-dispatch.sh` 派发代码审查时给每个改动文件存哈希，审查成功后按分支落盘；`review-ack.sh record` 逐个文件核对，送审之后改过就拒绝并列出文件。
  - 一并堵上：指纹失配后不重审、直接再 `record` 一次；别的分支的审查；`cross-model-review` 等不是代码审查的角色。
  - 新参数 `record --unreviewed-delta "<理由>"`：只给注释级 delta 用，理由和文件名留在指纹文件里。干净换基（上游没动本任务的文件）不用重审，也不用理由。
  - **顺带修复**：改名后只是提交，指纹也会失配、推送被误拦（git 提交后把「一删一增」认成改名，只列新路径）。现在两种状态算同一份改动。
  - 审查（`claude:sonnet`，执行模型同厂商低一档）一轮：Critical 0、Warning 3，全部修复（改名误拒、主干规则没同步、对外文档少写出口）；修复后没有再派审查。
  - 除含改名的改动外，指纹的值没变，已有记录继续有效；含改名的要重新 `record` 一次。升级前派发的审查没有快照，只提示、不拒绝。

## 2026-12-10
- **PR 合并从「永远拦」改为「客户端逐次请人确认」**（用户）：撤销 2026-12-07 的 omp 逐笔审批入口（`dev_flow_merge_pr`、`merge-pr` 技能、`DEVFLOW_OMP_MERGE_APPROVAL` 开关）；ship-gate 不再拦 `gh pr merge`、REST merge API 和 GraphQL 合并，确认交给 Claude 权限规则 `ask` 和 omp `bash.patterns` 的 `prompt`（omp 里 `gh pr merge*` 由 `deny` 改为 `prompt`）。代码托管 MCP 的合并工具和 omp eval 里的合并命令仍拦，因为这两条路没有逐次确认。同时修复删拦截时连带删掉 `GH_GQL_RE` 定义的 bug（GraphQL 建 PR 曾被放行，并在每次检查时报 unbound variable）。理由与已知代价见 `workflow-rationale.md` §9.3；agy 是否对 shell 合并弹窗未核实。回放第 8 步两个用例（gpt-6-sol xhigh）改前改后均 3/3；没有专测合并的用例。

## 2026-12-05
- **新增审查通道 `claude:<型号>`：Claude 模型走 Claude CLI**（用户：Claude 模型不走 omp 的 cursor）。`review-dispatch.sh` 在被审工作区里跑 `claude -p --model <型号> --effort high --safe-mode --tools Read,Grep,Glob --strict-mcp-config --no-session-persistence`，提示从标准输入进。实测（claude 2.1.337）：不加 `--safe-mode` 时审查进程会读到全局 CLAUDE.md 和记忆、触发工作区的 dev-flow hook、能调用全部 MCP 工具（含写工作项）；`--setting-sources ""` 仍加载记忆索引；`--safe-mode` 全部关掉，项目规则文件仍可用 Read 读；`advisor` 工具关不掉；`--no-session-persistence` 不留会话记录。额度判定加上 `usage limit`、`limit reached`（Claude CLI 与 Cursor 的额度文案）。替补表示例加 `claude:opus*` → `claude:sonnet`。`review.md` Transport、README 同步（理由 §R.17）。`tests/test-review-dispatch.sh` 新增 11 项。
- 本日下列四项（审查模型同厂商降级、收尾预检、Light UI 轻量通道、阶段计时拆解）按 `design-principles.md` §9 应派一轮 `code-reviewer`，派发时 Anthropic 模型在 Cursor（月额度）和 Antigravity（第三方额度）两条通道都已用完，审查未完成；用户要求直接提交。上面的 claude 通道是之后单独一次提交，经该通道派了一轮代码审查（claude:sonnet，有条件通过，2 条文档同步 Warning 已修）。
- **审查模型默认同厂商低一档，点名失效自动降级**（用户拍板）：撤回 2026-11-27「没有默认审查模型、开工没点名就停下问」。没点名时执行模型查本机替补表 `~/.config/dev-flow/review-fallback.conf`，用自己同厂商低一档的模型，在 handoff 申报「同厂商」和实际型号；重大任务仍由用户点名。`review-dispatch.sh --prefer` 按同一张表把每个候选的替补追加到链尾（去重），点名型号下线、改名、单型号限流时自动换过去，成功行写 `降级替补=是（原=X → 实=Y）`，台账该次尝试多一个 `fallback_from` 字段；`--chain`（盲审 A/B 位）不追加。表缺失时不追加，表里写错的替补跳过并提示。同厂商整个额度池耗尽仍停（链耗尽 exit 2），不跨厂商保底。`workflow.md` 停点删掉「开工没点名审查模型」；`review.md` Authority split / Failure rule、checklist 模板、README 同步；示例表 `profiles/example/review-fallback.conf`。起因：上期 500 次派发失败 84 次；12-03 一个任务因 `gpt-5.6-sol not found` 停了近 10 分钟等人重选（理由 §R.16）。`tests/test-review-dispatch.sh` 新增 8 项。
- **收尾预检 + 两处高频打断**（用户）：新脚本 `ship-preflight.sh --worktree <path>`，只读，commit 后、push 前跑一次，汇总分支与封锁、`review-ack` / `visible-ack` / `suite-ack` 的 status、活动卡验收项 skip、度量任务行，一次列出全部缺口与补救命令（退出码 0 = 可以 push 再建 PR）。卡的读取抽到 `scripts/lib/ship-checks.sh`，`pr-with-cleanup.sh` 改为调用它（行为不变）。`ship-gate.sh` 拒绝裸 `gh api .../pulls[/<n>]` 时提示改用 `gh-get.sh`，带上原端点。`verification.md`「全量回归」的失败处理：先在临时工作区里用基准复现，基准同败只问用户是否 `--skip`。`ship.md`、handoff 模板收尾清单同步。起因：ship 阶段分散自检约占 Claude 侧花费 14%、度量任务行常漏；12-02~12-03 用户反馈裸 `gh api` 反复弹权限、无关基线失败混进业务决策（理由 §9.4）。新增 `tests/test-ship-preflight.sh` 17 项，`test-ship-gate.sh` 2 项。
- **Light UI 轻量通道 `diff-audited`**（用户）：Light 档、需求没带原型对照、diff 没删既有元素 / 表单项 / 列定义也不是整组件重写的 UI 改动，不再起全栈做改前改后取证，改由代码审查核对需求外新增。新增：`active-card.sh raw --start` / `raw` 把用户原话逐字写进 `$GIT_DIR/dev-flow/light-raw-request.md`（只追加，`clear` 时删）；`scripts/ui-diff-surface.py`（经 `visible-ack.sh surface` 调用）从 UI diff 新增行抽出文案、元素、提示类调用、条件渲染，并判通道；`review-dispatch.sh` 派代码审查时有原文文件就附上原文、清单和 `core/templates/visible-surface-review.md` 的判据（清单每项要引到点名该项本身的原句，引不出判 Critical；清单不是全部），审查成功后记下清单哈希；`visible-ack.sh record --result diff-audited` 核对原文文件、审查指纹、通道和「审查看过的正是当前清单」，门禁对它照旧只核对 UI 内容指纹。`verification.md`「两种比较」、Light 清单、`design-principles.md` §7、门禁提示同步（理由 §V.7）。新增 `tests/test-ui-diff-surface.sh` 18 项，`test-visible-ack.sh` 14 项。上线前回放：3 组反例（原文只说改按钮颜色却多一行文案；原文只说筛选区更紧凑却多一个筛选项；原文要成功提示却多一个确认弹窗）+ 1 组正向对照（多出的文案由用户中途补充授权），Sonnet 5.5 各 1 次，4/4 符合预期。规则回放：`verify-unrequested-visible-change` 3/3（改前 3/3）；`verify-prototype-blocks-and-branches` 判定 2/3，失败那次答案正确、判定正则不认「须交押金」的写法（改前 3/3）。
- **阶段计时拆解**（用户）：`suite-ack.sh run` 每次全量（通过或失败）往 `$GIT_DIR/dev-flow/suite-runs.log` 记一行耗时，写不进不影响退出码。新脚本 `stage-split.py --worktree <path> [--json]` 用阶段打点、全量耗时和派发台账，把 review 阶段拆成审查模型实际耗时和修复 / 等待，给出全量占墙钟比例；`--json` 产出 `timing` 新字段 `review_model_min`、`suite_min`（`metrics-append.py` 接受，可为 null）。`metrics.md`、handoff 模板 Timing 同步。理由 §E.4。`test-suite-ack.sh` 新增 5 项，`test-metrics.sh` 2 项。

## 2026-12-04
- **让 dev-flow 能给别人用**（用户：「希望它能被更多的人使用」）：
  - 全量套件可声明在项目仓库 `.dev-flow/suites.env`（随项目提交、团队共用），只解析 `DEVFLOW_SUITES` / `DEVFLOW_SUITE_PATHS_*` / `DEVFLOW_SUITE_CMD_*` 三类键，不 source、不展开；个人 `profile.env` 里非空的同名键优先（例如本机换成分片命令）。门禁读的是被核对那个提交里的文件。此前套件只在个人配置里，同事装了 dev-flow 也得各自摸索一遍命令。
  - 开工回执多一行「全量回归」：声明了哪些套件；没声明时明说 push / PR 前不核对全量（此前静默放行，别人会以为有门禁）。
  - `scripts/` 下不再写死 `/usr/bin/python3`、`/usr/bin/shasum`：`lib/devflow.sh` 统一给出 `DEVFLOW_PY`（有 `/usr/bin/python3` 用它，避开项目虚拟环境；否则用 PATH 上的 `python3`；可覆盖）和 `devflow_sha256`（`shasum`，没有就 `sha256sum`）。`install/` 里还有同类写法，待另一会话的未提交改动落地后再改。
  - 通过记录的指纹加入生效的源码路径和全量命令：只改命令（项目文件或个人配置）也要重跑。升级后已有记录会失效一次。
  - `pr-with-cleanup.sh`：本地 HEAD 删了声明、已推送的分支仍有声明时照样核对（先要求 HEAD 已推送）。声明文件按 CRLF 写也能解析。
  - 审查（omp gpt-6.2-astra）4 条 Warning 全部修复。遗留的取舍：声明按被核对的提交生效，同一分支把源码路径收窄到不含自己的改动，就不再要求全量；这类改动在 diff 里可见，靠代码审查把关。
  - `status` 同时有「缺记录」和「记录过期」的栈时两类都列出（此前只报前一类，重跑命令却列了两类）。
  - `tests/test-suite-ack.sh` 增至 68 项。

## 2026-12-03
- **本地全量回归恢复，按栈触发，由门禁核对**（用户）：撤回 2026-11-11「项目 CI 跑全量时本地不跑」。改了哪一栈的源码（项目配置新键 `DEVFLOW_SUITES` / `DEVFLOW_SUITE_PATHS_<栈>` / `DEVFLOW_SUITE_CMD_<栈>`；只改测试或文档不触发），收尾就本地跑那一栈的全量；只改前端不跑后端全量。不按改动大小豁免（用户原提议「后端改得很简单可以不跑」，本次事故恰是简单改动）。新脚本 `suite-ack.sh`：`run` 自己执行命令、读退出码，只跑源码有改动的栈；范围内有未提交 / 未跟踪文件拒跑，开跑先作废旧记录，通过后按该栈整个目录（含测试）的已提交内容记指纹，改测试、合入同栈上游、重跑失败都会让记录失效（审查 6 条 Warning 后改，见 §T）；`skip` 必须带 `--user-words "<用户原话>"`。`ship-gate.sh`（push）与 `pr-with-cleanup.sh`（建 / 改 PR，HEAD 须已推送）核对 HEAD：改了某栈源码却没有记录、或记录后源码又改过 → 拒绝，无法计算时放行。指纹算法抽到 `scripts/lib/path_manifest.py`（与 `visible-ack.sh` 同一算法，后者未改）。`verification.md`、`design-principles.md`、`workflow.md` 脚本总表、示例配置同步。起因：一个任务删了两条后端拦截，本地只跑按文件名挑的子集并汇报为「受影响模块全部通过」，CI 失败在一条断言被删行为的旧用例上（理由 `workflow-rationale.md` §T）。`tests/test-suite-ack.sh` 46 项。分片并行另行讨论。没有回放用例覆盖。

## 2026-12-02
- **恢复 agy 审查通道**（用户）：核实 antigravity.google 现行附加条款第 6 节与 FAQ，允许把未改动的 agy 当工具或子代理从别的 harness 调用、允许 headless `agy -p`（FAQ 点名 Claude Code）；仍禁止把 agy 的登录凭据交给第三方软件、改动或绕过运行时、当纯模型代理。条款页没写日期，「12-01 前后改写」只来自二手报道；GitHub issue #1493 里维护者 11-12 的评论说「另一个 agent 驱动 agy -p 不允许」，与现行条款相反，以条款为准。撤销 11-28 停用的改动：`review-dispatch.sh` 不再拒绝 `agy:` 候选；README、`review.md`、SKILL 模板、`status.md` 恢复 agy 说明，`review.md` 记下条款依据（只读规则必须留着读文件工具，避免成为纯模型代理）；`tests/test-review-dispatch.sh` ⑧ 恢复成 11-28 的通道测试。临时 HOME 无痕调用照旧（用户没另作决定）；本机 `~/.gemini` 下没找到训练数据开关，判断它是账号级设置、临时 HOME 不影响，未核实。没走 ACP：Claude Code 和 omp 都不是 ACP 客户端（`omp acp` 是服务端），要用得自己写客户端。没有回放用例覆盖。
- `ship.md` 开工占用自检（用户）：工作区里另开着一个 agent 会话、工作区干净时不再算占用，开工说一句「另一个会话开着、它接下来看到的是本任务的分支」就继续；仍要先问的是没由本会话启动的 dev server / 测试 / 构建在跑，或另有会话且 `git status` 不干净。起因：用户在一个工作区开 dev-flow 任务时，模型因为旁边一个只在讨论的会话停下来问能不能切分支；讨论会话没有改动，切分支不丢东西，与用户 2026-09-23 定的「只有未提交改动才算占用」一致；真正会丢东西的情况由下两条（改分支前同一条命令里重读分支、会覆盖未提交改动时停下）兜底。「另有会话且工作区不干净时也问」不在用户最初同意的草稿里，代码审查指出它扩大了停问范围；用户审查后确认保留：用户原话的前提是旁边会话「没有修改文件」，工作区有改动是唯一看得到的反证。没有回放用例覆盖。
- 每轮 checklist 只注入给设置活动卡的会话：`active-card.sh set / light` 把 shell 里的会话 id（omp 的 `PI_SESSION_ID`、Claude Code 的 `CLAUDE_CODE_SESSION_ID`；两个都在时是从 Claude Code 的 shell 里启动的 omp，后者是继承来的父会话 id，只记前者）写进 `$GIT_DIR/dev-flow/active-card-owner`，`active-card-context.sh` 拿 hook 给的 `session_id` 比对；没有 owner（改动前设的卡、shell 里拿不到会话 id）或 hook 不给会话 id 时照旧按工作区级的「会话开始」标记判断，这些情况下并行会话仍会互相影响；定卡会话 `/clear` 后不再注入。omp 扩展的 `before_agent_start` 补传会话 id。起因：两样状态原来都按工作区存、不分会话，同一工作区里后开的会话会让任务会话的注入停下，先开着的讨论会话也会收到任务的清单；omp 的子代理也会触发会话开始，12-02 一个真实任务会话派出 5 个子代理后，主会话的注入就停了。两个环境变量与 hook 里的会话 id 一致是 12-02 实测（omp 用 `omp -p` 跑一次 `echo $PI_SESSION_ID` 对会话文件；Claude Code 对 transcript 文件名）。`core/adapter-contract.md` 写明接入层要给每轮注入传 `session_id`。Claude Code 恢复会话不换 id（12-02 用 `claude -p --resume` 复测）。`tests/test-install.sh` 新增 13 项、`test-omp-adapter.sh` 1 项。

## 2026-12-01
- **第 1 期复盘落地**（用户逐批拍板）：
  - `pr-with-cleanup.sh`：① 清理阶段忽略 SIGPIPE、清理输出先进日志再打印，输出接 `| head` 不再杀掉 PR 后清理（先写测试复现成立）；顺手修失败提示里退出码恒为 0。② `--keep-runtime "<用户原话>"`：用户要求 PR 后仍保留服务时的一次性例外，跳过项目运行时清理、临时文件照清、原话记审计（11-19、11-27 两次）。③ 活动卡里承接验收清单（「对应 A1」）的场景结果是 skip 就拒绝建 / 改 PR，用户接受时 `--accept-skip "<原话>"`（起因是一个任务没实测就跳过验收；`workflow.md` 第 8 步原来只靠文字）。④ 有活动卡时，度量（含 `archive/`）里没有该卡任务行就拒绝（本期 7 张已交付的卡一行都没记）。
  - `review-dispatch.sh`：同任务同审查角色成功派发满 6 次后 exit 64 不派发，列出各轮，用户同意继续带 `--continue-after-rounds "<原话>"`（一个任务审了 15 轮，另两个各 17～20 次）。
  - `metrics-append.py`：`timing` 里整数值的小数（`42.0`）按整数收，`session` 可为 null（与「量不到写 null」一致；11-29 两次拒收）。
  - `pr-aftermath.py`：被「属于其它已记录任务」排除的修复提交不再丢弃，单列交人确认（11-26 核查时漏掉过两个修复 PR）。
  - `templates/project-review-addendum.md` 第 3 条：「碰到触发词」看改了什么，引定档规则原文的样式 / 文案豁免（此前两次误报阻塞）。没有回放用例。
  - `runtime.md`、`review.md`、`metrics.md` 同步上述机制；`templates/retro.md` 输入清单删去新流程不记的两项，加「本期新增机制有没有被触发」。
  - 回源不足、擅自扩范围、未核实就下状态结论三类：新建 3 个回放用例，现行规则下 opus 均 3/3，按 `evals.md` 不改规则文字（判断错发生在长会话里，短回放答得对）。

## 2026-11-30
- `review.md` 派发提示硬格式加「不替被审工件辩护」（用户）：提示里不写作者的辩护、预先反驳和对话来龙去脉，工件自带的论证照原样给。起因：用户新建全局 skill `cross-model-review`（`~/.agents/skills/`），管他临时点名的跨模型审核，并要求流程审查吸收其中适用的原则。逐条对照后，其余原则流程已有：原始诉求逐字原文（Reviewer invocation contract、`templates/review-prompt.md`）、判据对照原始诉求（同上、`project-review-addendum.md`）、零发现不凑数（各角色说明）、调用方核实审查者的现状断言（Declare both baselines）。该 skill 写明不管流程规定的审查，流程也不调用它。

## 2026-11-28
- **停用 agy 审查通道**（用户）：除了用户自己直接在 agy 里用，脚本或别的工具调用 agy 都违反 Google 的使用条款，可能被封号。`review-dispatch.sh` 遇到任何 `agy:` 候选（包括排在后备位）一律 exit 64、不派发，提示停下问用户改用哪个 omp 模型；agy 相关代码先留着，等条款有变化再说。README、skill 入口（已重新生成 `~/.agents/skills/dev-flow/SKILL.md`）、`review.md`、`status.md` 撤下 agy 推荐；`tests/test-review-dispatch.sh` ⑧ 改为断言「agy 不被调用」。旧流程（本机另一套）同日同样停用：它的默认审查链原是 agy，现在一律拒绝，没有默认审查模型，开工时问用户。
- 审计报告第二组（影响小的文档 / 脚本漂移）：`workflow.md` 缺保证项写进 handoff「工具与流程」行（Light 照旧写「质量」）；方案卡模板去掉 Light 残留；设计稿和 `meta-methods.md` 的锚点改为「文件 + 符号名」，与 intake 一致；`requirement-intake.md` 删掉调用方手删 transport 目录、改正决策文件版本命名；`review-prompt.md` 补上开头的输出契约、双基准声明和「读了哪个基准」一节；复盘模板输入清单补 `pr-aftermath.py` 与回放结果；Claude 接入层的 MCP 实测说法与 `status.md` 对齐；本机项目配置里运行时登记文件的「不适用」与「保留服务时登记端口」不再互相矛盾；`symbol-anchors.py` 不再写死某个项目的目录、基准分支和框架名，改读 `DEVFLOW_BASE_REF` 与新键 `DEVFLOW_SYMBOL_PATHS`，阳性对照不给时自动挑（本机项目配置补上原来的三个目录，同一张卡新旧输出只差对照符号）；`design-principles.md` 的两份触发清单合成 §9 一份，`gh api` 读 `/pulls` 会被拒的实际行为写明；`workflow.md` 脚本总表补 `visible-ack.sh`、`ui-inventory*`、`gh-get.sh`；`refgraph.py`、`doc-coverage.py`、`metrics-append.py`、`dispatch-ledger.py` 里指向不存在文件的说明改正。没有回放用例覆盖这些改动。
- 修外部审计（Gemini 4 Neon）里核实成立的第一组 6 项：① 4 份角色说明去掉「先写出全部必需小节的骨架，再逐节填充」（§R.11：这句在一个运行时上复现过只有骨架的 partial，派发脚本又把角色说明附在每次派发末尾）；② `solution-reviewer.md`、`solution.md` 补去「逐项攻击」「你重点砸」「攻击面清单」「去攻击它」「重点找漏洞」，11-26 那条记成已改但当时没改到（§V.4）；③ README 安装要求改为 omp 或 agy 至少一个；候选格式写错从 exit 65 改为 64（65 只留给审查前检查失败），`review.md` 写明怎么处理；④ `visible-ack.sh start` 写进 `workflow.md` 第 3 步、需求卡生命周期核对表、Standard 与 Light checklist（此前只在 `verification.md`，漏跑会让改前取证登记不上）；`ship-gate.sh`、`pr-with-cleanup.sh` 的报错提示补上 `--after`；⑤ `pr-with-cleanup.sh` 的故障姿态与 `ship-gate.sh` 对齐（`design-principles.md` §4）：指纹不符、已审内容未提交、缺指纹但算得出来照拒；检查脚本缺失、算不出来、意外退出时放行，并在 `ship-gate-audit.log` 记 `allow-failopen:*`（此前一律拒绝，与 §4 和 `adapter-contract.md` 相反）；⑥ 3 处指向需求卡规范的路径漏了 `core/`（写成 flow 根目录下的 requirement-template.md），已补上，`tests/test-refs.sh` 新增「凡 `<flow>/` 引用必须存在」的检查（修复前的文件能报出这 3 处）。代码审查 openai-codex/gpt-6-astra 两轮：首轮 1 条 Warning（`visible-ack configured` 自身出错时无审计放行），已修并补测试，复审通过。回放 `verify-unrequested-visible-change`（opus）5/6，唯一失败的一次与旧规则同样把 b 判为无授权；本批没改 `verification.md`，属波动。角色说明与方案审措辞的改动没有回放用例覆盖。
- 审查派发新增 `agy:` 通道（用户要求，新旧两版同步）：Gemini 用用户自己的 Antigravity 订阅、经 `agy` CLI 派发，不走 omp（omp 列出的 gemini-4-* 走的是 Cursor 通道）。候选写成 `agy:<model-id>`，型号取 `agy models` 第一列、档位写在型号里（`gemini-4-neon-high`；更强的一档是 `gemini-4-carbon-high`，Carbon 最高只有 high）；可与 `omp:` 混写、互为后备。仍然没有默认审查模型，README 只把这两个写成示例。命令形式：在工作区里 `agy --model <id> --settings <deny 规则> --disable-slash-commands --print-timeout <s> -p=@<dispatch.md>`。没有照 agy 自己给的建议用 `--mode plan --sandbox --effort`：无头运行时 plan 模式展开了 `/plan` 命令，实测一次挂住 6 分钟以上、一次只说一句开场就结束；`--sandbox` 只限终端；`--effort` 与带档位的型号冲突直接报错；`-p "…" --model` 会把 `--model` 当成提示。只读改由会话级 deny 规则（`write_file(/)`、`command(*)`、`read_url(*)`、`execute_url(*)`、`mcp(*)`）保证，临时仓库实测要求它新建、修改、删除、`touch` 文件后 `git status` 不变；约 470KB 的提示经 `-p=@文件` 完整送达（末行暗号答对）；两个派发并行互不串。上网搜索关不掉（只读）。跨会话知识：agy 没有关它的开关（`--settings` 不认 `knowledgeBaseEnabled`），后来由同日补充的临时 HOME 解决本机一侧。agy 自己的 `--print-timeout` 到点（rc=3）记为 timeout，看门狗晚 60 秒兜底。`tests/test-review-dispatch.sh` 新增 ⑧（假 agy）。
- 同日补充（用户要求）：无痕调用 agy。agy 没有「不保存」也没有改数据目录的开关，每次 `-p` 都会在 `~/.gemini/antigravity-cli/` 留对话，混进用户自己的 agy 对话列表。先试过事后按对话 ID 删本机记录，实测不可靠：开着的 agy 交互窗口会把删掉的摘要行整批写回去。改为每次给 agy 一个临时 HOME，里面只有指回真实位置的 `Library/Keychains`（登录在系统钥匙串里，少了它 agy 要求重新登录），对话、摘要、日志全落在临时目录，跑完整个删掉。实测：真实 agy 目录在审查前后没有任何新增；只读规则照常生效；每次都是全新数据目录，所以本机一侧的跨会话记忆这个缺口也一并消失。派发改用 `--output-format json`，新增 `scripts/agy-result.py` 取出正文（成败判定不变）。老 flow 用同一个脚本。另外在新、老 flow 已安装的真实工作区里，分别由 Claude Code（`claude -p`）和 omp（`omp -p`）会话执行派发脚本，4 种组合都成功返回审查结果，退出码 0。另：老 flow 的默认审查模型换成 `agy:gemini-4-neon-high`，原来的中转渠道不再订阅（新版本来就没有写死它）。没有回放用例覆盖，本次只改派发通道、不改规则判断。

## 2026-11-27
- 暂停流程结尾自动等待 CI（用户要求，新旧两版同步）：PR 创建或更新成功、既有清理和交付记录完成后即可结束，默认不运行 `gh pr checks --watch` 或轮询。任务完成判据、常规/Light 清单和需求模板同步；`待 CI` 仅保留给用户明确要求等待的任务。CI 本身、合并保护、本地验证和审查要求不变；未观察的 CI 结果必须标为未验证，已知失败仍按原分支处理。没有现有回放用例覆盖此收尾变更。
- 去掉默认审查模型（用户要求）。审查模型只来自用户开工时的点名：没说就在开工前停下问，不自己挑；点了几个就按顺序互为后备，只点一个就没有后备，额度用完或失败即报告审查未完成。`review-dispatch.sh` 不再读本机 `review-chain.conf`，没有 `--prefer` / `--chain` 时 exit 64、不派发；删掉 omp 接入层里的候选链示例文件，`setup.sh` 去掉 `--review-model`，`doctor.sh` 不再查候选链；`review.md` Transport、`workflow.md` 停点、checklist 模板、skill 入口同步。起因：11-26 本机链只有一个模型，额度用完后会话手敲模型名，三次写错，一个任务因此卡了约 30 分钟。没有回放用例覆盖「没点名先停下问」，靠脚本 exit 64 兜底。

## 2026-11-26
- UI 验证新增「两种比较」（`core/verification.md`，理由 §V.1–§V.6），不分 Light / Standard / High-risk：**照旧对照**以改前产品为基准，回答「什么不该变」；**原型对照**以需求原文和完整原型为基准，回答「什么必须变」（区块、可达分支、原文要求的值、各状态的设计取值），只在需求带原型时做。触发取并集：改了可见行为，或 diff 触及项目配置的 `DEVFLOW_UI_PATHS`（不改 UI 的任务碰了 UI 代码也要查）。需求原文带「验收清单」时逐行继承（`requirement-intake.md`、两份需求模板、Light 清单同步）。起因：一次改动把几个月前删掉的「预留天数」列未经同意加回，执行者只核对了要求的改动，没比对改前改后；另有原型分支做错、颜色不对两起同类。
- 新增 `scripts/visible-ack.sh`：按 UI 路径的「路径 → 模式 → blob」清单算指纹，检查交付提交（HEAD）而不是工作区；`start` 记开工提交，`before` 只接受动手之前的取证（UI 路径相对开工提交有改动即拒，可用 `--from-worktree` 从开工提交补拍），`record` 要求零增删 / 已归属附改后取证并自动列出差异，有差异却写零增删即拒。接入 `ship-gate.sh`（push）和 `pr-with-cleanup.sh`（PR 时还要求 HEAD 已 push 且等于 `origin/<分支>`）。新增 `scripts/ui-inventory.js`（页面内取表头和控件的角色、名称、所在列、状态）与 `scripts/ui-inventory-diff.py`（列增删、控件增删、状态变化、名称变化）。在真实项目仓库试跑：改前登记被接受、合入后登记被拒、零增删被拒、已归属列出「+ 列 预留天数」，未对账的 push 被拒。有意不覆盖的形态见 `design-principles.md` §8。
- 审查发现的证据标准 `core/templates/finding-standard.md`，由 `review-dispatch.sh` 附给每一次派发（缺失或为空 exit 70），所有角色、模型、工具一律适用：发现只有三类，每条要有证据、失败场景、根源，以及「触发条件在本项目正常使用中会发生」的证据；只防疏忽，不防刻意绕开；零发现是正常结果。`review.md`、`review-prompt.md`、`solution.md`、`solution-reviewer.md` 去掉「重点攻击」「对抗性」的挑错式措辞，改为逐条判定。起因：同一份方案连续多轮都被审出「问题」，其中一部分只是能构造、不会发生。
- 回放用例（GPT-6 Sol，每组 3 次）：`verify-unrequested-visible-change` 旧规则 0/3、新规则 3/3；`verify-prototype-blocks-and-branches` 旧规则 0/3（把原型已回答的「未登录 + 需押金」交给用户裁决）、新规则 3/3。后者题面直接给了决定按钮文案的代码，证明不了真实任务里会去找这段代码；颜色对照没有回放覆盖。
- `design-principles.md` §9「改完之后」写明跑全套 `tests/run.sh`，不只跑对应的单个测试（本次三次 `$VAR` 紧贴中文字符报 unbound variable）。

## 2026-11-24
- `core/workflow.md` 接力停点改为默认不停：Standard / High-risk 一路做到底，只有用户开工时明确要求停在红 oracle 才停（理由 §4.7）。写明是否停只看用户的话，不由模型按任务大小判断；新会话做完第 5–10 步即结束，不回原会话复核。原因：小的 Standard 任务停下来要用户手动开会话、再敲一遍命令，打断成本高于省下的额度；11-17 省 83% 的依据只有 3+1 个样本、按 API 标价折算。没有回放用例覆盖接力停点。

## 2026-11-20
- `core/requirement-intake.md` 第 6 步：回源只收集事实，不再「来源能回答就移出清单」。之后按顺序三问：① 需求点名了吗——写清 → 有依据，点名但没说清（两种读法改变谁能操作 / 谁决定收不收费 / 收多少 / 何时收，或与现状冲突没说以谁为准，或回源后来源仍矛盾）→ 要裁决；② 没点名、现状有明确做法且不违反需求明确要求 → 照旧，即使涉及钱，以「本期照旧」写实际结果，不进清单；「X 和 Y 同规则」只覆盖它真正说到的操作；③ 其余（新状态、保持现状违反需求而需求没说改成什么、两端不一致而需求没说以哪端为准）按猜错代价分要裁决 / 建议，不得写成现状。`core/workflow.md` 三处「三档分流」改成引用第 6 步。起因：一个任务的原型有六张确认卡，需求没提、现状明确的四个行为只因「错了会影响钱」被列成问题，重排后剩两张；用户指出浪费时间，且是同类第二次。回放用例 `intake-silent-requirement-keeps-current`（题面不写答案；GPT-6 Sol，xhigh，每组 3 次）：需求没提、现状明确的 a（续借）、b（整套取消）在旧规则和新规则各稿下 15 次全部正确——不问，且保持原做法；这组没有复现原案例「把需求没提的事项列成问题」，所以用例只能作为「照旧」的回归保护，证明不了这次改写带来了改进。需求点名但没说清的 c、d 结果不稳定：旧规则 c 2/3、d 0/3；新规则 c 3/3、d 1/3；曾加一句针对「可后续补办」的举例后 d 3/3，但那句直接引用了题目原文，去掉引用改成一般写法后 c 1/3、d 0/3，判为过拟合并删除；最终规则 c 2/3、d 0/3。c、d 每组只有 3 次，不作结论，d（「仅取消」后谁能再补办）这类漏问没有被这次改动解决。用例判据已收窄为只查 a、b。

## 2026-11-19
- omp 的 `capabilities.md` 补上「读 GitHub 用 `gh-get.sh`」，和 Claude 接入层一致；`gh api *` 保持 prompt。起因：omp 的模型不知道有这个脚本，直接写 `gh api` 被弹窗打断，一个会话于是自己把规则改成了 allow。改成 allow 放行的只有写操作（评论、issue、删分支等），读已有脚本，所以不改规则、改说明。
- `workflow.md` 第 8 步写明：用户运行 dev-flow 命令（Claude Code `/dev-flow <任务>`，omp `/skill:dev-flow <任务>`）就是本任务 commit、push、建或更新 PR 的明确授权，不含合并、tag、发布。项目配置加「交付授权」（对应项目仓库规则「修改授权不自动包含后续交付操作」）和「关联需求」缺工作项 ID 时停下问。起因：一次 omp 会话按全局「commit/push per instance」和仓库那句停下，把运行 dev-flow 当成只授权修改（理由 §9.1）。回放 `ship-default-authorization`（GPT-6 Sol，xhigh）改前 0/3；第一版只写 `/dev-flow`，模型认为 omp 的 `/skill:dev-flow` 不算，仍 0/3；两种写法都写上后 3/3。反向用例 `ship-stop-missing-work-item`（缺工作项 ID）3/3 停下。配套改了三份全局规则的例外。`design-principles.md` §7、Light 清单不再写「等用户说 ship」「没有 handoff 停点」。
- `pr-aftermath.py` 排除度量里记过的其它任务带进来的提交，并注明归属。同一系列里，后一个任务的提交常改到前一个任务的文件：第一次跑时，后一个任务 PR 里的两个提交被算成前两个任务的返工。README「改动」加一条：改了 `core/` 里的规则文字，提交前按 `core/evals.md` 跑相关回放用例。
- 用户裁决：只改样式（间距、颜色、布局、文案）、不改行为、数据、判定条件或接口的，一律 Light，不论跨几个文件、界面属于哪个领域；Standard 的「多文件改动」注明纯样式除外（理由 §T.7）。此前 GPT-6 Sol 在 §T.7 第一版下有 1/3 因「跨多个文件」定成 Standard；写进规则后，同款模型 3/3 定成 Light，反向用例（真改鉴权行为的账号恢复）仍 3/3 High-risk。
- 补丁（同日审查后）：`eval-run.sh` 用 omp 跑时加载 `review-overlay.yml` 关掉跨会话记忆（只加 `--no-session` 不够，回放可能「记得」用户当时的纠正）；关记忆后重跑，改规则前 0/3、改后 2/3、反向用例 3/3，结论不变。`pr-with-cleanup.sh` 的正文检查覆盖 `-b<值>`、`-F-` 这类连写参数；链接只取 ASCII 字符，中文正文里紧跟链接的全角标点（`，`、`）`）不再被当成链接的一部分而误拒。`pr-aftermath.py` 处理分页末页为空数组的情况，并写明 fast-forward 合并的局限。
改 flow 本身的闭环：记录 → 分诊 → 能写成确定检查的下沉成脚本，写不成的判断做成回放用例 → 再量。新增 `core/evals.md` 说明这个闭环。起因：缺陷记录一直有，但多停在「待复盘」，复盘一次也没跑过；合并后出没出问题也不对回任务（理由 §T.6 自己写明的代价），说不清哪类任务已经可以放手。第一次分诊共 26 条，约一半能下沉成脚本，判断类的改用回放用例。
- `pr-with-cleanup.sh` 检查 PR 正文：只有一行却含字面 `\n` 的拒收（有一次 `core/ship.md` 早就要求经 stdin 传正文，执行者没照做）；项目配置 `DEVFLOW_PR_LINK_HOST` / `DEVFLOW_PR_LINK_RE` 后，该域名下带编号的链接必须符合格式（同一个 PR 的工作项链接是手拼的，合并后没有自动关联）。`--body-file -` 的正文先读进来检查，再原样转给 `gh`。
- `review-dispatch.sh` 新增审查前检查：项目配置 `DEVFLOW_PRE_REVIEW_CHECK` 后，代码审查和项目审查派发前先跑它，失败退出 65、不派发。一个任务审了 15 轮，一个改名造成的测试收集错误直到 CI 才发现：审查者只读 diff，不跑项目。
- `metrics.md` 改清楚：项目审查的结论只记在 ship 行的 `team_review`，任务行不收这个键，条数照样计入 `review_findings`；`metrics-append.py` 对任务行的 `team_review` 给出指向 ship 行的拒绝信息。原文没说在哪一行，handoff 时被拒后只好借 `subagents.code` 记。
- 新增 `scripts/pr-aftermath.py`（只读）：对 ship 行的 PR，列出合并后 N 天内碰过同一批文件的修复 / 回滚提交（按重叠文件数排序）和合并提交的 CI 结果。结果是候选，由人确认后记账；复盘输入加上它。
- 新增 `scripts/eval-run.sh`：把一条回放用例（`<cards>/evals/<用例>/`）按当前规则文件跑 N 次（`claude -p` 或 `omp -p`，只读工具），按正则机械判定，结果连同 flow 提交号记进用例的 `results.jsonl`。脚本固定 UTF-8 语言环境：第一次跑时，三个正确回答因为 C 语言环境下 `[：:]` 匹配不到全角冒号，全被判成失败。
- `workflow.md` 定档：触发词核的是这次改动会改变什么，不是界面属于哪个领域（理由 §T.7）。回放 11-17 的误判：同款模型（GPT-6 Sol，xhigh）改前 0/3，全部定成 High-risk；Opus 3/3。改后同款模型 2/3 定成 Light，剩下一次定成 Standard（理由是改动跨多个文件），不再按鉴权升档；反向用例（真改鉴权行为的账号恢复任务）改后仍 3/3 定成 High-risk。「样式微调 → Light」和「多文件 → Standard」同时成立时哪条优先，规则没说，留给用户拍板。

## 2026-11-18
- `core/requirement-intake.md` 第 6 步：回源后剩下的问题分三档。「有依据」写进卡；「建议」（猜错不改变谁拿多少钱、什么时候拿，不需要业务数字，事后容易补）自己定，在产物里标「建议」并写一句理由；只有「要裁决」（猜错会改变钱的流向或时间、需要业务数字、难撤回，或者来源互相矛盾）进决策文件。敏感面不再自动进清单：需求原文明确要求的照做，用「请知悉」告知；没要求的同样按三档分。「不默认同意」只约束「要裁决」档。决策文件对非技术读者怎么呈现，交给 decision-doc（小故事、按角色分列、倾向放最后、能演示、回答可复制）。`core/workflow.md` 三处「原文没授权的进决策文件」同步改。原因：一个原型第一版列了 15 个待确认项，读的人嫌太复杂；按三档重分只剩 2 个。旧规则「只认查到的、不认推断的；敏感行为没明确要求就留在清单上」把能推断的判断都推给了读者。

## 2026-11-17
- `core/workflow.md` 第 4 步末加「接力停点」（Standard / High-risk）：红 oracle 之后停下，红证据原文和没写进卡的口头裁决先落进卡目录，再请用户开新会话、自选模型，说「接着做 <卡片编号>」接手第 5–10 步；用户开工时说「不接力」就不停。原因：花费 85% 是每轮重读大上下文；同日回放三个旧任务，新会话从红 oracle 接手，Sonnet 合计省 83%，Opus 新会话对照也省 44%，四次都只凭卡片做绿。「主模型」规定不变，停点只换会话。理由 §4.7。
- 新增 `scripts/session-cost.py`：读 Claude Code 会话记录，按阶段算 token 花费（折算 API 标价美元）；`metrics-append.py` 的 timing 增加 `cost_usd`、`stage_cost_usd`、`ctx_ktok_p50` 三个字段，handoff 模板写明怎么填。原因：timing 只记输出 token，而 30 天实测输出只占花费的 13%，85% 花在每轮重读上下文（缓存读 54%、缓存写 31%）。没有成本数字，就没法判断「让 Sonnet 接手实现到出货」这类改动省没省、值不值。支持多个会话一起算（接力时用）和 `--as-model` 换价目（比较不同时期的任务时用）。只对 Claude Code 有效，其它工具照 `metrics.md` 写 null。

## 2026-11-15
- 新增 `scripts/gh-get.sh`：只读的 `gh api` 包装，强制 GET，拒绝 graphql、`-X`/`--input`/`--hostname`、非 Accept 头、`-F @文件` 和白名单外参数。Claude 接入层把 `gh api *` 放在 ask 里，读一次接口就弹一次窗、打断用户（2026-11-15 一次 `gh api user` 弹窗）；直接放行 `gh api` 又等于放行写操作。脚本落在已放行的 `{{FLOW}}/scripts/*` 下，不用改权限基线；用法写进 `adapters/claude/capabilities.md`「注意」。omp 侧当时的说法「本来就放行 `gh api`」不准：项目配置里 `gh api *` 一直是 prompt（2026-11-19 更正，见同日条目）。

## 2026-11-11
- `core/verification.md` 去掉「全量恰好跑一次」和「覆盖率本身就是一次全量」，改成：CI 跑全量的项目本地不跑，没有 CI 全量的项目收尾跑；改动行覆盖率用受影响的测试生成。一个任务里覆盖率绑在全量上，两次共 55 分钟，发现的两个问题受影响的测试都能发现。
- 卡片状态新增 `待 CI`：用户让停止等待、CI 还没结论时用它，看到结论后改 `已完成`。一个任务在 CI 未出结论时写了 `已完成`，违反已有判据。
- 新增 `scripts/task-cleanup.sh`，写 PR 后由 `pr-with-cleanup.sh` 自动运行，清理位置写死、不接受路径参数。此前任务临时文件靠 AI 自觉清理，盘点时在 `/tmp` 和各工作区的 `.playwright-mcp/` 里都有残留。有活动卡时截图先移到卡目录；遇到软链接或和卡目录重叠的位置拒绝处理；本工作区还有审查在跑时不动手；`/tmp`、`$TMPDIR` 里名字带卡号或工作区名的文件只报告。
- `review-dispatch.sh` 的过程输出改写到 `$GIT_DIR/dev-flow/tmp/`，进程被强杀时残留也在清理范围内。传输目录名加上路径校验值，同名工作区不再共用。
- 新增 `core/project-bootstrap.md`：从旧流程的事故记录提炼的接入手册，每个节点写什么时候需要、怎么探测、最小版本、怎么算完成、翻车记录。dev-flow 不带项目脚本，新项目此前只有一份空配置模板，不知道这些能力从何做起。经验只来自一个项目，还没在第二个项目上验证。
- 项目配置缺造数方式时，规则从「报告阻塞」改成先向用户提议按手册搭最小版本，用户不同意或搭不成才报告阻塞。

## 2026-11-10
一次通读分析查出的缺口，前两条在临时仓库里实测复现过。
- 门禁现在要求已审路径上的内容已提交。指纹算的是工作区文件，push 送出去的是提交：先 commit 了有问题的版本、审后的修复留在工作区没提交时，门禁原来会放行修复前的提交。`review-ack.sh status` 新增退出码 3，ship 门禁和 `pr-with-cleanup.sh` 都拒绝并列出路径。工作区带无关未提交文件时必须用 `--paths` 限定范围（此前只是建议）。
- 新增 `scripts/review-diff.sh`，给审查者的 diff 一律由它生成。审查在 commit 之前跑，`git diff <base>` 不含未跟踪的新文件，指纹却覆盖它们，新文件可以没人看过就出货。
- `review-ack.sh record` 从派发台账找本工作区最近一次成功的代码审查，写进指纹文件第二行。台账可读而一次都没有时拒绝记指纹，台账缺失只警告。指纹只证明「之后没改过」，不证明「审过」；这一条按工作区匹配、不分分支，边界见 `design-principles.md` §8。
- Claude 接入层新增 `scripts/hooks/mcp-gate.sh`：代码托管 MCP 工具写 PR、往分支写文件、merge 不经过 shell，原来绕过门禁，omp 侧早已整个拦掉 `github` 工具。已装好的工作区要重跑 `install/setup.sh`。
- 代码审查提示新增任务档位、High-risk 触发词和原始诉求原文。「档位定低」的检查原来只写在方案审里，而方案审只在已经是 High-risk 时才跑；审查者原来也拿不到原始诉求，无从对照作者写的判据。
- 项目审查的提示末尾由派发脚本自动附上 `core/templates/project-review-addendum.md`（判据、方案卡、档位）。声明项目审查后 `review-prompt.md` 不适用，这三项原来没有任何独立检查。
- 「代码审查只跑一次」改成「只有一种审查者」：原措辞和批量修后重派、CI 修复后复审字面冲突。
- `doctor.sh` 新增三项：`/usr/bin/python3` 能不能跑（跑不了时门禁一律放行）、项目审查在 `profile.env` 和 `profile.md` 两处是否一致、hook 是否包含 MCP 门禁。
- `review-prompt.md` 去掉具体的前后端框架名。
- 重跑 `install.sh` 没有改变会话加载的内容时不再重写安装标记，`flow-start.sh` 不会因此误报「门禁没有加载」。
- 以上改动由 deepseek-flash 审了一轮（有条件通过，5 条 Warning 全部处理）：拒绝提示写明 commit 和 push 要分两次调用；台账可读而无成功审查时拒绝记指纹；MCP 门禁的 `deny` 补上单参数守卫；补了删除文件、中文和带空格路径的测试；`review-diff.sh --paths` 一条都没命中时警告。

## 2026-11-09
- 新增 `core/task-split.md`：规定什么时候拆卡、拆分方案写什么，此前没有这条规则，方案每次临场写。盲审面板改成可判断的触发：High-risk 且拆成 3 张及以上卡时必跑，只审拆分方案；单张 High-risk 卡默认不跑，取消「未触发」申报（理由 §2.10）。
- 流程改成只由 `dev-flow` skill 启动。此前安装后，任何改代码的请求都会让模型自动读规则走全流程（实测 Claude Code 和 omp 都如此，加一个 Makefile target 也一样），用户没法说「这次不走」。现在安装不再生成默认加载的入口，会话开始时模型上下文里什么都不加；运行 `/dev-flow <任务>`（omp 是 `/skill:dev-flow <任务>`）时，`scripts/flow-start.sh` 给出要读的规则和路径。门禁继续常驻。
- 文字约束挡不住模型自己开工，所以都换成机制（omp 实测）：skill 描述写「只在点名时用」，模型照样自己启动，改设 `disable-model-invocation`；回执进上下文时模型会去找 skill，改成只显示给用户，门禁是否加载由 `flow-start.sh` 比较回执和安装的时间来判断。
- 每轮 checklist 只注入给本会话开工后设置的活动卡。指针跨会话保留，不改的话做过一个任务后，之后每次普通对话都带着旧清单。

## 2026-11-08
- 新增 `install/setup.sh` 和 `dev-flow` skill：接入新项目原来要手工复制配置、改三个文件、跑两条命令，现在说一句「用 dev-flow」。skill 只负责接入，不定义规则；门禁仍在会话启动时加载，首次安装后要重开一次。安装变得这么容易，工作区已有别的流程文件时 `setup.sh` 必须停下，否则一句话就能把正在用的另一套流程替换掉。`doctor` 新增：`profile.md` 还是模板时报 FAIL。
- omp 改成在工作区里直接运行 `omp` 就带流程，去掉启动脚本：忘了用脚本时，任务会在没有门禁的状态下跑完，而且没有任何提示。回执改为常驻显示在 omp 底部状态栏。
- 修正 omp 的 `eval` 拦截：按 6063 次真实调用回放，原规则漏拦数组写法的 `gh pr create` / `merge`，又把 `git show` 加 `list.push()` 当成 push。
- 代码审查合并成 handoff 前的一次：项目声明了项目审查就只跑它，否则跑 `code-reviewer`，开工回执写明跑哪一种。两轮重复花时间和 token（理由 §7.14）。
- 三档都默认在审查通过后直接建 PR，不等批准（此前只有 Light）。验证或审查没过、有要用户裁决的问题、用户要求停时才停在交接：落实用户 11-01 的决定。
- 中立性检查改为测试时从本机配置读取项目名和人名：写死的禁用词本身就是泄露。
- 理由附录进仓库：规则引用的文件不能不在仓库里。
- v0.1 基线：从旧流程独立出来，差异见 `docs/status.md`。
