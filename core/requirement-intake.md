# Requirement Intake

Turn raw tester/PM feedback (a free-text description plus screenshots) into a
structured, file-backed requirement card. Use this when the user hands over
informal feedback and wants it shaped before any planning or coding.

Output language: write the requirement **card** in Chinese (repo docs default to
Chinese). This process file stays English to match its sibling workflow files.

## When to use

- Input is informal: a paragraph of description, a bug report, and/or screenshots.
- The user wants it captured as a file, not just discussed in chat.

Skip the heavy path for tiny, unambiguous fixes — shape those inline.

## Storage layout

All cards live under the project's card root `<cards>` (the project
configuration's `DEVFLOW_ARTIFACT_ROOT`), shared by every worktree of the
project and outside the project's git — runtime working files that never reach
the team repository. Solution cards live under `<cards>/solutions/`.

```
<cards>/requirements/
  README.md                              layout rules (authoritative)
  INDEX.md                               index table (a view, regenerated)
  <YEAR>/<PREFIX>-<YEAR>-<NNNN>-<slug>/
    requirement.md                       the card (with frontmatter)
    assets/                              screenshots / evidence (create if any)
```

The blank card template lives in the flow repo:
`<flow>/core/templates/requirement.md`. Copy from there when
starting a new card.

- **ID** `<PREFIX>-<year>-<4-digit sequence>`; `<PREFIX>` is the project
  configuration's `DEVFLOW_CARD_PREFIX` (default `REQ`); sequence is per year. To assign, run
  `<flow>/scripts/req-index.py --next-id` (no manual scanning).
- **Slug**: short kebab-case derived from the title.
- **One folder per requirement** so the card and its images stay together and can
  be archived or deleted as a unit. Create `assets/` only when there is evidence.
- **INDEX.md is a view, not the source of truth.** The cards' frontmatter is the
  source; after any add or status change, regenerate INDEX with
  `req-index.py`. Never let them disagree.

## Pre-analysis artifacts (`需求定稿.md` & `代码事实.md`)

When a pre-analysis pass (such as `req-analysis`) has already created a card folder for this task containing `需求定稿.md` and/or `代码事实.md` (frontmatter schema defined once by the producer):

- **Read regardless of tier**: if a card folder with non-superseded artifacts already exists for the task, read and reuse it even if the task is classified as Light — do not ignore an existing card folder.
- **Respect invalidation**: if a file's frontmatter carries `status: superseded`, treat it as obsolete and run normal intake from the raw requirement.
- **Inherit finalized scope**: take an active `需求定稿.md` as the authoritative requirement input and inherit its 「验收清单」 line by line into Test Scenarios (see "Test scenarios" below); do not re-ask settled items.
- **Treat `代码事实.md` as a map, always verify against current master code**:
  1. Align against the upstream base (`git fetch`, same as `workflow.md` step 2) and run `git diff <base_sha>..<base> -- <files>` using the `base_sha` and `files` list from `代码事实.md` (never judge staleness by whole-repo SHA).
  2. Re-read and update every file that changed in that diff.
  3. **Even when the diff is empty**, still read the relevant code paths and adjacent entry points on the latest base using the `文件::符号` anchors as a map — another commit outside `files` (shared helper, schema, route) may still affect behavior. Never blindly trust a snapshot without reading current code.
- **Inheritance does not skip review**: High-risk tasks still run step 5 (`card-reviewer` + `card-gapfinder`) on the resulting card.

## Intake steps

The single guiding principle: **用户 is asked once, not twice.** Every source of
open questions (your own gaps, reviewers' findings, gapfinder's blind spots)
funnels into ONE batched list per intake — no drip-feeding, no second round on a
diff of the earlier round.

1. Read the feedback and every screenshot. Extract the concrete facts you can see
   — screen, role, control labels, error text, numbers, states. Assume the future
   reader of the card will NOT have the image.
2. Map what you have onto the card fields (`requirement-template.md`). Mark every gap.
3. Investigate the codebase to close gaps you can answer yourself (affected files,
   current behavior, sensitive flows). Do not ask what the code already answers.
   If it will not fit one card, follow `core/task-split.md`.
