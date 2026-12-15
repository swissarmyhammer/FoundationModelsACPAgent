---
name: swebench
description: Run a SWE-bench benchmark of this ACP agent, and evaluate it while it runs and after it ends. Takes one argument - a SWE-bench instance id (for example django__django-13447), a number N (run N instances), or nothing (evaluate the run that is in progress now). Use when the user says "swebench", "swe-bench", "run the bench", "bench run", "check the bench run", "watch the bench", "evaluate the bench", or "is the bench healthy". Starts a detached run, finds a live run, watches its log, does a deep scan every 10 minutes, and gives a ranked list of problems with evidence.
license: MIT OR Apache-2.0
compatibility: macOS. Needs swift, uv, git and python3; scoring needs docker. Reads bench/ of this package and the temporary clone of the agent.
metadata:
  author: swissarmyhammer
  version: 0.1.0
---

# swebench

Run SWE-bench Lite against `acp-agent`, and find the real problems in the run.

For the basics of the harness (the steps, the flags, the output files, the
score), read `bench/README.md`. This skill does not repeat them. It adds the
launch checks, the watch, and the evaluation.

**Rules**

- Do not stop, start or change a run that you did not start in this session.
- Do not edit the harness (`bench/*.py`) to do this work.
- Run each shell command so that it exits quickly. For a long job, use a
  detached launch (step A) and a Monitor (step C).
- A Monitor stops after 30 minutes at most, and each process that the
  Monitor command starts stops with it. So start a long step (the run, the
  score) with `nohup ... &` in a usual shell call. A Monitor only waits and
  watches. Do not start a step at the end of a wait loop in a Monitor.
- A wait loop must not find its own command line. Write the process pattern
  with a bracket, for example `pgrep -f '[s]webench_run\.py bench/preds\.NAME\.jsonl'`.
  The regex `[s]` finds the letter `s`, but the text `[s]` of the command line
  is not `s`, so the pattern cannot find the shell that holds it. Also do not
  put a background subshell (`( ... ) &`) in a wait-loop command: on macOS
  `pgrep` does not find its own ancestors, but that subshell is a sibling, and
  it holds the full command text.
- Write all notes and reports in ASD-STE100 Simplified Technical English.

## The argument

| Argument | What to do |
|---|---|
| an instance id, for example `django__django-13447` | Steps A, B, C, D, E with `-i <id>` |
| a number N | Steps A, B, C, D, E with `--limit N` (or `--sample N` for a sample in the ratio of the split) |
| nothing | Steps B, C, D, E on the run that is in progress now |

More than one id is also possible: `-i id1 id2 ...`. `-i` replaces `--limit`.
For many ids, put them in a file and use `-i $(cat ids.txt)`.

## The names of the outputs

Pick one NAME for each run, for example `code-context` or `django-13447`.
The output paths follow from NAME; `bench/README.md` ("Outputs") lists them.
The run log is `bench/run.NAME.log`, and an agent config is
`bench/NAME.config.yaml`. `scan.py --name NAME` finds all of them. The harness
appends to the predictions file, so use a new NAME for a new run, or `--force`.

## A. Launch

Do these checks first. Stop and tell the user if one fails.

1. **Build.** `swift build -c release`. The harness uses the release build
   first. After a new commit of a sibling package, `swift package update` first.
2. **Config.** If the run uses `--agent-config FILE`, read FILE:
   - Each group in `tools:` must have the state that the user wants. A
     group is on by default; `enabled: false` turns it off. A past run had
     `web: enabled: false` by mistake. Report each group that is off.
   - Report `tools.codeContext.semanticSearch` (false: no embedding pass,
     and `searchCode` answers with an error).
   - **Web needs no key.** With no key, the search uses the free public pages
     of Brave and DuckDuckGo. Do not require a key. If one of these variables
     is set, say its NAME only (never the value): `BRAVE_SEARCH_API_KEY`,
     `TAVILY_API_KEY`, `EXA_API_KEY`, `SERPER_API_KEY`, `KAGI_API_KEY`,
     `SEARXNG_URL`. The harness gives the agent a clean environment
     (`bench/swebench_env.py`), so check that it keeps the variable.
   - With web on, the agent can find the upstream fix. The web tool is part
     of the agent, so a fix that the agent finds and uses is a valid result.
     The scan shows it as information.
