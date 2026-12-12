# Antigravity (agy) 接入层：能做到什么、做不到什么

不支持：危险命令黑名单与敏感文件保护未接；默认沙箱会拦截工作区外脚本执行

（上一行由 `session-start.sh` 读进回执，保持一行。）

## 挂载

`install/install.sh` 写 `<工作区>/.agents/hooks.json` 的 `"dev-flow"` 块（保留文件中其它具名 hook），Antigravity 启动时自动发现并加载，不影响其它工作区和全局 `~/.gemini/config/`。所有事件由 `adapters/agy/hook.py` 桥接到核心脚本：

| Antigravity 事件 | 做什么 | 级别 |
|---|---|---|
| `SessionStart` | 交给 `scripts/hooks/session-start.sh --tool agy`，通过 `metadata.user_markdown` 仅向用户展示回执（`systemMessage` 为空，不进模型上下文） | 提醒 |
| `PreToolUse`（`run_command`） | 转成 Claude PreToolUse 形状交给 `scripts/hooks/ship-gate.sh`，退出码 2 返回 `decision: deny` | 硬 |
| `PreToolUse`（`mcp_.*\|call_mcp_tool`） | 规范化工具名后交给 `scripts/hooks/mcp-gate.sh`；对携带 `commands` / `verify` 的 MCP 工具（如本地批处理插件）逐条交给 `scripts/hooks/ship-gate.sh` | 硬 |
| `PreInvocation` | 在每轮首次调用（`invocationNum == 1`）交给 `scripts/hooks/active-card-context.sh` 注入活动卡 checklist | 提醒 |
| `PostToolUse`（`*`） | 转发给 `scripts/hooks/project-hook.sh post-tool` | 项目定 |
| `Stop` | 非取消/非续跑态下转发给 `scripts/hooks/project-hook.sh stop`，退出码 2 返回 `decision: continue` | 项目定 |

开工入口：手动运行 `/dev-flow <任务>`，skill 再运行 `scripts/flow-start.sh`。skill 由 `install/link-skill.sh` 写到 `~/.agents/skills/dev-flow`，agy 从 1.5.16 起读这个目录（依据 `agy changelog`，更早的版本没测），不用另建链接；`~/.gemini` 下有同名 skill 时以那份为准。2026-12-12 用 agy 1.5.29 无头模式（`-p`）在临时 HOME 里实测：注册后 `/dev-flow` 展开成这个 skill，没注册时不展开；agy 认 `disable-model-invocation`，模型列不出这个 skill，去掉该行后能列出，所以模型不能自己触发，口头要求它「用 dev-flow skill」也不可靠。

## 能力清单

| 保证 | 状态 | 证据 |
|---|---|---|
| push 前核对指纹、封锁开关、跨工作区 | 支持：`run_command` 及携带 `commands` / `verify` 的 MCP 工具均经 `ship-gate.sh` | `tests/test-agy-adapter.sh`、`tests/test-ship-gate.sh` |
| merge 需人逐次确认 | **未核实**：`ship-gate.sh` 已不拦 shell 合并，agy 是否逐次弹窗没测过；MCP 合并工具由 `mcp-gate.sh` 拒绝 | `tests/test-agy-adapter.sh`（只测 MCP 拒绝） |
| MCP 工具写 PR / merge | 支持：兼容 `call_mcp_tool` 与 `mcp_<server>_<tool>` 单下划线命名 | `tests/test-agy-adapter.sh` |
| 危险命令黑名单 | **不支持**（Antigravity 无项目级命令黑名单配置，依赖默认沙箱与审批） | — |
| 敏感文件 | **不支持** | — |
| 需要确认的命令 | 依赖 Antigravity 默认审批与沙箱机制 | — |
| 每轮 checklist | 支持：`PreInvocation`（`invocationNum == 1`）注入 `systemMessage` | `tests/test-agy-adapter.sh` |
| 回执 + 开工自检 | 支持：回执写 `$GIT_DIR/dev-flow/receipt` 并经 `user_markdown` 展示，不进模型上下文；自检在 `flow-start.sh` | `tests/test-agy-adapter.sh`、`tests/test-install.sh` |
| 收尾残留 | 由项目配置决定：`Stop` 返回 `decision: continue` 触发续跑 | `tests/test-agy-adapter.sh` |
| 独立审查 | 支持 | `scripts/review-dispatch.sh`，与驱动工具无关 |
| 记录主模型 | 支持：`SessionStart` 负载含 `modelName` 字段，写入回执 | `tests/test-agy-adapter.sh` |
| 记 token、成本和等人时间 | **不支持**：没有接会话记录的解析，这几项写 null；总用时和阶段用时照常 | — |

## 注意

- **PreToolUse 放行语义**：按 [Antigravity Hooks 文档](https://antigravity.google/docs/hooks/#pretooluse)，`PreToolUse.decision` 为必填字段；`hook.py` 放行时返回 `{"decision": "allow"}`（交还下一个 hook 或宿主默认权限/沙箱策略，不会像 `"auto_approve"` 那样越权跳过确认）。门禁脚本自身异常/超时时，普通命令与 push 按契约 fail-open 并写审计，merge 命令及 merge 类 MCP 工具 fail-closed 返回 `deny`。`hook.py` 整体门禁预算为 15s（小于 `hooks.json` 的 20s 宿主超时），避免串行检查拖到被宿主强杀。
- **沙箱边界**：Antigravity 默认沙箱只允许访问当前工作区、artifact 目录和 `/tmp`，从终端直接执行工作区外的 `<flow>/scripts/*` 会报 `operation not permitted`，需要按需放行（`BypassSandbox`）或将流程目录加入白名单；生命周期 hook 进程由宿主直接拉起，不受终端沙箱限制。
- **后台命令超时**：`run_command` 超过 `WaitMsBeforeAsync` 后转入后台等待完成通知；对预期会结束的命令（测试、浏览器验证脚本、审查派发等，非 `IsDaemon` 常驻服务），须显式设置 `NotificationTimeoutSeconds`，并在手写异步等待中自带超时，避免进程挂死时会话无限期静默空等。
- **独立审查**：经 `scripts/review-dispatch.sh` 走 `omp` 通道派发，不调用 `agy` 通道（详见 `core/review.md`）。