4. **Create the card folder first, then compose the provisional draft bundle**
   (用户 2026-09-03: 「所有和任务相关的文件都要放任务卡目录」). Assign the ID with
   `req-index.py --next-id --claim <slug>` (2026-09-05: the `--claim` form claims
   the number atomically via a slug-independent `.claims/` marker and creates
   `<cards>/requirements/<year>/<PREFIX>-<year>-<NNNN>-<slug>/` in one step — the bare
   `--next-id` is read-only and two parallel sessions both got the same number on 2026-09-01),
   with a skeleton `requirement.md` (`status: 待确认`) and a `checklist.md` copied
   from `templates/checklist.md` (fill its 代码审查 row with the one review the session
   receipt names, and compare with the repo rules per `core/review.md` step 7), then run `<flow>/scripts/active-card.sh set <card-dir>` so
   the per-turn injection (each adapter wires it) shows the checklist every turn. From this moment
   **every task artifact lands in that folder**: 决策文件 / 设计稿 (`决策文件-vN.html`; each
   revision bumps the version in the file name and subtitle and replaces the previous file,
   per `core/design-mock.md`), screenshots and drill scripts
   under `assets/`, a copy of any
   reviewer input bundle. Never the tool's session scratchpad, never `/tmp`. The old rule (no ID before 用户 answers) was there to avoid abandoned
   folders; 用户 ruled the discussion trail itself is a decision asset worth keeping —
   an aborted intake sets `status: 已作废` and stays, and only a folder with nothing
   in it gets deleted. The bundle content is unchanged: target worktree root, task goal,
   raw feedback verbatim, screenshot facts and source paths, code facts already
   verified, provisional card text, known gaps, and non-goals. Mark unknowns
   `TBD/待 用户 确认`; never invent values to make the draft look complete.
   - **Default: inline it in the dispatch prompt.** The bundle is text you authored in
     your own context; writing it to disk only to have the agent `Read` it back is a
     pure round-trip — one extra tool call, one extra cleanup point, no gain. This is
     the trunk contract's first-listed channel (`review.md` "Reviewer invocation
     contract"), not an exception.
   - **Write a file only when inlining is impractical** (very long transcriptions /
     many artifacts). Then write it into the card folder (`assets/card-review-bundle.md`)
     — that is its permanent home now. The dispatcher's own transport copy (under
     `<state>/transport/`) is written by the script and is not a place for
     hand-authored task files.
5. Review the DRAFT: for High-risk cards, dispatch the two base
   agents in parallel with the **identical bundle** (same inline text, or the same
   exact file path when one was written). Standard cards skip this step (理由 §T.6;
   no bundle; "Intake Review" records `n/a`).
   - `card-reviewer`: inspect only what the draft already states — incorrect
     restatement, unsupported concretization, and internal contradiction.
     **状态信息单一来源（用户 2026-09-05 拍板，第 6 期复盘）**：需求卡里的
     阶段/版本/轮次状态只在 `checklist.md` 维护一份，`requirement.md` 只留
     `status` 枚举值 + 一句「过程状态见 checklist.md」；状态句不写轮次号、版本号
     （写「最终确认轮进行中」，不写「r5 待过」）；「轮次与状态叙述不算不一致项」已写进
     `core/roles/card-reviewer.md`，派发词不用再带（一张卡八轮的教训）。
     **卡审出口（2026-09-18 第 7 期复盘）**：同一 role 从第 3 轮起，若整轮没有「纠正事实」类
     finding（全是范围措辞边界 / 状态同步 / 来源引用），**且** checklist 的「符号锚点核验」行已核销（`scripts/checks/symbol-anchors.py` 跑过、零命中项已回查）——没有这道独立核验不许停派，因为「本轮没有事实 finding」不等于「卡内事实没有错」；两条都满足才停止重派，余项随 Open Questions 一起交 用户；
     停派不是通过，卡保持 `待确认`。与步骤 4 方案审的两轮出口同构。三张卡分别八轮 / 七轮 /
     五轮，第三轮起全是「AC 把待裁 OQ 的一个分支写成了已承诺」——写卡侧的对策在
     `requirement-template.md` Acceptance Criteria（与待裁问题有交集的判据写条件式、量词要证据）。
   - `card-gapfinder`: inspect only what the draft omits — source facts not
     carried over, unresolved questions, and missing dimensions.
   - Each role's canonical brief lives under `<flow>/core/roles/`.
     Dispatch every applicable role per the `review.md` Reviewer invocation
     contract: one `<flow>/scripts/review-dispatch.sh` call per role. There is no
     automatic fallback to the driving tool's own native agents.
     Do not replace a named role with a generic reviewer while it is available.
   - A normal card-reviewer return contains all four
     required sections, including the terminal Verdict section. A normal gapfinder return contains all four required sections; it
     does not return a verdict or status. Missing/truncated sections are `partial`:
     recover per the `review.md` Reviewer invocation contract (one retry — re-run
     the same dispatch with the missing sections named). If it is still incomplete, stop intake and report it instead of
     silently continuing.
   - Fix every valid blocking finding before step 6.
   - **Multi-model blind panel**: not part of this step. A split plan runs it per
     `core/task-split.md`; anything else only when 用户 names it. Roles, file layout
     and prompts: `panel-review.md`.
