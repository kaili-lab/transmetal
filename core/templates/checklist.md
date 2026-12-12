# <ID> · checklist

> 每轮注入（`<flow>/scripts/hooks/active-card-context.sh`，由各接入层挂载；指针在 `$GIT_DIR/dev-flow/active-card`），**≤ 60 行、只放状态、门禁与指针**。裁决、数字、判据、风险后果**只在 `requirement.md`**，这里写「见 requirement.md 某节」——两处副本会漂（2026-09-10 一天四次，其中一次安全后果写反）。唯一例外：最高危的一两条可全文复制，但必须标「本行是副本，权威在 requirement.md 某节，改动须同改两处」。flow 级规则由钩子作为第二段注入（`templates/checklist-rules.md`），本文件不抄。

## 当前阶段 · 下一道门

- 阶段：`intake | 待 用户 审批 | solution | build | review | ship | done`
- 下一道门（未过不许做什么）：<例：决策文件待 用户 回答 → 未答不建分支、不写方案卡>
- 档位：`Light | Standard | High-risk`；审查模型：`<点名；没点名按替补表>`（接力会话照用）

## 任务文件索引（所有任务文件只落本目录）

| 文件 | 是什么 | 状态 |
|---|---|---|
| `requirement.md` | 需求卡（契约：要什么、怎么验收；**裁决记录与专属规则的唯一副本**） | |
| `决策文件-vN.html` / `设计稿-vN.html` | 给 用户 拍板的沟通件（文件名随版本走） | |
| `assets/` | 截图、实测脚本、reviewer 输入包副本 | |
| `../../../solutions/<year>/<ID>-<slug>/solution.md` | 方案卡（Standard/High-risk） | |

## 阶段核销（规则权威 `requirement-template.md`「Lifecycle Checklist」）

| 行 | 核对时机 | 状态 |
| --- | --- | --- |
| 基准 SHA + 树龄 (standing) | 往卡里写任何「现状」事实前 | |
| 域→基线核对 (standing) | 步骤 2 读代码前：按项目配置列出的业务基线核对本任务领域，读到的写基线名，没有写「无」 | |
| split-plan 版本号（伞卡子卡必填，否则 n/a） | 开工第一步与文件比对 | |
| 本任务改动文件清单 | 任何破坏性动作前 + commit 拆 hunk 时 | |
| 符号锚点核验 | 卡 / 方案卡定稿前 `<flow>/scripts/checks/symbol-anchors.py`，零命中项回查 | |
| 失败的 oracle (standing) | 写实现前：bug 先复现红；feature 按档位矩阵 | |
| 验收判据 + 非目标复诵 (standing) | 代码完成进验证前，从卡片文件重读 | |
| Test Scenarios 逐行核销 (standing) | 验证阶段逐行 pass/fail/skip+原因 | |
| 可见变化对账（命中 `verification.md`「两种比较」时，否则 n/a） | 动代码前 `visible-ack.sh start`，改前 `before`，改后 `record --after`（`verification.md`「两种比较」） | |
| 代码审查：<只写本项目跑的一种：项目审查 / code-reviewer> + 记指纹 (standing) | handoff 前跑，diff 用 `review-diff.sh` 生成，通过后 `review-ack.sh record`；commit 后不再审 | |
| PR 后收尾 (standing) | `pr-with-cleanup.sh` 收尾并报告；默认不等 CI，未验证如实说明 | |
| Reviewer 派发台账 | 下次派发前看一眼 | |
| 用户 拍板记录 | handoff 前逐条核对已体现在 diff 或显式记为未纳入 | 见 requirement.md「Open Questions / Intake Review」 |
| 运行态/临时文件登记 (standing) | handoff/收尾清点 | |

## 本任务专属规则（只写指针；用户 本会话新加或改口的规则写进 requirement.md 后在此留一行「见 X 节」）

- <YYYY-MM-DD> 见 requirement.md「<节名>」
