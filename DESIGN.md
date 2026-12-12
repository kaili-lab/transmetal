# Transmetal design notes

**English** · [简体中文](DESIGN.zh-CN.md) · [README](README.md)

A coding agent is a fast, capable and non-deterministic component. This document explains how I built a delivery process around one: what is enforced, what is left to judgment, how the system fails, and what I got wrong along the way.

It condenses [core/design-principles.md](core/design-principles.md) and [core/workflow-rationale.md](core/workflow-rationale.md), which are in Chinese.

## The central decision: tie approval to content

The failure I most wanted to rule out is mundane. The agent gets a passing review, makes one more small fix, and pushes. Nobody reviewed what actually shipped.

So approval is tied to **content hashes**, checked at two points:

1. **When a code review is dispatched**, `scripts/review-dispatch.sh` hashes every changed or untracked file, before the reviewer starts. If the review completes, the hashes are saved for that branch. `scripts/review-ack.sh` will not record the review if any of those files has changed since, and it names the files.
2. **When the review is recorded**, the same script stores one SHA-256 fingerprint of the change set: the merge base, plus the path, mode and content of every changed or untracked file. Before a push, the gate recomputes it.

It is the same idea as a conditional write with an ETag: the write goes through only if the state is still the one you checked.

Two details matter:

- The fingerprint ignores whether a change is staged or committed, so committing reviewed work does not invalidate the review.
- A push sends commits, not the working tree. The gate therefore also refuses to push when reviewed files have uncommitted content. I added that after finding that a fix left uncommitted would pass the check while the old, unfixed commit was pushed.

The first check came later. For a while only the second existed, so an edit made between the review and the record was silently approved along with the rest. Two models I asked to read these docs cold both questioned that promise, and the code proved them right.

**What it does not prove:**

- **That the reviewer was shown exactly those files.** The agent assembles the review prompt. The rules tell it to generate the diff with a script, but nothing compares the prompt with the hashes.
- **That the findings were dealt with.** The script knows that a review finished, not what it concluded.
- **That the review was any good.**

There are two deliberate ways around it, and both leave a note next to the fingerprint:

- A change to comments or docs doesn't need another review, so the agent can record it with a written reason. The script does not check that the reason is true.
- If the user agrees to ship without a review, an environment variable skips the check.