6. **回源 before asking** (用户 2026-11-06). Every candidate item — your gaps from
   step 2, reviewer findings that seem to need 用户, gapfinder's open questions — first
   gets looked up, in this order: (a) **the raw requirement**: every non-empty field,
   comment, attachment and screenshot of the task source; (b) **existing feature
   descriptions**: the project's business baselines and current code behavior
   (verified per `workflow.md` step 2); (c) **related features**: linked / parent work
   items, their requirement docs, and the related-item sources the project
   configuration names. The lookup only collects facts — what the requirement says, what the product
   does today, what related items say — each with its citation (field name / doc /
   `文件 + 符号`). It does not settle an item by itself: current behavior in particular
   never answers 「what should the new requirement do」 on its own. Each item is then
   placed by these questions, in order (用户 2026-11-18: one task's first prototype carried 15 open items and its readers found it too heavy; 用户 2026-11-20:
   a later version of it still had six confirmation cards; once the requirement-silent behaviors with a definite current behavior were kept as-is, two were left. Second occurrence of the same mistake):
   1. **Does the requirement name this behavior?** (a row, dialog, status card or
      sentence covers it, or 用户 has ruled on it.) If it states the behavior
      unambiguously → **有依据**. If it names it but leaves it open — it reads two
      reasonable ways that differ in who may act, who decides whether money moves, how
      much, or when it moves (e.g. which event a deadline counts from); or it conflicts with current behavior without saying which wins; or two
      sources still contradict each other after the lookup → **要裁决**. A requirement
      that explicitly replaces current behavior is not a conflict to ask about.
   2. **Not named: does the current product have a definite behavior, and does keeping
      it break nothing the requirement explicitly demands?** Then → **照旧**, even when
      it touches money. A broad statement that one kind of record follows another's
      rules (「X 和 Y 同规则」) names only the operations it actually covers; an
      operation that exists only for X is not thereby named.
   3. **Otherwise** — the state does not exist today (the new flow creates it), or
      keeping current behavior would break an explicit requirement that does not say
      what to do instead, or the clients (e.g. web / mobile) behave differently
      today while the requirement asks them to match without saying which side wins
      (one scope item for the whole task, decided once, not re-asked per feature) —
      sort by the cost of a wrong guess: it changes a money flow or its timing, needs a
      business number (deadline, threshold, amount) or is expensive to undo →
      **要裁决**; none of these → **建议**. Never present these as current behavior.
   What each tier does:
   - **有依据** — into the card with its citation. Where it replaces current behavior,
     show it as a 「请知悉」 notice (what changes, for whom, before → after).
   - **照旧** — keep that behavior. Show it in the artifact as 「本期照旧」 with the
     concrete result (who sees what, where the money goes), so the reader can object;
     it does not go on the list.
   - **建议** — decide it yourself and show it in the artifact tagged 「建议」 with a
     one-line reason (the reviewer sees it and can overturn it). It does not go on the
     list. Never tag a 建议 item as coming from the requirement or the current product.
   - **要裁决** — only this tier goes on the list.
   A sensitive surface (High-risk trigger words) does not by itself put an item on the
   list. A sensitive behavior the raw requirement explicitly asks for is done and shown
   as a 「请知悉」 notice (what changes, for whom, before → after), not asked. One it
   does not ask for is placed by the questions above like any other item.
   If nothing is left, there is no stop: go straight to step 7. Otherwise merge
   everything 用户 must answer into ONE numbered list, write it as a decision file
   (`决策文件-vN.html` in the card folder, via the `decision-doc` skill when the tool has
   it; Light, which has no card folder, asks in the chat with the same per-item shape),
   tell 用户 the path, and stop. Order by importance. Do NOT ask twice;
   do NOT split across turns. Reviewer findings that don't need 用户 (fix them
   yourself in the card copy) and gapfinder blind spots you accept (fold into the
   card) don't go on the list.
   - **Per-item shape (2026-08-25).** Four fields per item, in this order — worked example:
     `requirement-template.md` "Open Questions":
     1. **问题** — one line.
     2. **现状** — what the code does today, anchored `文件 + 符号名` (function / class /
        enum / table). Mandatory. Greenfield form: 「代码里现在没有这个行为」.
     3. **分支** — when the question touches an existing code path, every branch that path
        actually has, each marked 要你定 / 无需裁决. `n/a` for a pure product-semantics or
        greenfield ask; never manufacture branches to fill it.
     4. **选项各自影响到谁**, then **your recommendation — last, never first**.
     Two prohibitions:
     - **Never fabricate an anchor to fill a row.** Unverified goes in as 「待查」, not as a
       conclusion — `design-mock.md` has the same rule for its 判据表, and a fabricated
       anchor in a ruling artifact is more expensive than in prose.
     - **A negative assertion anywhere in a 现状 row owes complete-search evidence**
       (`workflow.md`) — 「只有一处调用」「没有别的入口」「这个分支不存在」「代码里现在没有这个
       行为」 (the greenfield form is itself a negative assertion). That is the class all
       three wrong factual claims in the 2026-08-13 session belonged to.
     - **Why this shape.** 用户's report: items of a few sentences each are undecidable on
       modules he does not know. What makes a ruling possible is 逐条对照, not a longer
       explanation — hence facts first, recommendation last; an item that has only the
       business-language column is not sent. One card's finding was itself wrong and survived
       seven of 用户's review rounds plus a three-model blind panel because no reviewer had
       the 现状 fact in hand.
     - **Anchor unit.** 文件 + 符号名 is mandatory; 行号可加，不可替代符号, so 用户 can jump
       straight to the spot. The symbol stays mandatory because the batch is composed
       before step 3 cuts the branch, so line numbers drift.
     - **Relation to gapfinder.** Its contract already supplies 「问题 + 猜错的后果 + 建议默认
       答案」 (`<flow>/core/roles/card-gapfinder.md`); fields 2 and 3 are the ones it does not.
     - **Scope.** Transport-independent: this shape governs every batch that asks 用户 to
       rule, including inline Light-tier asks that skip this procedure's heavy path (top of
       this file) and rulings handed over mid-task (`workflow.md` step 4's solution-review
       exit).
   - **Decision-file presentation (2026-11-18).** The four fields are what each item must
     carry; how a decision file shows them to non-technical readers (product, leader) is
     the `decision-doc` skill's job: a concrete story with names and amounts, options as
     rows with one column per affected party, the lean last with 「如果我的前提错了，选
     X」, code anchors folded out of the reading path, 建议 items and 「请知悉」 notices in
     their own sections, and — when the task already has a prototype — each option
     playable in it plus a copyable answer box.
   - **No silent-consent default.** Never write 「你不回答我就按 X 做」. A default that
     fires on silence turns 「看不懂先跳过」 into approval, and 2026-08-11 root cause 2
     (「闸门只对『问题的存在』触发」) is the same failure one layer down. gapfinder's
     「建议默认答案」 stays a proposed answer awaiting confirmation, not a default — when
     transcribing it into the batch, call it 「我的倾向」 and drop the word 默认, so the
     two senses cannot blur.
     Scope (用户 2026-11-18): this binds the 要裁决 tier. A 建议 item is not a default
     waiting on silence — it is a decision already taken and visibly tagged in the
     artifact; a prototype or requirement doc goes to review, and the review is where it
     gets overturned. Code written on a sensitive path still waits for every 要裁决
     answer.
   - **Phrase it so business knowledge can answer it — do not use that as a filter.**
     用户 rules on product/business intent; module knowledge is yours to supply, not his
     to acquire. So an item whose premise currently requires reading the module is not
     thereby yours to decide: supply the 现状 rows until business knowledge suffices, and
     ask. Which items you decide alone is set by the tier questions
     above, not by how hard the item is to phrase.

   - **Temp cleanup.** The dispatcher deletes its own transport directory when it exits
     (`core/review.md`), so the caller cleans nothing; bundles and every other task artifact
     live in the card folder and are never cleaned up.
