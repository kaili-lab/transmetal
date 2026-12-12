# 每轮注入的动作型规则（flow 级，唯一副本）

> 由 `scripts/hooks/active-card-context.sh` 作为**第二段**紧跟活动卡 checklist 注入（卡任务与 Light 任务都注入）。只放「某时刻做某动作」型的规则——第 7 期复盘（2026-09-18）按两周缺陷记录逐条对照：动作型规则注入后零复发，「写之前先想一想」型规则注入了也挡不住，后者退回 `workflow.md` 正文并改由机制承接（阳性对照、符号核验脚本、派发词）。本文件 ≤ 12 行正文，加一条须删一条或给出复发证据；退出走复盘的「规则退役候选盘点」（`templates/retro.md`）。

- 派发 reviewer 后到结论返回前，不改被审工件；要补的记别处、返回后一起改再重派（`review.md` 步骤 7）
- oracle 定稿时逐条点名需求卡 Test Scenarios 编号，说不出哪个夹具造出该形态 = 未覆盖（`templates/solution.md` Oracle 定位）
- `stage-mark.sh` 必须单独一条 Bash 调用，打点后确认输出里有 `[stage-mark]` 收据行（`workflow.md` Execution loop）
