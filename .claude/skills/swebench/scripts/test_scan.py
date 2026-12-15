#!/usr/bin/env python3
"""test_scan.py -- the proof that scan.py counts the 'running' notices by
operation, and that it does not show a stopped run as a live run.

On 2026-10-05 scan.py said "18173 'running' notices" for the run
`code-context`. That was the count of transcript rows: one execute operation
of django__django-14667 wrote 13663 of them. On the old log
`run.code-context.log.web-off-0717` it also said "django__django-13447 runs
16347s of its 5400s limit", for a run that had stopped two days before. And it
did not tell that the old log and the transcripts were of two different runs.
These tests hold the correct behaviour (task ^5m3n22z).

Each test writes a small fake run log, predictions and transcripts into a
temporary directory. The tests need the standard library only:

    python3 -m unittest discover --start-directory .claude/skills/swebench/scripts
"""
import contextlib
import datetime as dt
import gc
import importlib.util
import io
import json
import os
import tempfile
import unittest
import warnings
from pathlib import Path

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("swebench_scan_script", HERE / "scan.py")
scan = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(scan)

# The instances of the fake runs.
FIRST, SECOND = "django__django-13447", "django__django-14667"
# The time limit of an instance in the fake logs, in seconds.
LIMIT = 5400
# The time of the first agent line of the old fake run (local time). It is the
# time of the old log of 2026-10-05.
OLD_START = dt.datetime(2026, 10, 5, 7, 10, 26)
# The time from the "running the agent" line to the first transcript line in
# a real run is 10 to 26 seconds.
SAME_RUN_DELAY = dt.timedelta(seconds=15)
# The delay of the transcripts of the new run after the line of the old log.
OTHER_RUN_DELAY = dt.timedelta(seconds=488)
# The time from the last log line to the last change of the log file.
WRITE_DELAY = dt.timedelta(seconds=60)
# The count of single-byte writes of the command of task ^p8c7snm: one write
# for each test, as the Django test runner writes one "." for each test.
ONE_BYTE_WRITES = 10000
# The scan reports a gap of this many seconds between two transcript lines as a stall.
STALL_GAP = 60


def clock(t):
    """Give the HH:MM:SS prefix of a run log line for the local time t."""
    return t.strftime("%H:%M:%S")


def apple_time(t):
    """Give the transcript time (seconds since 2001-01-01 UTC) of the local time t."""
    return (t.astimezone(dt.timezone.utc) - scan.APPLE_EPOCH).total_seconds()


def started_line(inst, t, number=1, limit=LIMIT):
    """Give the run log line that starts the agent on inst at the local time t."""
    return (f"{clock(t)} running the agent... instance={inst} number={number} of=16 "
            f"limit_seconds={limit} prompt=source-only-v1")


def write_log(path, lines, mtime):
    """Write a run log, and set its change time.

    - path: the log file.
    - lines: the lines of the log.
    - mtime: the local datetime of the last change of the file.
    """
    path.write_text("".join(line + "\n" for line in lines))
    stamp = mtime.timestamp()
    os.utime(path, (stamp, stamp))


