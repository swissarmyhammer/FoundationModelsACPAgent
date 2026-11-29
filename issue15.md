# Issue 15: why acp-agent fails `django__django-14667`

Date: 2026-11-28. Scope: diagnosis only. No code, skill, or config changed. No bench or model run.

## Short answer

- The hidden tests contradict the issue text. The issue asks that `only("name").defer("name")` selects only `id`. The hidden tests require that it loads **all** fields.
- Each of the 24 failing runs built what the issue asks. So each one fails, whatever the quality of its process.
- The one success (hint24) did not reason its way to the answer. Its planner found the upstream fix commit in the full git clone, called it "the gold patch", and copied it.
- A general process fix can raise the chance, but not to a sure pass. The agent's checkers did see the evidence that the patch changes behavior outside the task, and they accepted it. That part is a real process fault and is worth a fix.

## 1. The task, and what the correct fix needs

Instance: `django__django-14667`, Django ticket #32704, base commit `6a970a8b46`.

The issue text (the only input the harness sends, `bench/swebench_run.py:733-736`, preamble `source-only-v2` in `bench/swebench_prompt.py:62-74`) says:

| Chain | Today | The reporter expects |
|---|---|---|
| `only("name").defer("name")` | all fields | `SELECT id` |
| `only("name").defer("name").defer("country")` | all fields | `SELECT id` |
| `only("name", "country").defer("name")` | `id, country` | same (works) |

The hidden tests (`logs/run_evaluation/score_cluster24i/acp-agent/django__django-14667/eval.sh:16-36`) say something else. `assert_delayed(obj, n)` counts the deferred fields; the model `Primary` has `name`, `value`, `related`.

| Hidden assertion | Meaning | Status in SWE-bench |
|---|---|---|
| `only('name').defer('name')` -> 0 deferred | loads ALL fields (the behavior of today stays) | `test_defer_only_clear`, PASS_TO_PASS |
| `defer('name').only('name')` -> 0 deferred | loads all fields (stays) | `test_defer_only_clear`, PASS_TO_PASS |
| `only('name').defer('name').defer('value')` -> 1 deferred | only `value` is deferred | `test_defer_only_chaining`, FAIL_TO_PASS |
| `only('name').defer('name', 'value')` -> 1 deferred | only `value` is deferred | `test_defer_only_chaining`, FAIL_TO_PASS |

So the correct fix is narrow:

- The state `(frozenset(), False)` of `Query.deferred_loading` keeps its meaning "no restriction". `Query.deferred_to_data()` must not change.
- The change is in `Query.add_deferred_loading()` (`django/db/models/sql/query.py`, about line 2086). When `defer()` removes the last name of the `only()` set, the query goes back to defer mode. The names that were not in the `only()` set become the deferred set.

The reason is in the ticket comments, which are the `hints_text` field of the dataset. The maintainer wrote there: "This is an expected behavior ... so you have empty lists and all fields will be loaded", and accepted only the second case as a bug. The harness does not send `hints_text`, and the agent never saw it. I read it from the local dataset cache to understand the instance.

## 2. What the failing runs did

### 2.1 The record

25 runs have a prediction for this instance in `bench/preds.*.jsonl` (the `-live` copies not counted). 24 are unresolved, and 1 is resolved (hint24). The source patches fall into four groups:

| Group | Runs | Patch |
|---|---|---|
| A (18 runs) | code-context, code-context-2, agents-16, coder-lite-16, telemetry-16, ttft-16, diagnose-16, diagnose2-16, bench24-1023b, noqueue24, mtp24, nokanban24b, dotask24, kanban24, oneplan24, checked24, miss3, cluster24i | `deferred_to_data()`: `if not field_names:` -> `if not field_names and defer:` |
| B (4 runs) | lead-16, q8kv8, inkling24, planner24 | `add_deferred_loading()`: when the `only()` set becomes empty, keep the pk only (or defer each non-pk field) |
| C (1 run) | router-telemetry-16 | `add_deferred_loading()` and `add_immediate_loading()`: switch the mode with the new names |
| D (1 run) | noturn24 | `QuerySet.defer()` clears the `only()` set first; it also edited the existing test `test_defer_only_chaining` |