3. **No collision.** No other run must write the same files:

   ```bash
   ps -axo pid,etime,command | grep -E 'swebench_run.py|acp-agent acp' | grep -v grep
   ls -la bench/preds.NAME.jsonl bench/run.NAME.log 2>/dev/null
   ```

   If a live run uses the same predictions path, do not start. If an old log
   with the same name exists, move it: `mv bench/run.NAME.log bench/run.NAME.log.old-$(date +%H%M)`.
   One agent process uses the GPU; two runs at the same time make both slow.
4. **Launch detached**, so that the run survives a tool timeout:

   ```bash
   nohup sh -c 'uv run bench/swebench_run.py bench/preds.NAME.jsonl --limit N \
     --timeout 9000 --agent-config bench/NAME.config.yaml \
     2>&1 | tee bench/run.NAME.log' > /dev/null 2>&1 &
   ```

   For one instance use `-i <instance_id>` in place of `--limit N`. Add
   `--verbose` for one line for each session event (a large log). The default
   `--timeout` is 3000 s.
5. Wait about 1 minute, then check that the log has `agent binary` and
   `the instances of this run`.

## B. Find a live run

```bash
ps -axo pid,etime,command | grep -E 'swebench_run.py|acp-agent acp' | grep -v grep
P=$(pgrep -f '[a]cp-agent acp' | head -1)
lsof -a -p $P -d cwd -Fn | sed -n 's/^n//p'          # the temporary clone dir
```

- The harness command line gives the predictions path, so it gives NAME.
  The `tee` target is the run log.
- The agent cwd is a temporary dir. The clone is `<cwd>/repo`.
- The live transcript: `<cwd>/repo/.acp-agent/transcripts/<session>/transcript.jsonl`. The root session and each child agent session have one there. The live stall check ("live transcript has no new line") takes the newest line of all session transcripts of the clone, so a child that ended is no stall while the root or an other child writes; "no child session" means the clone has one session transcript and the recordings dir has none.
  The harness copies it to `bench/preds.NAME.transcripts/<id>/` only when the
  instance ends.
- The recordings of the tool-selection model: `$TMPDIR/acp-agent-recordings-*/`.
  Many old dirs are there; the scan takes the ones that changed after the run
  started.
- The code context index (read only): `sqlite3 "file:<cwd>/repo/.code-context/kit.db?mode=ro" "select count(*),sum(ts_indexed),sum(lsp_indexed),sum(embedded) from indexed_files;"`

## C. Watch

Arm a Monitor on the run log (30 minutes, the maximum). Re-arm it each time
it expires. The command shows the new lines of the log every 15 seconds, and
it ends when no `swebench_run.py` process for NAME is left. Put NAME in the
first line:

```bash
NAME=code-context; LOG=bench/run.$NAME.log
n=$(( $(wc -l < "$LOG") ))
show() {
  m=$(( $(wc -l < "$LOG") ))
  [ "$m" -gt "$n" ] && sed -n "$((n + 1)),${m}p" "$LOG" \
    | grep -v 'could not mark a changed file dirty' \
    | grep -E 'running the agent|done|EMPTY patch|TOO SLOW|ERROR|NO ENVIRONMENT|not supported|transcripts not kept|complete|Traceback|error|Killed|protocol'
  n=$m
}
while pgrep -f "[s]webench_run\.py bench/preds\.$NAME\.jsonl" >/dev/null; do show; sleep 15; done
show; echo "no swebench_run.py process for $NAME is left"
```

When the command ends, read the end of the log. `complete` tells that the
run ended normally. If the pattern finds no process at the start (for example,
the run uses an other predictions path), the command ends at once. Then use
step B to find the real command line.

The watcher warning `could not mark a changed file dirty` comes in bursts of
thousands. Do not stream it. Count it in the deep scan.

Do a deep scan (step D) about every 10 minutes while the run continues, and
one time after it ends. Use a self-paced loop (ScheduleWakeup or `/loop 10m`).

## D. Evaluate (the deep scan)

```bash
python3 .claude/skills/swebench/scripts/scan.py --name NAME --live --timeout 9000
```

Other forms: `--log`, `--preds`, `--runs`, `--config`, `--transcripts DIR ...`,
`--recordings DIR ...`, `--gap SECONDS` (default 60). A missing file gives a
note, not a failure. The scan works on a live run.

The scan reports these items:

| Area | What it checks |
|---|---|
| Config | groups that are off, `web` state, `semanticSearch`, web key names that are set, the `--agent-config` of the live harness, and a warning when the file changed after the run started |
| Progress | done / total, the time of each instance, a running instance near its limit (more than 80 %). When the run is not live (no process has the log open for write, and the log did not change in the limit of the open instance + 300 s), an instance with no end line is `stopped (no end line)`, with no time |
| Same run | a warning when the run log and the other inputs are of different runs: the log names other predictions, a transcript starts more than 300 s after (or before) the `running the agent` line of its instance, or a stopped log has no end line for an instance that has a prediction |
| Stalls | gaps of 60 s or more between transcript lines, with the output tokens of the next generation; each stall one time. A gap that ends with a long model output is no stall but a "long output" line: the rows within 2 s after the gap carry at least 15 characters for each second of the gap, from the `tokensOut` of a `generationCall` (4 characters a token), else the longest `argumentsJSON` of a `toolCallStarted` / `toolCalls` row or the longest `prompt` row (the prompt that a model wrote for a child agent) |
| Transcript | missing seq numbers (the router's selection sessions share the seq counter, so a gap is not always a lost line) |
| Row names | a row is named by its seq. The transcripts of bench default24b and later have no seq: then a row is `<session>#<row>`, the last 6 characters of the session dir and the number of the row in its file. The timeline of the test result before and after the last edit takes the order of the row times, as the root session and its child sessions interleave |
| Tools | calls / errors for each tool and each `tools.<group>.<verb>`; shell nonzero exits apart from tool failures. A shell command is a call of `tools.shell.run` (the canonical verb) or of an alias: `execute`, `exec`, `runCommand`, `command`, `sh`, `bash` (Multitool `ShellNames.swift`). Each test-run, edit and repeat check below reads each of these names |
| Made-up verbs | each `is not a function` error (for example `tools.code.runShell`; the correct verb is `tools.shell.run`), the hint, if the model recovered, and that error as the evidence |
| Web | `web.search` and `web.fetch` calls and errors; zero web calls when web is on; web not offered to the tool-selection model; results that look like the upstream fix (information in the TOOLS part, not a problem) |
| Skills / code context | `skills` tool results (`use skill`), `code_context.*` results, `"kind": "instructions"` lines |
| Self-matches | `files.grep` results that contain `.acp-agent/transcripts` lines. `.acp-agent` has no ignore rule in the clone, so grep finds the agent's own transcript |
| Repeated results | for each instance, the count of tool results that are the same as an earlier result of the same session, summed over the sessions of the instance, and the tool and the arguments of the largest group. The root session and each child agent session have their own transcript, and a session does not see the results of an other one, so one `skills use kanban` in each session is no repeat. A ULID and the `elapsedMs` / `durationMs` values do not count, so each empty `getLines` poll of a running command is the same result. The pending notice of a shell command is not a result. More than 8 repeats (`REPEAT_LIMIT` in `scan.py`) is a loop, and a problem. Each call of a loop succeeds, so the error counts do not show it |
| Test result before and after the last edit | for each instance, one line: the last test result before the last edit, and the first test result after it. A test run is a shell command (`tools.shell.run` or an alias) with `runtests.py`, `pytest`, `manage.py test`, `-m django test`, `-m unittest`, or a script `test_*.py`, `*_test.py`, `tests.py` (the same runners as the repeated test runs). Its result is the summary (`Ran N tests in Xs` with `OK` or `FAILED (...)`, or the pytest summary line). The scan reads the summary in each string of the result, in the shape that the snippet returns (`r.output`, `{ exit, out }`, a joined string), with no line numbers. Since Multitool 37b9407, an awaited shell call gives its real result in the snippet, so the summary is in the `runCode` result of that snippet. For a pending snippet, the summary is in its final result (the operation event of its completion token). For a command that went pending, the summary is in the `getLines` result that reads its command id. The command id is the `completionToken` of the pending notice, or the `commandID "<ULID>"` of a `tools.*` call that `did not finish` when the snippet ended. `SAME` marks two results that are the same apart from the run time: the edit did not change what the test says. It is a problem only when the result after the edit is not a pass (`FAILED`, errors, a pytest summary with `failed` / `error`, a crash, or a `Ran N tests` line with no `OK`): the edit did not fix a failing result. A pass before and after (`OK` -> `OK`) is a test move or a refactor, and keeps the mark with no problem |
| Repeated test runs | for each instance, each test run that runs the same tests as an earlier call of the same session with no edit between, by the seq of the two calls. A run in a child session (a tester after the coder) is no repeat of a run in an other session. The scan compares the normalized test run: the runner (`runtests.py`, `pytest`, `manage.py test`, `-m django test`, `-m unittest`, or a script `test_*.py`, `*_test.py`, `tests.py`) and its sorted module or test arguments. Redirects (`> file 2>&1`), pipes into other commands (`\| tail -N`), `cd ... &&` prefixes, `timeout` values, the path of the interpreter and the options do not count. It also reads a command that the snippet puts in a string variable first. An edit is a `files.edit` / `write` / `patch` call, or a shell command that changes a file: `git stash` / `checkout` / `restore` / `switch` / `reset` / `apply`, `sed -i`, `perl -i`, or python / perl / ruby / node code in a heredoc or in `-c` / `-e` with a write call (`open(p, 'w')`, `write_text`, `shutil.copy` / `move`, `os.rename` / `remove`). A write call whose target is a string literal, or a variable set to one, that is a `.txt` / `.log` / `.out` file or a file in a temp dir outside the clone (`/tmp/commit_msg.txt`) is no edit; a target that the scan cannot read is an edit. The body of a heredoc is not a command, but the body of `bash <<EOF` is. The same edits count for the test result before and after the last edit. A temporary change and its undo in one command, `git checkout <rev> -- <paths>` then `git checkout HEAD -- <same paths>`, or `git stash` then `git stash pop` / `apply`, are no edit, and a test run between them tested a state that the command undoes: it is no repo test run and gives no result. When one command has several test runs, each run gets its own summary, in the order of the output (with fewer summaries than runs, they go to the last runs), and the edits and results go to the timeline in the order of the command. A run whose output has a traceback with a frame of a test runner (`runtests.py`, `manage.py`, unittest, pytest, `django/test/`) and no summary is `crashed: a traceback and no test summary`. A test run that `&&` joins to an earlier command that does work (not `cd` / `echo` / `export` / `true`), with no summary in a result with a nonzero exit code, did not start, so it is no earlier run for the repeat check. A redirect (`> file`, `>> file`, `tee file`, `cat > file <<EOF`) to a file that looks like code is an edit: a file with an extension that is not `.log` / `.txt` / `.out`, and not under `/tmp`, `/private/tmp` or `/var/folders`. A redirect to an other file keeps output (the log of a test run). A temp debug module that the model creates with `cat >` and then removes with `rm` counts as one edit, at the create: the run between them reads the new file. `rm` is not an edit. Work outside the clone is neither a repo edit nor a repo test run: a command after `cd` into a temp dir (`/tmp`, `/private/tmp`, `/var/folders`) that is not the clone (the harness clones into `<temp dir>/repo`, so a path with a `repo` part is the clone), a git command whose `-C` / `--git-dir` / `--work-tree` is such a dir, and work in a `git worktree add <path>` of the same command. A relative `cd` stays where the shell is. So a test run in a copy of the old code (`/tmp/django-old`) and one in the repo are different runs: the copy is no repeat, and it gives no test result in the before/after line. The scan reads the command as a string expression: string literals and variables joined with `+` (`"python3 - <<'EOF'\n" + script + "\nEOF"`), with the `${name}` parts of a template literal resolved, and a variable gets the last string value that the snippet puts in it before the call. An edit of a file that a shell command of the instance writes (the log of a test run) is not an edit. For each repeat the scan gives the earlier result as the model saw it: `pending` (the pending notice, or the text that a `tools.*` call `did not finish`), `no output` (an empty result, a failed snippet, or a returned object with no value of the run), or `complete`. A result with a test summary is `complete`. This includes the final result of a pending snippet, because the session gives that result to the model when the snippet ends. A later `getLines` read of the command id of the earlier run makes it `complete`. A repeat after a `pending` or `no output` result is a problem: the model ran the tests again because it did not see the result |
| Watcher | count, unique files, rate per minute, peak per second, error types, and patched files that also got the warning |
| Log | other warnings and errors by kind, with counts and rate per hour |
| ACP | `acp.protocol_version.requested` / `answered` notices, version fallback, JSON-RPC error lines |
| Output | empty patches, instances that hit the timeout, recovery stop reasons (`_truncated`, `_repeated`, ...) |
| Score | the newest `preds.NAME.jsonl.score.*.json` |

**Limits of the data.** Know these before you trust a number:

- The transcript keeps the code of each `runCode` call. A `"kind":
  "toolCalls"` line has `entry.toolCalls[]`, each with `id` (`call_...`),
  `toolName` and `argumentsJSON`. For `runCode`, `argumentsJSON` is a JSON
  string with a `code` field. The result that the model got is a
  `"kind": "toolOutput"` line with `entry.entryId` equal to the call id. The
  scan pairs the two by that id, and gets the verbs from
  `tools\.([a-z_]+)\.([A-Za-z_]+)` in the code. A snippet with no
  `tools.*` verb counts as `runCode(no tools verb)`.
- An error counts for the verb that it names (`... is not a function`, or
  `Tool "edit" argument ...` for `files.edit`). Else it counts for each verb
  of the snippet.
- The other `toolOutput` lines are operation events:
  `[tool] name (ULID) running|completed|failed: ...`. Each `runCode` and
  shell command gives a `running ... End your answer now` notice, and a background
  shell command gives one `running` row for each chunk of its output. The scan
  does not count those notices as results. It gives their rows and their
  unique operations for each instance, and it reports an operation with more
  than 1000 rows as a problem. It counts the `runCode` result of the model
  only, so it does not count one call two times. It counts the final
  event of each shell command (tool `execute`, `run` or an alias). A
  transcript with no such event (bench default24b and later) keeps the
  shell result in the `runCode` result only: then the scan counts one
  `shell (in runCode)` result for each `runCode` call that calls a shell verb. Read the status from the prefix
  only; a grep result can quote other results that contain `running:`.
- A `runCode` result is an error only when it starts with
  `The snippet failed:`, has `... is not a function`, has a tool argument
  error, or has a JSON key that tells of a failure (`error`, `isError`,
  `status`/`statusCode` of 400 or more or `failed`, or a web `correction`
  with no `results`). The words TypeError, Error or failed in a file or in
  grep output are not errors.
- A `graphql` result is an error when it has a non-empty top-level `errors`
  list. The sample class is `graphql: <extensions.code>` of the first error,
  for example `graphql: GRAPHQL_PARSE_FAILED`.
- A shell result with a nonzero `exitCode` is normal work (a test that
  fails, a script that stops). The scan shows it apart as "nonzero exit" and
  does not count it as a tool failure. A tool failure is a timeout, a
  command that could not start, or an error key.
- The scan reads the config file as it is now. When the file changed after
  the first line of the run log, the scan gives a warning, shows the config
  in git at the last commit before the run start, and marks each config
  problem "not sure: config changed after the run started". The run log does
  not record the config path; the scan shows the `--agent-config` of a live
  harness process.
- The recordings dir has only the tool-selection model sessions (kinds
  `session`, `instructions`, `prompt`, `response`, `generationCall`). It has
  no ACP traffic. Its `Choose only from these ids:` list shows which verbs the
  agent offered (for example `web.search`), and its `response` rows show which
  verbs the router chose.
- ACP: the harness sends `protocolVersion: 2` (`bench/swebench_acp.py`,
  `PROTOCOL_VERSION`). The agent serves only v2
  (`Sources/FoundationModelsACPAgent/Agent/Initialization.swift`,
  `latestProtocolVersion`). On a mismatch the agent logs a notice with
  `acp.protocol_version.requested` and `acp.protocol_version.answered`, and
  answers v2. A JSON-RPC error makes the harness log `ERROR` for the instance.
  So check the run log; there is no other ACP record.
- The watcher warning keeps only the error type
  (`FoundationModelsCodeContext.CodeContextError`); the SQLite cause is lost.
  The burst comes also for files that nothing changed. If the agent edits a
  file that got the warning, `code_context` can give stale results for it.

**After the run ends** (`complete` in the log, no `swebench_run.py` process):
to score the run, use the swebench-score skill
([`.claude/skills/swebench-score/SKILL.md`](../swebench-score/SKILL.md)). It
checks docker, starts the score run detached, watches it, and gives the
report for each instance. Start the score in a new, usual shell call after the
watch of step C ends. Do not add the score command to the Monitor command of
step C: the score then stops when the Monitor stops. Then do the last deep scan:

```bash
python3 .claude/skills/swebench/scripts/scan.py --name NAME --timeout 9000
```

## E. Report

Give the report in this order. Keep it short.

1. **Problems**, ranked, most harmful first. Only real problems. Each one has
   its evidence: a file and seq number, a log line, or a count. Use the
   `PROBLEMS` part of the scan as the start, and check each item by hand
   before you report it.
2. **Progress**: done / total, the instance that runs now and its time, empty
   patches, timeouts, and the score when there is one.
3. **Tool stats**: calls / errors for each tool and verb, web calls, skills,
   code context, made-up verbs, self-matches, the repeated results, the test
   result before and after the last edit, the repeated test runs and the state
   of the earlier result of each, the watcher count, and the web
   results that look like the upstream fix. Such a result shows how the agent
   solved an instance. It is not a problem.

A run with web on and a run with web off use different tools. A comparison of
the two is a comparison of two configurations. Say this when you compare them.
