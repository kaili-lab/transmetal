# 度量与复盘

handoff 收尾记账和复盘的口径。字段格式的**权威是 `<flow>/scripts/metrics-append.py`**（它机检白名单、类型和重复行，未知键拒收）；本文件说明每个字段是什么、记在哪、复盘怎么用。

## 记在哪

| 文件 | 位置 | 谁写 | 进不进 git |
|---|---|---|---|
| 任务行、ship 行 | `<cards>/metrics/metrics.jsonl` | `metrics-append.py`（唯一写入口） | 不进项目仓库 |
| 缺陷记录 | `<cards>/metrics/flow-defects.md` | handoff 时手写，只追加 | 同上 |
| 用户对流程的原话 | `<cards>/metrics/user-feedback.md` | 当场一行，不过滤 | 同上 |
| 复盘素材 | `<cards>/metrics/retro-notes.md` | handoff 的「复盘素材」字段同一句 | 同上 |
| 审查派发台账 | `$DEVFLOW_STATE_DIR/reviewer-dispatches.jsonl` | `review-dispatch.sh` 自动 | 本机状态 |
| 静默失败病历 | `$DEVFLOW_STATE_DIR/dispatch-diag.log` | `review-dispatch.sh` 自动 | 本机状态 |
| 门禁审计 | `$DEVFLOW_STATE_DIR/ship-gate-audit.log` | `ship-gate.sh` 自动：`时间 \t 决定 \t 会话目录 \t 命令 \t 调用方` | 本机状态 |
| 阶段打点 | `$GIT_DIR/dev-flow/stage-marks.log` | `stage-mark.sh` 自动 | 随工作区 |
| 全量回归耗时 | `$GIT_DIR/dev-flow/suite-runs.log` | `suite-ack.sh run` 自动，每次全量一行（通过、失败都记） | 随工作区 |

`$DEVFLOW_STATE_DIR` 默认 `~/.local/state/dev-flow`。

## 版本号（两种行都有，自动写入）

`flow_version`：记账时 dev-flow 自己的版本，形如 `v0.1+fe986c2`，复盘时按版本分组对比用。由 `metrics-append.py` 调 `<flow>/scripts/flow-version.sh` 写入，开工回执首行是同一个脚本的输出，**不用手填**。

- `v0.1` 取自仓库根目录的 `VERSION`，大迭代才手动升；`fe986c2` 是 dev-flow 仓库 HEAD 的短 SHA，自动变。
- 带 `-dirty`：dev-flow 仓库当时有未提交的改动（含新文件），实际跑的规则和这个 SHA 不完全一样，对比时单独看。
- 取不到（没有 `.git` 的拷贝、`VERSION` 缺失或格式不对）写 null，不写半截版本号，也不挡记账。2026-12-12 以前的行没有这个键，按「版本未知」处理，不回填。
- 任务做到一半 dev-flow 更新过，想记开工时的版本，就在 JSON 里带上回执那个值，脚本照用（只校验格式）。

## 任务行（handoff 时）

一行 JSON 经 `metrics-append.py` 追加，不带 `stage` 字段。卡片任务建 / 改 PR 时，`pr-with-cleanup.sh` 核对度量里（含 `archive/`）已有这张卡的任务行（`task` 为卡号或「卡号-短名」），没有就拒绝（2026-12-01 第 1 期复盘：本期 7 张已交付的卡一行都没记）。主要字段：

