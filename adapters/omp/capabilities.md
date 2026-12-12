# omp 接入层：能做到什么、做不到什么

不支持：回执里没有主模型（session_start 无模型字段）；敏感文件保护未接

（上一行由 `session-start.sh` 读进回执，保持一行。）

## 挂载

`install/install.sh` 写 `<工作区>/.omp/config.yml`，omp 启动时自动读取，其中的 `extensions:` 指向 `adapters/omp/dev-flow.ts`（所以改扩展不用重装）。在工作区里直接运行 `omp` 就挂上了，不影响别的工作区和全局配置（omp 18.11.3，2026-11-08 实测）。不放进 `.omp/extensions/`：omp 扫描这个目录时跳过 git 忽略的文件，同日实测。审查进程用 `--no-extensions` 排除扩展。

| omp 事件 | 做什么 | 级别 |
|---|---|---|
| `tool_call`（bash） | 交给 `ship-gate.sh`，带上 bash 工具自己的 `cwd` 参数 | 硬 |
| `tool_call`（eval） | 代码里有 push / PR / merge 命令（shell 文本或参数数组）就拦 | 硬（文本匹配） |
| `tool_call`（github） | 整个拦掉 | 硬 |
| `session_start` | 写回执，并在 omp 底部状态栏常驻显示一行 | 提醒 |
| `before_agent_start` | 每轮注入 checklist，只给设置活动卡的会话（传会话 id；`active-card.sh` 从 bash 的 `PI_SESSION_ID` 记下定卡会话。2026-12-02 实测：bash 的 `PI_SESSION_ID`、扩展 `session_start` 拿到的 id 都等于会话文件的 id；每轮注入传的是同一个 `getSessionId()`，只有 `tests/test-omp-adapter.sh` 的模拟 ctx 覆盖，没在真实会话里端到端跑过） | 提醒 |
| `session_stop` | 转给项目的 stop hook，退出码 2 时让模型续跑 | 项目定 |
| `tool_result` | 转给项目的 post-tool hook | 项目定 |

项目配置（模板是 `overlay.yml.tmpl`）：`extensions` 和做危险命令黑名单的 `bash.patterns`。开工入口是手动运行 `/skill:dev-flow <任务>`，skill 再运行 `scripts/flow-start.sh`；会话开始时不加载规则。omp 认 `disable-model-invocation`：2026-11-09 实测，没有它时模型会在没点名的情况下自己启动流程，加上后不会。

## 能力清单

| 保证 | 状态 | 证据 |
|---|---|---|
| push 前核对指纹、封锁开关 | 支持：bash 工具（含 `cwd`、`async`、`pty` 参数）、`task` 子代理里的 bash、eval 里的内层 `tool.bash`、eval 文本拦截、github 工具整拦 | 2026-11-08 真实 omp 18.11.3（临时仓库 + 本地裸仓库，deepseek-v4.1-flash）：以上入口的无指纹 push 全部被拒、远端没有分支，记录指纹后同样的 push 成功。`cwd` 跨工作区 2026-11-01 实测。github 工具按名字拦，没有实跑 |
| merge 需人逐次确认 | 支持：门禁放行，`bash.patterns` 对 `gh pr merge*` 弹窗（`prompt`）；eval 按文本拦 | `overlay.yml.tmpl`；eval 拦截 2026-11-08 真实 omp 实测。`gh api` 合并接口不在 `bash.patterns` 里，是否弹窗未核实 |
| 跨工作区 push | 支持：门禁读 `cwd` 参数 | `tests/test-ship-gate.sh` |
| 危险命令黑名单 | 支持，按文本匹配；`/usr/bin/...` 绝对路径能绕开 | 旧流程实测 |
| 敏感文件 | **不支持**（旧流程里的路径保护扩展没并进来） | — |
| 需要确认的命令 | 交互会话支持；`omp -p` 下 prompt 直接失败 | 旧流程实测 |
| 每轮 checklist | 支持 | 旧流程实测：`before_agent_start` 能注入 |
| 回执 + 开工自检 | 支持：回执写文件并显示在底部状态栏，不进模型上下文；自检在 `flow-start.sh` | 2026-11-08 真实 omp 确认状态栏显示；2026-11-09 实测，回执进上下文时模型会自己启动流程 |
| 收尾残留 | 由项目配置决定 | 旧流程实测：`session_stop` 返回 block 能续跑 |
| 独立审查 | 支持 | `review-dispatch.sh`，与驱动工具无关 |
| 记录主模型 | **不支持** | `session_start` 事件里没有模型字段（旧流程实测）；handoff 和度量里记模型，拿不到写 null |
| 记 token 和等人时间 | 支持；美元成本写 null（记录里没有 API 标价），权限弹窗的等待算在 agent 时间里 | 按 `PI_SESSION_ID` 读会话记录（格式没有官方文档，2026-12-12 按 omp 19.0.0 的真实文件核对）；`tests/test-session-cost.sh`、`tests/test-suite-ack.sh` |

**已知限制**：eval 里直接起进程（`Bun.spawnSync` 等）靠文本匹配，把命令字符串拼接起来能绕过。这条规则防误操作，不防有意绕过。

## 注意

- 读 GitHub REST API 也可直接用 `gh api` 或 `<flow>/scripts/gh-get.sh <endpoint>`（强制 GET、参数走白名单）；omp 项目配置已不再对 `gh api *` 弹窗（PR 写与 merge 仍由 `ship-gate.sh` 硬拦截）。不要为了改规则去写 `bash.patterns`（`cfg://bash/patterns/save` 会写进全局配置）。
- omp 的全局入口 `~/.omp/agent/AGENTS.md` 如果把某些工作区路由到别的开发流程，在装了本流程的工作区里它照样生效，模型可能同时被引向那套流程。开工回执要求忽略它；看到模型去读那套流程的规则文件，说明这一条没压住。