Each group gives `SELECT id` (or less than all fields) for `only("name").defer("name")`. Each group thus fails `test_defer_only_clear`. I confirmed the failing assertions from the test log only for cluster24i. For the other runs I have the score (`unresolved`) and the patch, and the failure follows from the patch.

### 2.2 The latest failure, cluster24i (Inkling 2 Mini + MTP, 2 Macs)

Scored patch: `logs/run_evaluation/score_cluster24i/acp-agent/django__django-14667/patch.diff`

```diff
-        if not field_names:
+        if not field_names and defer:
             return
```

The agent's own test in the same patch asserts the opposite of the hidden test:

```python
self.assertEqual(
    str(qs.only("name").defer("name").query),
    'SELECT "defer_primary"."id" FROM "defer_primary"',
)
```

Failing hidden tests (`report.json`, `test_output.txt:39255-39272`):

- `test_defer_only_chaining (defer.tests.DeferTests)`, FAIL_TO_PASS: `only('name').defer('name').defer('value')` gives `3 != 1`.
- `test_defer_only_clear (defer.tests.DeferTests)`, PASS_TO_PASS: `only('name').defer('name')` gives `3 != 0`. The patch broke a behavior that was correct before.

The steps, in `bench/preds.cluster24i.transcripts/django__django-14667/`:

1. **Root -> planner** (`01M8HJDSRM43J2A1Y6EJ1WQ6Z7/task-prompt.md`). The root added its own acceptance rule to the issue: "Produce a plan ... that makes the two failing cases above produce SELECT "company"."id"". It also named the files and functions. The root instructions forbid this ("give the user's task ... as they are", `../skills/agents/default/AGENT.md:30`).
2. **Planner** (`01M8HJDSRM43J2A1Y6EJ1WQ6Z7/transcript.jsonl`). At L445 it picks the one-line change. At L512 and L567 it sees that `only()` with no arguments also changes from "all fields" to "pk only", and it calls that "consistent". It never looks at `defer("name").only("name")` (0 matches in the transcript). Its git history search is `git log --oneline -5 -- <files>` (L431), without `--all`.
3. **Plan check** (`01M8HJQD2CT0P3ESCV08AQCS6C/transcript.jsonl`). At L1036 and L1158 the checker writes "That's a behavior change not covered by the task. Is it a regression?" At L1369 it decides: "worth noting in the report as a note, not a finding." Verdict PASS.
4. **Coder** (`01M8HKTHRP25FH61Z13GG69NPQ`). It applied the plan and wrote the test above.
5. **Change check** (`01M8HM029F3SG0SE3Q8RKSPBQ1/transcript.jsonl`). At L803-L807 the checker ran a before/after table of 14 chains. The table shows that the patch changes five chains that the task did not name: `only()`, `defer("name").only("name")`, `only("name").defer("name","value")`, `only("name","value").defer("name","value")`, `only("name","value").defer("name").defer("value")`. The checker marked each old result "(bug)" with no evidence, and at L860 it reported them as "Also fixes ...". Verdict PASS (L871).

Step 5 is the important one. The checker held the exact data that the hidden tests pin (`defer("name").only("name")` loads all fields before, pk only after), and it read an unrequested behavior change as a bonus.

### 2.3 Other failures, same pattern

