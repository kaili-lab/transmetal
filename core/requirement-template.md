# Requirement Template

The canonical shape of a requirement card. The intake process
(`requirement-intake.md`) fills this in. For small, unambiguous fixes keep it
lightweight or skip it.

Cards are written in Chinese. To start one, copy
`<flow>/core/templates/requirement.md` (a ready-to-fill blank that
mirrors this spec).

## Frontmatter (drives INDEX.md)

```yaml
---
id: <PREFIX>-2026-0001   # 前缀 = 项目配置的 DEVFLOW_CARD_PREFIX，与卡目录名一致
title: <one-line title>
type: bug | feature | ux | tech-debt
status: 待确认 | 已确认 | 开发中 | 待 CI | 已完成 | 已作废
role: <项目配置列出的用户角色> | 多角色
source: 测试 | 产品 | 运营 | 自己
priority: P0 | P1 | P2 | P3
created: <YYYY-MM-DD>
sensitive: [<命中的 High-risk 触发词>]   # or [无]；触发词以项目配置为准
branch: <task branch, once created>
pr: <PR url, once opened>
---
```

## Raw Feedback（原始反馈原文）

用户/测试的原话**逐字保留**（聊天消息文本直接粘贴；截图的强制转写在 Evidence 节）。不要润色、不要概括——这一节是 card-reviewer 核对「转述偏差」和 gapfinder 找缺口的对照基准。确实没有书面原文时写"(口头任务，无书面原文)"。

## Background

- Why this change is needed:
- Who is affected (role):
- Current behavior:
- Desired behavior:

## Reproduction (bugs only)

- Environment / role / preconditions:
- Steps:
- Actual result:
- Expected result:

## Scope

- In scope:
- Out of scope:
- Affected area: backend / frontend / docs / infra / cross-stack
- Sensitive flows involved: the matching High-risk triggers from the project configuration, or none

## Acceptance Criteria

Two writing rules (2026-09-18 第 7 期复盘; three cards spent 5–8 card-review rounds on exactly these):
- A criterion that intersects an open question is written **conditionally** — 「若 OQ-x 选 y 则 …」, or split into the part independent of the OQ plus the dependent part marked 待裁 — never as the branch you happen to prefer.
- Quantifiers 「全部 / 所有 / 全仓 / 任意」 appear only in a sentence that carries its search evidence (command + untruncated result, positive control included); otherwise scope the sentence to the enumerated list.

- Functional criteria (observable, not "looks right"):
- Error or edge cases:
- UI criteria, if any:
- Search/filter semantics, if any:
  - Searchable fields:
  - Literal / fuzzy / pinyin / initial matching:
  - Case and format normalization:
  - Empty-state behavior:
  - Pagination and sorting scope:
- Compatibility expectations:

## Test Scenarios

Concrete, executable tests that prove THIS change works. The test layers (for
example backend tests and live UI checks) and the commands to run them come from
the project configuration and `verification.md`; here write only what to test for
this requirement. For bugs,
the reproduction above is the first failing scenario that must end up passing —
that is the UI oracle, mirror of the failing-test-first rule for code.

