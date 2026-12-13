# Transmetal

[English](README.md) · **简体中文** · [设计说明](DESIGN.zh-CN.md) · [真实任务示例](examples/README.zh-CN.md)

<!-- 预留：个人站「交互式快速入门」的链接 -->

编码 Agent 拿到审查通过的结论，又顺手改了一处，然后推送。真正交付出去的那份代码，没有人审过。

**会自我进化、由确定性门禁护航的生产级 AI 编码引擎。**

Transmetal 在 Agent 和 `git push` 之间放上普通脚本。代码送审之后又变了，就推不出去；声明测试套件之后，由脚本来跑全量测试、读取结果，Agent 不能只靠一句话说通过了。

- **管哪一段**：需求产出之后的全部研发交付。可验证的需求卡 → 失败的测试 → 实现 → 独立审查 → 过门禁推送、建 PR → 由人合并。
- **从哪来**：本流程及其前身在一家创业公司用了约半年，交付了约 600 个生产 PR。这是我的实战经验，不是对照实验的结论。
- **由什么组成**：Bash 和 Python 脚本、Markdown 规则，以及三个编码 Agent 的薄接入层：[Claude Code](https://claude.com/claude-code)、[omp](https://omp.sh) 和 [Antigravity](https://antigravity.google)（命令行是 `agy`）。没有服务端。
- **怎么进化**：真出过事才加规则，成本高过收益就删。[设计说明](DESIGN.zh-CN.md)里写了我回退自己那 515 行门禁的经过。

名字来自《超能勇士》的金属变体：一半是有机体，一半是机械。这里的有机体是概率性的模型，金属是确定性的脚本。内部代号仍是 `dev-flow`，所以命令、路径和 `DEVFLOW_*` 变量里看到的都是它。

## 一个任务怎么走

```mermaid
flowchart TD
    R["需求<br/>（上游给出）"] --> I["需求卡<br/>风险档位、验收标准"]
    I -->|"有歧义"| Q["停下来问工程师"]
    Q --> I
    I --> O["先写失败的测试，再实现"]
    O --> V["验证"]
    V --> RV["独立审查<br/>另开进程、只读"]
    RV -->|"有问题"| O
    RV -->|"通过"| F["记录指纹<br/>当前 diff 的哈希"]
    F --> G{"出货门禁<br/>和指纹还一致吗？"}
    G -->|"否：拒绝"| RV
    G -->|"是"| P["推送并建 PR"]
    P --> H["人工确认合并"]
```

流程的轻重由风险决定。调一处间距，只要在对话里写几行需求卡、审一次。改鉴权、支付或数据迁移，写代码之前还要先审需求卡和方案。

各步的约束力不一样：

| 保证 | 靠什么 |
|---|---|
| 代码送审之后没再变过，而且已经提交 | **脚本**。有文件变过就记不上审查结果，没有对得上的记录就拒绝推送。只改了注释时，Agent 可以改为写明理由，理由会留档。脚本不评判审查本身（[说明](DESIGN.zh-CN.md#核心决定把批准绑定到内容)） |
| PR 只能经过带检查的封装脚本创建 | **脚本**。直接跑 `gh pr create` / `gh pr edit` 会被拒 |
| 改动过的每个技术栈都通过了全量测试，或者你明确同意跳过 | **脚本**，声明测试套件后生效。由脚本自己执行命令、读退出码；跳过时记下你的原话 |
| 界面改动和改之前对照过 | **脚本**，声明 UI 路径后生效 |
| 每次合并都由人确认 | **Agent 客户端的权限弹窗**。有多可靠取决于你的客户端设置 |
| 先写测试、风险定档、不确定就问 | **文字规则和每轮清单**。模型仍可能做错 |

门禁是用来防疏忽的。它只认平常的命令写法，存心要绕是绕得过去的；为什么我接受这一点，见 [DESIGN.zh-CN.md](DESIGN.zh-CN.md#威胁模型)。

## 和 OpenSpec、规格驱动开发（SDD）的区别

它们解决的是问题的两半。

| | [OpenSpec](https://github.com/Fission-AI/OpenSpec)、[Spec Kit](https://github.com/github/spec-kit) | Transmetal |
|---|---|---|
| 主要回答 | 要做的东西对不对？ | 检查过没有，之后又变过没有？ |
| 起点 | 一个有待探索、写成规格的想法 | 一条已经有的需求 |
| 重心 | 人和 Agent 达成一致的规格、计划、任务清单 | 推送时核对的证据：审查记录、指纹、测试结果 |
| 产品需求发现 | 支持，例如 OpenSpec 的 explore 步骤 | 不提供 |

Transmetal 既适用于已有代码，也适用于从零开始的项目，因为从零开发也是一条条需求做出来的。它不帮你决定做什么，但会在入口检查需求：有歧义、代码里又找不到答案时，流程要求 Agent 停下来问你。别处写好的规格可以拿来当输入，不过我还没测试过现成的集成方式。

（对比依据是两个项目 2026 年 12 月的公开文档。）

## 被拒绝时是什么样

下面是在临时仓库里跑出来的真实输出，路径有缩短，省略了第二行提示。当时已经记录指纹，又多提交了一处改动，再执行 `git push`。

```text
dev-flow ship-gate：目标 worktree 的 diff 与已审查的指纹不符。按 core/review.md 重跑代码审查，再执行 review-ack.sh --worktree <路径> record。
```

Agent 会看到这条提示，回去重新审查。`core/` 里的规则、清单和脚本提示目前都只有中文。

## 不安装也能先试

```bash
tests/test-ship-gate.sh
```

它在临时仓库里演练推送门禁，约 20 秒。想跑全部 20 套测试、800 多项断言，用 `tests/run.sh`，在我负载较高的笔记本上要两分钟到三分半。两者都不改你的 Agent 配置，不调用模型，也不会推送到真实的远端。

目前只在 macOS 上跑过。需要 `git`、`bash` 和 Python 3；没有 Node 时会跳过 omp 接入层那一套。

## 快速上手：Claude Code

需要 `git`、`bash`、Python 3.9 或更高版本、带 `claude` 命令行的 [Claude Code](https://claude.com/claude-code)，以及已登录的 [GitHub CLI](https://cli.github.com)（`gh`）。目前只支持向 GitHub 提交 PR。

1. 在本仓库的克隆目录里注册 skill，每台电脑做一次：

   ```bash
   install/link-skill.sh
   ```

2. 在任意 git 项目里打开 Claude Code，运行：

   ```text
   /dev-flow <任务>，审查用 claude:sonnet
   ```

3. 第一次运行会在这个工作区装好门禁，并起草一份项目配置请你确认。hook 只在会话启动时加载，所以要**重开会话，再运行一遍命令**，之后才开始做任务。

运行 `/dev-flow <任务>`，就是授权 Agent 为这个任务提交、推送和建 PR，不包括合并、打 tag 和发布。

审查者是另开的 `claude` 进程，只有读文件的工具，也不带当前会话的记忆。不想每次点名，就把 `profiles/example/review-fallback.conf` 复制到 `~/.config/dev-flow/review-fallback.conf`。

<details>
<summary><b>omp、Antigravity 和其它审查模型</b></summary>

- **omp**：步骤相同，开工命令换成 `/skill:dev-flow <任务>`。
- **Antigravity（`agy`）**：需要 1.5.16 或更高版本，步骤和命令都与 Claude Code 相同，也是 `/dev-flow <任务>`。它的门禁只有自动化测试覆盖，还没有真实会话里触发过的验证记录。同一个工作区里不要并行开多个会话，它们的清单会互相影响。
- **审查模型**和你用哪个工具开发无关。可以点一个或几个，写成 `claude:<型号>`、`omp:<provider/model>` 或 `agy:<model-id>`，例如 `agy:gemini-4-neon-high`；点几个时按顺序互为后备。最好和作者模型不同厂商，但不强制。点名的型号失效时，按替补表降到同厂商低一档，不跨厂商。

</details>

<details>
<summary><b>装了什么，怎么撤销</b></summary>

- `install/setup.sh` 只往当前工作区写 hook 和权限，每个工具一个文件：`.claude/settings.local.json`、`.omp/config.yml`、`.agents/hooks.json`。在 Claude Code 或 omp 里运行时只装当前工具，以后换工具运行会补装；在 `agy` 或终端里认不出工具：第一次运行三个都装，可以用 `--tools claude` 这样的参数指定；已经装过别的工具时只刷新，要补装 agy 就加 `--tools agy`。工作区原有的 `CLAUDE.local.md` 会移走。原文件都先备份到 `$GIT_DIR/dev-flow/backup/`。发现别的流程的文件时会停下，确认要替换才加 `--force`。重跑是安全的，已有的项目配置不会被覆盖。
- 这些文件只登记在 git 的本地忽略清单（`.git/info/exclude`）里，格式化工具不看它。项目用 Prettier 检查全仓又设了 `singleQuote` 时，`.omp/config.yml` 会报格式错误，把它加进 `.prettierignore`。
- `install/uninstall.sh` 恢复原文件，`install/link-skill.sh --remove` 撤销 skill。
- `install/doctor.sh` 检查门禁是否真的挂上了。
- 不运行 `/dev-flow` 时，Agent 照常对话和改代码，但这个工作区的推送门禁一直在。
- 运行时状态放在 `~/.local/state/dev-flow/`（审计日志、审查派发记录）和各工作区的 `$GIT_DIR/dev-flow/`（指纹、阶段打点等）。需求卡和度量放在项目配置指定的目录，不进项目仓库。

</details>

## 三个工具各能保证什么

| | Claude Code | omp | Antigravity（`agy`） |
|---|---|---|---|
| 推送前核对指纹 | 支持 | 支持 | 支持 |
| 每次合并弹窗请人确认 | 支持 | `gh pr merge` 支持；`gh api` 未核实 | **未核实** |
| 经 MCP 或内置 GitHub 工具写 PR、合并 | 按常见工具名拦截 | 内置 `github` 工具整个拦掉 | 按常见工具名拦截 |
| 危险命令黑名单 | 支持，按文本匹配 | 支持，按文本匹配 | **不支持**，依赖它自己的沙箱和确认 |
| 敏感文件保护 | 部分 | **不支持** | **不支持** |
| 每轮清单提醒 | 支持 | 支持 | 支持 |
| 独立审查 | 支持 | 支持 | 支持 |
| 记录用了哪个模型 | 支持 | **不支持** | 支持 |
| 怎么验证的 | 测试 + 真实会话 | 测试 + 真实会话 | **只有自动化测试** |

细节和证据见 [Claude Code](adapters/claude/capabilities.md)、[omp](adapters/omp/capabilities.md)、[agy](adapters/agy/capabilities.md)。工具缺了流程依赖的某项保证时，规则要求停下来告诉你，不能悄悄继续。

## 定制与升级

像用 shadcn/ui 那样，把它当成归你所有的源码。

- **项目配置在仓库之外**，位于 `~/.config/dev-flow/profiles/<项目>/`，不会和上游改动冲突。本机路径写在 `~/.config/dev-flow/workstation.env`。依赖项目信息的检查，例如 UI 路径和全量测试，配置之前不生效。团队可以把全量测试的声明写进项目仓库的 `.dev-flow/suites.env` 共用。
- **核心门禁和 `core/` 里的规则默认生效**，以后新增的通常也是。想让自己加的规则按需触发，就写成「项目配置声明了 X 时才执行」，现有规则里已有这种写法。
- **改了 `core/` 或 `scripts/`，就是你自己的 fork。** 不要指望 `git pull` 来升级：两条互相矛盾的规则，Git 也能干净地合并，这里的测试查不出来。先读 [CHANGELOG](docs/CHANGELOG.md)，再到[理由附录](core/workflow-rationale.md)里看每项改动对应的事故，只取需要的。这种对照很适合交给编码 Agent 做。

## 目录

| 路径 | 内容 |
|---|---|
| `core/` | 流程规则、模板、审查角色，不依赖具体项目和模型 |
| `scripts/` | 确定性的命令；门禁在 `scripts/hooks/` |
| `adapters/` | 各工具怎么接入，以及做不到什么 |
| `install/` | 安装、卸载、诊断 |
| `profiles/example/` | 项目配置模板 |
| `tests/` | 改了任何脚本都要跑 `tests/run.sh` |
| `docs/` | [当前状态](docs/status.md)和 [CHANGELOG](docs/CHANGELOG.md) |
| `examples/` | [一个真实任务的记录](examples/README.zh-CN.md)：需求卡、审查、handoff 和度量数据 |

改脚本前先读 `core/design-principles.md`。改规则文字时，按 `core/evals.md` 跑相关的回放用例，没有用例覆盖就写明。

当前版本见 [VERSION](VERSION)。项目还在早期，只有一位维护者。建完 PR 默认不等 CI，并会在报告里写明。

采用 [MIT 许可证](LICENSE)。