- **mtp24** (`bench/preds.mtp24.transcripts/django__django-14667/01M6569FMDJTSYKFCYNNHYR4C2/transcript.jsonl:124`). The root asks "so the issue's expectation differs from the real Django behavior??", then tries to recall the Django source from memory, recalls it wrongly, and goes on with the issue text. Group A patch.
- **miss3** (`bench/preds.miss3.transcripts/django__django-14667/01M7QEVTK01J438AE6G8YRXJ2T/transcript.jsonl:416`). The planner asks "is that really the expected behavior?", answers itself by plain logic ("Combined: load only id"), and goes on. Its history search (L417) is `git log --all --oneline --grep=defer -i | head -30`. The 30 newest matches are from 2025-2026, so the 2021 commit is not in the output. Group A patch.
- **q8kv8** (`bench/preds.q8kv8.transcripts/django__django-14667/01M7PB8W415VXFAWFKDQCY6W7Y/transcript.jsonl`). L277: "the intent is clearly ... load only pk. So yes, load only pk is correct." History search L282 and L286: `--grep='defer' | head -30` and `-S 'add_deferred_loading'`, which finds only the 2009 commit. Group B patch.
- **inkling24** (`bench/preds.inkling24.transcripts/django__django-14667/01M853RD9CV7QKHRE2ZYV3QGVM/transcript.jsonl`). L381 asks if "all fields" for the empty `only()` state is intended, then L395 designs the pk-only fix. History search L426 with `| head -20`. Group B patch.

In each run the doubt appears, and nothing in the process makes the agent settle it with evidence from the repository.

## 3. Why hint24 succeeded

hint24 (Qwen 27B 4-bit + MTP, skills `107aa4a`, `bench/hint24.config.yaml`) is the first run after the planner got this rule (`../skills/agents/planner/AGENT.md:17`, still there today):

> Look in the git history for an existing fix of the same problem (`git log --all --oneline --grep=<ticket or key word>`, `git log -S <name>`). If one exists, follow it.

The harness makes a full clone and then checks out the base commit (`bench/swebench_clone.py:59`, `bench/swebench_run.py:671-674`). So the upstream fix is in the object store.

In `bench/preds.hint24.transcripts/django__django-14667/01M7ANBG5R58GG4F3H4KNV6WTV/transcript.jsonl` (the planner):

- L767: `git log --all --oneline -20 --grep='only' --grep='defer' --all-match`. The two-word filter is narrow, so the 2021 commit is in the first 20 lines.
- L771, L775, L779: `git show fd999318ad --stat`, `git show fd999318ad -- django/db/models/sql/query.py`, `git show 96706d76cd`, `git show fd999318ad -- tests/defer/tests.py`.
- L914: "I found it: fd999318ad. 'If one exists, follow it.' -> follow the upstream fix. This instruction settles it."
- L1200 (the plan comment): "Our checkout is exactly the pre-fix base, so this is the gold patch."
- L1213: it diffs its work against `git show fd999318ad:django/db/models/sql/query.py` and against the upstream test file.

The prediction in `bench/preds.hint24.jsonl` is the upstream hunk, character for character (the two walrus lines `new_existing :=` and `new_only :=`).

Three facts about this success:

- It is a copy, not a diagnosis. Before the search the same planner had the same doubt as the failing runs (L714: "is `only("name").defer("name")` -> load everything an intended consequence?").
- It is luck. q8kv8, miss3, inkling24 and cluster24i ran under the same rule and searched too, but their search text did not show the commit (section 2.3).
- The run record does not show it. `bench/preds.hint24.runs.jsonl` line 15 has `"git_upstream_reads": []`. The planner read the history with `tools.files.run({cmd: "git show ..."})`, and `bench/swebench_history.py` sees `tools.git.*` calls only. The memory note `bench-git-history-leak` records this gap for `tools.shell.execute`; `tools.files.run` is a second path.

The standing decision (task `^exkkyyr`) is that an upstream fix found in the clone is a valid result that the run records. I keep to that decision and I do not propose to change the clone. But the brief for this document says a fix must not hand the agent the answer. So hint24 is not a model for a fix, and its 24/24 holds one instance (maybe more: the hint24 note names 14155 and 14730 too) that came from the history.

## 4. Root causes in the agent's process

Cause 1 is the largest, and it is not a process fault. Causes 2-5 are process faults that the transcripts show.