Required by "Affected area":
- Backend only: backend scenarios required; when the change meets the trigger in `verification.md` "两种比较" (user-visible effect, or the diff touches the project's UI paths), the UI comparison rows below are required too.
- Frontend only: UI scenarios required.
- Cross-stack: both required, AND at least one UI scenario must walk the changed contract/field so the live run proves producer and consumer agree.

Failure-scenario floor (2026-07-20 retro; Standard/High-risk whenever the change
alters backend behavior): enumerate per changed behavior point — one success
scenario PLUS one scenario per applicable failure mode (validation reject /
permission or role denial / state-machine or concurrency conflict), plus boundary
cases where relevant; mark inapplicable modes `n/a` explicitly instead of
omitting them. Every enumerated code-level row lands as a test (parametrized
where natural — cheap, so no exemptions). UI failure floor: High-risk changes,
core flows, and red→green bugs must include at least one UI failure scenario
(validation reject or backend 4xx as visibly surfaced); Standard frontend-only
changes keep the project UI check's "affected states when affected", but the decision
must be stated in the handoff, not left silent.

Dimension scan (2026-11-08; Standard cards, which no longer get the
gapfinder pass): before the scenarios are final, the driving session itself goes
through the missing-dimension list in `<flow>/core/roles/card-gapfinder.md` (item 3)
plus **other entry points and callers of the changed behavior**, and records one
`维度扫描` line in the card — each dimension maps to the scenario that covers it,
or `n/a` + a few-word reason. It applies to frontend behavior changes too (the
failure floor above only covers backend): repeated or concurrent operations, request
failure, and switching identity/account or leaving the page mid-flow get scenarios
when the change touches them. No reviewer is dispatched for this.

### Code-level scenarios (the project's test framework)
- Scenario: preconditions (role / data fixture) → call/steps → expected (stable codes or fields, not full-message equality).
  - Existing test: `<path>::<test>` (reuse) — or none → author at `<path>` (commit as regression). Where tests live: project configuration.
  - Result: pending / pass / fail (attach output snippet).

### UI scenarios (live, end-to-end)
- Scenario: preconditions (role / login check / test-account source / data must already exist, created by the project's seed) → steps (log in → …) → expected (visible result / state / viewport).
  - Form: a live run for ordinary checks. When the project keeps reusable UI checks (specs, runbooks) for red→green bugs and core flows, record the path here. Nothing is committed in the project repository unless the project configuration says so.
  - Evidence: before/after screenshot + snapshot pairs saved into this card's `assets/` (the project's UI bug gate defines the capture points).
- Comparison rows (when `verification.md` "两种比较" triggers; same Scenario / Evidence / Result shape, one row per comparison): **照旧对照** — affected area, before evidence (taken before product code changes), after evidence, every added/removed item and state change with its authorization or disposition; **原型对照** (only when the requirement carries a prototype, design or screenshot) — one row per prototype block, per reachable condition combination (asserting the value the requirement states), and per design value per state. When the requirement source carries a 「验收清单」, inherit its rows line by line instead of re-listing.
  - Side effects: writes go only to the project's local writable data (project configuration; `workflow.md` Data boundaries); shared test/staging/prod is read-only observation only. Never drive payment/refund or other irreversible flows through the UI without explicit approval.
  - Result: pending / pass / fail (attach before/after evidence).

## Lifecycle Checklist（生命周期核对单）

These rows go into the card folder's own `checklist.md` (template
`<flow>/core/templates/checklist.md`, which also says how it is injected every turn),
not into `requirement.md`. **Every row names its write moment and its check moment** —
a row without a named check moment does not go on the card (a record nobody is forced
to read at the acting moment is another unread ledger); rows marked (standing) collect
obligations that already exist as named workflow steps — the checklist adds visibility,
not new duty. Check moments: 开工 = `workflow.md` step 2/3 · 代码完成 = step 5 end (card
recitation) · 验证 = step 6 · 派发 = step 7 each dispatch · handoff = step 8 (paste row
states into the handoff `核对单` line).

| 行 | 写入时机 | 核对时机 |
| --- | --- | --- |
| 基准 SHA + 树龄 (standing) | 切分支时 `git rev-parse HEAD` | 往卡里写任何「现状」事实前 |
| 域→基线核对 (standing) | 开卡时按项目配置列出的业务基线对本任务领域，写基线名或「无」 | 步骤 2 读代码前（2026-09-18：同一领域同期两次开工未读基线） |
| 符号锚点核验 | 卡 / 方案卡定稿前 `<flow>/scripts/checks/symbol-anchors.py <card> --repo <worktree>` | 零命中项逐个回查：新增符号标「新增」，否则改（2026-09-18；理由 §2.9） |
| split-plan 版本号（伞卡子卡必填，否则 n/a） | 开卡/接卡时抄文件实际版本 | 开工第一步与文件比对，不一致以文件为准并当场对齐 |
| 本任务改动文件清单 | 实现期持续追加 | 任何破坏性动作前（`git checkout --`、清理、staging）+ commit 拆 hunk 时 |
| 失败的 oracle (standing) | 开卡即有 | 写实现前：bug 先复现红；feature 按档位矩阵 |
| 验收判据 + 非目标复诵 (standing) | 开卡即有 | 代码完成进验证前，从卡片文件重读 |
| Test Scenarios 逐行核销 (standing) | 开卡即有 | 验证阶段逐行 pass/fail/skip+原因 |
| 可见变化对账（命中 `verification.md`「两种比较」时，否则 n/a） | 动代码前 `visible-ack.sh start`；改产品代码前取证并 `before` 登记 | 验证阶段改后取证，`record --result … --after <改后证据>`，逐项归属差异 |
| 代码审查 + 记指纹 (standing) | 开卡时按开工回执写明只跑哪一种（项目审查 / `code-reviewer`） | handoff 前跑，通过后 `review-ack.sh record`；commit 后不再审 |
| PR 后收尾 (standing) | 开卡即有 | `pr-with-cleanup.sh` 收尾并报告；默认不等 CI，未验证如实说明 |
| Reviewer 派发台账 | 每次派发后一行：通道/模型/结果（429?） | 下次派发前看一眼——链已耗尽的通道不再手动重试 |
| 用户 拍板记录 | checklist 只留「见 requirement.md Open Questions / Intake Review」指针，内容写在卡里 | handoff 前逐条核对已体现在 diff 或显式记为未纳入 |
| 运行态/临时文件登记 (standing) | 创建时 | handoff/收尾清点 |