And if the saved hashes or the dispatch log are missing or unreadable, the script warns and carries on, for the reasons under [Failure posture](#failure-posture).

## Control plane and data plane

| | Data plane | Control plane |
|---|---|---|
| Does | Writes code, reviews code, interprets requirements | Decides whether a push or PR may proceed |
| Built from | Language models | Bash, Python, Git and exit codes |
| Nature | Probabilistic; quality varies by run and model | Deterministic; same input, same answer |
| Can be wrong by | Missing a bug, misreading a requirement | Having a bug, or not covering a case |

The rule between them: **the model may not report a control-plane fact.** It can't claim that the full suite passed. `scripts/suite-ack.sh` runs the command and reads the exit code itself. Skipping the suite requires quoting the user's own words, and the quote is recorded.

The reviewer is also a language model, so it runs in isolation: a separate process, read-only file tools and no memory of the author's session. If no reviewer completes, the review is reported as not done. The author never reviews its own work as a fallback.

Adapters translate each tool's hook payload into one input shape. They do not reinterpret the verdict: the gate refuses with exit code 2 and a message on stderr, and the adapter passes that refusal on. Policy lives in one place, so adding a tool does not mean rewriting it.

## Threat model

I assume the agent makes mistakes but isn't trying to get around the gate.

Accidental violations are written in plain commands like `git push`, and a simple match catches those. An agent determined to evade a local hook could use a Makefile target, a Git alias or a temporary script. More parsing would not close that hole, and every extra rule can misfire on legitimate commands.

So the gate recognizes a few ordinary spellings. Commands that look related but don't match, such as `bash -c 'git push'`, are allowed and logged. If the log shows real bypasses, that is evidence for tightening the rule.

This is **not a security sandbox**. Dangerous commands are handled by each tool's own permission system. If your threat model includes a hostile agent or prompt injection, you need OS-level isolation and server-side branch protection as well.

## Failure posture

A refusal and a malfunction are different events. When the check works and the fingerprint doesn't match, the push is refused. The table covers the other case, when the check itself breaks:

| Action | If the check itself breaks | Why |
|---|---|---|
| Local edits, commits | Not gated | Reversible on your machine |
| Push, PR write | **Fail open**; gated decisions go to an audit log | A broken hook must not lock every workspace, and a bad push can still be caught before merge |
| Merge | **Fail closed** where an adapter inspects it | Hard to undo, and it affects other people |

Normally, a merge isn't decided by the gate at all. The agent's client asks a human each time. That is weaker than a hard block: if you allow-list merges or run in a skip-permissions mode, nobody is asked. I haven't verified the prompt on Antigravity.

Failing open has one unpleasant mode: a gate that was never wired up looks exactly like a gate that always says yes. That is why each session shows a load receipt, and why `install/doctor.sh` checks the wiring directly.

## The context window is a budget

Every task loads the main rule file, `core/workflow.md`. Each added line costs tokens and competes with the other lines for the model's attention. So the main file holds only what to do and where to look. Phase details, incident history and project knowledge live in files that are opened when needed.

The policy is that the amount an agent must read at the start of a task should not grow: to add a line, remove one. **In practice that has not held.** The main file grew from about 24 KB to 30 KB in its first five weeks in this repository. The budget is reviewed by hand at retrospectives and no script enforces it. By my own argument, a rule that keeps being broken should become a check. This one hasn't yet.

## Closing the loop

1. **Record** from objective signals: gate refusals, review rounds, user corrections, rework after merge. The model's own account doesn't count, because it can't report what it didn't notice.
2. **Find the lowest layer that can stop it.** In order of preference: project code, a script or test, a runtime check, a replay case, a written rule.
3. **If it can be a deterministic check, write one,** with a known-bad example to prove the check can fail.
4. **If it is a judgment, replay it.** Run the real failing prompt several times under the old rules and again under the new ones.

One replay, as an example. An agent classified a spacing tweak as high-risk because the screen belonged to the login flow. Under the old rule, the same model got it wrong 3 times out of 3. One clarifying sentence, "judge what the change affects, not which screen it is on", raised it to 2 correct out of 3. After I also settled how the rule treats styling spread over several files, it was 3 out of 3. A counter-case, a real change to authentication behavior, stayed high-risk 3 out of 3 throughout.

These are small samples. They are good for catching a rule that doesn't work, not for proving that one does. The replay runner is in `scripts/eval-run.sh`. The cases come from private projects and are not in this repository.

## Three incidents

Details are anonymized.

### 1. The 515-line gate I reverted

**What happened.** During a hardening pass, an AI model found real weaknesses in the push gate. It fixed them with a 515-line command parser that refused anything it didn't recognize, plus 32 adversarial regression cases. The evasions it defended against had never occurred.

**Decision.** I rolled it back the next day. Commits became ungated again, push matching went back to a few plain patterns, and internal errors failed open. The useful part of the diagnosis stayed: check which workspace a push belongs to, include untracked files in the fingerprint, and pin the PR's target.

**Lesson.** A correct diagnosis does not justify a heavy mechanism. Every new gate now has to answer four questions. Has this really happened? What if we do nothing? What does it cost every day? Can it sit only at the outermost, irreversible step?

### 2. The column that came back from the dead

**What happened.** An agent rewrote a settings page to unify how it saves. The rewrite brought back a table column that had been removed months earlier. It was plainly visible in the review screenshot. The reviewer had instructions to report unrequested additions, and still missed it, because the requirement mentioned a similar term and the column looked justified.

**Decision.** Instead of adding another reviewer, I supplied the missing evidence: what the page looked like *before* the change. `scripts/visible-ack.sh` now accepts "before" evidence only while the UI files are still untouched. A script compares the two inventories of columns, controls and states, and the push gate requires the result.

**What it cost.** The first version was too heavy. It demanded a full running environment for a four-line style change, so people would simply skip it. Small additive changes now take a lighter route, in which the code reviewer must tie each new visible item to a sentence in the request. That route can miss text that is assembled dynamically, and I accept that.

### 3. "999 tests passed"

**What happened.** An agent removed about 15 lines of backend validation. It picked 15 test files by name, ran them, and reported 999 passing tests. CI then failed in a file whose name gave no hint that it covered the removed behavior. A written rule already required saying when only part of the suite had run. It didn't help.

**Decision.** `scripts/suite-ack.sh` runs the full suite for each changed stack and reads the exit code. Change size earns no exemption, because this *was* a small change.

**What review caught.** My first version used one fingerprint to answer two questions: "does this change need a run?" and "is the last run still valid?" An old green result could therefore survive a later red one. Now the trigger looks at the task's source changes, while validity covers the stack's whole committed directory, tests included. Starting a run discards the previous result.

## Trade-offs I would expect you to question

- **Why local hooks instead of only CI and branch protection?** Use both. CI doesn't know whether the code changed after the local review. A local gate also gives feedback in seconds, while the agent still has the context to fix the problem. Server-side rules are still the real boundary for a team.
- **Why match text instead of parsing the shell?** See incident 1. The cost is known gaps and some false positives. Commits aren't gated, but the gate matches the raw command string, so `git commit -m "document git push rules"` can be mistaken for a push and refused.
- **Why not review every plan before coding?** I sampled 40 accepted pre-coding review comments. For medium-risk tasks, the few that tests would have missed were all low severity, while the median wait was 12 minutes. Pre-coding review now applies only to high-risk work. The classification was one person's judgment, so I treat it as a hint.
- **Why not support upgrades through `git pull`?** Two natural-language rules can contradict each other without a textual conflict. Until there is a reliable semantic merge, I would rather tell people that they own a fork.

## Known limits

- Built and maintained by one person, and validated on macOS only.
- Nothing compares the review prompt with the files that were hashed (see the first section).
- The gate checks the current branch, even when the command pushes a different one. It does not follow `cd other-repo && git push`.
- When a fingerprint is scoped to a list of files, unrelated files committed alongside them are not detected.
- There is no published comparison with other workflows yet, and no controlled measurement of defect rates.

The full list, with the reason each gap is left open, is in [core/design-principles.md](core/design-principles.md), section 8.
