# Example: one real task, start to finish

**English** · [简体中文](README.zh-CN.md) · [Back to the README](../README.md)

These are the records Transmetal left behind while a coding agent did one small task on [kaili-dev](https://github.com/kaili-lab/kaili-dev), my public personal site. The records are in Chinese, my working language, so this page tells you in English what each one says.

**The task:** article URLs look like `/en/writing/<slug>`, and a slug can't be changed once published. If an article takes the slug `feed`, a future `/en/writing/feed` page would hide it. So 13 words had to be reserved. Saving or publishing an article that has never been published is refused if its slug is exactly one of those words, and AI slug suggestions drop the same words. Articles that are already published keep their slugs and are not affected.

**The result:** [pull request #1](https://github.com/kaili-lab/kaili-dev/pull/1). I merged it after these records were written, so the handoff still lists the merge as my decision to make.

## What happened

1. **The agent read the code, then stopped with three questions:** which words to reserve, how much process this task needs, and whether it could run the admin browser tests, which wipe the local database. I accepted its suggestion on all three. It had no way to settle these from the code.
2. **Tests came first.** 69 new tests failed before the change. Afterwards the project's whole unit test suite passed, 721 tests.
3. **A separate Claude Sonnet process reviewed the change.** The first attempt hit a usage limit and returned no verdict. The second passed it with no blocking issues and one suggestion, which was not adopted.
4. **The scripts allowed the push and opened the PR.** Merging was left to me.

## The records

Read them in this order.

| File | What it is | What to look for |
|---|---|---|
| [requirement.md](reserved-slugs/requirement.md) | Requirement card, written before the code and updated with results | My original request is quoted word for word under `Raw Feedback`. `Acceptance Criteria` A1–A6 say what must be true at the end, and each scenario S1–S8 names the criterion it tests. `Open Questions` records my answers |
| [code-review.md](reserved-slugs/code-review.md) | The reviewer's full reply | It checks A1–A6 against specific lines, then three claims the author had marked as unverified. It also says what it did not do: it ran no tests |
| [handoff.md](reserved-slugs/handoff.md) | The agent's closing report | The `验证` (verification) line lists what failed and what was never run, next to what passed |
| [metrics.jsonl](reserved-slugs/metrics.jsonl) | Two log lines: one for the task, one for opening the PR | See the next section |

Two examples of that reporting, translated from the handoff:

- One admin browser test failed (72 passed, 1 failed). It also fails with the code from before this change, so it was reported and left alone. It didn't block the push: this project's push check requires `pnpm check` and `pnpm build`, and both passed. The admin browser tests are run separately.
- A screenshot labelled "dark mode" turned out to be in light mode. The handoff says it can't be used as evidence, and dark mode stays unverified.

## Reading the metrics

| Field | Value | Meaning |
|---|---|---|
| `flow_version` | `v0.1+c564422` | The Transmetal version used |
| `wall_min` | 43 | Minutes from the first recorded step to the last. Opening the PR came after that and is not included |
| `agent_min` | 14 | Minutes not spent waiting for me or for the limit to reset: the model, commands and the review |
| `away_min` | 29 | Supposed to mean "the user was away". Here it was mostly the wait for the usage limit to reset. `agent_min` + `away_min` = `wall_min` |
| `review_model_min` | 4 | Minutes the reviewer was running, both attempts. Already counted in the minutes above, so don't add it again |
| `cost_usd` | 9.5 | Main session at API list prices, up to when the line was written. The separate reviewer process is not included |
| `rounds` | 1 | Rounds of questions put to me. The three questions came in one round |
| `review_findings` | 0 | Critical and Warning findings in the code review. The one suggestion is not counted |

## What this example does not show

- **It is one small, medium-risk task.** It says nothing about how the workflow does on average.
- **The reviewer was not from a different vendor.** Claude wrote the code and Claude reviewed it.
- **The stricter path was not used.** High-risk tasks also get their requirement card and solution reviewed before coding.
- **There is no comparison with other workflows.** I have not run one yet, so there are no results to show.

The run also exposed problems in Transmetal itself, such as not recognizing that usage limit message. The fixes are in the [changelog](../docs/CHANGELOG.md) under 2026-12-12 (in Chinese).

## What was changed or left out

- `requirement.md`, `handoff.md` and `code-review.md` are unedited copies. The review was a `.txt` file and was renamed so that GitHub formats it.
- `metrics.jsonl` has one field removed, the local session id.
- The solution card, checklist, question page, screenshots and raw test logs are not included. The records still mention some of them, for example paths under `assets/`, and those paths won't open here.
