---
id: REQ-2026-0001
title: 文章 slug 保留词检查，手动保存 / 发布与 AI 候选共用一套规则
type: feature
status: 已完成
role: 管理员
source: 自己
priority: P3
created: 2026-12-12
sensitive: [无]
branch: feat/article-slug-reserved-words
pr: https://github.com/kaili-lab/kaili-dev/pull/1
---

过程状态见同目录 `checklist.md`。

## Raw Feedback（原始反馈原文）

> 用公开版 transmetal 的流程完成一个任务：给文章 slug 加保留词检查（docs/product/todo.md「slug 保留词」一条），手动保存和 AI 候选两条路径保持一致。保留词清单还没定，需要我拍板。

`docs/product/todo.md`「slug 保留词」原文：

> D-181 要求 slug 通过保留词检查，但现有保存路径（`src/features/article-versions.ts`）只检查格式、长度和唯一性，没有保留词表；T8.5 的 AI 候选与保存路径保持一致，也不检查。需要先定保留词清单（如路由会用到的词），再同时加到保存和候选两处。

## Background（基准 762cd15，已 fetch，与 origin/main 一致）

- Why: D-181 [定] 要求候选和手填 slug 都通过保留词检查，现在两处都没有。
- Who: 管理员（Kai Li）。
- Current behavior:
  - 手动保存 / 发布：`src/features/article-versions.ts::slugErrors` 查锁定 → 是否必填 → `SLUG` 格式 → `takenSlugs`。`admin.functions.ts::commit` 调 `saveArticle` / `publishArticle`，失败不写库。
  - AI 候选：`src/features/ai-slug.ts::parseSlugCandidates` 用同一个 `SLUG` 和 `takenSlugs` 过滤，不合格的丢弃。
  - 保留词：src / tests / tooling / drizzle / scripts 搜 `reserved|保留词|blocklist|denylist` 只命中 `tests/ai-openai.test.mjs` 一处无关描述；同法搜 `slug-taken` 有命中（阳性对照）。
  - 文章地址只有 `/$lang/writing/$slug` 和 `/writing/$slug`（`src/routeTree.gen.ts`）；同层没有其它静态路由，所以**今天没有任何合法 slug 会和路由冲突**。`admin`、`api`、`auth`、`media` 在顶层，不同层。
  - 路由库静态段优先于动态段（`router-core/src/new-process-route-tree.ts`）：以后新增 `/$lang/writing/feed` 这类页面，会盖住同名文章。slug 首次发布后锁定、没有改名和跳转（D-155 ⑥），到时补救不了。
- Desired behavior: 两条路径用同一个清单常量和判断函数。

## Scope

- In scope: 清单 + 判断函数；手动保存 / 发布拒绝；AI 候选丢弃；后台报错文字；测试；`decisions.md`、`todo.md`、`article-state-cases.md`、`requirements.md` 同步。
- Out of scope: `SLUG` 正则本身（`site-content.ts` 用它校验作品编号）；分类 / 标签 slug（`admin.ts`）；作品编号；已发布文章的 slug；改 AI 提示词；数据库约束；路由。
- Affected area: cross-stack
- Sensitive flows involved: none（用户 2026-12-12 裁决按 Standard）

## Acceptance Criteria

- A1 未发布过的文章，slug 等于清单里任一词：保存、发布都被拒，错误码 `slug-reserved`，库里内容不变。
- A2 AI 候选等于清单里任一词：不出现在候选里，其余合格候选照常返回（最多 3 个）。
- A3 只按整个 slug 完全相等判断：包含保留词的 slug（如 `search-in-d1`）在两条路径都通过。
- A4 已有任一语言发布过的文章，即使 slug 在清单里，仍可继续保存和发布（slug 已锁定，不改判定）。
- A5 后台编辑器在 slug 栏显示「这个 slug 是保留词，请换一个」，并定位到该栏。
- A6 格式、重复、锁定、必填的现有结果不变。
- 清单（用户裁决 A，13 个）：`archive` `archives` `atom` `categories` `category` `feed` `page` `preview` `rss` `search` `series` `tag` `tags`。

## Test Scenarios

维度扫描：其它入口 → 只有 `commit` 和 `generateSlugCandidates` 两个入口消费 slug 校验；存量数据 → A4 + S6；并发 → n/a（纯函数，不碰修订号）；权限 → n/a（中间件不变）；错误态 → S8；移动端 → n/a（复用现有错误行）；搜索 / 分页 / 时区 → n/a。

### Code-level scenarios（Vitest）

- S1（A1）清单逐词 × 保存 → `slug-reserved`，不返回文章。author at `tests/article-versions.test.mjs`。Result: pass（T51-V18，13 词 × 中英）
- S2（A1）清单逐词 × 发布 → `slug-reserved`。同上。Result: pass（T51-V19，13 词 × 中英）
- S3（A2）清单逐词混在合格候选里 → 只剩合格的。author at `tests/ai-slug.test.mjs`。Result: pass（13 条 drops the reserved candidate）
- S4（A3）`search-in-d1` 等含保留词的 slug → 两条路径都通过。Result: pass（T51-A11 + keeps candidates…）
- S5（A4）已发布文章沿用在清单里的 slug → 保存、发布通过。Result: pass（T51-A12）
- S6（A1）未发布草稿已存着保留词 slug，原样再保存 → 拒绝（见「建议」1）。Result: pass（T51-V20）
- S7（A6）现有 V09–V15、A05–A08 用例不改且通过。Result: pass（全部 721 个用例）

### UI scenarios

- S8（A5）新文章填保留词 slug 点「保存」→ slug 栏显示新文字，列表里没有新文章；换成正常 slug 后可保存。方式：`tests/admin-e2e/` 新用例。Result: pass（admin.spec.ts「D-198: a reserved slug…」；截图 assets/after-feed-*.png）
- 照旧对照：编辑器 slug 栏、现有错误文字、按钮 → 改前 / 改后证据。Result: pass（控件清单无差异；唯一可见变化是新报错文字，授权出处 D-198 / A5）

## Verification Requirements

- Required commands: `pnpm check`、`pnpm build`、`pnpm exec wrangler deploy --dry-run`
- 后台 Playwright `pnpm test:admin`：先备份 `.wrangler/state`，跑完恢复（用户同意）

## 建议（自己定、可否决）

1. 未发布草稿如果已经存了保留词 slug，再保存时也拒绝，和格式不合格的现有处理一致。生产库有没有这种草稿查不到（禁止连远端）；有的话只会看到报错，换词即可。
2. 新增错误码 `slug-reserved`，不复用格式错误的文字。
3. AI 候选命中保留词时直接丢弃、不提示，和重复 / 格式不合格的现有处理一致。

## Open Questions

无未决项。用户 2026-12-12 对 `决策文件-v1.html` 的回答原话：「都按倾向」。对应：
1. 保留词用清单 A（13 个，见 Acceptance Criteria）。
2. 档位 Standard。
3. 可以跑后台浏览器测试；先备份 `.wrangler/state`，跑完恢复。
「建议」1–3 已在同一条消息里说明，用户没有否决。

## Intake Review

n/a（Standard 不做卡审）

## Delivery & Suggested Routing

- Suggested risk path: standard
- Need branch / commit / PR: yes（用户已授权 commit、push、建 / 更新 PR；不含合并、tag、发布）
- 审查模型：claude:sonnet（用户点名）
- Documentation needed: yes
