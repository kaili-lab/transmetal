# Transmetal

**English** · [简体中文](README.zh-CN.md) · [Design notes](DESIGN.md) · [Example run](examples/README.md)

<!-- Reserved: link to the interactive quick start on the personal site -->

A coding agent gets a passing review, makes one more small fix, and pushes. Nobody reviewed what actually shipped.

**An evolutionary, gate-enforced AI coding harness for production software delivery.**

Transmetal puts plain scripts between the agent and `git push`. If the code changed after it was sent for review, the push is refused. Once you declare your test suites, a script runs them and reads the result, so the agent cannot simply report that they passed.

- **What it covers:** the work after a requirement is defined. Verifiable requirement card → failing test → implementation → independent review → gated push and PR → a human merges.
- **Where it comes from:** this workflow and its predecessor shipped roughly 600 production PRs over about six months at a startup. That is my own experience, not a controlled benchmark.
- **What it is made of:** Bash and Python scripts, Markdown rules, and thin adapters for three coding agents: [Claude Code](https://claude.com/claude-code), [omp](https://omp.sh) and [Antigravity](https://antigravity.google) (its CLI is `agy`). No server.
- **How it evolves:** rules are added because something actually went wrong, and removed when they cost more than they save. The [design notes](DESIGN.md) include the time I reverted my own 515-line gate.

The name comes from *Beast Wars*: Transmetals are part organic, part machine. Here the organic part is a probabilistic model, and the metal is deterministic scripts. The internal codename is `dev-flow`, so that is what you will see in commands, paths and `DEVFLOW_*` variables.

## How a task flows

```mermaid
flowchart TD
    R["Requirement<br/>(yours, from upstream)"] --> I["Requirement card<br/>risk tier, acceptance criteria"]
    I -->|"unclear?"| Q["Stop and ask the engineer"]
    Q --> I
    I --> O["Failing test, then implementation"]
    O --> V["Verification"]
    V --> RV["Independent review<br/>separate process, read-only"]
    RV -->|"findings"| O
    RV -->|"passed"| F["Record fingerprint<br/>hash of the current diff"]
    F --> G{"Ship gate<br/>still matches?"}
    G -->|"no: refused"| RV
    G -->|"yes"| P["Push and open PR"]
    P --> H["Human confirms the merge"]
```

How much process a task gets depends on its risk. A spacing fix needs a short card in the chat and one review. For a change to auth, payments or a data migration, the requirement card and the proposed solution are also reviewed before any code is written.

Not every step is enforced the same way:

| Guarantee | How it is enforced |
|---|---|
| The code has not changed since it was sent for review, and it is committed | **Script.** A changed file blocks the review record, and without a matching record the push is refused. For a comments-only edit the agent can give a written reason instead, which is kept. The script does not judge the review itself ([details](DESIGN.md#the-central-decision-tie-approval-to-content)) |
| PRs are opened only through the checked wrapper | **Script.** Raw `gh pr create` / `gh pr edit` is refused |
| Each changed stack passed its full suite, or you explicitly allowed skipping it | **Script**, once you declare your suites. It runs the command itself and reads the exit code; a skip is recorded with your words |
| UI changes were compared with the previous behavior | **Script**, once you declare your UI paths |
| A human approves each merge | **The agent client's permission prompt.** It is only as strong as your client settings |
| Test-first, risk tier, asking instead of guessing | **Written rules and per-turn checklists.** The model can still get these wrong |

The gates are built to catch mistakes. They match ordinary commands and can be bypassed on purpose; [DESIGN.md](DESIGN.md#threat-model) explains why I accept that.

## How it relates to OpenSpec and spec-driven development

They work on different halves of the problem.

| | [OpenSpec](https://github.com/Fission-AI/OpenSpec), [Spec Kit](https://github.com/github/spec-kit) | Transmetal |
|---|---|---|
| Main question | Are we building the right thing? | Was it checked, and has it changed since? |
| Starts from | An idea to explore and specify | A requirement you already have |
| Center of gravity | Specs, plans and task lists that humans and agents agree on | Evidence checked at push time: review record, fingerprint, test results |
| Product discovery | Supported, e.g. OpenSpec's explore step | Not provided |

Transmetal works for new projects as well as existing code, since a new project is also built one requirement at a time. It won't help you decide what to build, but it does check the requirement on the way in: when something is ambiguous and the code can't answer it, the workflow tells the agent to stop and ask you. A spec written elsewhere can serve as the input, though I haven't tested a packaged integration.

(Comparison based on the projects' public docs, December 2026.)

## What a refusal looks like

This is real output from a throwaway repository, with the path shortened and a second hint line left out. A fingerprint had been recorded, then one more commit was added before `git push`:

```text
dev-flow ship-gate：目标 worktree 的 diff 与已审查的指纹不符。按 core/review.md 重跑代码审查，再执行 review-ack.sh --worktree <path> record。
```

In English: *the diff in this worktree does not match the reviewed fingerprint. Run the code review again as described in core/review.md, then record it with review-ack.sh.* The agent sees the message and goes back to review.

**The rules and messages are in Chinese**, my working language. You can give the agent tasks in English, and it can translate a message for you, but check whether that works for your team before adopting this.

## Try it without installing

```bash
tests/test-ship-gate.sh
```

This exercises the push gate in temporary repositories and takes about 20 seconds. To run everything, 20 suites with 800+ assertions, use `tests/run.sh`; it took two to three and a half minutes on my busy laptop. Neither one changes your agent configuration, calls a model or pushes to a real remote.

So far I have run them only on macOS. They need `git`, `bash` and Python 3; the omp adapter suite is skipped without Node.

## Quick start: Claude Code

You need `git`, `bash`, Python 3.9 or later, [Claude Code](https://claude.com/claude-code) with its `claude` CLI, and an authenticated [GitHub CLI](https://cli.github.com) (`gh`). PR delivery currently supports GitHub only.

1. From your clone of this repository, register the skill. Do this once per computer.

   ```bash
   install/link-skill.sh
   ```

2. Open Claude Code in any git project and run:

   ```text
   /dev-flow <your task>. Review with claude:sonnet
   ```

3. The first run installs the gates in that workspace and drafts a project profile for you to confirm. Hooks load only at session start, so **restart the session and run the command again**. From then on it starts working on the task.

Running `/dev-flow <task>` authorizes the agent to commit, push and open a PR for that task. It does not authorize a merge, a tag or a release.

The reviewer is a separate `claude` process with read-only file tools and none of your session's memory. To stop naming one each time, copy `profiles/example/review-fallback.conf` to `~/.config/dev-flow/review-fallback.conf`.

<details>
<summary><b>omp, Antigravity and other reviewers</b></summary>

- **omp:** the same steps, but start with `/skill:dev-flow <task>`.
- **Antigravity (`agy`):** needs version 1.5.16 or later, with the same steps and the same `/dev-flow <task>` command. Its gates are covered by automated tests only; I have no recorded check of them firing in a live session. Avoid running parallel sessions in one workspace, because they can affect each other's checklist.
- **Reviewers:** any supported reviewer works with any supported coding agent. Name one or more as `claude:<model>`, `omp:<provider/model>` or `agy:<model-id>`, for example `agy:gemini-4-neon-high`. Choosing a different vendor from the author is encouraged but not required.

</details>

<details>
<summary><b>What gets installed, and how to undo it</b></summary>

- `install/setup.sh` writes hooks and permissions into that workspace only, one file per tool: `.claude/settings.local.json`, `.omp/config.yml` and `.agents/hooks.json`. Run from Claude Code or omp, it installs only that tool; running it later from another tool adds that one. From `agy` or a plain terminal it cannot tell the tool: a first run installs all three unless you pass something like `--tools claude`, and later runs only refresh what is there, so add agy with `--tools agy`. Originals are backed up first. If it finds another workflow's files, it stops and asks for `--force`.
- These files are listed only in git's local exclude file (`.git/info/exclude`), which formatters do not read. If your project checks the whole repository with Prettier and sets `singleQuote`, `.omp/config.yml` fails that check; add it to `.prettierignore`.
- `install/uninstall.sh` restores the originals. `install/link-skill.sh --remove` unregisters the skill.
- `install/doctor.sh` checks that the gates are really wired up.
- Without `/dev-flow`, the agent chats and edits as usual, but the push gate in that workspace stays on.

</details>

## What each tool can and cannot guarantee

| | Claude Code | omp | Antigravity (`agy`) |
|---|---|---|---|
| Fingerprint check before push | Yes | Yes | Yes |
| Human prompt for each merge | Yes | Yes for `gh pr merge`; unverified for `gh api` | **Unverified** |
| PR writes and merges through MCP or built-in GitHub tools | Blocked, by common tool names | Built-in `github` tool blocked entirely | Blocked, by common tool names |
| Dangerous-command denylist | Yes, text match | Yes, text match | **No**; relies on its sandbox and prompts |
| Sensitive-file protection | Partial | **No** | **No** |
| Checklist reminder every turn | Yes | Yes | Yes |
| Independent review | Yes | Yes | Yes |
| Records which model did the work | Yes | **No** | Yes |
| How it has been checked | Tests and live sessions | Tests and live sessions | **Automated tests only** |

Details and evidence: [Claude Code](adapters/claude/capabilities.md), [omp](adapters/omp/capabilities.md), [agy](adapters/agy/capabilities.md) (in Chinese). When a tool lacks a guarantee the workflow relies on, the rule is to stop and tell you, not to carry on quietly.

## Customizing & Upgrading

Treat this as source code you own, in the spirit of shadcn/ui.

- **Project settings live outside this repository**, in `~/.config/dev-flow/profiles/<project>/`, so they never conflict with an upstream change. Machine-specific paths go in `~/.config/dev-flow/workstation.env`. Checks that need project knowledge, such as UI paths and full test suites, stay off until you configure them.
- **Core gates and the rules in `core/` are on by default**, and new ones usually will be too. To make a rule of your own conditional, write it as "only when the project profile declares X". Existing rules already use that pattern.
- **Once you edit `core/` or `scripts/`, you have a fork.** Don't rely on `git pull` to upgrade it. Git can cleanly merge two rules that contradict each other, and no test here will notice. Read the [changelog](docs/CHANGELOG.md), check the incident behind each change in the [rationale](core/workflow-rationale.md), and take only what you need. A coding agent is good at that comparison.

## Repository map

| Path | Contents |
|---|---|
| `core/` | Workflow rules, templates and reviewer roles, independent of any project or model |
| `scripts/` | Deterministic commands; `scripts/hooks/` holds the gates |
| `adapters/` | How each tool is wired in, and what it can't do |
| `install/` | Setup, uninstall, doctor |
| `profiles/example/` | Project profile template |
| `tests/` | Run `tests/run.sh` after changing any script |
| `docs/` | [Status](docs/status.md) and [changelog](docs/CHANGELOG.md) |
| `examples/` | [Records of one real task](examples/README.md): requirement card, review, handoff and metrics |

The current version is in [VERSION](VERSION). It is early and has one maintainer. By default it does not wait for CI after opening a PR, and it says so in its report.

Released under the [MIT License](LICENSE).