- `task`：唯一键，同一卡多个任务时用 `<ID>-<短 slug>` 区分。`date`：`YYYY-MM-DD`。`tier`：`light` | `standard` | `high-risk`。
- `type`：`<kind>-<stack>`，kind ∈ `bug|feature|ux|tech-debt`，stack ∈ `be|fe|fs`。
- `oracle_red`、`ui_verified`：布尔（`ui_verified` 可以是 `"partial"`，缺口写进 `stall` 或报告）。`review_findings`、`review_valid`、`rounds`（批量提问轮数）：整数。`stall`：`{"stage": ..., "minutes": ...}` 或 null。
- `review_findings` / `review_valid` 的口径（2026-11-08）：只算本任务的代码审查，项目声明了项目审查时就是项目审查的条数（卡审、补盲、方案审在 `subagents` 里按角色记）。项目审查的结论另记在 **ship 行**的 `team_review`，任务行不收这个键。`review_findings` = 各轮报出的 Critical + Warning 条数，同一问题跨轮重复只算一次，被驳回的、标「越界」的也算在内；`review_valid` = 其中核实后确认真实存在、属于本任务的条数（修了的，或确认存在但记为残留风险的）。Suggestion 两边都不算。
- `subagents`：按审查角色短名（`code`、`card`、`gap`、`solution`）记结论、意见数、处理数、返回是否完整；跳过的角色不写这个键。
- `quality`：`concept_abstraction` 和 `public_boundary` 两项，各 `{applicable, findings, addressed}`。只记独立审查找到的意见数，不是 AI 自评分；零意见只表示「审查没找到」。
- `tool`：驱动这次任务的 Agent 工具（`claude`、`omp` …）。
- `timing`：所有测量值（含会话标识 `session`）都可选、都可以是 null；分钟数是整数，`42.0` 这种整数值的小数按 42 收。`model` 写实际模型，其余各项照抄下面两个脚本 `--json` 的输出。**量不到就写 null，不估、不写 0**；脚本拿不到数据时自己会输出 null。
  - 完整用时（2026-12-12，由 `<flow>/scripts/stage-split.py --worktree <目标> --json` 产出）：`wall_min` 从本任务首个阶段打点到最后一个事件（打点、审查派发、全量回归）的分钟数；建任务分支之前、紧挨着的 `intake` / `solution` 打点落在当时的分支上，也算进来（`stages` 同样）。同一段时间按花在谁身上再拆成三份，加起来等于 `wall_min`：`agent_min` 不在等人的时间（模型、命令、审查、等后台任务）；`wait_min` 等用户回话，单次不超过 15 分钟；`away_min` 单次超过 15 分钟，当作用户离开，改流程影响不了它。**比较流程快慢看 `agent_min`，人工介入耗时看 `wait_min`。**
    - 三份从会话记录算，支持 Claude Code 和 omp（`<flow>/scripts/lib/session_log.py`），其它工具为 null。接力的任务要用 `--session <id>` 把每个会话都传进去；记录没覆盖整个任务时三项都是 null，`wall_min` 照给。
    - 权限弹窗在会话记录里没有痕迹，等人点确认的时间算在 `agent_min` 里。
    - 返工耗时不单设字段：交付前的修复时间是 `stages.review` 减 `review_model_min`（含等待，是上限）；交付后的返工看 ship 行 `followup_commits` 和 `pr-aftermath.py`。
  - token 五项（2026-12-12，单位千，由 `<flow>/scripts/session-cost.py --json` 产出，支持 Claude Code 和 omp）：`in_ktok` 没命中缓存的输入、`cache_write_ktok` 缓存写、`cache_read_ktok` 缓存读，这三项含子代理；输出分两项，`out_ktok` 主会话、`sub_ktok` 子代理。经 `review-dispatch.sh` 派出去的审查是另外的进程，不在内。一个会话先后做了几个任务时，加 `--since <本任务首个打点的时间>`，否则会把前面任务的也算进来。不同厂商的分词和缓存规则不同，跨模型比较时只看量级。
  - 成本三项（2026-11-17，同一个脚本、同一行输出；美元两项只对 Claude Code 会话有效，其它工具为 null）：`cost_usd` 本任务全部请求按 API 标价折算的美元数（含子代理）；`stage_cost_usd` 按阶段拆开的同一笔钱；`ctx_ktok_p50` 主会话每轮上下文的中位数（千 token）。这是 API 标价折算，**只用来比较任务之间、模型之间的相对花费**，不等于订阅额度实际扣了多少。任务跨几个会话（接力）时，把这些会话一起传给脚本，结果是合计。
  - 阶段计时拆解（2026-12-05，一个任务的 review 阶段记 52 分钟、派发台账合计只有 5.4 分钟）：`<flow>/scripts/stage-split.py --worktree <目标> --json` 从打点、全量耗时和派发台账算出 `review_model_min`（review 阶段里审查模型实际在跑的分钟数；review 阶段减去它就是修复 / 等待）和 `suite_min`（本任务全量回归总分钟数），连同 `stages` 照抄进 `timing`。不带 `--json` 时打印可读的拆解和全量占墙钟的比例，复盘用。
  - 成本的阶段边界取会话记录里的打点命令（`stage-mark.sh` 必须是命令段首词），和 `stages` 分钟数读的 `stage-marks.log` 来源不同；两者都来自同一次打点，正常情况下一致。

## ship 行（PR 落地后）

```json
{"stage": "ship", "task": "<同任务行的键>", "date": "YYYY-MM-DD",
 "mode": "interactive|直通pr|unattended", "pr": "<PR url>", "followup_commits": 0,
 "team_review": {"verdict": "通过|有条件通过|阻塞", "findings": 0, "addressed": 0},
 "notes": "<可选>"}
```

`followup_commits` 没有就写 0。`team_review` 记项目审查的结论（2026-11-08 起它在 handoff 前跑）。项目没有声明项目审查，或审查没拿到结论时，写 null 并在 `notes` 说明。

## 复盘

- 触发：任务行 ≥ 20 条，或第一行早于 6 周 → handoff 里写「该复盘了」。
- 复盘输入：上面表里的全部文件 + handoff 报告里「工具与流程」一行（哪些保证由用户人工补过）+ `<flow>/scripts/pr-aftermath.py --repo-dir <本地克隆>` 的输出（合并后返工候选，由用户确认）+ 各回放用例最近的 `results.jsonl`（`core/evals.md`）。
- 复盘时把已复盘的行移到 `<cards>/metrics/archive/metrics-<首日>--<末日>.jsonl`，`metrics.jsonl` 清空重来，在 `flow-defects.md` 末尾加一行 `—— 复盘于 <日期>（第 N 期）——` 标记。
- 规则只因真实事故而加（`design-principles.md` §3）：复盘提出的新规则，要能指到 `flow-defects.md` 里的具体条目。