7. After 用户 answers — or right after step 6 when 回源 left nothing to ask, in which
   case you set `status: 已确认` yourself without waiting for 用户: turn the skeleton card created in step 4 into the final
   candidate card (paste raw feedback verbatim into "Raw Feedback"; fill "Test
   Scenarios" gated by "Affected area"; incorporate every answer; update
   `checklist.md`'s 当前阶段 row). Images stay in `assets/`; keep `status: 待确认`
   until the disposition below is complete.
   - **Rerun trigger.** Rerun card-reviewer+gapfinder on the candidate card only when
     用户's answers materially changed scope (new affected area, changed sensitive
     flow, new acceptance criteria). Copy edits, TBD→value fills, and clarifications
     within the existing scope do not trigger a rerun.
   - A material scope expansion starts one new **delta intake batch**: merge only
     the newly introduced 用户-only decisions into one list and ask once. This is
     not a repeat of the original batch because its scope did not exist then. Do
     not re-ask settled items. Keep the card `待确认` until every rerun finding has
     been fixed, answered, or explicitly rejected with a reason; rerun again only
     if the delta answers materially expand scope again.
   - Then set `status: 已确认`, clear Open Questions, and regenerate `INDEX.md` with
     `<flow>/scripts/req-index.py` (it validates frontmatter enums
     — fix warnings). This pair is the branch/plan gate downstream (`workflow.md`
     step 3 refuses a pending card or unresolved Open Questions). Fill the fixed
     "Intake Review" section: card-reviewer verdict/disposition; gapfinder status
     `complete` only when every finding has a recorded disposition, otherwise
     `incomplete`; return
     completeness; and final-card rerun result. Keep conclusions
     plus gapfinder's one-line-per-finding disposition list (category + summary +
     disposition — the retro's audit trail, 2026-07-27), not full subagent
     transcripts or the temporary bundle.