## Open Questions

Anything still unconfirmed. The card stays `待确认` until these are resolved. One
numbered item per decision, in the shape `requirement-intake.md` step 6 defines for the
ask-once batch: question · **现状 anchored `文件 + 符号名`** (line numbers optional, never
a substitute — they drift) · **every branch the touched code path has, each marked 要你定 /
无需裁决** (`n/a` for pure product-semantics or greenfield asks — never manufacture branches) ·
who each option affects · recommendation last. No default that fires on silence.

Worked example — a real ruling that had to be re-made, rewritten in this shape (retold in a made-up library domain).
In a real card every `<文件::符号>` below is an actual anchor — each branch that needs a ruling
carries its own, e.g. ② 在真卡里锚到 `catalog/service.py::restore_withdrawn_item`.
Unverified goes in as 「待查」, never as a placeholder left in place:

> **3. 自动编目遇到已有馆藏记录时怎么处理** —— 需你定：技术上都能做，这是产品语义
>
> | | |
> | --- | --- |
> | 代码实际有几种输入 | **三种**：①查无此行 ②有行且已下架 ③有行、未下架、未编目（`<文件::符号>`） |
> | ① 无需裁决 | 建新行，无歧义 |
> | ② 要你定 | 恢复那条下架记录，还是另建一条（`<文件::符号>`）？恢复＝馆员看到旧的借阅历史回来；另建＝旧历史不可见、同一本书可能有两条记录 |
> | ③ 也要你定 | 现在走同一条自动路径、做同一类不可逆动作：标成已编目后记录**永久删不掉**（`<文件::符号>`），且会把「自动导入」标记写到馆员亲手建的记录上，让页面说假话 |
> | 我的倾向 | ②③ 都不在自动路径上做不可逆动作（②另建、③只提示不改状态）；理由：两支的不可逆后果都没人确认过 |

Why the branch rows and not a longer paragraph: that ruling was originally asked in
business language (「下架的记录要不要恢复」), enumerated two of the three actual branches, and
had to be re-made after a later review round found that the third was doing the same
irreversible thing (2026-08-07). Prose describing the same choice
does not surface a missing branch; a branch row does — which is why the example above marks
all three, including the one that needed no ruling.

## Intake Review

Fixed return location for the two base intake agents. Store conclusions and
disposition, not full transcripts or the temporary review bundle. Standard cards skip
card review (2026-11-08) and write a single `n/a` line here:

- `card-reviewer`: verdict (`通过` / `有条件通过` / `阻塞`), finding count,
  addressed count, retained items with reasons, and return completeness
  (`normal` / `partial` / `none`).
- `gapfinder`: disposition status (`complete` when every finding was filled,
  answered, or rejected with reason; otherwise `incomplete`), counts (incl.
  `to_user` = entered the batched questions; `material` = changed acceptance
  criteria/scope/scenarios/tier or voided the task), return completeness, **and a
  one-line-per-finding disposition list** (category 事实/问题/维度 + one-line
  summary + disposition: 回填位置 / 用户's answer / 拒绝+理由). The list is the
  retro's audit trail for gapfinder value (2026-07-27); full transcripts stay
  excluded. It has no verdict because it does not decide whether the card may
  proceed; `returned` separately records whether the agent output itself was complete.
- Final-card rerun: `not required`, or the material scope-change reason and result.

## Delivery & Suggested Routing

- Suggested risk path: lightweight / standard / high-risk
- Need branch / commit / PR: yes / no
- PR audience or reviewer concerns:
- Documentation needed: yes / no
