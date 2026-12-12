---
id: <PREFIX>-<year>-<NNNN>   # 前缀是项目配置的 DEVFLOW_CARD_PREFIX；与卡目录名一致
title: <一句话标题>
type: bug | feature | ux | tech-debt
status: 待确认
role: <项目配置列出的用户角色> | 多角色
source: 测试 | 产品 | 运营 | 自己
priority: P0 | P1 | P2 | P3
created: <YYYY-MM-DD>
sensitive: [无]   # 或项目配置 High-risk 触发词的子集
branch:
pr:
---

需求卡回答的问题：**要什么、验收标准怎么判**。方案卡（`<flow>/core/templates/solution.md`）回答「怎么解」，别提前写进这里。
字段规范权威在 `<flow>/core/requirement-template.md`（本文件按 spec 结构留空，字段含义/失败场景 floor/UI 分层规则以 spec 为准）。
过程状态（当前阶段、审查轮次、决策文件版本）**只在同目录 `checklist.md` 维护一份**；本卡的 `status` 只取枚举值，正文不写「r5 待过」「v3 待批」这类会过期的状态句（2026-09-05，一张卡五处副本不同步吃掉 7 轮 card-reviewer）。

## Raw Feedback（原始反馈原文）

<用户/测试的原话逐字粘贴，不润色不概括；无书面原文写"(口头任务，无书面原文)">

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
- Affected area: backend | frontend | docs | infra | cross-stack
- Sensitive flows involved: <命中的项目配置 High-risk 触发词> | none

## Acceptance Criteria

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

按 spec 的失败场景 floor 和 UI 分层规则填。删掉不适用的层，别留空节。

维度扫描（Standard 卡必填，规则见 spec「Test Scenarios」）：<维度 → 场景；维度 n/a（理由）；…>（含「其他入口和调用方」）

### Code-level scenarios（项目的测试框架）

- Scenario: <preconditions> → <call/steps> → <expected (stable codes/fields)>
  - Existing test: `<path>::<test>`（reuse）—— 或 none → author at `<path>`（测试位置见项目配置）
  - Result: pending

### UI scenarios（live, end-to-end）

- Scenario: <preconditions (role/login/data/entry URL)> → <steps> → <expected>
  - Form: 实跑；项目有可复用的 UI 检查（spec / runbook）时写它的路径（位置见项目配置）
  - Evidence: before/after 截图+snapshot 存 `assets/`
  - Result: pending

对照行（命中 `verification.md`「两种比较」触发条件时必填；需求原文带「验收清单」就逐行继承，不重列）：

- 照旧对照：<受影响区域> → 改前证据 <路径，改产品代码前取> / 改后证据 <路径> → 增删与状态变化 <逐项：授权出处 或 处置>
  - Result: pending
- 原型对照（仅当需求带原型、设计图或截图要求；否则删掉本行）：<区块 / 条件组合（断言原文要求的值）/ 设计取值（逐状态）> → <预期>
  - Result: pending

## Evidence / Screenshots

- `![说明](assets/01-xxx.png)`
- Transcribed facts from each image (mandatory):

## Verification Requirements

- Required commands:
- Required UI paths:
- Login needed: yes | no
- Test account source: documented local account | provided by user at runtime | none
- Checks allowed to skip, with reason:

## Lifecycle Checklist（生命周期核对单）

**2026-09-03 起搬到同目录 `checklist.md`**（模板 `<flow>/core/templates/checklist.md`，由 `UserPromptSubmit` 钩子每轮注入上下文）。本卡只写契约（要什么、怎么验收），过程状态不在这里重复一份——两份会漂移。规则权威仍是 spec（`requirement-template.md`「Lifecycle Checklist」）。

## Open Questions

- 未确认项。卡片停留 `待确认` 直到全部解决。
- 每条一个决策：问题一句话 · **现状是什么，锚点用 `文件 + 符号名`**（行号可加不可替代，会漂移）·
  **涉及的代码路径实际有几个分支、每个标「要你定 / 无需裁决」**（纯产品语义或新增行为写 `n/a`，
  不要硬造分支）· 选项各自影响到谁 · 我的倾向放最后。
  不写「不回答就按 X 做」。样例见 `<flow>/core/requirement-template.md`「Open Questions」。

## Intake Review

<!-- Standard 卡不做卡审：整节只写一行 `n/a（Standard 不做卡审）` -->
- card-reviewer: verdict `通过 | 有条件通过 | 阻塞`; findings `<N>`; addressed `<N>`; retained `<N + reason>`; returned `normal | partial | none`
- gapfinder: status `complete (all findings disposed) | incomplete`; findings `<N>`; to_user `<N>`; material `<N>`; addressed `<N>`; returned `normal | partial | none`
  - 逐条处置（复盘审计用，一行一条）：
  - [事实|问题|维度] <一行摘要> → <回填位置 / 用户 拍板结果 / 拒绝+理由>
- Final-card rerun: `not required | <reason + result>`

## Delivery & Suggested Routing

- Suggested risk path: light | standard | high-risk
- Need branch / commit / PR: yes | no
- PR audience or reviewer concerns:
- Documentation needed: yes | no