8. Hand off to `workflow.md`: the tier matrix drives branch / plan / execute. The
   card's "建议路由" and "涉及敏感流程" feed the tier choice.

## Split-plan derived cards（伞卡拆分的子卡，2026-08-22 复盘）

Sub-cards are snapshots: later rulings and review dispositions flow back into
the split plan, never automatically into the cards that quoted it. Two rules,
one at each end of that gap (this period: a card one version stale with four
substantive conflicts, another 7 days stale reopening a protection item):

- **At card creation/adoption**: copy the split plan's actual current version
  into the card's Lifecycle Checklist row (`requirement-template.md`). The
  matching check lives there — 开工第一步 compare against the file, the file
  wins, align the card on the spot.
- **When retracting or re-judging a finding already written into cards**: a
  retraction is more expensive than an addition — downstream artifacts were
  written against it. Immediately grep the finding's id and its conclusion
  wording (e.g. 「3 处」「ARCHIVED」), fix every hit in sub-cards and
  contract notes; whatever cannot be fixed now gets listed on the split
  plan's own line as 「以下工件仍是旧口径: <清单>」.

## Screenshots

- The user may paste images into chat or drop files into the card's `assets/`.
  Read them either way (the Read tool renders images).
- In the card, for each image: embed it when a file exists
  (`![说明](assets/01-xxx.png)`) **and** transcribe its key facts to text. The
  text transcription is mandatory — it keeps the card self-contained for future
  sessions or agents that will not see the original image.