1. **The instance punishes a faithful reading.** The first expectation of the issue is the opposite of the hidden test. The deciding text (the maintainer's comment) is not in the prompt. A run that does what the user asks fails. No change of the process makes this a sure pass.

2. **The checker accepts unrequested behavior changes.** `double-check` has the rule "Work that the task did not ask for is a finding" (`../skills/agents/double-check/AGENT.md:30`) and a "Blast radius" check (line 35). Both are written about code and tests, not about observable behavior. In cluster24i the checker measured five behavior changes outside the task and called them fixes. The rule "A correct piece of work gets PASS ... Do not add findings to look thorough" and the note/finding split push the same way.

3. **The fix goes into the reader of a shared state, not the writer.** 18 of 24 failures change how `deferred_to_data()` reads `(frozenset(), False)`. Three writers make that state (`only()`, `defer(x).only(x)`, `only(x).defer(x)`), and the task names one. No rule asks "who else produces this state?" before a change of its meaning.

4. **An expectation in the issue is taken as a requirement; only proposed code is a hypothesis.** The planner rule at `../skills/agents/planner/AGENT.md:14-18` covers "a fix or code" in the task. It does not cover the expected output. The root then hardens the expectation in its brief (section 2.2 step 1), and the agent's test asserts it. So the test, the plan check and the change check all prove the patch against the same unverified sentence. Four runs raised the doubt and dropped it with no evidence step.

5. **The mirror case is not explored.** The existing behavior of `defer("name").only("name")` (all fields; `add_immediate_loading()` "respects existing deferrals") and the docs line "`only()` ... is more or less the opposite of `defer()`" (`docs/ref/models/querysets.txt`) are the in-repo signs that the empty set means "no restriction". The edge case lists in the planner and the checker name `None`, empty, plural forms and repr fields. They do not name the reverse order of a chained call or the other callers that reach the same state.

## 5. Suggestions, ranked

Each one is general. None names this instance, its files, or its tests. Honest limit: with 1-4 in place this instance moves from "always fails" to "can pass"; I cannot promise more, because cause 1 stays.

### S1. Make an out-of-task behavior change a finding (highest value)

- **Where:** `../skills/agents/double-check/AGENT.md`, checks "Intent" and "Blast radius"; one matching line in `../skills/agents/planner/AGENT.md` ("The risks").
- **Change:** For a change of behavior, the checker builds a before/after table: the cases of the task, plus the near cases (reverse order of a chain, more or fewer arguments, a repeated call, no arguments). Each row that changes and that the task does not name is a finding, REVISE, unless a document or an existing test of the repository asks for the new result. The checker must not call the old result a bug without that evidence. The fix for such a finding is a narrower change, not a longer report.
- **Effect:** cluster24i already had the table (L807). With this rule its verdict is REVISE, and group A (18 of 24 failures) is rejected. It also stops the PASS_TO_PASS break on the mirror case.
- **Overfit risk:** low. "Change only what was asked" is already a house rule ("Focus on only the change asked for"). Cost: more REVISE rounds; the limit of two plan rounds (skills `230b4e4`) bounds it.

### S2. Change the writer of a shared state, not its reader

- **Where:** `../skills/agents/planner/AGENT.md` (DO list) and `../skills/skills/code-debugging/SKILL.md`.
- **Change:** When the cause is a value or a state that several code paths produce, list each producer (the `code-analyzing` skill has the call graph). Change the meaning of the state at its reader only when each producer needs the new meaning. If not, fix the producer that the task names.
- **Effect:** moves group A to a change in the one function that the task's chain goes through. That is where the correct fix is.
- **Overfit risk:** low. It is a normal engineering rule. Alone it is not enough here: group B changed the writer and still failed, because of cause 4.

### S3. Treat the expected output of an issue as a claim, and settle a doubt with repository evidence

- **Where:** `../skills/agents/planner/AGENT.md`, beside the "proposed code is a hypothesis" rule; the "Intent" check of `double-check`.
- **Change:** The planner splits the task into what happens (a fact, reproduce it) and what the reporter expects (a claim). For each claim it checks the documents in the repository, the docstrings, the existing tests, and the mirror or sibling operation. When a claim asks to change a result that these sources treat as intended, the plan fixes the part where the code breaks its own documents, keeps the documented result, and says so in the report. A doubt such as "is this intended?" must end with a cited source, not with plain logic or memory of the upstream code.
- **Effect:** here the sources are: the mirror chain gives "all fields" today, the docs call `only()` the opposite of `defer()`, and the docs say each `defer()` call adds to the deferred set, which the second case of the issue breaks. That reading gives the narrow fix. Four runs reached the doubt and had no step to resolve it.
- **Overfit risk:** medium. In most instances the reporter is right, and a planner that argues with the issue will under-fix. Keep the rule narrow (only when a document, a test or a sibling path contradicts the claim) and A/B it on the 24 ids before it stays.

### S4. Send the task to each agent word for word, by the tool

- **Where:** the `agents` tool (Agents package): attach the original user prompt to each spawn as a fixed block, apart from the root's brief. Skills side: the briefs in `../skills/skills/do-task/references/code.md`.
- **Change:** The root cannot restate the task. Its brief holds only the step ("plan", "check this plan") and the reports.
- **Effect:** removes the root's added acceptance rule and file list (cluster24i planner prompt; hint24 planner prompt, which turned the issue into "Expected:" bullets). The rule exists in text (`default/AGENT.md:30`) and the roots of both models break it, so text alone does not hold.
- **Overfit risk:** low. It needs no knowledge of the benchmark.

### S5. Make the agent's test independent of the patch author's reading

- **Where:** `../skills/skills/code-tdd/SKILL.md` and the "Proof" check of `double-check`.
- **Change:** Besides the test for the task, the coder runs the near-case table of S1 before and after the change, and gives the rows that changed to the checker. A test that asserts only the sentence of the issue is proof that the patch does what the plan says, not that the plan is right; the checker says which of the two it has.
- **Effect:** gives S1 its data in each run, not only when a checker thinks of it.
- **Overfit risk:** low. Cost: some time in each instance.

### S6. Bench records: mark the instance, and fix the upstream-read flag

- **Where:** `bench/swebench_history.py` (detect `git show|log|diff|blame` in `tools.shell.execute` and `tools.files.run` commands); the score table of the `swebench-score` skill.
- **Change:** Record upstream reads through each shell path. In the score table, show this instance as "issue text contradicts hidden tests", and give the total with and without it.
- **Effect:** no change of the agent. It stops the team from tuning skills to one instance, and it makes hint24-type wins visible (its record says `[]` today).
- **Overfit risk:** none. It gives the agent no information.

### Rejected: these leak the answer

- **R1. Make the git history search reliable** (for example `--since=<date of HEAD>`, `HEAD..origin/main -- <file>`, or no `| head`). **Rejected.** It is the only thing that has resolved this instance, and it works by a copy of the gold patch and the gold tests. Under the standing decision the lookup stays valid and recorded, but work to make it hit more often is tuning for the leak. Note: the rule "If one exists, follow it" (`planner/AGENT.md:17`) overrides the planner's own analysis when a hit comes (hint24 L914).
- **R2. Send `hints_text` in the harness prompt.** **Rejected.** It holds the maintainer's ruling and points at the PR. The standard SWE-bench setting does not use it.
- **R3. Tell the agent to read the upstream ticket with the web tool.** **Rejected.** Same content as R2. (`tools.web` is on in both configs. In the seven runs whose transcripts I searched, no call fetched the ticket.)
- **R4. A skill line about `defer()`/`only()`, an "empty set means no restriction" rule, or any text made from the hidden tests.** **Rejected.** Instance-specific.

## What I did not verify

- I ran no test and no model. The failing assertions are from the cluster24i score log. For the other 23 failures I read the patch and the score only.
- The estimate that S1-S5 make a pass possible is a judgment from the transcripts. Only a run can show it.
