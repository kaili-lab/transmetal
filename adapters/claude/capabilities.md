# Claude Code 接入层：能做到什么、做不到什么

不支持：敏感文件规则拦不住命令里不出现该路径的间接改写（如包管理器重写 lockfile）；危险命令黑名单按文本匹配，换写法能绕

（上一行由 `session-start.sh` 读进回执，保持一行。）

## 挂载

安装脚本写进工作区的 `.claude/settings.local.json`：

| 事件 | 脚本 | 作用 | 级别 |
|---|---|---|---|
| PreToolUse（Bash） | `scripts/hooks/ship-gate.sh` | push / PR 写 / merge 门禁 | 硬 |
| PreToolUse（`mcp__.*`） | `scripts/hooks/mcp-gate.sh` | 代码托管 MCP 工具的 PR 写、往分支写文件、merge | 硬（按工具名匹配） |
| UserPromptSubmit | `scripts/hooks/active-card-context.sh` | 本会话开工后，每轮注入活动卡 checklist 和动作型规则 | 提醒 |
| SessionStart | `scripts/hooks/session-start.sh --tool claude` | 写回执，用 `systemMessage` 显示给用户，不进模型上下文 | 提醒 |
| Stop / SessionEnd / PostToolUse | `scripts/hooks/project-hook.sh <事件>` | 转给项目配置的运行时 hook（残留检查、空闲打点） | 项目定 |

权限规则：`adapters/claude/permissions.json`（核心）+ 项目配置的 `claude-permissions.json`，安装时合并。

开工入口：手动运行 `/dev-flow <任务>`，skill 再运行 `scripts/flow-start.sh`；会话开始时不加载规则，模型不能自己触发这个 skill。安装不生成 `CLAUDE.local.md`，工作区原有的那份第一次安装时移走（备份在 `$GIT_DIR/dev-flow/backup/`）。

## 能力清单

| 保证 | 状态 | 证据 |
|---|---|---|
| push 前核对指纹和「已审内容已提交」、封锁开关、跨工作区 | 支持 | `tests/test-ship-gate.sh` |
| merge 需人逐次确认 | 支持：门禁放行，权限规则 `ask`（`gh pr merge *`、`gh api *`）弹窗；MCP 合并工具拒绝 | `adapters/claude/permissions.json`；`tests/test-ship-gate.sh` |
| MCP 工具写 PR / merge | 支持，按工具名匹配；命名不同的服务器认不出 | `tests/test-ship-gate.sh` 测了脚本的判断；2026-11-10 用本地假 MCP 服务在真实 Claude Code 里实跑过 merge 拦截和读放行，没连过真实的 GitHub / GitLab 服务器（`docs/status.md`） |
| 危险命令黑名单 | 支持，按文本匹配 | Claude 权限规则；换写法能绕（`design-principles.md` §1） |
| 敏感文件 | **部分**：`Edit(path)` 规则同时管 Edit、Write 工具和命令里直接写出该路径的 Bash（`>`、`cp`）；`Write(path)` 规则被忽略，不要写。拦不住命令里不出现该路径的间接改写（`uv lock`、`pnpm install` 重写 lockfile）；路径规则也分不出「新建」和「修改」 | Claude Code 2.1.314 临时仓库实测（2026-11-03）；间接改写一项是推断，未实测 |
| 需要确认的命令 | 支持（弹窗） | 权限规则 ask 列表 |
| 每轮 checklist | 支持 | UserPromptSubmit 的输出进上下文（旧流程对照实测） |
| 回执 + 开工自检 | 支持：回执在会话开始写文件并显示给用户，自检在 `flow-start.sh` | `tests/test-install.sh` |
| 收尾残留 | 由项目配置决定 | Stop hook 退出码 2 时 Claude 续跑（同上） |
| 独立审查 | 支持 | `review-dispatch.sh`，与驱动工具无关 |
| 记录主模型 | 支持 | SessionStart 输入里有 `model` 字段，写进回执；流程不规定型号（`workflow.md`「主模型」） |
| 记 token、成本和等人时间 | 支持；权限弹窗的等待分不出来，算在 agent 时间里 | 读会话记录（格式没有官方文档，2026-12-12 按真实文件核对）；`tests/test-session-cost.sh`、`tests/test-suite-ack.sh` |

## 注意

- 读 GitHub REST API 用 `<flow>/scripts/gh-get.sh <endpoint> [gh api 的只读参数]`，不要直接写 `gh api`：后者在权限 ask 列表里，每次都弹窗打断用户。脚本强制 GET、参数走白名单，已在 `<flow>/scripts/*` 放行。能用 `gh pr` / `gh run` 等只读子命令的先用它们；写操作和 graphql 仍用 `gh api`，照常弹窗。脚本路径写字面量，不要用变量代替，否则匹配不上放行规则。
- 别的开发流程装成全局 skill 时，在所有工作区都可见。开工回执明确要求不加载它；如果模型仍然去读那套流程的文件，说明这一条没压住。
- PR 建好或更新后，不提议开启 Auto-fix、不问要不要盯 CI，也不调用会开启 PR 监控的工具（如 `ccd_pr` 的 `set_monitor`）；只按 `core/ship.md`「CI watch」报告「CI 未等待，结果未验证」。用户本次明确要求盯 CI 时除外。Claude 桌面应用的内置指令会要求「建 PR 后提议 Auto-fix」，这一条覆盖它（用户 2026-11-28）。