- If the user does not want files saved, transcribe to text and note
  "(原图仅在对话中)".
- For screenshot-backed or tester-reported visible UI bugs, include a UI
  reproduction scenario in "Test Scenarios". If login, data, permission, or
  environment blockers prevent reproduction, record the blocker and keep the UI
  result `pending / unverified`; do not replace it with API-only evidence.
- For search or filter feedback, fill the search/filter semantics checklist in
  `requirement-template.md` (exact query, searchable fields, matching mode,
  normalization, empty state, pagination/sorting).

## Test scenarios

Shaping the card includes proposing the tests that will prove the change. Fill the
card's "Test Scenarios" section, gated by "Affected area":

- Test layers (for example backend tests and UI checks) and where existing
  tests live are defined by the project configuration.
- When the requirement source carries a 「验收清单」 (for example a finalized
  requirement from a requirement-analysis pass), inherit its rows into Test
  Scenarios line by line instead of re-listing them; otherwise list the
  comparison rows yourself per `verification.md` "两种比较".
- Derive scenarios from the acceptance criteria; for bugs the reproduction is the
  first scenario that must flip from failing to passing (the UI oracle; evidence
  capture points are defined in the project's UI bug gate). For Standard/High-risk
  changes that alter backend behavior, apply the failure-scenario floor in
  `requirement-template.md` "Test Scenarios" (success + each applicable failure
  mode per changed behavior point; inapplicable modes marked `n/a`). Standard
  cards also record that section's dimension scan.
- For each scenario, first locate an existing test (search where the project
  configuration says tests live) and reference it if covered (reuse); otherwise
  name the target file to author and commit as a regression. UI scenarios run
  live; when the project keeps reusable UI checks (specs, runbooks), record the
  path in the card.
- Cross-stack: at least one UI scenario must walk the changed contract field so the
  live run catches a producer/consumer mismatch.

Authoring vs running: intake writes the scenario descriptions and the
reuse-or-author decision into the card. Running them (reuse existing, or
write-then-run) happens at implementation/verification time under `verification.md`
and the project configuration; record outcomes (pass/fail + evidence) back into the card.

Test accounts: sources and role-verification rules live in the project configuration. Never
persist credentials in cards, repository files, or PR bodies — record only the
role, account source, and any login blocker.

## Status lifecycle

Track status in the card frontmatter (surfaced in INDEX), not by moving folders:

`待确认` (open questions remain) → `已确认` (ready to build) → `开发中` →
`已完成` → `已作废`。`待 CI` 仅用于用户明确要求等待、且尚未观察到结论的任务，不是默认必经状态。

**「已完成」的判据 = PR 已创建或更新且既有收尾完成；默认不等 CI**（用户 2026-11-27 暂停自动等待，细则见 `ship.md`）。**不是**「CI 已通过」或「PR 已合并」——
卡状态是 用户 的待办视图，PR 建好之后这条任务对执行会话已经无事可做，剩下的 review 与合并他在
GitHub 上做；卡停在「开发中」只会让待办列表虚高。PR 被打回、需要改代码时，那次改动本身就是新的
工作，按需要退回 `开发中` 即可。（此前这里只有枚举顺序、没有判据，于是出现过「合并后才推进」的
自行加码。）
