# Handoff 报告模板

`workflow.md` 步骤 8 的填空件：交接时按本模板逐字段填。**Standard/High-risk 用完整形态；Light 只用这几个具名字段**：`改动` · `Oracle` · `验证` · `Review` 块里的 **代码审查** 行 · `质量`，外加 `基线回写`（任何档位，只要本任务核过基线事实就填）。永远不要按行数引用本模板（理由 `workflow-rationale.md` §H.1）。字段语义与 Oracle 行的强制性在 `workflow.md` 步骤 8 / Handoff 节；**收尾记账清单在本文件末节**（2026-09-18 从 `workflow.md` 搬入）。

**2026-09-18 新增两字段（用户）**，语义就写在这里，不另开规则：
- `基线回写`：本任务按 `workflow.md` 步骤 2 复核过的基线事实，**按项目配置规定的维护方式**写回基线本体（例如只在本任务改变了概念、决定或跨文件约束时才更新）。项目配置没有规定时：对的不动，错的按该基线自己的维护规则就地改（描述态、符号锚点、禁行号），缺的补进对应小节，并在基线「增量校准」节追加一行带本任务基准 SHA；就地改不了的才按项目配置的方式登记盲区。字段填「更新了哪份哪节 · 盲区 N 条」或 `n/a 无需更新`。动机：每个任务都在复核基线，但复核结果一直只进卡、不回基线，基线只靠 用户 记得触发全量扫描才更新。
- `复盘素材`：一句话，本任务哪一步绕路 / 哪个做法值得下期复盘讨论，**同一句追加到 `<cards>/metrics/retro-notes.md`**（格式见 `metrics.md`）；没有就写 `无`。这是正向观察的唯一落点——落的是复盘输入，不是规则；要不要固化由复盘裁。

```text
## Handoff: <task>
- 改动: <files + one-line behavior summary>
- 工具与流程: <驱动工具（claude / omp / …）· 实际模型 · dev-flow 版本（开工回执首行，如 `v0.1+fe986c2`）· 本工具不支持、由用户补的保证项（见接入层 capabilities.md；没有写「无」）>
- Oracle: <red evidence (verbatim failing output / before-screenshot path) → green evidence; or "none + why">
- 验证: <commands + results; skipped checks + reasons; 有卡任务附场景对账（每行 pass/fail/skip+原因）; UI 改动附受影响状态声明>
- Review:
  - 代码审查 (项目审查，或未声明时的 code-reviewer；pre-handoff): <which one · depth if code-reviewer · verdict · N addressed / M skipped+reason · residual risks>
  - solution-reviewer: <verdict · N addressed / M skipped+reason>  # High-risk only; else "n/a"
  - card-reviewer: <verdict · N addressed / M skipped+reason>       # High-risk only; else "n/a"
  - gap-finder: <complete/incomplete · 遗漏事实 N 已回填 · 未决问题 N 已拍板 · 缺失维度 M 已回填 · R 项 rejected+reason>  # High-risk only; else "n/a"
  - 结论回传: <all normal | partial: name+现象 | none: name+现象> — 任何 reviewer 派发只回了半句思考就在这里点名，不要装作没发生
  - 传输: <每次派发实际使用的 通道:模型（review-dispatch.sh 的回显行）；链耗尽写未完成，不自动降级>
- 质量: <概念/抽象检查 applicable yes|no · reviewer findings N/addressed N；公开边界检查 applicable yes|no · reviewer findings M/addressed M；只记独立 review 的可追溯 finding，不做 AI 自评分>
- 核对单: <卡任务必填：生命周期核对单逐行状态（见 requirement-template.md）；无卡任务 "n/a">
- 运行态: <默认「已停」+ 重启命令（项目配置给出）+ UI 验证期实测可登录的账号；用户要求保留时：URLs（已探活）+ 已核实账号>
- 卡片: <卡片编号（<PREFIX>-…）+ status updated · solution card path (if any); or "inline">
- 基线回写: <更新了哪份基线哪节（按项目配置的维护方式）· 盲区登记 N 条; or "n/a 无需更新">
- 复盘素材: <一句话：绕路处 / 值得讨论的做法，已追加 <cards>/metrics/retro-notes.md; or "无">
- 遗留: <preserved files/data + reasons · open questions · suggested commit/PR text>
```

## 收尾记账清单（每次 handoff 的最后一步）

- **Timing**: run `<flow>/scripts/stage-split.py --worktree <target> --json` (wall / agent / wait / away minutes, per-stage minutes) and `<flow>/scripts/session-cost.py --json` (tokens, cost) and copy every key both print into `timing`, nulls included (`metrics.md`). A relayed task: give both scripts `--session <id>` for every session that worked on it, the current one too (the earlier one is in the card's `checklist.md` line `接力前会话`). A session that did other tasks before this one: give `session-cost.py` `--since <time of this task's first stage mark>`. What cannot be measured stays null — never hand-estimated.
- **Task line**: pipe one JSON line through `<flow>/scripts/metrics-append.py` (sole write path; validates formats, rejects duplicates; field formats and the retro/rotation procedure live in `metrics.md`), then note 「度量已记」. Retro trigger: ≥ 20 task lines or first line older than 6 weeks → add 「该复盘了」.
- **Ship line**: after a PR lands (step 9), append one the same way (mode, pr url, project review outcome).
- **Defects**: a bug surfacing only after handoff, or a stalled/reworked stage → a 2–3 line entry (date, stage, what happened, root-cause guess) in `<cards>/metrics/flow-defects.md`.
- **用户 feedback**: any remark by 用户 about the flow itself (too long, too chatty, should not have asked, should have asked) → one line in `<cards>/metrics/user-feedback.md` on the spot, unfiltered.
- **Baseline blind spots**（与 `基线回写` 字段配合，就地改得了的不进这里）: a fact no baseline covers · a baseline claim proved wrong and NOT correctable in place · a whole uncovered domain → register it the way the project configuration says. If the project configuration narrows what counts as a blind spot (e.g. only gaps that affect the current task and cannot be resolved from code), follow it.
- **Project assets this task touched** (scenario seeds, UI checks, baseline rows) that live outside the project repository: commit them where the project configuration says, as a named standing exception to the ship checkpoint that never extends to the project repository itself（理由 §H.2）. Before `git add`, rerun `git diff` and check each file against intent.
- **收尾预检**: after the task line is written and the commit is made, run `<flow>/scripts/ship-preflight.sh --worktree <target>` once instead of checking review-ack / visible-ack / suite-ack / skipped scenarios / the task line one by one (`ship.md`「Ship gate mechanics」). Exit 0 → push, then `pr-with-cleanup.sh`.
- **复盘素材**: fill the `复盘素材` field and append the same line to `<cards>/metrics/retro-notes.md` (format in `metrics.md`); `无` is not appended.
