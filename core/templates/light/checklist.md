# Light 任务 · 每轮清单（固定内容，无卡任务专用）

> 由 `scripts/active-card.sh light` 挂载，`UserPromptSubmit` 钩子每轮注入（与卡任务共用同一指针与钩子）。Light 没有需求卡和卡目录（`workflow.md` Write boundaries），任务契约——目标 / 验收 / 非目标——留在对话里的 inline `[PLAN]`，本文件不重复它。这里只放 Light **不跳过**的门；flow 级规则由钩子作为第二段注入（`templates/checklist-rules.md`），本文件不抄。任务结束 `active-card.sh clear`。

## Light 仍要过的门（交付授权与停点见 `workflow.md` 第 8、9 步；默认直通 PR，下面这几道是最后防线）

- oracle：bug 先复现红再修，红因逐条对上预期值；feature 的测试可随实现落地
- verify：最窄相关检查跑过、命令与结果写进报告；截图类 UI bug 修后复验同一可见路径
- 原文：开工 `active-card.sh raw --start <<'EOF'` 逐字记用户原话，中途补充范围的原话用 `raw` 追加
- 可见变化：命中 `core/verification.md`「两种比较」时，`[PLAN]` 列验证点（带原型再列原型对照），动代码前 `visible-ack.sh start`；改完 `surface` 定通道：`diff-audited` → 审查通过后 `record --result diff-audited`；`runtime` 或带原型 → 按该节改前改后取证、`record --after`、逐项归属
- 代码审查：diff 用 `review-diff.sh` 生成（含新文件）；项目配置声明了项目审查就只跑它，否则 `review-dispatch.sh --role code-reviewer` → `review-ack.sh --worktree <目标> record`；只有 Critical / Warning 进「批量修 → 重派」，Suggestion 记残留风险
- 到 PR 后：`pr-with-cleanup.sh` 收尾并报告；默认不等 CI，未验证如实说明