def write_rows(path, rows):
    """Write rows to a JSON Lines file. Make the parent dirs first."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(r) + "\n" for r in rows))


def running_line(op, tool="execute"):
    """Give the text line of one 'running' operation event of op."""
    return f"[{tool}] {tool} shell ({op}) running: stderr: ."


def running_row(op, seq, t, tool="execute", events=1):
    """Give a transcript row of 'running' operation events of op at the local time t.

    - events: the count of events in the row. Since Router ^zze1067, the
      journal merges consecutive progress events of one operation into one
      row, with one text line for each event.
    """
    return {"kind": "toolOutput", "seq": seq, "ts": apple_time(t),
            "text": "\n".join([running_line(op, tool)] * events),
            "entry": {"entryId": f"01ENTRY{seq:019d}", "toolName": tool, "segments": []}}


def completed_row(op, seq, t, tool="execute"):
    """Give a transcript row of the final 'completed' event of op at the local time t."""
    return {"kind": "toolOutput", "seq": seq, "ts": apple_time(t),
            "text": f'[{tool}] {tool} shell ({op}) completed: {{"exitCode":0}}',
            "entry": {"entryId": f"01ENTRY{seq:019d}", "toolName": tool, "segments": []}}


def write_transcript(transcripts, inst, rows, session="01SESSION"):
    """Write the transcript of the session of inst in a kept transcripts dir."""
    write_rows(transcripts / inst / session / "transcript.jsonl", rows)


def notices(op, count, start, first_seq=1):
    """Give count 'running' rows of op, one second apart, from the local time start."""
    return [running_row(op, first_seq + i, start + dt.timedelta(seconds=i)) for i in range(count)]


def call_row(seq, cid, tool, args):
    """Give the transcript row of one tool call of the model.

    - cid: the call id. The result row of the call has the same id.
    - args: the arguments of the call, as a dict.
    """
    return {"kind": "toolCalls", "seq": seq, "ts": apple_time(OLD_START),
            "entry": {"entryId": f"ENTRY-{seq}",
                      "toolCalls": [{"id": cid, "toolName": tool, "argumentsJSON": json.dumps(args)}]}}


def result_row(seq, cid, tool, text):
    """Give the transcript row of the result that the model got for the call cid."""
    return {"kind": "toolOutput", "seq": seq, "ts": apple_time(OLD_START),
            "entry": {"entryId": cid, "toolName": tool, "segments": [{"type": "text", "content": text}]}}


def model_call(seq, tool, args, text):
    """Give the call row and the result row of one tool call of the model, at seq and seq + 1."""
    cid = f"call_{seq:08d}"
    return [call_row(seq, cid, tool, args), result_row(seq + 1, cid, tool, text)]


def ulid(n):
    """Give a fake ULID (26 characters of the Crockford alphabet) that differs for each n."""
    return f"01M4{n:022d}"


def snippet(seq, code, detail):
    """Give the rows of one runCode call with the code, whose snippet result has the detail."""
    result = {"pending": False, "completionToken": ulid(seq), "outcome": "succeeded", "detail": detail}
    return model_call(seq, "runCode", {"code": code}, json.dumps(result))


def pending_notice(command_id):
    """Give the detail of an execute call: the notice that the command runs in the background."""
    return json.dumps(json.dumps({"pending": True, "completionToken": command_id,
                                  "next": "The command is running in the background, and this is not its result."}))


def pending_snippet(seq, code):
    """Give the rows of one runCode call with the code, whose snippet still runs in the background.

    The result is the notice of the snippet, not a snippet result. The
    transcript has no final operation event for its completion token.
    """
    result = {"pending": True, "completionToken": ulid(seq),
              "next": "The snippet is still running in the background, and this is not its result."}
    return model_call(seq, "runCode", {"code": code}, json.dumps(result))


def numbered_lines(lines):
    """Give the output lines as the shell tool gives them: "1: text", "2: text", ..."""
    return [f"{i}: {line}" for i, line in enumerate(lines, start=1)]


def shell_lines(command_id, lines):
    """Give the detail of a getLines call that read the output lines of the command."""
    return json.dumps({"commandID": command_id, "first": 1, "last": len(lines), "lines": numbered_lines(lines),
                       "status": "completed"})


def runtests_rows(seq, command_id, summary_lines):
    """Give the rows of a test run: an execute call of runtests.py, then the getLines call that reads its output."""
    start = snippet(seq, 'const r = await tools.shell.execute({ command: "python tests/runtests.py urls" });',
                    pending_notice(command_id))
    read = snippet(seq + 2, f'const r = await tools.shell.getLines({{ commandID: "{command_id}" }});',
                   shell_lines(command_id, ["E", "-" * 70] + summary_lines))
    return start + read


def edit(seq):
    """Give the rows of one files.edit call that the agent applied."""
    return snippet(seq, 'const r = await tools.files.edit({ path: "django/urls/resolvers.py", find: "a", replace: "b" });',
                   json.dumps({"applied": 1, "status": "applied"}))


def plain_call(seq, code, text):
    """Give the rows of one runCode call with the code, whose result is the plain text.

    The transcripts of the runs of 2026-10-11 and later keep the result of a
    snippet as the text that the model got, with no completionToken wrapper.
    """
    return model_call(seq, "runCode", {"code": code}, text)


def execute_code(command, returned="r"):
    """Give the code of a snippet that runs the shell command, and returns the expression returned."""
    return f"const r = await tools.shell.execute({{ command: {json.dumps(command)}, timeout: 1800 }});\nreturn {returned};"


def inline_report(lines, exit_code=0):
    """Give the report of a shell command that ended inline, with its output lines."""
    return json.dumps({"commandID": ulid(99), "durationMs": 400, "exitCode": exit_code, "lineCount": len(lines),
                       "lines": numbered_lines(lines), "output": numbered_lines(lines), "status": "completed"})


def awaited_report(lines, exit_code=0):
    """Give the result of a snippet that returns `{ exit: r.exitCode, out: r.output }` of an awaited execute call.

    Since Multitool 37b9407 an awaited execute call in a snippet gives the
    real result, so the output of the command is in the snippet result.
    """
    return json.dumps({"exit": exit_code, "out": numbered_lines(lines)})


def plain_pending(token):
    """Give the plain result of a runCode call that still runs: the notice with the completion token."""
    return json.dumps({"pending": True, "completionToken": token,
                       "next": "The snippet is still running in the background, and this is not its result."})


def snippet_end_row(seq, token, detail):
    """Give the final operation event of the pending snippet token, whose final result is the detail."""
    return {"kind": "toolOutput", "seq": seq, "ts": apple_time(OLD_START),
            "text": f"[runCode] runCode ({token}) completed: {detail}",
            "entry": {"entryId": f"01ENTRY{seq:019d}", "toolName": "runCode",
                      "segments": [{"contentJSON": json.dumps({"correlationID": token, "detail": detail})}]}}


# The text that a snippet result gets when a tools.* call of the snippet still
# runs in the background (django__django-13964 of the run pending-inner-1012).
PENDING_INNER = ('{"rm":"applied"}\n\nThis snippet ended, but these tools.* calls that it started did not finish. '
                 'They continue in the background:\n- tools.shell.execute: tool "execute", op "execute shell", '
                 f'commandID "{ulid(7)}"\nDo not run these calls again. This is not the result.')


def quiet(fn, *args):
    """Call fn with args. Give the text that it writes to stdout."""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        fn(*args)
    return out.getvalue()


class ScanTestCase(unittest.TestCase):
    """A temporary bench dir, and a fresh result of the scan for each test."""

    def setUp(self):
        """Make the bench dir and the paths of the fake run in it."""
        self.tmp = tempfile.TemporaryDirectory()
        self.bench = Path(self.tmp.name) / "bench"
        self.bench.mkdir()
        self.log = self.bench / "run.x.log"
        self.preds = self.bench / "preds.x.jsonl"
        self.transcripts = self.bench / "preds.x.transcripts"
        self.R = scan.new_result()

    def tearDown(self):
        """Remove the bench dir."""
        self.tmp.cleanup()

    def scan_run(self):
        """Run the steps of the scan that read the log, the preds and the transcripts.

        Give the text of the steps, the check of the run and the progress.
        """
        steps = (lambda: scan.scan_log(str(self.log), LIMIT, self.R),
                 lambda: scan.scan_preds(str(self.preds), None, self.R),
                 self.scan_kept_transcripts,
                 lambda: scan.check_same_run(self.R, str(self.preds)),
                 lambda: scan.progress(self.R, LIMIT))
        return "".join(quiet(step) for step in steps)

    def scan_kept_transcripts(self):
        """Run the transcript step of the scan on the kept transcripts dir."""
        scan.scan_transcripts([str(self.transcripts)], STALL_GAP, self.R)

    def scan_rows(self, inst, rows):
        """Scan one transcript of inst with the rows.

        Give the output of the loop report and of the problems.
        """
        write_transcript(self.transcripts, inst, rows)
        quiet(self.scan_kept_transcripts)
        return quiet(scan.report_loops, self.R) + quiet(scan.problems, self.R)

    def problem_texts(self):
        """Give the 'what' text of each problem that the scan found."""
        return [what for _, what, _ in self.R["problems"]]

    def problems_with(self, *texts):
        """Give the problems whose 'what' text contains each of texts."""
        return [p for p in self.R["problems"] if all(text in p[1] for text in texts)]


class RunningNoticesCountOperations(ScanTestCase):
    """The 'running' notices are counted by operation, for each instance."""

    def test_the_count_gives_the_rows_and_the_unique_operations(self):
        """One operation writes many 'running' rows. A count of rows says
        nothing about how many operations ran, so the scan gives both."""
        write_transcript(self.transcripts, FIRST,
                         notices("01OPA", 3, OLD_START) + notices("01OPB", 1, OLD_START, first_seq=10))
        write_transcript(self.transcripts, SECOND, notices("01OPC", 2, OLD_START))
        quiet(self.scan_kept_transcripts)
        out = quiet(scan.report_tools, self.R)
        self.assertIn("'running' notices (not counted above): 6 rows from 3 operations", out)
        self.assertIn(f"{FIRST}=2/4", out)
        self.assertIn(f"{SECOND}=1/2", out)

    def test_the_final_event_of_an_operation_is_not_a_running_notice(self):
        """A 'completed' row ends an operation. It is not a notice, so it must
        not add to the rows or to the operations."""
        write_transcript(self.transcripts, FIRST,
                         notices("01OPA", 2, OLD_START) + [completed_row("01OPA", 5, OLD_START)])
        quiet(self.scan_kept_transcripts)
        out = quiet(scan.report_tools, self.R)
        self.assertIn("'running' notices (not counted above): 2 rows from 1 operations", out)

    def test_an_operation_with_more_rows_than_the_flood_limit_is_a_problem(self):
        """django__django-14667 wrote 13663 rows for one execute operation.
        The scan must name the instance and the operation."""
        self.scan_rows(SECOND, notices("01FLOOD", scan.RUNNING_FLOOD + 1, OLD_START))
        hits = self.problems_with(SECOND)
        self.assertEqual(len(hits), 1, self.problem_texts())
        self.assertIn(f"{scan.RUNNING_FLOOD + 1} 'running' rows", hits[0][1])
        self.assertIn("01FLOOD", hits[0][2])

    def test_an_operation_at_the_flood_limit_is_not_a_problem(self):
        """The limit itself is normal output. Only more rows than the limit is a flood."""
        self.scan_rows(SECOND, notices("01EDGE", scan.RUNNING_FLOOD, OLD_START))
        self.assertEqual(self.problems_with("'running' rows"), [])

    def test_a_merged_row_of_many_events_is_one_row_and_no_flood(self):
        """Task ^p8c7snm: since Router ^zze1067, the journal writes the first
        progress event of an operation as its own row, and merges the next
        consecutive progress events into one row. A command that writes 10000
        single bytes thus gives a few rows. The scan must count the merged
        row as one row, and must not report a flood for it."""
        rows = [running_row("01MERGED", 1, OLD_START),
                running_row("01MERGED", 2, OLD_START, events=ONE_BYTE_WRITES),
                completed_row("01MERGED", 3, OLD_START)]
        self.scan_rows(SECOND, rows)
        self.assertEqual(self.R["tools"]["running"][SECOND]["01MERGED"], 2)
        self.assertEqual(self.problems_with("'running' rows"), [])


class LogTimesTakeTheDayOfTheLog(ScanTestCase):
    """The HH:MM:SS times of a run log get the day of the log file, not today."""

    def test_an_old_log_starts_on_the_day_that_it_was_written(self):
        """The old log of 2026-10-05 must not start today. A wrong day makes
        each compare with a transcript time or a config change time wrong."""
        write_log(self.log, [started_line(FIRST, OLD_START)], OLD_START + WRITE_DELAY)
        self.assertEqual(scan.run_start(str(self.log)), OLD_START)

    def test_a_last_line_before_midnight_takes_the_day_before_the_change(self):
        """The file can change a few seconds after midnight, when the last
        line has a time before midnight. That line is of the day before."""
        late = dt.datetime(2026, 10, 5, 23, 59, 50)
        write_log(self.log, [started_line(FIRST, late)], late + WRITE_DELAY)
        self.assertEqual(scan.run_start(str(self.log)), late)


class AStoppedRunIsNotRunning(ScanTestCase):
    """An instance with no end line runs only when the run is live."""

    def test_an_old_log_shows_an_instance_with_no_end_as_stopped(self):
        """The old log has no end line for 13447 and no process writes it.
        The instance stopped; the scan must not compute its time against now."""
        write_log(self.log, [started_line(FIRST, OLD_START)], OLD_START + WRITE_DELAY)
        out = self.scan_run()
        self.assertIn("stopped (no end line)", out)
        self.assertNotIn("RUNNING", out)
        self.assertEqual(self.problems_with("limit"), [])

    def test_a_live_log_shows_the_instance_near_its_limit(self):
        """A log that changed in the limit of its open instance is live. The
        output for a live run stays as it was."""
        now = dt.datetime.now().replace(microsecond=0)
        limit = 100
        start = now - dt.timedelta(seconds=95)
        write_log(self.log, [started_line(FIRST, start, limit=limit)], now)
        out = self.scan_run()
        self.assertIn("RUNNING", out)
        self.assertIn("NEAR THE LIMIT", out)
        self.assertTrue(self.problems_with(FIRST, "limit"), self.problem_texts())

    def test_a_process_that_writes_the_log_makes_an_old_log_live(self):
        """The harness can stay quiet for longer than the limit allows. A
        process that has the log open for write is the sure sign of a live run."""
        write_log(self.log, [started_line(FIRST, OLD_START)], OLD_START + WRITE_DELAY)
        self.assertTrue(scan.run_is_live(str(self.log), LIMIT, writers=["4242"]))

    def test_an_old_log_with_no_writer_is_not_live(self):
        """With no writer and no change in the limit of the open instance, the run stopped."""
        write_log(self.log, [started_line(FIRST, OLD_START)], OLD_START + WRITE_DELAY)
        self.assertFalse(scan.run_is_live(str(self.log), LIMIT, writers=[]))

    def test_lsof_output_gives_only_the_processes_that_write(self):
        """A reader (for example `tail -f`) does not make a run live; a writer does."""
        text = "p11\nf3\nar\np22\nf1\naw\np33\nf4\nau\n"
        self.assertEqual(scan.parse_writers(text), ["22", "33"])


class InputsOfDifferentRuns(ScanTestCase):
    """The scan warns when the log and the other inputs are of different runs."""

    def write_old_log(self, preds_name="bench/preds.x.jsonl"):
        """Write the stopped log of the old run: 13447 starts and has no end."""
        write_log(self.log, [
            f"{clock(OLD_START)} the instances of this run instances=16 to_do=16 predictions={preds_name}",
            started_line(FIRST, OLD_START)], OLD_START + WRITE_DELAY)

    def warnings(self, out):
        """Give the warning lines about different runs in out."""
        return [line for line in out.splitlines() if "different runs" in line]

    def test_a_transcript_that_starts_long_after_the_log_line_gives_a_warning(self):
        """The new run of the same NAME wrote the transcripts 488 s after the
        old log started the same instance. They are of another run."""
        self.write_old_log()
        write_transcript(self.transcripts, FIRST, notices("01OPA", 1, OLD_START + OTHER_RUN_DELAY))
        out = self.scan_run()
        self.assertTrue(self.warnings(out), out)
        self.assertTrue(self.problems_with("different runs"))

    def test_a_transcript_that_starts_before_the_log_line_gives_a_warning(self):
        """A transcript of the same run cannot start before the log starts its instance."""
        self.write_old_log()
        write_transcript(self.transcripts, FIRST, notices("01OPA", 1, OLD_START - dt.timedelta(days=1)))
        self.assertTrue(self.warnings(self.scan_run()))

    def test_a_transcript_of_the_same_run_gives_no_warning(self):
        """The transcript of the same run starts some seconds after the log line."""
        self.write_old_log()
        write_transcript(self.transcripts, FIRST, notices("01OPA", 1, OLD_START + SAME_RUN_DELAY))
        out = self.scan_run()
        self.assertEqual(self.warnings(out), [])

    def test_a_log_that_names_other_predictions_gives_a_warning(self):
        """The log names the predictions file of its run. Other predictions are of another run."""
        self.write_old_log(preds_name="bench/preds.other.jsonl")
        self.assertTrue(self.warnings(self.scan_run()))

    def test_a_prediction_for_an_instance_that_a_stopped_log_did_not_end_gives_a_warning(self):
        """A stopped run did not end 13447, so it did not write its prediction.
        A row for 13447 in the predictions comes from another run."""
        self.write_old_log()
        write_rows(self.preds, [{"instance_id": FIRST, "model_patch": "diff --git a/x b/x\n"}])
        self.assertTrue(self.warnings(self.scan_run()))


class AnUpstreamFixFromTheWebIsInformation(ScanTestCase):
    """The decision of 2026-10-07: an upstream fix that the agent finds on the
    web and uses is a valid result. The scan shows it, but not as a problem
    (task ^x2b83hh)."""

    # A web result of django__django-13447 that holds the upstream commit patch.
    UPSTREAM_ITEM = f"{FIRST} seq 7: From 0123456789abcdef0123456789abcdef01234567 Mon Sep 17 00:00:00 2001"

    def setUp(self):
        """Give the result of the scan one web result that looks like the upstream fix."""
        super().setUp()
        self.R["tools"]["upstream"].append(self.UPSTREAM_ITEM)

    def test_an_upstream_fix_is_not_a_ranked_problem(self):
        """The upstream fix shows how the agent solved an instance. It is not a problem."""
        quiet(scan.problems, self.R)
        self.assertEqual(self.problems_with("upstream"), [])

    def test_the_tools_part_shows_the_upstream_fix(self):
        """The information stays in the TOOLS part, so a person can see it."""
        out = quiet(scan.report_tools, self.R)
        self.assertIn(f"== results that look like the upstream fix (web): 1 ['{self.UPSTREAM_ITEM}']", out)

    def test_no_output_says_that_the_score_does_not_measure_the_agent(self):
        """A score with web on is a valid score of the agent."""
        out = quiet(scan.report_tools, self.R) + quiet(scan.problems, self.R)
        self.assertNotIn("does not measure the agent", out)


class AMadeUpVerbRecoversInAnyGroup(ScanTestCase):
    """The model recovers from a made-up verb when its next snippet that
    succeeds no longer calls it. The correct verb is often in a different
    group: tools.code.runShell becomes tools.shell.execute (planner24, 14016)."""

    MADE_UP = "tools.code.runShell"
    FAILED = ("The snippet failed: tools.code.runShell is not a function. "
              "(In 'tools.code.runShell({ command: \"pwd\" })', 'tools.code.runShell' is undefined) (line 1)\n\n"
              "tools.code.runShell does not exist. Call tools.shell.execute instead.")

    def made_up_call(self, seq):
        """Give the rows of one snippet that calls the made-up verb and fails."""
        return snippet(seq, "return await tools.code.runShell({ command: 'pwd' });", self.FAILED)

    def test_a_success_with_a_verb_of_another_group_is_a_recovery(self):
        """The next snippet uses tools.shell.execute and succeeds: one recovery."""
        rows = self.made_up_call(1) + snippet(3, "return await tools.shell.execute({ command: 'pwd' });",
                                              '{"output": "/repo"}')
        self.scan_rows(FIRST, rows)
        self.assertEqual(self.R["tools"]["made_up"][self.MADE_UP], 1)
        self.assertEqual(self.R["tools"]["recovered"][self.MADE_UP], 1)

    def test_a_snippet_that_fails_again_is_not_a_recovery(self):
        """The next snippet fails too: no recovery yet."""
        rows = self.made_up_call(1) + self.made_up_call(3)
        self.scan_rows(FIRST, rows)
        self.assertEqual(self.R["tools"]["made_up"][self.MADE_UP], 2)
        self.assertEqual(self.R["tools"]["recovered"][self.MADE_UP], 0)


class AGraphQLErrorIsAToolError(ScanTestCase):
    """A graphql result with a non-empty "errors" list is an error of the
    graphql tool. In default3 (2026-12-15) the double-check agent got 43
    GRAPHQL_PARSE_FAILED results, and the scan said "graphql 63 / 0"."""

    QUERY = {"query": 'mutation { kanban { addComment(input: { task: "t", body: "x" }) { author { name } } }'}
    PARSE_FAILED = json.dumps({"errors": [{"message": "Syntax Error GraphQL request (1:93) Expected Name, found <EOF>",
                                           "extensions": {"code": "GRAPHQL_PARSE_FAILED"}}]})
    OK = json.dumps({"data": {"kanban": {"addComment": {"author": {"name": "agent"}}}}})

    def test_a_result_with_errors_counts_as_an_error_with_its_code(self):
        """Two failed calls and one good call: 3 calls, 2 errors, and the code in the samples."""
        rows = (model_call(1, "graphql", self.QUERY, self.PARSE_FAILED)
                + model_call(3, "graphql", self.QUERY, self.PARSE_FAILED)
                + model_call(5, "graphql", self.QUERY, self.OK))
        self.scan_rows(FIRST, rows)
        self.assertEqual(self.R["tools"]["tool"]["graphql"], 3)
        self.assertEqual(self.R["tools"]["tool_err"]["graphql"], 2)
        self.assertIn("graphql: GRAPHQL_PARSE_FAILED", self.R["tools"]["samples"])

    def test_data_with_an_empty_errors_list_is_not_an_error(self):
        """An empty "errors" list beside the data is a success."""
        ok = json.dumps({"data": {"code": {"grep": {"items": [], "total": 0}}}, "errors": []})
        self.scan_rows(FIRST, model_call(1, "graphql", {"query": "{ code { grep(pattern: \"x\") { total } } }"}, ok))
        self.assertEqual(self.R["tools"]["tool_err"]["graphql"], 0)


class ConfigTestCase(ScanTestCase):
    """A scan test that writes an agent config and reads the config part of the scan."""

    def config_text(self, yaml_text):
        """Write yaml_text as the agent config, and give the config part of the scan."""
        config = self.bench / "x.config.yaml"
        config.write_text(yaml_text)
        return quiet(scan.scan_config, str(config), self.R)


class TheConfigStatesTheGitGroup(ConfigTestCase):
    """The config part states `tools.git.enabled`, as it states the web group
    (task ^exkkyyr). A run with the git tools reads the git history of the
    clone, so a person must see if the run had them."""

    def test_the_config_part_states_git_off(self):
        """`enabled: false` turns the git group off, and the scan says so."""
        out = self.config_text("tools:\n  git:\n    enabled: false\n")
        self.assertIn("tools.git.enabled = false", out)
        self.assertIs(self.R["git_enabled"], False)

    def test_the_config_part_states_git_on(self):
        """The bench config sets `enabled: true` so that the run states it."""
        out = self.config_text("tools:\n  git:\n    enabled: true\n")
        self.assertIn("tools.git.enabled = true", out)
        self.assertIs(self.R["git_enabled"], True)

    def test_a_config_with_no_git_entry_states_the_default(self):
        """A group that the config does not name is on by default."""
        out = self.config_text("tools:\n  web:\n    enabled: true\n")
        self.assertIn("tools.git.enabled = (not set: on by default)", out)
        self.assertIs(self.R["git_enabled"], True)

    def test_a_git_body_of_false_is_off(self):
        """The builtin config turns a group off with `false` as its whole body."""
        out = self.config_text("tools:\n  git: false\n")
        self.assertIn("tools.git.enabled = false", out)
        self.assertIn("groups that are off: git", out)


class TheConfigStatesTheEnvironmentGroup(ConfigTestCase):
    """The config part states `tools.environment.enabled`, as it states the
    web and git groups (task ^fn8sfpv). A run with the environment tools can
    give the model each variable of the agent process, so a person must see
    if the run had them."""

    def test_the_config_part_states_environment_off(self):
        """`enabled: false` turns the environment group off, and the scan says so."""
        out = self.config_text("tools:\n  environment:\n    enabled: false\n")
        self.assertIn("tools.environment.enabled = false", out)
        self.assertIs(self.R["environment_enabled"], False)

    def test_the_config_part_states_environment_on(self):
        """The bench config sets `enabled: true` so that the run states it."""
        out = self.config_text("tools:\n  environment:\n    enabled: true\n")
        self.assertIn("tools.environment.enabled = true", out)
        self.assertIs(self.R["environment_enabled"], True)

    def test_a_config_with_no_environment_entry_states_the_default(self):
        """The environment group is on by default, as the builtin config of the agent sets it."""
        out = self.config_text("tools:\n  web:\n    enabled: true\n")
        self.assertIn("tools.environment.enabled = (not set: on by default)", out)
        self.assertIs(self.R["environment_enabled"], True)

    def test_an_environment_body_of_false_is_off(self):
        """The builtin config turns a group off with `false` as its whole body."""
        out = self.config_text("tools:\n  environment: false\n")
        self.assertIn("tools.environment.enabled = false", out)
        self.assertIn("groups that are off: environment", out)


class RepeatedResultsAreALoop(ScanTestCase):
    """The scan counts the tool results that repeat an earlier result of the
    same instance (task ^8q8m1r4). Each call of such a loop succeeds, so the
    count of errors does not show it."""

    # The arguments and the result of the `list skill` loop of django__django-14667.
    LIST_SKILL = {"op": "list skill", "filter": "detected"}
    SKILL_TEXT = "- detected-projects: Discover project types, build commands, test commands."

    # The text of each problem about repeated results.
    REPEAT_TEXT = "repeat an earlier result"

    def skill_calls(self, count):
        """Give count `list skill` calls with the same result."""
        return [row for i in range(count) for row in model_call(10 * i, "skills", self.LIST_SKILL, self.SKILL_TEXT)]

    def test_eighteen_calls_with_the_same_result_are_a_loop(self):
        """18 calls with the same result give 17 repeats. The scan names the
        instance and the count, and the tool and the arguments of the group."""
        out = self.scan_rows(SECOND, self.skill_calls(18))
        hits = self.problems_with(self.REPEAT_TEXT)
        self.assertEqual(len(hits), 1, self.problem_texts())
        self.assertIn(SECOND, hits[0][1])
        self.assertIn("17 tool results repeat an earlier result", hits[0][1])
        self.assertIn('18 x skills {"filter": "detected", "op": "list skill"}', hits[0][2])
        self.assertIn(f"{SECOND}: 17 repeated results", out)

    def test_repeats_at_the_limit_are_not_a_loop(self):
        """A model can read the same thing again some times for a good reason.
        Only more repeats than REPEAT_LIMIT are a loop."""
        self.scan_rows(SECOND, self.skill_calls(scan.REPEAT_LIMIT + 1))
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])

    def test_results_that_differ_only_in_a_ulid_are_the_same(self):
        """The getLines polling loop of django__django-13964: each poll of a
        running command gives no lines. The command id differs from command to
        command, but the model learns nothing new from each poll."""
        rows = []
        for i in range(18):
            rows += snippet(10 * i, f'tools.shell.getLines({{ commandID: "{ulid(i)}" }});',
                            json.dumps({"commandID": ulid(i), "first": 0, "last": 0, "lines": [], "status": "running"}))
        self.scan_rows(SECOND, rows)
        self.assertEqual(len(self.problems_with(self.REPEAT_TEXT)), 1, self.problem_texts())

    def test_a_call_with_many_lines_gives_one_report_line(self):
        """The code of a runCode call has newlines. On the run code-context-1008
        they moved the LOOP mark of django__django-14155 to a line of its own.
        The report gives each instance on one line, with its mark."""
        code = 'const r = await tools.shell.getLines({ commandID: "X" });\nreturn r;\n'
        rows = []
        for i in range(18):
            rows += snippet(10 * i, code, json.dumps({"lines": [], "status": "running"}))
        out = self.scan_rows(SECOND, rows)
        self.assertIn(f'{SECOND}: 17 repeated results; largest group 18 x runCode '
                      f'const r = await tools.shell.getLines({{ commandID: "X" }}); return r;  LOOP', out)

    def test_pending_notices_are_not_repeated_results(self):
        """Each execute call gives the notice that the command runs in the
        background. That notice is not a result, so it is not a repeat."""
        rows = []
        for i in range(18):
            rows += snippet(10 * i, f'tools.shell.execute({{ command: "ls {i}" }});', pending_notice(ulid(i)))
        self.scan_rows(SECOND, rows)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])

    def test_snippet_notices_with_no_final_result_are_not_repeated_results(self):
        """A runCode result can be the notice that the snippet still runs in
        the background. When the transcript has no final result for it, the
        model got no output. A notice is not a result, so 18 such notices are
        not a loop (review finding of 2026-10-08 on task ^8q8m1r4)."""
        rows = []
        for i in range(18):
            rows += pending_snippet(10 * i, f'tools.shell.execute({{ command: "ls {i}" }});')
        self.scan_rows(SECOND, rows)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])


class TheTestResultBeforeAndAfterTheLastEdit(ScanTestCase):
    """The scan compares the last test result before the last edit with the
    first test result after it (task ^8q8m1r4). In django__django-14155 both
    were `Ran 1 test in 0.000s FAILED (errors=1)`: the test did not load, and
    the edit did not change that."""

    NOT_LOADED = ["Ran 1 test in 0.000s", "", "FAILED (errors=1)"]
    # The output of a test run that passed.
    PASSED = ["Ran 9 tests in 0.017s", "", "OK"]
    # The test command of the fake runs.
    COMMAND = "python tests/runtests.py urls 2>&1 | tail -15"
    # The text of each problem about a test result that the edit did not change.
    SAME_TEXT = "same before and after"

    def test_the_same_summary_before_and_after_the_edit_marks_the_instance(self):
        """The edit did not change what the test run says, so the instance is marked."""
        after = ["Ran 1 test in 0.001s", "", "FAILED (errors=1)"]
        out = self.scan_rows(FIRST, runtests_rows(10, ulid(1), self.NOT_LOADED) + edit(20)
                             + runtests_rows(30, ulid(2), after))
        self.assertIn(f"{FIRST}: before the last edit: Ran 1 test in 0.000s FAILED (errors=1); "
                      f"after it: Ran 1 test in 0.001s FAILED (errors=1)  SAME", out)
        self.assertEqual(len(self.problems_with(self.SAME_TEXT)), 1, self.problem_texts())

    def test_a_different_summary_after_the_edit_does_not_mark_the_instance(self):
        """The edit changed the result of the test run, so there is nothing to mark."""
        after = ["Ran 9 tests in 0.017s", "", "OK"]
        out = self.scan_rows(FIRST, runtests_rows(10, ulid(1), self.NOT_LOADED) + edit(20)
                             + runtests_rows(30, ulid(2), after))
        self.assertIn(f"{FIRST}: before the last edit: Ran 1 test in 0.000s FAILED (errors=1); "
                      f"after it: Ran 9 tests in 0.017s OK", out)
        self.assertNotIn("SAME", out)
        self.assertEqual(self.problems_with(self.SAME_TEXT), [])

    def test_a_read_of_runtests_py_is_not_a_test_run(self):
        """On the run code-context-1008 the model read tests/runtests.py with
        files.grep. The name of the test runner in the code of a call that is
        not a shell command does not make a test run, also when the result
        holds a summary line."""
        grep = snippet(10, 'const r = await tools.files.grep({ pattern: "Ran", path: "tests/runtests.py" });',
                       shell_lines(ulid(1), self.NOT_LOADED))
        out = self.scan_rows(FIRST, grep + edit(20) + runtests_rows(30, ulid(2), self.NOT_LOADED))
        self.assertIn(f"{FIRST}: before the last edit: no test run; "
                      f"after it: Ran 1 test in 0.000s FAILED (errors=1)", out)
        self.assertEqual(self.problems_with(self.SAME_TEXT), [])

    def test_a_summary_in_the_runcode_result_is_a_test_result(self):
        """django__django-14016 of the run inner-await-1013, seq 226: the
        awaited execute call ended in the snippet, and the snippet returned
        `{ exit: r.exitCode, out: r.output }`. The summary is in the runCode
        result, and no getLines call comes after it."""
        code = execute_code(self.COMMAND, "{ exit: r.exitCode, out: r.output }")
        rows = (plain_call(10, code, awaited_report(self.NOT_LOADED, exit_code=1)) + edit(20)
                + plain_call(30, code, awaited_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: Ran 1 test in 0.000s FAILED (errors=1); "
                      f"after it: Ran 9 tests in 0.017s OK", out)

    def test_a_summary_in_a_getlines_result_is_a_test_result(self):
        """The execute call went pending, and the snippet returned its notice.
        A later getLines call that returns `r.lines` reads the output of the
        command. The summary is in that getLines result."""
        rows = (edit(10) + plain_call(20, execute_code(self.COMMAND), plain_pending(ulid(3)))
                + plain_call(30, f'const r = await tools.shell.getLines({{ commandID: "{ulid(3)}" }});\nreturn r.lines;',
                             json.dumps(numbered_lines(self.PASSED))))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: no test run; after it: Ran 9 tests in 0.017s OK", out)

    def test_a_getlines_read_of_a_command_that_did_not_finish_is_a_test_result(self):
        """django__django-13964 of the run pending-inner-1012 (task ^0s686vn):
        the snippet ended while its execute call ran, and the result names the
        command as `commandID "<ULID>"`, with no completion token. A later
        getLines call that reads that command id reads the output of the test
        run. The summary is in that getLines result."""
        rows = (edit(10) + plain_call(20, execute_code(self.COMMAND, "{ r: r.output }"), PENDING_INNER)
                + plain_call(30, f'const r = await tools.shell.getLines({{ commandID: "{ulid(7)}" }});\nreturn r.lines;',
                             json.dumps(numbered_lines(self.PASSED))))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: no test run; after it: Ran 9 tests in 0.017s OK", out)

    def test_the_final_result_of_a_pending_snippet_is_a_test_result(self):
        """django__django-14411 of the run inner-await-1013, seq 758: the
        model got the pending notice of the snippet. The final result of the
        snippet, in the operation event of its completion token, has the
        summary. The notice itself is not a test result."""
        code = execute_code(self.COMMAND, "{ exit: r.exitCode, out: r.output }")
        rows = (edit(10) + plain_call(20, code, plain_pending(ulid(4)))
                + [snippet_end_row(25, ulid(4), awaited_report(self.PASSED))])
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: no test run; after it: Ran 9 tests in 0.017s OK", out)


class TheTestCommandIsNormalized(unittest.TestCase):
    """The scan compares test runs by the test runner and its module or test
    arguments only (task ^j6atrca). In django__django-13964 of the run
    pending-inner-1012, seq 1017 and seq 1032 ran the full suite two times,
    but the two command texts differ, so a compare of the text missed it."""

    # The two commands of django__django-13964, seq 1017 and seq 1032.
    TO_LOG = (".venv/bin/python tests/runtests.py > full_run_tmp.log 2>&1; "
              "grep -E '^(FAIL|ERROR):' full_run_tmp.log; tail -3 full_run_tmp.log")
    PIPED = (".venv/bin/python tests/runtests.py 2>&1 | grep -E '^(FAIL|ERROR):' | sort -u; "
             ".venv/bin/python tests/runtests.py --help >/dev/null 2>&1; echo DONE")

    def test_a_log_redirect_and_a_pipe_do_not_change_the_test_run(self):
        """The redirect to a log file, the grep and the tail are not part of
        the test run. Both commands run the full suite. If these parts count,
        the scan misses the repeat of django__django-13964, as the two manual
        checks of ^nwy1gcf did."""
        self.assertEqual(scan.normalize_test_command(self.TO_LOG), ["runtests.py"])
        self.assertEqual(scan.normalize_test_command(self.PIPED), ["runtests.py"])

    def test_cd_timeout_and_options_do_not_change_the_test_run(self):
        """A `cd ... &&` prefix, a `timeout` value, the path of the interpreter,
        the options and the order of the modules do not change which tests run.
        The model changes these parts from one run to the next. If they count,
        the scan misses a repeat of the same tests."""
        first = "cd /repo && timeout 600 python3 tests/runtests.py b a --verbosity 2 --parallel=1 | tail -20"
        second = ".venv/bin/python ./tests/runtests.py a b"
        self.assertEqual(scan.normalize_test_command(first), scan.normalize_test_command(second))
        self.assertEqual(scan.normalize_test_command(second), ["runtests.py a b"])

    def test_other_modules_are_another_test_run(self):
        """A run of other modules is not a repeat of the first run. The model
        runs different modules to check different parts of a fix. If the
        normalization drops the modules, each such run is a false repeat."""
        self.assertNotEqual(scan.normalize_test_command("python tests/runtests.py admin_views"),
                            scan.normalize_test_command("python tests/runtests.py admin_checks"))

    def test_the_pytest_forms_are_one_runner(self):
        """`python -m pytest` and `pytest` run the same tests. The model uses
        both forms. If they are two runners, the scan misses a repeat that
        changes only the form."""
        self.assertEqual(scan.normalize_test_command("python -m pytest tests/test_x.py -q"),
                         scan.normalize_test_command("pytest tests/test_x.py"))

    def test_a_help_call_is_not_a_test_run(self):
        """`runtests.py --help` runs no test. Seq 1032 of django__django-13964
        also ran `runtests.py --help`. If a help call is a test run, two help
        calls give a false repeat. The options come from HELP_OPTIONS."""
        for option in sorted(scan.HELP_OPTIONS):
            with self.subTest(option=option):
                self.assertEqual(scan.normalize_test_command(f"python tests/runtests.py {option}"), [])

    def test_the_name_of_the_runner_in_another_command_is_not_a_test_run(self):
        """A grep for the name of the runner does not run the runner. The model
        often reads the runner or its docs. If such a read is a test run, two
        reads with no edit between give a false repeat."""
        self.assertEqual(scan.normalize_test_command("grep -n runtests.py docs/README.rst"), [])

    def test_a_test_script_is_a_test_run(self):
        """django__django-14382 seq 1465 ran a test script of the model two
        times. The model often writes such a script to check a fix. If the
        scan does not know the script as a test run, it misses that repeat."""
        self.assertEqual(scan.normalize_test_command("python test_startapp_trailing_slash.py"),
                         ["test_startapp_trailing_slash.py"])

    def wrapped_commands(self, command):
        """Give the command after each wrapper of WRAPPERS: one time with no
        option, and one time with each option of the wrapper and its value."""
        out = []
        for wrapper, options in scan.WRAPPERS.items():
            out += [f"{wrapper} {command}"] + [f"{wrapper} {option} value {command}" for option in sorted(options)]
        return out

    def test_the_value_of_a_wrapper_option_does_not_change_the_test_run(self):
        """A wrapper option that takes a value (`timeout -s KILL`) does not stop
        the scan at its value. If the scan reads the value as the command, it
        does not see the test run, and it misses a repeat (review finding of
        2026-10-12 on task ^j6atrca). The commands come from WRAPPERS, so a new
        wrapper or option in the table is also checked here. The last forms
        add a time limit and a variable setting to the options."""
        plain = scan.normalize_test_command("python tests/runtests.py a")
        for wrapped in self.wrapped_commands("python tests/runtests.py a") + [
                "timeout -s KILL 600 python tests/runtests.py a",
                "timeout --signal KILL -k 5 600 python tests/runtests.py a",
                "env -u HOME VAR=x python tests/runtests.py a"]:
            with self.subTest(command=wrapped):
                self.assertEqual(scan.normalize_test_command(wrapped), plain)

    def runner_commands(self):
        """Give one test command for each runner of TEST_SCRIPTS and TEST_MODULES,
        and one command that runs a test script of the model."""
        scripts = [" ".join(filter(None, (name, sub, "a"))) for name, (_, sub) in scan.TEST_SCRIPTS.items()]
        modules = [" ".join(filter(None, ("python -m", name, sub, "a"))) for name, (_, sub) in scan.TEST_MODULES.items()]
        return scripts + modules + ["python test_x.py"]

    def test_each_runner_of_the_repeat_check_is_a_test_command(self):
        """The before/after timeline finds a test run with TEST_CMD_RE, and the
        repeat check finds it with normalize_test_command. When the two do not
        agree, the scan reports a repeat of a run that the timeline does not
        show, and the report does not agree with itself. The commands come
        from the tables of the scan, so a new runner in a table is also
        checked here. The test script is the form of django__django-14382."""
        for command in self.runner_commands():
            with self.subTest(command=command):
                self.assertTrue(scan.normalize_test_command(command))
                self.assertTrue(scan.TEST_CMD_RE.search(command))


class TheCommandOfASnippetIsFound(unittest.TestCase):
    """The scan reads the command of each tools.shell.execute call of a snippet,
    also when the snippet puts the command in a variable first (task ^j6atrca)."""

    def commands(self, code):
        """Give the command texts that the scan finds in the code."""
        return [command for _, command in scan.shell_commands(code)]

    def test_a_string_literal_is_the_command(self):
        """The usual form: the command is a string literal in the call. Most
        test runs of the model have this form. If the scan does not read it,
        it finds no test run at all."""
        code = "const r = await tools.shell.execute({ command: 'python tests/runtests.py a', timeout: 60 });"
        self.assertEqual(self.commands(code), ["python tests/runtests.py a"])

    def test_a_command_in_a_string_variable_is_found(self):
        """The snippet puts the command in a variable, and gives the variable
        to the call. The card of ^j6atrca asks for this form. If the scan reads
        only a literal in the call, it misses each test run of this form."""
        code = ('const cmd = "python tests/runtests.py a";\n'
                "const r = await tools.shell.execute({ command: cmd });")
        self.assertEqual(self.commands(code), ["python tests/runtests.py a"])

    def test_a_shorthand_property_is_found(self):
        """`{ command }` gives the variable named command to the call. This is
        the short form of the variable form. If the scan reads only
        `command: name`, it misses each test run of this form."""
        code = "const command = `python tests/runtests.py a`;\nconst r = await tools.shell.execute({ command });"
        self.assertEqual(self.commands(code), ["python tests/runtests.py a"])

    def test_each_verb_that_changes_a_file_is_an_edit_call(self):
        """The call scan finds a call of each verb in EDIT_VERBS, and of no other verb.
        A verb that changes a file must be seen by the edit scan. If the scan
        misses the edit, it reports a repeat test run as a run with no edit
        between, and that is a false problem. A read verb must not be an
        edit, or the scan misses a true repeat. The verbs come from
        EDIT_VERBS, so this test fails when a new verb in EDIT_VERBS is not
        found by the call scan."""
        for verb in sorted(scan.EDIT_VERBS):
            with self.subTest(verb=verb):
                code = f"tools.{verb}({{ path: 'django/a.py' }});"
                self.assertEqual(scan.edit_calls(code), [(0, ["django/a.py"])])
        self.assertEqual(scan.edit_calls("await tools.files.read({ path: 'django/a.py' });"), [])


class ARepeatedTestRunNamesItsCause(ScanTestCase):
    """The scan reports the same test run again with no edit between, and it
    says whether the model saw the result of the earlier run (task ^j6atrca).
    A repeat after a pending result or a result with no output is a problem:
    the model ran the tests again because it did not see the result."""

    TO_LOG = TheTestCommandIsNormalized.TO_LOG
    PIPED = TheTestCommandIsNormalized.PIPED
    # The text of each problem about a repeated test run.
    REPEAT_TEXT = "repeats the test run of seq"
    # The output of a run of the full suite that ended inline.
    SUITE_OUTPUT = ["Ran 14459 tests in 375.2s", "FAILED (failures=5, errors=1)"]

    def run_again(self, seq):
        """Give the rows of the second run of the full suite, with an inline result."""
        return plain_call(seq, execute_code(self.PIPED, "r.output"), inline_report(self.SUITE_OUTPUT))

    def test_a_repeat_after_a_pending_result_is_a_problem(self):
        """django__django-13964 of the run pending-inner-1012: seq 1017 got the
        notice that the execute call still ran, and seq 1032 ran the suite again."""
        out = self.scan_rows(FIRST, plain_call(1017, execute_code(self.TO_LOG, "{ r: r.output }"), PENDING_INNER)
                             + self.run_again(1032))
        hits = self.problems_with("the test run of seq 1032 repeats the test run of seq 1017", "pending")
        self.assertEqual(len(hits), 1, self.problem_texts())
        self.assertIn(f"{FIRST}: seq 1017 -> 1032 runtests.py (the earlier result: pending)", out)

    def test_a_delete_of_the_log_of_the_run_is_not_an_edit(self):
        """Seq 1017 of django__django-13964 also deleted full_run_tmp.log, the
        log file of its own test run. That changes no code, so the next run of
        the suite is still a repeat."""
        code = (execute_code(self.TO_LOG, "{ r: r.output, rm: rm.status }").replace(
            "return", 'const rm = await tools.files.patch({ patch: "*** Begin Patch\\n'
                      '*** Delete File: /tmp/repo/full_run_tmp.log\\n*** End Patch" });\nreturn'))
        self.scan_rows(FIRST, plain_call(1017, code, PENDING_INNER) + self.run_again(1032))
        self.assertEqual(len(self.problems_with(self.REPEAT_TEXT, "pending")), 1, self.problem_texts())

    def test_a_repeat_after_an_inline_result_is_not_a_problem(self):
        """django__django-14382 of the run pending-inner-1012: seq 1465 got
        `{"code":1}`. The run ended inline, so the model saw its result. The
        repeat is in the report, but it is not a problem."""
        command = "python test_startapp_trailing_slash.py"
        rows = (plain_call(1465, execute_code(command, "{ code: r.exitCode, out: r.stdout, err: r.stderr }"),
                           json.dumps({"code": 1}))
                + plain_call(1473, execute_code(command), inline_report(["AssertionError"], exit_code=1)))
        out = self.scan_rows(SECOND, rows)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])
        self.assertIn(f"{SECOND}: seq 1465 -> 1473 test_startapp_trailing_slash.py (the earlier result: complete)",
                      out)

    def test_an_edit_between_the_runs_is_not_a_repeat(self):
        """An edit changes what the next run tests, so that run is not a repeat."""
        rows = (plain_call(10, execute_code(self.TO_LOG, "{ r: r.output }"), PENDING_INNER)
                + edit(20) + self.run_again(30))
        out = self.scan_rows(FIRST, rows)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])
        self.assertIn(f"{FIRST}: none", out)

    def test_a_git_stash_between_the_runs_is_not_a_repeat(self):
        """`git stash` changes the files of the work tree, as an edit does."""
        rows = (plain_call(10, execute_code(self.TO_LOG, "{ r: r.output }"), PENDING_INNER)
                + plain_call(20, execute_code("git stash"), inline_report(["Saved working directory"]))
                + self.run_again(30))
        self.scan_rows(FIRST, rows)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])

    def test_missing_run_values_are_a_problem(self):
        """django__django-13447 of the run noop-stop-1012, seq 298: the snippet
        returned `{ remaining, exit: r.exitCode, out: r.output }`, and the model
        got `{"remaining": [...]}`. The values of the run were missing."""
        command = "python tests/runtests.py admin_views.tests.A.test_a admin_views.tests.A.test_b"
        code = ('const g = await tools.files.grep({ pattern: "_build_app_dict" });\n'
                + execute_code(command, "{ remaining: g.files, exit: r.exitCode, out: r.output }"))
        rows = (plain_call(298, code, json.dumps({"remaining": ["tests/admin_views/tests.py"]}))
                + plain_call(302, execute_code(command, "{ exit: r.exitCode, out: r.output }"),
                             json.dumps({"exit": 0, "out": ["Ran 2 tests in 0.316s", "OK"]})))
        self.scan_rows(FIRST, rows)
        hits = self.problems_with("the test run of seq 302 repeats the test run of seq 298", "no output")
        self.assertEqual(len(hits), 1, self.problem_texts())

    def test_a_failed_snippet_after_the_start_of_the_run_is_a_problem(self):
        """django__django-13447 of the run no-otel-1011, seq 428: the snippet
        read `s.output.slice`, but the run was still pending, so the snippet
        failed and the model got no output of the run."""
        command = "python3 runtests.py admin_views admin_checks"
        rows = (plain_call(428, execute_code(command, "{ code: r.exitCode, tail: r.output.slice(-8) }"),
                           "The snippet failed: undefined is not an object (evaluating 'r.output.slice') (line 102)")
                + plain_call(432, execute_code(command), pending_notice(ulid(5))))
        self.scan_rows(FIRST, rows)
        self.assertEqual(len(self.problems_with(self.REPEAT_TEXT, "no output")), 1, self.problem_texts())

    def test_a_read_of_the_output_ends_the_pending_state(self):
        """A getLines call that reads the output of the pending run gives the
        model the result. A run after that read is a repeat, but not one that
        a pending result caused."""
        pending = json.dumps({"commandID": ulid(3), "completionToken": ulid(3), "pending": True})
        rows = (plain_call(10, execute_code("python tests/runtests.py urls"), pending)
                + plain_call(20, f'const r = await tools.shell.getLines({{ commandID: "{ulid(3)}" }});\nreturn r;',
                             shell_lines(ulid(3), ["Ran 3 tests in 0.1s", "OK"]))
                + plain_call(30, execute_code("python tests/runtests.py urls"), inline_report(["OK"])))
        out = self.scan_rows(FIRST, rows)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])
        self.assertIn(f"{FIRST}: seq 10 -> 30 runtests.py urls (the earlier result: complete)", out)

    def test_a_test_summary_in_the_final_result_of_a_pending_snippet_is_complete(self):
        """The model got the pending notice of the snippet. The session gives
        the model the final result of the snippet when it ends. That result has
        a test summary, so the model saw the result of the run."""
        code = execute_code("python tests/runtests.py urls", "{ exit: r.exitCode, out: r.output }")
        rows = (plain_call(10, code, plain_pending(ulid(6)))
                + [snippet_end_row(15, ulid(6), awaited_report(self.SUITE_OUTPUT))]
                + plain_call(30, code, awaited_report(self.SUITE_OUTPUT)))
        out = self.scan_rows(FIRST, rows)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])
        self.assertIn(f"{FIRST}: seq 10 -> 30 runtests.py urls (the earlier result: complete)", out)


class TheScoreReportIsClosedAfterTheRead(ScanTestCase):
    """On the run code-context-1008, `python3 -W error scan.py` wrote a
    ResourceWarning with a traceback: the scan did not close the score report."""

    def test_the_read_of_the_score_report_leaves_no_open_file(self):
        """Read a score report. No ResourceWarning is raised, also after a
        garbage collection."""
        report = Path(str(self.preds) + ".score.run1.json")
        report.write_text(json.dumps({"submitted": 2, "evaluated": 2, "resolved": 1, "unresolved": 1}))
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            out = quiet(scan.scan_score, str(self.preds), self.R)
            gc.collect()
        self.assertIn("score=1/2=50.0%", out)
        self.assertEqual([w for w in caught if issubclass(w.category, ResourceWarning)], [])


def iso_time(t):
    """Give the ISO-8601 UTC transcript time of the local time t, as the agent writes it since 2026-10-23."""
    return t.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


class ATranscriptTimeCanBeAnIsoText(ScanTestCase):
    """The run bench24-1023 of 2026-10-23 has transcripts with "ts" as an
    ISO-8601 text ("2026-10-23T17:16:19.625Z"), not as Apple-epoch seconds.
    The transcript step failed with a TypeError, and the scan gave no tool
    stats, no stalls and no start times. The scan must read both forms."""

    def scan_with_times(self, time_of):
        """Scan a transcript with a stall of STALL_GAP + 30 s, its times made by time_of."""
        later = OLD_START + dt.timedelta(seconds=STALL_GAP + 30)
        rows = [running_row("01OPA", 1, OLD_START), completed_row("01OPA", 2, later)]
        rows[0]["ts"], rows[1]["ts"] = time_of(OLD_START), time_of(later)
        write_transcript(self.transcripts, FIRST, rows)
        quiet(self.scan_kept_transcripts)

    def assert_start_and_stall(self):
        self.assertEqual(self.R["transcript_start"][FIRST], OLD_START)
        self.assertEqual([round(g) for g, *_ in self.R["tools"]["stalls"]], [STALL_GAP + 30])

    def test_an_iso_time_gives_the_start_and_the_stall(self):
        self.scan_with_times(iso_time)
        self.assert_start_and_stall()

    def test_an_apple_time_still_gives_the_start_and_the_stall(self):
        self.scan_with_times(apple_time)
        self.assert_start_and_stall()


class AChildSessionKeepsTheRunLive(ScanTestCase):
    """The run bench24-1023 of 2026-10-23: the root transcript of
    django__django-13710 had no new line for 442 s, and the scan reported a
    stall. But a child agent session wrote its transcript in the recordings
    dir all that time. Work in a child session is not a stall."""

    QUIET = 600

    def scan_live(self, child_age):
        """Scan a live root transcript that is QUIET s old, and a child
        transcript in the recordings dir that is child_age s old."""
        now = dt.datetime.now()
        write_transcript(self.transcripts, FIRST, [running_row("01OPA", 1, now - dt.timedelta(seconds=self.QUIET))])
        self.R["live_dirs"] = [str(self.transcripts)]
        child = Path(self.tmp.name) / "acp-agent-recordings-X" / "01ROOT" / "01CHILD" / "transcript.jsonl"
        write_rows(child, [{"kind": "session", "seq": 1}])
        stamp = (now - dt.timedelta(seconds=child_age)).timestamp()
        os.utime(child, (stamp, stamp))
        quiet(self.scan_kept_transcripts)
        quiet(scan.scan_recordings, [str(child.parent.parent.parent)], self.R)
        quiet(scan.check_live_idle, self.R, STALL_GAP)

    def test_a_busy_child_session_is_not_a_stall(self):
        self.scan_live(child_age=5)
        self.assertEqual(self.problems_with("no new line"), [])

    def test_a_quiet_root_and_a_quiet_child_are_a_stall(self):
        self.scan_live(child_age=self.QUIET)
        self.assertEqual(len(self.problems_with("no new line")), 1, self.problem_texts())


class AnEndedChildInTheCloneIsNotTheRoot(ScanTestCase):
    """The live scan of default24b at 12:08: "live transcript has no new
    line for 766s (no child session)", with the evidence of session
    01M9XD0CK0C2W3H50K761V42Y9, a child that had ended. The clone of
    django__django-14017 held 7 session transcripts; the root
    01M9XCZ6AG9SMY6W3E5YCZT1C1 and two other children had lines from the
    last 10 s. The scan checked each live transcript on its own."""

    def scan_clone(self, ages):
        """Scan a live clone transcripts dir with one session for each (name, age in s) of ages."""
        now = dt.datetime.now()
        live = Path(self.tmp.name) / "repo" / ".acp-agent" / "transcripts"
        for n, (session, age) in enumerate(ages):
            write_rows(live / session / "transcript.jsonl",
                       [running_row(f"01OP{n}", 1, now - dt.timedelta(seconds=age))])
        self.R["live_dirs"] = [str(live)]
        quiet(scan.scan_transcripts, [str(live)], STALL_GAP, self.R)
        quiet(scan.check_live_idle, self.R, STALL_GAP)

    def test_an_ended_child_is_no_stall_while_the_root_writes(self):
        self.scan_clone([("01M9XCZ6AG9SMY6W3E5YCZT1C1", 5), ("01M9XD0CK0C2W3H50K761V42Y9", 766),
                         ("01M9XE23S0AAAAAAAAAAAAAAAA", 8), ("01M9XE7W9NAAAAAAAAAAAAAAAA", 3)])
        self.assertEqual(self.problems_with("no new line"), [])

    def test_a_clone_whose_sessions_are_all_quiet_is_one_stall(self):
        self.scan_clone([("01M9XCZ6AG9SMY6W3E5YCZT1C1", 700), ("01M9XD0CK0C2W3H50K761V42Y9", 900)])
        hits = self.problems_with("no new line")
        self.assertEqual(len(hits), 1, self.problem_texts())
        self.assertIn("no new line for 700s", hits[0][1])
        self.assertIn("newest of 2 session transcripts", hits[0][1])
        self.assertIn("01M9XCZ6AG9SMY6W3E5YCZT1C1", hits[0][2])

    def test_a_clone_with_one_quiet_session_has_no_child_session(self):
        self.scan_clone([("01M9XCZ6AG9SMY6W3E5YCZT1C1", 700)])
        hits = self.problems_with("no new line")
        self.assertEqual(len(hits), 1, self.problem_texts())
        self.assertIn("(no child session)", hits[0][1])


class AWaitForAChildAgentIsNotAGenerationStall(ScanTestCase):
    """bench24-1023, django__django-13710: 649 s between seq 776 and seq 1144,
    and seq 1144 is "[agents] agents (...) completed: Agent diagnose ...
    finished." The root waited for its child session; no generation ran
    in the root. The scan reported a generation stall."""

    def scan_gap(self, text):
        later = OLD_START + dt.timedelta(seconds=STALL_GAP + 30)
        end = {"kind": "toolOutput", "seq": 2, "ts": apple_time(later), "text": text,
               "entry": {"entryId": "01ENTRY2", "toolName": "agents", "segments": []}}
        write_transcript(self.transcripts, FIRST, [running_row("01OPA", 1, OLD_START), end])
        quiet(self.scan_kept_transcripts)
        return self.R["tools"]["stalls"]

    def test_a_gap_that_ends_with_a_child_agent_result_is_not_a_stall(self):
        text = "[agents] agents (01M5MX1CY7N6YF6TVVMV3GNP5F) completed: Agent diagnose (01CHILD) finished."
        self.assertEqual(self.scan_gap(text), [])

    def test_a_gap_that_ends_with_a_child_agent_message_is_not_a_stall(self):
        """bench24-1023b, django__django-13710: 420 s before seq 1525, a progress
        message of the tester child session while it still ran."""
        text = "[agents] agents (01M5N3S8KYR4XMBTT882YGBW9W) message, still running: Status: the run is executing"
        self.assertEqual(self.scan_gap(text), [])

    def test_a_gap_that_ends_with_an_other_result_is_a_stall(self):
        self.assertEqual(len(self.scan_gap('[execute] execute shell (01OPB) completed: {"exitCode":0}')), 1)


class ALongModelOutputIsNotAStall(ScanTestCase):
    """default24b reported three "generation stall ... no token count"
    problems that were long model outputs: django__django-14017 1V42Y9#306
    (a toolCallStarted of a graphql addComment with a long body, and a
    generationCall of 8043 tokens right after it), django__django-14155
    RYCJM3#215 (an instructions row, then a prompt of 6939 characters for a
    child agent) and 9QK147#35 (a toolCallStarted of runCode, and a
    generationCall of 7348 tokens). The scan read the token count of the row
    after the gap only."""

    GAP = 68

    def scan_gap(self, *after):
        """Scan a transcript with a gap of GAP s before the rows after (dicts with no ts; all get the end time)."""
        later = OLD_START + dt.timedelta(seconds=self.GAP)
        rows = [running_row("01OPA", 1, OLD_START)]
        rows += [dict(row, ts=apple_time(later)) for row in after]
        write_transcript(self.transcripts, FIRST, rows)
        quiet(self.scan_kept_transcripts)
        return quiet(scan.problems, self.R)

    @staticmethod
    def started(arguments):
        return {"kind": "toolCallStarted", "entry": {"entryId": "started-call_1", "toolCalls": [
            {"argumentsJSON": json.dumps(arguments), "id": "call_1", "toolName": "graphql"}]}}

    def test_a_long_tool_call_is_a_long_output(self):
        out = self.scan_gap(self.started({"query": "x" * 6000}))
        self.assertEqual(self.problems_with("generation stall"), [])
        self.assertIn("long output", out + quiet(scan.report_tools, self.R))

    def test_the_tokens_of_the_generation_after_the_gap_count(self):
        generation = {"kind": "generationCall", "tokensOut": 8043, "decodeMs": 64410,
                      "text": "fed 125713 tokens (123856 cached), generated 8043 tokens"}
        self.scan_gap(self.started({"query": "short"}), generation)
        self.assertEqual(self.problems_with("generation stall"), [])

    def test_a_long_prompt_for_a_child_is_a_long_output(self):
        instructions = {"kind": "instructions", "entry": {"segments": [{"content": "# Style"}]}, "text": "# Style"}
        prompt = {"kind": "prompt", "entry": {"segments": [{"content": "p" * 6939}]}, "text": "p" * 6939}
        self.scan_gap(instructions, prompt)
        self.assertEqual(self.problems_with("generation stall"), [])

    def test_a_gap_with_a_short_output_is_still_a_stall(self):
        self.scan_gap(self.started({"query": "{ kanban { show } }"}))
        self.assertEqual(len(self.problems_with("generation stall")), 1, self.problem_texts())


class AnIdleRootWhileItsChildWorksIsNotAStall(ScanTestCase):
    """bench24-1023b, django__django-15061: 879 s between seq 24294 and seq
    25133 of the root. Seq 24294 is the `answerEnded` mail: the root ended its
    answer and waited. Its child session wrote 838 rows in that gap. The scan
    reported a generation stall of the root.

    The same instance, django__django-14999, has the opposite case: the child
    was queued (a `mailQueued` mail) at 07:30:16, and it did not start before
    07:53:31, while the root worked. That gap is real (the child starved), and
    the scan must keep it."""

    GAP = STALL_GAP + 30

    def answer_ended(self, seq, t):
        return {"kind": "mail", "seq": seq, "ts": apple_time(t),
                "entry": {"entryId": f"01MAIL{seq}", "segments": [
                    {"contentJSON": '{"answerEnded": {"_0": "01ANSWER"}}', "type": "structure"}]}}

    def mail_queued(self, seq, t):
        return {"kind": "mail", "seq": seq, "ts": apple_time(t),
                "entry": {"entryId": f"01MAIL{seq}", "segments": [
                    {"contentJSON": '{"mailQueued": {"_0": {}}}', "type": "structure"}]}}

    def scan(self, quiet_rows, busy_rows):
        session = self.transcripts / FIRST
        write_rows(session / "01QUIET" / "transcript.jsonl", quiet_rows)
        write_rows(session / "agent-runs" / "01BUSY" / "transcript.jsonl", busy_rows)
        quiet(self.scan_kept_transcripts)
        return self.R["tools"]["stalls"]

    def busy(self, first_seq):
        return [running_row("01OPB", first_seq + i, OLD_START + dt.timedelta(seconds=10 * (i + 1)))
                for i in range(self.GAP // 10 - 1)]

    def test_a_root_that_ended_its_answer_waits_while_its_child_works(self):
        end = OLD_START + dt.timedelta(seconds=self.GAP)
        root = [self.answer_ended(1, OLD_START), completed_row("01OPA", 900, end)]
        self.assertEqual(self.scan(root, self.busy(100)), [])

    def test_a_queued_child_that_does_not_start_while_the_root_works_is_a_stall(self):
        end = OLD_START + dt.timedelta(seconds=self.GAP)
        child = [self.mail_queued(1, OLD_START), completed_row("01OPA", 900, end)]
        self.assertEqual(len(self.scan(child, self.busy(100))), 1)

    def test_an_ended_answer_with_no_other_busy_session_is_a_stall(self):
        end = OLD_START + dt.timedelta(seconds=self.GAP)
        root = [self.answer_ended(1, OLD_START), completed_row("01OPA", 900, end)]
        self.assertEqual(len(self.scan(root, [])), 1)


class EmptyRecordingsDirsDoNotHideTheRun(unittest.TestCase):
    """bench24-1023, 13:15: three new empty acp-agent-recordings-* dirs of
    other processes were the newest, so find_recordings dropped the dir of
    the run, and the scan saw no router sessions and no child sessions."""

    def test_the_dir_with_transcripts_is_found_after_newer_empty_dirs(self):
        with tempfile.TemporaryDirectory() as tmp:
            run = Path(tmp) / "acp-agent-recordings-RUN"
            write_rows(run / "01ROOT" / "01S" / "transcript.jsonl", [{"kind": "session"}])
            os.utime(run, (1000, 1000))
            for name in ("A", "B", "C"):
                (Path(tmp) / f"acp-agent-recordings-{name}").mkdir()
            old = os.environ.get("TMPDIR")
            os.environ["TMPDIR"] = tmp
            try:
                found = scan.find_recordings(since=0)
            finally:
                if old is None:
                    del os.environ["TMPDIR"]
                else:
                    os.environ["TMPDIR"] = old
        self.assertEqual(found, [str(run)])


def run_code(command, returned="r"):
    """Give the code of a snippet that runs the shell command with the run verb, and returns the expression returned.

    Since Multitool renamed the shell verb, the model calls `tools.shell.run`
    (bench default24b, django__django-13447: 314 calls, no `execute` call).
    """
    return execute_code(command, returned).replace("tools.shell.execute", "tools.shell.run")


class TheRunVerbIsAShellCommand(ScanTestCase):
    """The canonical shell verb of Multitool is now `tools.shell.run`, with
    the aliases execute, exec, runCommand, command, sh and bash
    (ShellNames.swift). On bench default24b, django__django-13447, the model
    made 314 `tools.shell.run` calls, and the scan said "no edit" and found no
    test run, because it read `tools.shell.execute` only."""

    # The names of the shell verb: the canonical verb and its aliases.
    VERBS = ("run", "execute", "exec", "runCommand", "command", "sh", "bash")
    # The output of a test run that did not load, and of one that passed.
    NOT_LOADED = ["Ran 1 test in 0.000s", "", "FAILED (errors=1)"]
    PASSED = ["Ran 9 tests in 0.017s", "", "OK"]
    COMMAND = "./tests/runtests.py admin_views.test_adminsite 2>&1 | tail -8"

    def test_each_name_of_the_shell_verb_gives_its_command(self):
        """Each verb name of the shell runs a command, so the scan reads the command of each."""
        for verb in self.VERBS:
            with self.subTest(verb=verb):
                code = f"const r = await tools.shell.{verb}({{ command: 'python tests/runtests.py a' }});"
                self.assertEqual([c for _, c in scan.shell_commands(code)], ["python tests/runtests.py a"])

    def test_the_values_of_a_run_result_are_found(self):
        """The returned object reads the result of the run call in `exit`."""
        code = run_code("python tests/runtests.py a", "{ exit: r.exitCode, n: 1 }")
        self.assertEqual(scan.run_keys(code), ["exit"])

    def test_a_test_run_by_the_run_verb_is_a_test_result(self):
        """The coder of django__django-13447 (default24b) ran runtests.py with
        `tools.shell.run` before and after its edit."""
        code = run_code(self.COMMAND, "{ exitCode: r.exitCode, out: r.stdout || r.output }")
        rows = (plain_call(10, code, awaited_report(self.NOT_LOADED, exit_code=1)) + edit(20)
                + plain_call(30, code, awaited_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: Ran 1 test in 0.000s FAILED (errors=1); "
                      f"after it: Ran 9 tests in 0.017s OK", out)

    def test_a_repeated_test_run_by_the_run_verb_is_found(self):
        """The same test run two times with the run verb and no edit between is a repeat."""
        rows = (plain_call(10, run_code(self.COMMAND), plain_pending(ulid(3)))
                + plain_call(20, run_code(self.COMMAND), inline_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: seq 10 -> 20 runtests.py admin_views.test_adminsite (the earlier result: pending)",
                      out)

    def test_a_git_checkout_by_the_run_verb_is_an_edit(self):
        """The reviewer of django__django-13447 (default24b) ran
        `git checkout HEAD~1 -- django/contrib/admin/sites.py` with the run verb.
        It changes the work tree, so it is an edit, and the next run is no repeat."""
        rows = (plain_call(10, run_code(self.COMMAND), plain_pending(ulid(3)))
                + plain_call(15, run_code("git checkout HEAD~1 -- django/contrib/admin/sites.py"), inline_report([]))
                + plain_call(20, run_code(self.COMMAND), inline_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: no test run; after it: Ran 9 tests in 0.017s OK  "
                      f"(last edit at seq 16)", out)
        self.assertIn(f"{FIRST}: none", out)

    def test_a_run_call_that_the_snippet_rejects_does_not_start_a_test_run(self):
        """An argument of the run call that is not valid stops the snippet
        before the command starts. The next run is then the first run."""
        rejected = 'The snippet failed: __tool1: Tool "run" argument "command" must be string, got a number instead.'
        rows = (plain_call(10, run_code(self.COMMAND), rejected)
                + plain_call(20, run_code(self.COMMAND), inline_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: none", out.split("== repeated test runs")[1])

    def test_an_operation_event_of_the_run_tool_is_a_shell_result(self):
        """The final operation event of a shell command can name the tool `run`."""
        rows = [completed_row("01OPRUN", 5, OLD_START, tool="run")]
        rows[0]["text"] = '[run] run shell (01OPRUN) completed: {"exitCode":1}'
        rows[0]["entry"]["segments"] = [{"contentJSON": json.dumps({"correlationID": "01OPRUN",
                                                                    "detail": '{"exitCode":1}'})}]
        write_transcript(self.transcripts, FIRST, rows)
        quiet(self.scan_kept_transcripts)
        out = quiet(scan.report_tools, self.R)
        self.assertIn("shell: nonzero exit (normal work: tests, scripts), not counted as errors: 1", out)

    def test_a_shell_result_in_a_runcode_result_is_counted(self):
        """default24b writes no operation event of a shell command: the result
        of the run call is in the runCode result only. The scan counts it as
        a shell result, and its nonzero exit code as normal work."""
        rows = (plain_call(10, run_code(self.COMMAND), inline_report(self.NOT_LOADED, exit_code=1))
                + plain_call(20, run_code("git status"), inline_report([])))
        write_transcript(self.transcripts, FIRST, rows)
        quiet(self.scan_kept_transcripts)
        out = quiet(scan.report_tools, self.R)
        self.assertRegex(out, r"shell \(in runCode\)\s+2 / 0")
        self.assertIn("shell: nonzero exit (normal work: tests, scripts), not counted as errors: 1", out)

    def test_a_shell_result_with_an_operation_event_is_counted_once(self):
        """When the transcript has the operation event of the shell command,
        the scan counts that event, and not the runCode result again."""
        rows = (plain_call(10, run_code("git status"), inline_report([]))
                + [completed_row("01OPRUN", 12, OLD_START, tool="run")])
        write_transcript(self.transcripts, FIRST, rows)
        quiet(self.scan_kept_transcripts)
        out = quiet(scan.report_tools, self.R)
        self.assertNotRegex(out, r"(?m)^\s+shell \(in runCode\)")
        self.assertRegex(out, r"(?m)^\s+run\s+1 / 0$")


def no_seq(rows, start, step=1):
    """Give the rows with no seq, as the transcripts of bench default24b and later.

    Each row gets the local time start plus step seconds times its index.
    """
    out = []
    for i, row in enumerate(rows):
        row = dict(row)
        row.pop("seq", None)
        row["ts"] = apple_time(start + dt.timedelta(seconds=step * i))
        out.append(row)
    return out


class RowsWithNoSeqKeepTheirOrder(ScanTestCase):
    """The transcripts of bench default24b have no `seq` in their rows. The
    scan named each call `seq None`, so two test runs were one call to the
    repeat check, and the timeline of an instance took the order of the
    files of its sessions, not the order of time."""

    PASSED = ["Ran 9 tests in 0.017s", "", "OK"]
    NOT_LOADED = ["Ran 1 test in 0.000s", "", "FAILED (errors=1)"]
    COMMAND = "./tests/runtests.py admin_views.test_adminsite"

    def test_a_repeated_test_run_in_rows_with_no_seq_is_found(self):
        """Two runs of the same tests with no edit between are a repeat, also with no seq.
        The report names each call by its session and its row."""
        rows = no_seq(plain_call(10, run_code(self.COMMAND), plain_pending(ulid(3)))
                      + plain_call(20, run_code(self.COMMAND), inline_report(self.PASSED)), OLD_START)
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: seq ESSION#1 -> ESSION#3 runtests.py admin_views.test_adminsite "
                      f"(the earlier result: pending)", out)
        self.assertNotIn("seq None", out)

    def test_the_timeline_of_an_instance_takes_the_order_of_time(self):
        """The root session (its dir sorts first) edits at 100 s, and the child
        session runs the tests at 50 s and at 150 s. The test result before the
        edit is the run at 50 s, and the one after it is the run at 150 s."""
        code = run_code(self.COMMAND, "{ exit: r.exitCode, out: r.output }")
        root = no_seq(edit(1), OLD_START + dt.timedelta(seconds=100), step=0)
        child = (no_seq(plain_call(1, code, awaited_report(self.NOT_LOADED, exit_code=1)),
                        OLD_START + dt.timedelta(seconds=50), step=0)
                 + no_seq(plain_call(3, code, awaited_report(self.PASSED)), OLD_START + dt.timedelta(seconds=150),
                          step=0))
        write_transcript(self.transcripts, FIRST, root, session="01AROOT")
        write_transcript(self.transcripts, FIRST, child, session="01BCHILD")
        quiet(self.scan_kept_transcripts)
        out = quiet(scan.report_loops, self.R)
        self.assertIn(f"{FIRST}: before the last edit: Ran 1 test in 0.000s FAILED (errors=1); "
                      f"after it: Ran 9 tests in 0.017s OK  (last edit at seq 1AROOT#2)", out)


# The python heredoc of the coder of django__django-13447 (default24b, rows 127 and 143):
# it changes django/contrib/admin/sites.py with str.replace and open(p, 'w').
HEREDOC_EDIT = """python3 - <<'EOF'
p = 'django/contrib/admin/sites.py'
s = open(p).read()
old = "            model_dict = {\\n"
new = "            model_dict = {\\n                'model': model,\\n"
assert s.count(old) == 1
s = s.replace(old, new)
open(p, 'w').write(s)
print('fixed')
EOF"""


class AShellCommandThatWritesAFileIsAnEdit(ScanTestCase):
    """On bench default24b, django__django-13447, the model changed the code
    with shell commands only: a python heredoc that calls open(p, 'w'). The
    scan saw files.* verbs and git commands as edits only, so it said that
    the same test run came again with no edit between, and it put the last
    edit at the wrong call."""

    PASSED = ["Ran 9 tests in 0.017s", "", "OK"]
    NOT_LOADED = ["Ran 1 test in 0.000s", "", "FAILED (errors=1)"]
    COMMAND = "./tests/runtests.py admin_views.test_adminsite 2>&1 | tail -8"

    def events(self, command):
        """Give the events of the shell command."""
        return scan.shell_events(command)[0]

    def test_a_python_heredoc_that_writes_a_file_is_an_edit(self):
        """The heredoc of the coder of django__django-13447 writes sites.py."""
        self.assertEqual(self.events(HEREDOC_EDIT), [("edit", None)])

    def test_a_python_heredoc_that_only_reads_is_not_an_edit(self):
        """A heredoc that reads a file and prints changes nothing."""
        command = "python3 - <<'EOF'\nprint(open('django/contrib/admin/sites.py').read()[:100])\nEOF"
        self.assertEqual(self.events(command), [])

    def test_the_body_of_a_heredoc_is_not_a_command(self):
        """The lines of a heredoc are the input of its command, not commands
        of the shell: a line that names a test runner starts no test run."""
        command = "cat > notes.txt <<EOF\npython3 tests/runtests.py admin_views\nEOF\necho done"
        self.assertEqual(scan.shell_events(command), ([], ["notes.txt"]))

    def test_the_body_of_a_shell_heredoc_is_read_as_commands(self):
        """`bash <<EOF` runs the lines of its body as shell commands."""
        command = "bash <<'EOF'\ngit stash\npython3 tests/runtests.py admin_views\nEOF"
        self.assertEqual(self.events(command), [("edit", None), ("run", "runtests.py admin_views")])

    def test_a_python_c_that_writes_a_file_is_an_edit(self):
        """`python3 -c` with open(p, "w") writes a file."""
        command = """python3 -c "p='a.py'; s=open(p).read(); open(p, 'w').write(s.replace('x', 'y'))" """
        self.assertEqual(self.events(command), [("edit", None)])

    def test_an_in_place_sed_or_perl_is_an_edit(self):
        """`sed -i`, `sed -i ''` (macOS), `sed -i.bak` and `perl -pi -e` change the file in place."""
        for command in ("sed -i 's/a/b/' django/x.py", "sed -i '' 's/a/b/' django/x.py",
                        "sed -i.bak -e 's/a/b/' django/x.py", "perl -pi -e 's/a/b/' django/x.py"):
            with self.subTest(command=command):
                self.assertEqual(self.events(command), [("edit", None)])

    def test_a_sed_that_prints_is_not_an_edit(self):
        """`sed -n '400,560p' file` reads the file only."""
        self.assertEqual(self.events("sed -n '400,560p' django/contrib/admin/sites.py"), [])

    def test_a_heredoc_edit_between_two_test_runs_is_no_repeat(self):
        """The coder of django__django-13447 ran the tests, edited with a heredoc
        in a string variable, and ran the same tests again."""
        heredoc = "const cmd = " + json.dumps(HEREDOC_EDIT) + ";\nconst r = await tools.shell.run({ command: cmd });\nreturn r;"
        code = run_code(self.COMMAND, "{ exit: r.exitCode, out: r.output }")
        rows = (plain_call(10, code, awaited_report(self.NOT_LOADED, exit_code=1))
                + plain_call(20, heredoc, inline_report(["fixed"]))
                + plain_call(30, code, awaited_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: Ran 1 test in 0.000s FAILED (errors=1); "
                      f"after it: Ran 9 tests in 0.017s OK  (last edit at seq 21)", out)
        self.assertIn(f"{FIRST}: none", out.split("== repeated test runs")[1])

    def test_a_checkout_and_its_restore_in_one_command_is_no_edit(self):
        """The reviewer of django__django-13447 (default24b, row 92) checked out the
        old file, ran the tests, and restored the file in one command. The
        checkout and its restore change nothing in the end, so they are no
        edit, and the run between them tested a temporary state: it gives no
        test result. The real last edit is the earlier one."""
        check = run_code("git checkout HEAD~1 -- django/contrib/admin/sites.py && " + self.COMMAND
                         + "; git checkout HEAD -- django/contrib/admin/sites.py",
                         "{ exit: r.exitCode, out: r.output }")
        code = run_code(self.COMMAND, "{ exit: r.exitCode, out: r.output }")
        rows = (edit(5) + plain_call(10, check, awaited_report(self.NOT_LOADED, exit_code=1))
                + plain_call(20, code, awaited_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: no test run; "
                      f"after it: Ran 9 tests in 0.017s OK  (last edit at seq 6)", out)


class ARepeatIsCountedInOneSession(ScanTestCase):
    """The root session and each child agent session of an instance have
    their own transcript. On bench default24b, django__django-13447, four
    sessions each loaded the kanban skill one time, and the scan counted
    that as repeats of the instance and marked it LOOP. A session does not
    see the results of an other session, so a repeat is counted within one
    session only. The line of the instance gives the sum over its sessions."""

    USE_KANBAN = {"id": "kanban", "op": "use"}
    KANBAN_TEXT = "Use skill kanban: the board is the plan."
    REPEAT_TEXT = "repeat an earlier result"

    def sessions(self, count, calls):
        """Write count sessions of FIRST, each with calls `use kanban` calls."""
        for n in range(count):
            rows = [row for i in range(calls) for row in model_call(10 * i, "skills", self.USE_KANBAN, self.KANBAN_TEXT)]
            write_transcript(self.transcripts, FIRST, rows, session=f"01SESSION{n:02d}")
        quiet(self.scan_kept_transcripts)
        return quiet(scan.report_loops, self.R) + quiet(scan.problems, self.R)

    def test_one_skill_load_in_each_session_is_no_repeat(self):
        """Twelve sessions that each load the skill one time repeat nothing."""
        out = self.sessions(12, 1)
        self.assertIn(f"{FIRST}: 0 repeated results", out)
        self.assertEqual(self.problems_with(self.REPEAT_TEXT), [])

    def test_the_repeats_of_the_sessions_are_summed(self):
        """Two sessions with six equal results each repeat five times each:
        ten repeats for the instance, more than the limit."""
        out = self.sessions(2, 6)
        self.assertIn(f"{FIRST}: 10 repeated results", out)
        self.assertEqual(len(self.problems_with(self.REPEAT_TEXT)), 1, self.problem_texts())

    def test_the_same_test_run_in_two_sessions_is_no_repeated_test_run(self):
        """On default24b the coder ran admin_views.test_adminsite last, and then
        the tester session ran it again. The tester did not see the result of
        the coder, so its run is no repeat."""
        code = run_code("./tests/runtests.py admin_views.test_adminsite", "{ exit: r.exitCode, out: r.output }")
        result = awaited_report(["Ran 9 tests in 0.017s", "", "OK"])
        write_transcript(self.transcripts, FIRST, plain_call(10, code, result), session="01SESSIONCODER")
        write_transcript(self.transcripts, FIRST, plain_call(20, code, result), session="01SESSIONTESTER")
        quiet(self.scan_kept_transcripts)
        out = quiet(scan.report_loops, self.R)
        self.assertIn(f"{FIRST}: none", out.split("== repeated test runs")[1])


# The snippet form of the coder of django__django-13933 (default24b, session
# ...04E2C1, row 390): the script is a template-string variable, and the
# command joins it into a python heredoc with +.
CONCAT_EDIT = """const script = `
p = 'django/forms/models.py'
src = open(p).read()
src = src.replace('a', 'b')
open(p, 'w').write(src)
print('done')
`;
const r = await tools.shell.run({ command: "python3 - <<'EOF'\\n" + script + "\\nEOF" });
return r;"""
# Row 446 of the same session: the script writes through a helper that it defines.
HELPER_EDIT = """const script = `
def sub_once(path, old, new):
    src = open(path).read()
    open(path, 'w').write(src.replace(old, new))

sub_once('tests/admin_widgets/tests.py', 'a', 'b')
`;
const r = await tools.shell.run({ command: "python3 - <<'EOF'\\n" + script + "\\nEOF" });
return r;"""


class ACommandBuiltFromVariablesIsRead(ScanTestCase):
    """On bench default24b, django__django-13933 said "no edit", although its
    patch changes 5 files, and its repeated test runs ("no edit between")
    were false. The coder built each command with + from a template-string
    variable, and the scan read the first string literal of the command only."""

    PASSED = ["Ran 9 tests in 0.017s", "", "OK"]
    NOT_LOADED = ["Ran 1 test in 0.000s", "", "FAILED (errors=1)"]
    COMMAND = "cd tests && python3 runtests.py model_forms.test_modelchoicefield 2>&1 | tail -5"

    def commands(self, code):
        """Give the command texts that the scan finds in the code."""
        return [command for _, command in scan.shell_commands(code)]

    def test_a_variable_joined_with_plus_is_part_of_the_command(self):
        """`"python3 - <<'EOF'\\n" + script + "\\nEOF"` gives the whole heredoc."""
        self.assertEqual(self.commands(CONCAT_EDIT), [
            "python3 - <<'EOF'\n\np = 'django/forms/models.py'\nsrc = open(p).read()\n"
            "src = src.replace('a', 'b')\nopen(p, 'w').write(src)\nprint('done')\n\nEOF"])

    def test_a_template_part_is_resolved(self):
        """`${name}` in a template literal of the command is the value of the variable."""
        code = ('const t = "model_forms";\nconst r = await tools.shell.run({ command: `cd tests && python3 '
                'runtests.py ${t}` });')
        self.assertEqual(self.commands(code), ["cd tests && python3 runtests.py model_forms"])

    def test_a_variable_set_with_plus_is_resolved(self):
        """`const cmd = "a" + b;` gives the whole value to the command."""
        code = ('const t = "model_forms";\nconst cmd = "cd tests && python3 runtests.py " + t;\n'
                "const r = await tools.shell.run({ command: cmd });")
        self.assertEqual(self.commands(code), ["cd tests && python3 runtests.py model_forms"])

    def test_the_joined_heredoc_and_the_helper_are_edits(self):
        """Both forms of the coder of django__django-13933 write a file."""
        for code in (CONCAT_EDIT, HELPER_EDIT):
            with self.subTest(code=code[:40]):
                self.assertEqual([kind for _, kind, _ in scan.call_events(code)[0]], ["edit"])

    def test_a_redirect_to_a_source_file_is_an_edit(self):
        """`cat > tests/model_forms/test_zz_debug.py <<'EOF'` (row 434) creates a test module."""
        command = "cat > tests/model_forms/test_zz_debug.py <<'EOF'\nfrom django.test import TestCase\nEOF"
        self.assertEqual(scan.shell_events(command), ([("edit", None)], []))

    def test_a_redirect_to_a_log_or_a_temp_file_is_no_edit(self):
        """A log, a text, an out file, a file with no extension, or a file under /tmp keeps output, not code."""
        for target in ("run.log", "notes.txt", "x.out", "out", "/tmp/check.py", "/private/tmp/check.py"):
            with self.subTest(target=target):
                self.assertEqual(scan.shell_events(f"python3 tests/runtests.py a > {target} 2>&1"),
                                 ([("run", "runtests.py a")], [target]))

    def test_a_joined_heredoc_edit_between_two_test_runs_is_no_repeat(self):
        """Rows 386, 390 and 394 of session ...04E2C1: test, edit, the same test."""
        code = run_code(self.COMMAND, "{ exit: r.exitCode, out: r.output }")
        rows = (plain_call(10, code, awaited_report(self.NOT_LOADED, exit_code=1))
                + plain_call(20, CONCAT_EDIT, inline_report(["done"]))
                + plain_call(30, code, awaited_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: Ran 1 test in 0.000s FAILED (errors=1); "
                      f"after it: Ran 9 tests in 0.017s OK  (last edit at seq 21)", out)
        self.assertIn(f"{FIRST}: none", out.split("== repeated test runs")[1])


class WorkOutsideTheCloneIsNotRepoWork(ScanTestCase):
    """On bench default24b the reviewers checked the old code in a copy
    outside the clone: django__django-13964 (session ...EXN4W5) made a git
    worktree in /tmp/django-prefix-check, checked files out in it with
    `git -C`, and ran the test there; django__django-13933 (session ...AY2RCJ)
    ran the test in /tmp/django-old. The scan read these as edits and test
    runs of the repo: a false "same before and after" and a false repeat."""

    PASSED = ["Ran 1 test in 0.001s", "", "OK"]
    TEST = "python tests/runtests.py many_to_one.tests.ManyToOneTests.test_a 2>&1 | tail -8"

    def kinds(self, command):
        """Give the kinds of the repo events of the shell command."""
        return [kind for kind, _ in scan.shell_events(command)[0] if kind in ("edit", "run")]

    def test_a_test_run_after_a_cd_into_a_temp_dir_is_no_repo_test_run(self):
        for command in ("cd /tmp/django-old/tests && python3 runtests.py a",
                        "cd /private/tmp/x; python3 tests/runtests.py a",
                        "cd /var/folders/gh/T/tmpq/old && python3 tests/runtests.py a",
                        "cd /tmp/x && cd tests && python3 runtests.py a"):
            with self.subTest(command=command):
                self.assertEqual(self.kinds(command), [])

    def test_a_cd_into_the_clone_under_a_temp_dir_is_repo_work(self):
        """The harness clone is <temp dir>/repo (django__django-13447 cd'd into it)."""
        command = "cd /private/var/folders/gh/b8/T/tmpryzyqzw2/repo; ./tests/runtests.py admin_views"
        self.assertEqual(self.kinds(command), ["run"])

    def test_a_relative_cd_is_repo_work(self):
        self.assertEqual(self.kinds("cd tests && python3 runtests.py a"), ["run"])

    def test_a_git_command_on_an_other_tree_is_no_repo_edit(self):
        for command in ("git -C /tmp/django-prefix-check checkout 17ccbeb7cd -- tests/many_to_one/models.py",
                        "git --git-dir=/tmp/x/.git --work-tree=/tmp/x checkout -- a.py",
                        "git --work-tree /tmp/x checkout -- a.py"):
            with self.subTest(command=command):
                self.assertEqual(self.kinds(command), [])

    def test_work_in_a_new_worktree_is_no_repo_work(self):
        """A worktree at a path that is not a temp dir is outside the clone too."""
        command = ("git worktree add ../old-check f39634ff22 && cd ../old-check && "
                   "git checkout HEAD~1 -- a.py && python tests/runtests.py a")
        self.assertEqual(self.kinds(command), [])

    def test_a_check_in_a_temp_worktree_is_no_edit_and_no_test_result(self):
        """Rows 120, 124 and 128 of django__django-13964: a repo test run, a
        worktree checkout in /tmp, and the same test in the worktree."""
        check = ("git worktree add /tmp/django-prefix-check f39634ff22 2>&1 | tail -2 && "
                 "git -C /tmp/django-prefix-check checkout 17ccbeb7cd -- tests/many_to_one/models.py")
        rows = (edit(5)
                + plain_call(10, run_code(self.TEST, 'r.output.join("\\n")'), json.dumps("\n".join(self.PASSED)))
                + plain_call(20, run_code(check, 'r.output.join("\\n")'), json.dumps("done"))
                + plain_call(30, run_code("cd /tmp/django-prefix-check && " + self.TEST, 'r.output.join("\\n")'),
                             json.dumps("\n".join(self.PASSED))))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: no test run; after it: Ran 1 test in 0.001s OK  "
                      f"(last edit at seq 6)", out)
        self.assertEqual(self.problems_with("same before and after"), [])

    def test_a_run_in_a_copy_is_no_repeat_of_a_repo_run(self):
        """Rows 134, 142 and 146 of django__django-13933 (...AY2RCJ): the same
        test in /tmp/django-old two times, then in the repo. None repeats."""
        test = "python3 runtests.py model_forms.test_modelchoicefield 2>&1 | tail -5"
        rows = (plain_call(10, run_code("cd /tmp/django-old/tests && " + test), inline_report(self.PASSED))
                + plain_call(20, run_code("cd /tmp/django-old/tests && PYTHONPATH=/tmp/django-old " + test),
                             inline_report(self.PASSED))
                + plain_call(30, run_code("cd tests && " + test), inline_report(self.PASSED)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: none", out.split("== repeated test runs")[1])


class ATemporaryCheckoutIsNoEdit(ScanTestCase):
    """django__django-14016 of bench default24b (session ...B550TA, row 82):
    one command checked out the old query_utils.py, ran the tests (WITHOUT
    FIX), restored the file with `git checkout HEAD --`, and ran them again.
    The scan took that call as the last edit, and its last test result as the
    result before it: a false "same before and after"."""

    QUERY = "python tests/runtests.py queries.test_q 2>&1 | tail -4"
    OLD = ["Ran 15 tests in 0.001s", "", "FAILED (errors=2)"]
    OK = ["Ran 15 tests in 0.000s", "", "OK"]
    VERIFY = ("git checkout 1710cdbe79 -- django/db/models/query_utils.py && echo '=== WITHOUT FIX ===' && "
              "python tests/runtests.py queries.test_q 2>&1 | tail -12; git checkout HEAD -- "
              "django/db/models/query_utils.py && echo '=== RESTORED, WITH FIX ===' && "
              "python tests/runtests.py queries.test_q 2>&1 | tail -4 && git status --porcelain")

    def events(self, command):
        return scan.shell_events(command)[0]

    def test_a_checkout_and_its_restore_give_a_temporary_run_and_a_run(self):
        """The run between the checkout and the restore is temporary; the run after the restore is a run."""
        self.assertEqual(self.events(self.VERIFY), [("temp run", "runtests.py queries.test_q"),
                                                    ("run", "runtests.py queries.test_q")])

    def test_a_stash_and_its_pop_are_no_edit(self):
        command = "git stash && python tests/runtests.py a; git stash pop"
        self.assertEqual(self.events(command), [("temp run", "runtests.py a")])

    def test_a_checkout_with_no_restore_is_an_edit(self):
        self.assertEqual(self.events("git checkout 1710cdbe79 -- a.py && python tests/runtests.py a"),
                         [("edit", None), ("run", "runtests.py a")])

    def test_a_restore_of_an_other_path_does_not_end_the_checkout(self):
        command = "git checkout 1710cdbe79 -- a.py; git checkout HEAD -- b.py"
        self.assertEqual(self.events(command), [("edit", None), ("edit", None)])

    def test_the_verification_of_14016_is_no_last_edit(self):
        """The real last edit is the edit of the coder; the result after it is the 15-test OK."""
        code = run_code(self.QUERY, "r")
        rows = (plain_call(2, code, inline_report(self.OLD, exit_code=1)) + edit(5)
                + plain_call(10, code, inline_report(self.OK))
                + plain_call(20, run_code(self.VERIFY), inline_report(
                    ["=== WITHOUT FIX ===", "TypeError: cannot pickle 'dict_keys' object"] + self.OLD
                    + ["=== RESTORED, WITH FIX ==="] + self.OK)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: Ran 15 tests in 0.001s FAILED (errors=2); "
                      f"after it: Ran 15 tests in 0.000s OK  (last edit at seq 6)", out)
        self.assertEqual(self.problems_with("same before and after"), [])

    def test_each_run_of_a_command_gets_its_own_result(self):
        """A command with two runs and a real edit between them: the first
        summary is the result before the edit, the second the one after it."""
        command = ("python tests/runtests.py a 2>&1 | tail -3; sed -i 's/x/y/' django/a.py; "
                   "python tests/runtests.py a 2>&1 | tail -3")
        rows = plain_call(10, run_code(command), inline_report(self.OLD + self.OK))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: Ran 15 tests in 0.001s FAILED (errors=2); "
                      f"after it: Ran 15 tests in 0.000s OK  (last edit at seq 11)", out)

    def test_a_run_that_crashed_with_no_summary_is_a_failed_result(self):
        """A test run whose output is a traceback with no `Ran N tests` line
        failed before its summary. The scan names it as a crash."""
        crash = ["Traceback (most recent call last):", '  File "tests/runtests.py", line 9', "ImportError: x"]
        code = run_code(self.QUERY, "r")
        rows = (plain_call(2, code, inline_report(crash, exit_code=1)) + edit(5)
                + plain_call(10, code, inline_report(self.OK)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: {scan.CRASHED}; after it: Ran 15 tests in 0.000s OK", out)


class ARunThatDidNotStartIsNoRun(ScanTestCase):
    """django__django-14016 of bench default24b (session ...B550TA, rows 74
    and 78): `python /tmp/repro_q.py && python tests/runtests.py queries.test_q`.
    The repro failed on an assertion, so `&&` did not start the tests: the
    result is the traceback of the repro, with no test summary. The scan took
    the traceback as a test crash, and row 78 as a repeat of a run that did
    not happen."""

    REPRO = "python /tmp/repro_q.py && echo '=== TESTS ===' && python tests/runtests.py queries.test_q 2>&1 | tail -5"
    FAILED_REPRO = ["Traceback (most recent call last):", '  File "/tmp/repro_q.py", line 18, in <module>',
                    "    assert r1.connector == 'OR' and not r1.negated", "AssertionError"]
    OK = ["REPRO OK", "=== TESTS ===", "Ran 15 tests in 0.000s", "", "OK"]

    def test_a_traceback_of_an_other_script_is_no_test_crash(self):
        rows = edit(2) + plain_call(10, run_code(self.REPRO), inline_report(self.FAILED_REPRO, exit_code=1))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: no test run; after it: no test run", out)

    def test_a_run_after_a_failed_command_is_no_earlier_run(self):
        rows = (plain_call(10, run_code(self.REPRO), inline_report(self.FAILED_REPRO, exit_code=1))
                + plain_call(20, run_code(self.REPRO), inline_report(self.OK)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: none", out.split("== repeated test runs")[1])


class AWriteOfAnOutputFileInCodeIsNoEdit(ScanTestCase):
    """django__django-14787 of bench default24b (session ...6E45G0, row 215):
    a python heredoc wrote the commit message to /tmp/commit_msg.txt and ran
    `git commit -F`. The scan took open(..., "w") as an edit of the repo, so
    the last edit came after the last test run, and it reported "the test
    result is the same before and after the last edit"."""

    OK = ["Ran 21 tests in 0.010s", "", "OK"]

    def edits(self, script):
        """Give the kinds of the events of a python heredoc with the script."""
        return [kind for kind, _ in scan.shell_events("python3 - <<'EOF'\n" + script + "\nEOF")[0]]

    def test_a_commit_message_in_tmp_is_no_edit(self):
        script = ('import subprocess\nmsg = "fix"\nopen("/tmp/commit_msg.txt", "w").write(msg)\n'
                  'subprocess.run(["git", "commit", "--amend", "-F", "/tmp/commit_msg.txt"], check=True)')
        self.assertEqual(self.edits(script), [])

    def test_an_output_file_in_the_clone_is_no_edit(self):
        for target in ("notes.txt", "run.log", "x.out", "/private/tmp/a.py", "/var/folders/gh/T/tmpq/a.py"):
            with self.subTest(target=target):
                self.assertEqual(self.edits(f"open('{target}', 'w').write('x')"), [])

    def test_a_source_file_is_an_edit(self):
        for script in ("open('django/utils/decorators.py', 'w').write(s)",
                       "p = 'django/utils/decorators.py'\ns = open(p).read()\nopen(p, 'w').write(s)",
                       "open(path, 'w').write(s)",
                       "open('/private/var/folders/gh/T/tmpq/repo/django/a.py', 'w').write(s)"):
            with self.subTest(script=script):
                self.assertEqual(self.edits(script), ["edit"])

    def test_a_variable_that_names_a_temp_file_is_no_edit(self):
        self.assertEqual(self.edits("p = '/tmp/msg.txt'\nopen(p, 'w').write('x')"), [])

    def test_a_redirect_into_the_clone_under_a_temp_dir_is_an_edit(self):
        command = "cat > /private/var/folders/gh/T/tmpq/repo/django/a.py <<'EOF'\nx = 1\nEOF"
        self.assertEqual(scan.shell_events(command), ([("edit", None)], []))

    def test_the_commit_message_is_not_the_last_edit(self):
        """Rows 215-216 of 14787: the edit and the 21-test run come before the commit message."""
        code = run_code("python tests/runtests.py decorators 2>&1 | tail -4", "{ exit: r.exitCode, out: r.output }")
        commit = ("const script = `\nopen(\"/tmp/commit_msg.txt\", \"w\").write(\"fix\")\n`;\n"
                  "const r = await tools.shell.run({ command: \"python3 - <<'EOF'\\n\" + script + \"\\nEOF\" });")
        rows = (plain_call(2, code, awaited_report(["Ran 21 tests in 0.010s", "", "FAILED (errors=1)"], exit_code=1))
                + edit(5) + plain_call(10, code, awaited_report(self.OK))
                + plain_call(20, commit, inline_report([])) + plain_call(30, code, awaited_report(self.OK)))
        out = self.scan_rows(FIRST, rows)
        self.assertIn(f"{FIRST}: before the last edit: Ran 21 tests in 0.010s FAILED (errors=1); "
                      f"after it: Ran 21 tests in 0.010s OK  (last edit at seq 6)", out)
        self.assertEqual(self.problems_with("same before and after"), [])


class ASamePassIsNoProblem(ScanTestCase):
    """django__django-14787 of bench default24b (6E45G0#200): the coder moved
    its new test in tests/decorators/tests.py after the fix. The 21 tests
    passed before and after that edit, and the scan reported "the test result
    is the same before and after the last edit". The check is for an edit
    that does not change a failing result; OK -> OK is a test move or a
    refactor. The line keeps SAME; only a result after the edit that is not
    a pass is a problem."""

    COMMAND = "python tests/runtests.py decorators 2>&1 | tail -4"

    def scan_same(self, before, after):
        code = run_code(self.COMMAND, "{ exit: r.exitCode, out: r.output }")
        rows = (plain_call(2, code, awaited_report(before)) + edit(5) + plain_call(10, code, awaited_report(after)))
        return self.scan_rows(FIRST, rows)

    def test_a_pass_before_and_after_is_marked_but_no_problem(self):
        out = self.scan_same(["Ran 21 tests in 0.001s", "", "OK"], ["Ran 21 tests in 0.002s", "", "OK"])
        self.assertIn("SAME", out.split("== the test result before")[1])
        self.assertEqual(self.problems_with("same before and after"), [])

    def test_a_pytest_pass_before_and_after_is_no_problem(self):
        self.scan_same(["3 passed in 0.12s"], ["3 passed in 0.10s"])
        self.assertEqual(self.problems_with("same before and after"), [])

    def test_a_failure_before_and_after_is_a_problem(self):
        self.scan_same(["Ran 1 test in 0.000s", "", "FAILED (errors=1)"],
                       ["Ran 1 test in 0.001s", "", "FAILED (errors=1)"])
        self.assertEqual(len(self.problems_with("same before and after")), 1, self.problem_texts())

    def test_the_pass_check(self):
        for summary, passed in (("Ran 9 tests in 0.017s OK", True), ("Ran 75 tests in 0.7s OK (skipped=12)", True),
                                ("3 passed in 0.12s", True), ("3 passed, 1 skipped in 0.1s", True),
                                ("Ran 1 test in 0.0s FAILED (errors=1)", False), ("1 failed, 2 passed in 0.1s", False),
                                ("1 error in 0.1s", False), ("Ran 3 tests in 0.1s", False), (scan.CRASHED, False),
                                ("no tests ran in 0.01s", False)):
            with self.subTest(summary=summary):
                self.assertEqual(scan.is_pass(summary), passed)


if __name__ == "__main__":
    unittest.main()
