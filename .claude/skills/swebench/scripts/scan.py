#!/usr/bin/env python3
"""Scan a SWE-bench run of acp-agent. Use it while the run continues or after it stops.

The scan reads these files. Each one is optional:
  - the run log (bench/run.<name>.log)
  - the predictions (bench/preds.<name>.jsonl) and the record (bench/preds.<name>.runs.jsonl)
  - the kept transcripts (bench/preds.<name>.transcripts/<instance_id>/)
  - the live transcripts in the clone of the instance that runs now (--live)
  - the recordings of the tool-selection model ($TMPDIR/acp-agent-recordings-*/)
  - the agent config (bench/<name>.config.yaml). The scan reads the file as it
    is now. When the file changed after the run started, the scan gives a
    warning, shows the config in git before the run start, and marks each
    config problem as not sure.

A missing file gives a note. It does not stop the scan. On a live run, the
last JSONL line can be partial. The scan skips that line.

The output has three parts:
  1. PROBLEMS: a ranked list. Each item has its evidence.
  2. PROGRESS: done / total, time of each instance, the instance that runs now.
     When the run is not live, an instance with no end line is "stopped".
  3. TOOLS: calls and errors for each tool and each tools.<group>.<verb>. The
     verbs come from the code of each runCode call (the "toolCalls" lines
     keep it). The scan pairs each call with its result by the call id.
     Then the loops of each instance: the tool results that repeat an earlier
     result, the test result before and after the last edit, and the test
     runs that repeat an earlier test run with no edit between.

Usage:
  python3 scan.py --name code-context --live
  python3 scan.py --log bench/run.x.log --transcripts DIR [DIR ...] --preds FILE
Use only the Python standard library.
"""
import argparse
import collections
import datetime as dt
import glob
import json
import os
import re
import shlex
import subprocess
import sys
import time

APPLE_EPOCH = dt.datetime(2001, 1, 1, tzinfo=dt.timezone.utc)
# The final event, or a progress message, of a child agent session of the `agents` tool.
CHILD_RESULT = re.compile(r"\[agents\] agents \([0-9A-Z]+\) (completed|failed|message, still running):")
WATCHER = "could not mark a changed file dirty"
# The prefix of a tool result line in the transcript:
#   [runCode] runCode (01M45...) completed: {...}
#   [execute] execute shell (01M45...) running: stdout: ...
# Read the status from this prefix only. A grep result can quote other
# results that contain the word "running:".
STATUS_RE = re.compile(r"^\[([^\]]+)\]\s+(.+?)\s+\(([0-9A-Za-z-]+)\)\s+(running|completed|failed)\b")
VERB_RE = re.compile(r"\btools\.([a-z_]+)\.([a-zA-Z_]+)\b")
NOT_FN_RE = re.compile(r"(tools\.[a-z_]+\.[a-zA-Z_]+) is not a function")
# The start of a runCode result when the snippet did not run to its end.
SNIPPET_FAIL = "The snippet failed:"
# A tool argument that is not valid, for example:
#   __tool2: Tool "edit" argument "find" must be array, got a string instead.
ARG_FAIL_RE = re.compile(r'Tool "([A-Za-z_]+)" argument|argument validation failed|'
                         r"must be (?:an? )?(?:array|string|number|object|boolean|integer), got", re.I)
# The status values of a JSON result that tell of a failure.
FAIL_STATUS = ("failed", "failure", "error", "timedout", "timed out", "cancelled", "canceled")
RUN_LOG_TIME = re.compile(r"^(\d\d:\d\d:\d\d) ")
AGENT_LOG = re.compile(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)[-+]\d{4} (\w+) ([\w.]+): (.*)$")
FIELD_RE = re.compile(r"\b([\w.]+)=(\S+)")
# The optional web key variables. Web search works with no key.
# Signs that a result holds the upstream fix of the issue: a git
# format-patch header, a commit page, or a closed ticket with a commit.
UPSTREAM_RE = re.compile(r"From [0-9a-f]{40} Mon Sep 17 00:00:00 2001|github\.com/[\w.-]+/[\w.-]+/(commit|pull)/[0-9a-f]{7,}|"
                         r"Status: \| assigned \u2192 closed|Resolution: \| \u2192 fixed|/changeset/[0-9a-f]{7,}")
WEB_KEYS = ("BRAVE_SEARCH_API_KEY", "TAVILY_API_KEY", "EXA_API_KEY", "SERPER_API_KEY", "KAGI_API_KEY", "SEARXNG_URL")
ANSI = re.compile(r"\x1b\[[0-9;]*m")
# More 'running' rows than this for one operation is a flood. Execute writes one
# row for each output chunk; on 2026-10-05 one Django test run wrote 13663.
RUNNING_FLOOD = 1000
# A run log that changed in the limit of its open instance plus this many
# seconds can be live. The harness writes no line for a long time (up to 2844 s
# was seen) while an instance runs, so a short time is not a sure sign.
LIVE_MARGIN_S = 300
# The first transcript line of an instance comes 10 to 26 s after the
# "running the agent" line of the same run. A transcript that starts outside
# this window, in seconds, is of another run. The log has whole seconds only.
SAME_RUN_EARLY_S = 5
SAME_RUN_LATE_S = 300
# A gap whose following output has at least this many characters for each
# second of the gap is the generation of that output (about 4 tokens/s), not a stall.
LONG_OUTPUT_RATE = 15
# The characters of one token, to compare a token count with a character count.
CHARS_PER_TOKEN = 4
# The rows that end a gap come in one burst of this many seconds.
OUTPUT_BURST_S = 2
# A run-log clock that goes back by more than this many seconds went past midnight.
DAY_CHANGE_S = 3600
# The lsof access modes of a process that can write a file.
WRITE_MODES = ("w", "u")
# The two scalar values that set the state of a tool group, in lower case.
ON_OFF = ("true", "false")
# The tool groups whose state the config part states on a line of its own:
# the groups whose body has the `enabled` key. The result of the scan gets
# `<group>_enabled` for each of them.
STATED_GROUPS = ("web", "git", "environment")
# More tool results than this that repeat an earlier result of the same
# instance are a loop. In the run code-context-1008 the instances with no loop
# had 0 to 5 repeats, and the loops had 10 (django__django-14667) to 121
# (django__django-14155).
REPEAT_LIMIT = 8
# A ULID: a completion token or a command id. Each call gets a new one, so two
# results that differ only in their ULIDs are the same result.
ULID_RE = re.compile(r"\b[0-9A-HJKMNP-TV-Z]{26}\b")
# The time fields of a result. They also change from call to call.
ELAPSED_RE = re.compile(r'("(?:elapsedMs|durationMs)"\s*:\s*)[0-9.]+')
# The texts before the id of a command that runs in the background: the
# completion token of a pending notice (`"completionToken": "<ULID>"`), and the
# command id of a tools.* call that did not finish (PENDING_INNER:
# `commandID "<ULID>"`, with no colon).
RUNNING_ID_KEYS = (r'completionToken\\*"\s*:', r"commandID")
# The id of a command that runs in the background. The notice can be JSON in a
# JSON string, so a quote can have a backslash before it.
TOKEN_RE = re.compile(rf'(?:{"|".join(RUNNING_ID_KEYS)})\s*\\*"([0-9A-HJKMNP-TV-Z]{{26}})')
# The names of the verb that runs a shell command: the canonical verb `run`
# and its aliases (Multitool ShellNames.swift; `execute` was the canonical verb
# before). Only a shell command can start a test run.
SHELL_VERBS = ("run", "execute", "exec", "runCommand", "command", "sh", "bash")
# A call of a shell verb in the code of a snippet: tools.shell.run, tools.shell.execute, ...
SHELL_VERB = rf"\btools\.shell\.(?:{'|'.join(SHELL_VERBS)})\b"
SHELL_VERB_RE = re.compile(SHELL_VERB)
# The tool names of the operation events of a shell command:
#   [execute] execute shell (01M45...) completed: {...}
SHELL_TOOLS = frozenset(SHELL_VERBS)
# The key of the per-tool count of the shell results that only a runCode
# result holds: the transcript has no operation event of the command.
SHELL_IN_RUNCODE = "shell (in runCode)"
# The key of the name of a row in the report (see row_label).
ROW_LABEL = "_label"
# The count of the last characters of a session id that name the session in
# the report. A session id is a ULID, whose last characters are random.
SESSION_TAG = 6
# The verbs that change a file.
EDIT_VERBS = frozenset({"files.edit", "files.patch", "files.write"})
# The line number that getLines puts before each output line: "12: text".
LINE_NO_RE = re.compile(r"^\d+: ")
# The scan reads the strings of a JSON result to this depth only. A snippet
# result keeps the output of a command at depth 1 to 3, for example
# `{ tests: { out: [...] } }`.
JSON_DEPTH = 8
# The summary of a unittest run: "Ran 9 tests in 0.017s", then a line with
# "OK" or "FAILED (errors=1)".
RAN_RE = re.compile(r"^Ran \d+ tests? in [\d.]+s$", re.M)
VERDICT_RE = re.compile(r"^(?:OK\b.*|FAILED \(.*\))$", re.M)
# The summary line of a pytest run, for example "1 failed, 2 passed in 0.12s",
# with or without the "=" signs around it.
PYTEST_RE = re.compile(r"^=*\s*((?:\d+ [a-z]+(?:, )?)+ in [\d.]+s|no tests ran in [\d.]+s)\s*=*$", re.M)
# The run time in a test summary. Two summaries that differ only in it are the same.
RUN_TIME_RE = re.compile(r" in [\d.]+s")
# What the model saw of the result of a test run: the notice that it still
# runs, a result with no value of the run, or the result.
PENDING, NO_OUTPUT, COMPLETE = "pending", "no output", "complete"
# The words of a problem for each state of a result that the model did not see.
UNSEEN_TEXT = {PENDING: "was pending", NO_OUTPUT: "had no output of the run"}
# The text of a snippet result when a tools.* call that the snippet started
# still runs in the background. The result has no output of that call.
PENDING_INNER = "did not finish. They continue in the background"
# The snippet results that hold no value.
EMPTY_RESULTS = frozenset({"", "null", "undefined", "{}", "[]", '""'})
# A snippet failure that comes before the execute call starts its command: the
# parser rejects the snippet, or the execute call gets an argument that is not valid.
NOT_STARTED_RE = re.compile(re.escape(SNIPPET_FAIL)
                            + rf'\s*(?:Unexpected|SyntaxError|__tool\d*: Tool "(?:{"|".join(SHELL_VERBS)})" argument)')
# A call of a shell verb with an argument object.
EXECUTE_CALL_RE = re.compile(rf"{SHELL_VERB}\s*\(\s*\{{")
# The end of the argument object of a call: "})".
CALL_END_RE = re.compile(r"\}\s*\)")
# The command property of an argument object: `command: <value>`, or `command` alone.
COMMAND_PROP_RE = re.compile(r"\bcommand\b\s*(:)?\s*")
# The start of a variable that the snippet sets: `const name = `.
VAR_DEF_RE = re.compile(r"\b(?:const|let|var)\s+(\w+)\s*=\s*")
# A variable that holds the result of an execute call.
EXECUTE_VAR_RE = re.compile(rf"\b(?:const|let|var)\s+(\w+)\s*=\s*await\s+{SHELL_VERB}")
# The object that a snippet returns: `return {`.
RETURN_OBJECT_RE = re.compile(r"\breturn\s*\{")
# The escapes of a JavaScript string literal that give another character.
JS_ESCAPES = {"n": "\n", "t": "\t", "r": "\r"}
# The JavaScript quote characters.
JS_QUOTES = ("'", '"', "`")
# A ${name} part of a template literal.
TEMPLATE_PART_RE = re.compile(r"\$\{\s*([A-Za-z_$][\w$]*)\s*\}")
# The levels of variables that the scan resolves in a string expression: a
# variable whose value names a variable, and so on.
JS_DEPTH = 4
# A call of a verb that changes a file: a verb of EDIT_VERBS.
EDIT_CALL_RE = re.compile(rf"\btools\.(?:{'|'.join(re.escape(v) for v in sorted(EDIT_VERBS))})\b")
# The paths of an edit call: a path property, or a file line of a patch. A
# patch in a string literal has "\n" escapes, so a path stops at a backslash.
EDIT_PATH_RE = re.compile(r"""\bpath\s*:\s*["'`]([^"'`]+)["'`]|\*\*\* (?:(?:Add|Update|Delete) File|Move to): ([^\s\\"'`]+)""")
# A shell redirect: the descriptor, the operator, and the target when it is
# part of the same word (>file, 2>&1, 2>/dev/null).
REDIRECT_RE = re.compile(r"^(\d*|&)(>>?|<)(.*)$")
# The redirect target that keeps no output.
DEV_NULL = "/dev/null"
# The extensions of a redirect target that keeps output, not code: a log, a text, an out file.
OUTPUT_EXTENSIONS = frozenset({".log", ".txt", ".out"})
# The dirs of temporary files. A redirect into one keeps output, not code.
TEMP_DIRS = ("/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/")
# A variable setting before a command: NAME=value.
ASSIGN_RE = re.compile(r"^[A-Za-z_]\w*=")
# The commands that run the command after them, and the options of each
# command that take a value (`timeout -s KILL`, `nice -n 10`, `env -u VAR`).
# The scan skips a wrapper, its options and their values, and reads the command after them.
WRAPPERS = {
    "timeout": frozenset({"-s", "--signal", "-k", "--kill-after"}),
    "time": frozenset({"-o", "--output", "-f", "--format"}),
    "nohup": frozenset(),
    "exec": frozenset({"-a"}),
    "env": frozenset({"-u", "--unset", "-C", "--chdir"}),
    "nice": frozenset({"-n", "--adjustment"}),
}
# A number: the value of an option such as `--verbosity 2`.
NUMBER = r"\d+(?:\.\d+)?"
NUMBER_RE = re.compile(rf"^{NUMBER}$")
# The time limit of `timeout`: a number with an optional unit, for example 600 or 10m.
DURATION_RE = re.compile(rf"^{NUMBER}[smhd]?$")
# The options of a test runner that take a value that is not a number.
VALUE_OPTIONS = frozenset({"--settings", "--tb", "-p", "--rootdir", "-c", "-W", "--log-file", "--junitxml"})
# The options of a test run that ask for help. Such a run runs no test.
HELP_OPTIONS = frozenset({"-h", "--help"})
# The Python interpreter, for example python3 or .venv/bin/python3.11.
PYTHON_RE = re.compile(r"^python[\d.]*$")
# The options of the Python interpreter that take a value.
PYTHON_VALUE_OPTIONS = frozenset({"-W", "-X"})
# The test runners that `python -m` starts: (the runner, the sub-command that it needs, or None).
TEST_MODULES = {"pytest": ("pytest", None), "unittest": ("unittest", None), "django": ("django test", "test")}
# The test runners that a script name starts, in the same form.
TEST_SCRIPTS = {"pytest": ("pytest", None), "py.test": ("pytest", None), "runtests.py": ("runtests.py", None),
                "manage.py": ("manage.py test", "test")}
# The name of a test script that the model writes: test_x.py, x_test.py or tests.py.
TEST_SCRIPT = r"(?:test\w*|\w+_tests?|tests)\.py"
TEST_SCRIPT_RE = re.compile(rf"^{TEST_SCRIPT}$")
# The command text of a test run: a script name of TEST_SCRIPTS, `-m` and a
# module of TEST_MODULES, each with the sub-command that it needs, or a test
# script. These are the runners that the repeat check knows too.
TEST_CMD_RE = re.compile("|".join(sorted(
    re.escape(" ".join(filter(None, (*prefix, name, sub))))
    for table, prefix in ((TEST_SCRIPTS, ()), (TEST_MODULES, ("-m",)))
    for name, (_, sub) in table.items())) + rf"|\b{TEST_SCRIPT}\b")
# The git commands that change the files of the work tree, and the arguments
# that make them only read.
GIT_TREE_VERBS = frozenset({"stash", "checkout", "restore", "switch", "reset", "apply"})
GIT_READ_ARGS = frozenset({"list", "show", "--check", "--stat"})
# The git options before the sub-command that take a value.
GIT_VALUE_OPTIONS = frozenset({"-C", "-c", "--git-dir", "--work-tree"})
# The git options whose value is the dir that the command works on.
GIT_DIR_OPTIONS = frozenset({"-C", "--git-dir", "--work-tree"})
# The name of the dir of the clone of the harness: <temp dir>/repo.
CLONE_DIR = "repo"
# The kinds of the events of a test run and of an edit outside the clone: a
# copy of the old code in /tmp, or a git worktree. They are not repo work.
OUTSIDE_RUN, OUTSIDE_EDIT = "outside run", "outside edit"
# The kind of a test run between a temporary change and its undo in one
# command (`git checkout <rev> -- f && runtests.py; git checkout HEAD -- f`,
# or `git stash` ... `git stash pop`). It tests a state that the command
# undoes, so it is not a repo test run, and the change and its undo are no edit.
TEMP_RUN = "temp run"
# The kinds of each test run of a command, in the repo, temporary, or outside.
RUN_KINDS = ("run", TEMP_RUN, OUTSIDE_RUN)
# The commands that do no work of their own in a `&&` chain: a run after them is not gated.
NO_WORK_COMMANDS = frozenset({"cd", "echo", "export", "true", ":", "pwd", "set"})
# The revisions that undo a checkout of the same paths.
HEAD_REVS = frozenset({"HEAD", "@"})
# The result of a test run whose output has a traceback and no summary: it
# crashed before the test runner wrote its summary.
CRASHED = "crashed: a traceback and no test summary"
CRASH_RE = re.compile(r"^Traceback \(most recent call last\):", re.M)
# A frame of a test runner in a traceback. A traceback with no such frame is
# of an other script (a repro that `&&` runs before the tests), not a test crash.
RUNNER_FRAME_RE = re.compile(r'File "[^"]*(?:runtests\.py|manage\.py|/unittest/|/_pytest/|/pytest/|django/test/)')
# The marker of a heredoc: <<EOF, <<'EOF', <<"EOF", <<-EOF. Group 2 is the delimiter.
HEREDOC_RE = re.compile(r"""<<-?\s*(['"]?)([A-Za-z_][\w.-]*)\1""")
# The shells that run the lines of a heredoc as commands.
SHELLS = frozenset({"sh", "bash", "zsh"})
# The interpreters whose code (a heredoc, or the value of -c / -e) can write a file.
SCRIPT_INTERPRETERS = frozenset({"perl", "ruby", "node"})
# The options of an interpreter whose value is code: python -c, perl -e / -E, node -e.
CODE_OPTIONS = frozenset({"-c", "-e", "-E"})
# Code that writes a file: open() with a write, append, create or update mode,
# pathlib write_text / write_bytes, a shutil copy or move, an os rename or remove.
WRITE_CODE_RE = re.compile(r"""\bopen\([^()]*,\s*(?:mode\s*=\s*)?['"][^'"]*[wax+]|\.write_(?:text|bytes)\(|"""
                           r"""\bshutil\.(?:copy\w*|move)\(|\bos\.(?:rename|replace|remove|unlink)\(""")
# The commands that change a file in place with -i: sed -i, sed -i.bak, perl -pi.
IN_PLACE_COMMANDS = frozenset({"sed", "perl"})


def note(msg):
    print(f"  note: {msg}")


def ts(t):
    """Change a transcript time (seconds since 2001-01-01 UTC) to a datetime."""
    try:
        return APPLE_EPOCH + dt.timedelta(seconds=float(t))
    except (TypeError, ValueError):
        return None


def apple_seconds(t):
    """Give a transcript time as seconds since 2001-01-01 UTC.

    The agent wrote these seconds until 2026-10-23; since then it writes an
    ISO-8601 text ("2026-10-23T17:16:19.625Z"). Give None for a bad value.
    """
    if isinstance(t, str):
        try:
            when = dt.datetime.fromisoformat(t.replace("Z", "+00:00"))
        except ValueError:
            return None
        if when.tzinfo is None:
            when = when.replace(tzinfo=dt.timezone.utc)
        return (when - APPLE_EPOCH).total_seconds()
    return t if isinstance(t, (int, float)) else None


def read_jsonl(path):
    """Read a JSONL file. Skip a partial or bad line. Give [] for a missing file."""
    rows = []
    try:
        with open(path, errors="replace") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    rows.append(json.loads(line))
                except ValueError:
                    pass  # A live run can write half of the last line.
    except OSError as e:
        note(f"cannot read {path}: {e}")
    return rows


def read_lines(path):
    try:
        with open(path, errors="replace") as f:
            return [ANSI.sub("", l.rstrip("\n")) for l in f]
    except OSError as e:
        note(f"cannot read {path}: {e}")
        return []


def sh(cmd, timeout=10):
    """Run a short shell command. Give its output, or "" if it fails."""
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout).stdout
    except (subprocess.SubprocessError, OSError):
        return ""


# ---------------------------------------------------------------- config

def read_config(path, text=None):
    """Read the small YAML subset of an agent config: maps and scalars.

    Give a dict of dotted keys, for example {"tools.web.enabled": "true"}.
    Lists are not read; this scan does not need them. With text, read the
    text in place of the file.
    """
    out = {}
    stack = []  # (indent, key)
    raw_lines = text.splitlines() if text is not None else (read_lines(path) if path else [])
    for raw in raw_lines:
        line = raw.split(" #")[0].rstrip() if not raw.lstrip().startswith("#") else ""
        if not line.strip() or line.strip().startswith("-"):
            continue
        indent = len(line) - len(line.lstrip())
        m = re.match(r"\s*([\w.-]+):\s*(.*)$", line)
        if not m:
            continue
        while stack and stack[-1][0] >= indent:
            stack.pop()
        key = ".".join([k for _, k in stack] + [m.group(1)])
        if m.group(2):
            out[key] = m.group(2).strip().strip("\"'")
        else:
            stack.append((indent, m.group(1)))
            out.setdefault(key, None)
    return out


def enabled_value(cfg, group):
    """Give the on/off state that a config sets for a tool group, as text.

    - cfg: the dotted keys of the config (see read_config).
    - group: the name of the group below `tools`, for example "git".

    Give "true" or "false", or "" when the config does not set a state. The
    builtin config of the agent turns a group off in two forms: `false` as
    the whole body of the group (`git: false`), or `enabled: false` in the
    body. Only the bodies of STATED_GROUPS have the `enabled` key.
    """
    body = str(cfg.get(f"tools.{group}") or "").lower()
    if body in ON_OFF:
        return body
    return str(cfg.get(f"tools.{group}.enabled") or "").lower()


def config_summary(cfg):
    """Give (the tool groups, the groups that are off) of a config."""
    groups = sorted({k.split(".")[1] for k in cfg if k.startswith("tools.") and k.count(".") >= 1})
    off = [g for g in groups if enabled_value(cfg, g) == "false"]
    return groups, off


def state_text(cfg, group):
    """Give the text of the state line of a group, for example "tools.git.enabled = true"."""
    return f"tools.{group}.enabled = {enabled_value(cfg, group) or '(not set: on by default)'}"


def config_problem(R, score, what, evidence):
    """Add a problem that comes from the config file.

    When the config file changed after the run started, the file now can
    differ from the config of the run. Then the problem is not a sure fact:
    mark it, and give it a lower rank.
    """
    if R.get("config_changed"):
        score -= 30
        what = f"{what} [not sure: config changed after the run started]"
        evidence = f"{evidence}; {R['config_changed']}"
    R["problems"].append((score, what, evidence))


def harness_config():
    """Give the --agent-config of each live harness process."""
    out = []
    for l in sh("ps -axo command").splitlines():
        if "swebench_run.py" in l:
            m = re.search(r"--agent-config[ =](\S+)", l)
            out.append(m.group(1) if m else "(no --agent-config: the default config)")
    return out


def scan_config(path, R, start=None):
    """Write the config part: the tool groups, the groups that are off, and the state of each of STATED_GROUPS.

    - path: the agent config of the run, or None for the default config.
    - R: the result to fill. It gets `<group>_enabled` for each of STATED_GROUPS.
    - start: the time of the run start, or None. A config file that changed
      after it gives a warning, and each config problem is marked as not sure.
    """
    print(f"== config {path or '(none)'}")
    live = harness_config()
    if live:
        print(f"  --agent-config of the live harness: {', '.join(live)}")
    if not path:
        note("no --config. The run uses the default config of the agent.")
        R["web_enabled"] = None
        return
    if not os.path.exists(path):
        note(f"missing {path}")
        R["web_enabled"] = None
        return
    mtime = dt.datetime.fromtimestamp(os.path.getmtime(path))
    print(f"  file changed at {mtime:%Y-%m-%d %H:%M:%S}; run started at "
          f"{f'{start:%Y-%m-%d %H:%M:%S}' if start else '? (no run log time)'}")
    if start and mtime > start:
        R["config_changed"] = (f"{path} changed at {mtime:%Y-%m-%d %H:%M:%S}, "
                               f"after the run started at {start:%Y-%m-%d %H:%M:%S}")
        print("  WARNING: the config file changed after the run started. The run can have used another config.")
        print("   The values below are the values of the file now. The scan marks each config problem as not sure.")
        rev = sh(f"git log -1 --format='%h %ci' --before='{start:%Y-%m-%d %H:%M:%S}' -- '{path}'").strip()
        if rev:
            rel = path if os.path.isabs(path) else "./" + path
            old = read_config(None, sh(f"git show '{rev.split()[0]}:{rel}'"))
            _, old_off = config_summary(old)
            print(f"  the config in git at the last commit before the run started ({rev}):")
            print(f"   groups that are off: {', '.join(old_off) or '(none)'}; "
                  f"{'; '.join(state_text(old, g) for g in STATED_GROUPS)}")
            print("   (the run can also have used a copy that was not committed)")
    cfg = read_config(path)
    groups, off = config_summary(cfg)
    # Each of STATED_GROUPS is on by default. Only a "false" state turns one off.
    for g in STATED_GROUPS:
        R[f"{g}_enabled"] = enabled_value(cfg, g) != "false"
    print(f"  tool groups in the file: {', '.join(groups) or '(none)'}")
    print(f"  groups that are off: {', '.join(off) or '(none)'}")
    for g in STATED_GROUPS:
        print(f"  {state_text(cfg, g)}")
    for k in ("tools.codeContext.semanticSearch", "tools.codeContext.autoInstall"):
        if k in cfg:
            print(f"  {k} = {cfg[k]}")
    keys = [k for k in WEB_KEYS if os.environ.get(k)]
    print(f"  web key variables set in this shell (names only): {', '.join(keys) or 'none: the keyless Brave/DuckDuckGo pages'}")
    print("   (the harness gives the agent a clean environment; see bench/swebench_env.py for what it keeps)")
    prov = {k: v for k, v in cfg.items() if k.startswith("tools.web.") and k != "tools.web.enabled" and v}
    if prov:
        print(f"  web settings (values not shown): {', '.join(sorted(prov))}")
    for g in off:
        config_problem(R, 90 if g == "web" else 60, f"config turns off the tool group '{g}'",
                       f"{path}: tools.{g}.enabled: false")


# ---------------------------------------------------------------- run log

def log_last_day(path, lines):
    """Give the day of the last HH:MM:SS line of a run log, from the change time of the file.

    - path: the run log. Its last change came at, or a little after, its last line.
    - lines: the lines of the log.

    A last line with a time after the time of day of the change is of the day
    before: the file changed after midnight.
    """
    changed = dt.datetime.fromtimestamp(os.path.getmtime(path))
    last = next((m.group(1) for m in map(RUN_LOG_TIME.match, reversed(lines)) if m), None)
    if last and dt.time.fromisoformat(last) > changed.time():
        return changed.date() - dt.timedelta(days=1)
    return changed.date()


def log_clock(lines, last_day=None):
    """Give the datetime of each HH:MM:SS run-log line. Correct for a day change.

    - lines: the lines of the log.
    - last_day: the day of the last timed line (see log_last_day). Default: today.
    """
    out = []
    day = last_day or dt.date.today()
    prev = None
    stamps = []
    for l in lines:
        m = RUN_LOG_TIME.match(l)
        if m:
            t = dt.time.fromisoformat(m.group(1))
            stamps.append(t)
    # Count the day changes, then set the first day so that the last line is on the last day.
    changes = sum(1 for a, b in zip(stamps, stamps[1:]) if b < a and (dt.datetime.combine(day, a) - dt.datetime.combine(day, b)).total_seconds() > DAY_CHANGE_S)
    cur = day - dt.timedelta(days=changes)
    for l in lines:
        m = RUN_LOG_TIME.match(l)
        if not m:
            out.append(None)
            continue
        t = dt.time.fromisoformat(m.group(1))
        if prev and t < prev and (dt.datetime.combine(cur, prev) - dt.datetime.combine(cur, t)).total_seconds() > DAY_CHANGE_S:
            cur = cur + dt.timedelta(days=1)
        prev = t
        out.append(dt.datetime.combine(cur, t))
    return out


def run_start(path):
    """Give the time of the first timed line of the run log, or None."""
    if not path or not os.path.exists(path):
        return None
    lines = read_lines(path)
    return next((c for c in log_clock(lines, log_last_day(path, lines)) if c), None)


def parse_writers(text):
    """Give the pids that can write the file, from the output of `lsof -F pa`.

    lsof writes one "p<pid>" line for each process, then "f<fd>" and
    "a<mode>" lines for each open file. A reader (mode r) is not a writer.
    """
    out, pid = [], None
    for line in text.splitlines():
        if line.startswith("p"):
            pid = line[1:]
        elif line.startswith("a") and line[1:] in WRITE_MODES and pid and pid not in out:
            out.append(pid)
    return out


def log_writers(path):
    """Give the pids of the processes that have the run log open for write.

    The launch of the skill writes the log through `tee` (or a shell redirect),
    and that process stays until the run ends. So a writer is the sure sign
    that the run of this log is live. A missing lsof gives [].
    """
    try:
        text = subprocess.run(["lsof", "-F", "pa", "--", path], capture_output=True, text=True,
                              timeout=10).stdout
    except (subprocess.SubprocessError, OSError):
        return []
    return parse_writers(text)


def run_is_live(path, open_limit, writers=None):
    """Tell whether the run of a log can still run.

    - path: the run log.
    - open_limit: the largest limit in seconds of an instance with no end line, or 0.
    - writers: the pids that write the log. Default: ask lsof.

    The run is live when a process writes the log, or when the log changed in
    the limit of its open instance plus LIVE_MARGIN_S. The harness ends each
    instance with a line at its limit, so an older log is of a stopped run.
    """
    if writers is None:
        writers = log_writers(path)
    return bool(writers) or time.time() - os.path.getmtime(path) <= open_limit + LIVE_MARGIN_S


def scan_log(path, timeout, R):
    """Read the run log: the instances, their ends, the liveness of the run, warnings and errors.

    - path: the run log.
    - timeout: the limit of an instance whose start line has no limit_seconds.
    - R: the result to fill.
    """
    print(f"== run log {path or '(none)'}")
    if not path or not os.path.exists(path):
        note("missing run log")
        return
    lines = read_lines(path)
    clock = log_clock(lines, log_last_day(path, lines))
    now = dt.datetime.now()
    first = next((c for c in clock if c), None)
    last = next((c for c in reversed(clock) if c), None)
    agent_times = []
    for l in lines:
        m = AGENT_LOG.match(l)
        if m:
            agent_times.append(dt.datetime.fromisoformat(m.group(1)))
    t0 = min([t for t in [first] + agent_times[:1] if t] or [None]) if (first or agent_times) else None
    span_h = max(((now - t0).total_seconds() / 3600) if t0 else 0, 1 / 60)
    if agent_times:
        last = max([t for t in (last, max(agent_times)) if t])
    print(f"  lines={len(lines)} first={first:%H:%M:%S} last={last:%H:%M:%S}" if first and last else f"  lines={len(lines)}")
    R["log_mtime_age"] = time.time() - os.path.getmtime(path)
    R["log_path"] = path
    if first:
        R["start_epoch"] = first.timestamp()

    # Instances: start, end, and the shape of the end.
    total = None
    started = collections.OrderedDict()
    ended = {}
    for l, c in zip(lines, clock):
        f = dict(FIELD_RE.findall(l))
        if "the instances of this run" in l:
            total = f.get("to_do") or f.get("instances")
            R["log_preds"] = f.get("predictions")
        inst = f.get("instance")
        if not inst:
            continue
        if "running the agent..." in l:
            started[inst] = (c, f.get("number"), f.get("of"), int(f.get("limit_seconds", timeout) or timeout))
            total = total or f.get("of")
        for key, tag in (("TOO SLOW", "timeout"), ("EMPTY patch", "empty"), (" done ", "done"),
                         ("ERROR", "error"), ("NO ENVIRONMENT", "no-env"), ("not supported here", "unsupported"),
                         ("done already", "skipped")):
            if key in l and "running the agent" not in l:
                ended[inst] = (c, tag, f.get("seconds"), l[:220])
                break
    R["started"], R["ended"], R["total"] = started, ended, total
    open_limit = max((v[3] for k, v in started.items() if k not in ended), default=0)
    R["live"] = run_is_live(path, open_limit)
    if not R["live"] and any(k not in ended for k in started):
        print(f"  the run is not live: no process writes the log, and the log did not change "
              f"in {open_limit + LIVE_MARGIN_S}s (the limit of the open instance + {LIVE_MARGIN_S}s)")
    complete = any(" complete" in l and "instances" not in l for l in lines[-40:]) or any("[bold]complete" in l for l in lines)
    R["complete"] = complete or any(re.search(r"^\d\d:\d\d:\d\d complete\b", l) for l in lines)

    # The watcher warning: count it alone. It is noisy.
    w = [(l, c) for l, c in zip(lines, clock) if WATCHER in l]
    wfiles = set()
    per_min = collections.Counter()
    per_sec = collections.Counter()
    etypes = collections.Counter()
    for l, _ in w:
        f = dict(FIELD_RE.findall(l))
        if "file.path" in f:
            wfiles.add(f["file.path"])
        etypes[f.get("error.type", "?")] += 1
        m = AGENT_LOG.match(l)
        stamp = m.group(1) if m else l[:19]
        per_min[stamp[11:16]] += 1
        per_sec[stamp[11:19]] += 1
    R["watcher_files"] = wfiles
    print(f"  watcher warnings '{WATCHER}': {len(w)}")
    if w:
        peak = per_sec.most_common(1)[0]
        print(f"   unique files {len(wfiles)}; error types {dict(etypes)}")
        print(f"   per minute (top 6) {dict(per_min.most_common(6))}; peak {peak[1]}/s at {peak[0]}")
        print("   the log keeps only the error type; the detail of CodeContextError is lost")
        R["problems"].append((55, f"watcher burst: {len(w)} '{WATCHER}' warnings, {len(wfiles)} files, peak {peak[1]}/s",
                              "if the agent edits one of these files, code_context can give stale results for it; see the overlap check below"))

    # Other warnings and errors, by kind.
    kinds = collections.Counter()
    for l in lines:
        if WATCHER in l:
            continue
        m = AGENT_LOG.match(l)
        if m and m.group(2) in ("warning", "error", "critical", "notice"):
            msg = FIELD_RE.sub("", m.group(4))
            kinds[f"{m.group(2)} {m.group(3)}: {re.sub(r'[0-9]+', 'N', msg).strip()[:120]}"] += 1
        elif re.search(r"\b(warning|error|traceback|exception|killed|refused)\b|TOO SLOW|EMPTY patch|NO ENVIRONMENT", l, re.I):
            kinds[re.sub(r"\d+", "N", FIELD_RE.sub("", l))[:140].strip()] += 1
    print(f"  other warning/error kinds (count, rate per hour over {span_h:.2f} h):")
    for k, n in kinds.most_common(25):
        print(f"   {n:5} {n / span_h:7.1f}/h  {k}")
    if not kinds:
        print("   (none)")
    for k, n in kinds.items():
        if re.search(r"Traceback|\bERROR\b|critical|error ", k):
            R["problems"].append((70, f"log errors: {n} x", k))

    # ACP: version notice and JSON-RPC errors in the log.
    acp = [l for l in lines if "acp.protocol_version" in l or "protocol version" in l.lower()]
    rpc = [l for l in lines if re.search(r"json-?rpc|\"error\"\s*:|refus", l, re.I) and WATCHER not in l]
    print(f"  ACP version lines: {len(acp)}; JSON-RPC error lines: {len(rpc)}")
    for l in acp[:3] + rpc[:3]:
        print(f"   {l[:220]}")
    for l in acp:
        f = dict(FIELD_RE.findall(l))
        req, ans = f.get("acp.protocol_version.requested"), f.get("acp.protocol_version.answered")
        if req and ans and req != ans:
            R["problems"].append((80, f"ACP version fallback: client asked v{req}, agent answered v{ans}", l[:200]))
    if rpc:
        R["problems"].append((75, f"{len(rpc)} JSON-RPC error lines in the run log", rpc[0][:200]))


# ---------------------------------------------------------------- preds and record

def patch_files(patch):
    return set(re.findall(r"^diff --git a/(\S+) ", patch or "", re.M))


def scan_preds(preds, runs, R):
    """Read the predictions and the record of the run: empty patches, timeouts, stop reasons.

    - preds: the predictions file.
    - runs: the record file.
    - R: the result to fill.
    """
    print(f"== predictions {preds or '(none)'}")
    rows = read_jsonl(preds) if preds and os.path.exists(preds) else []
    if preds and not os.path.exists(preds):
        note(f"missing {preds}")
    empty = [r.get("instance_id") for r in rows if not (r.get("model_patch") or "").strip()]
    edited = set()
    for r in rows:
        edited |= patch_files(r.get("model_patch"))
    print(f"  rows={len(rows)} empty patches={len(empty)} {empty[:10]}")
    R["preds_rows"], R["empty"] = len(rows), empty
    R["pred_ids"] = {r.get("instance_id") for r in rows}
    if empty:
        R["problems"].append((65, f"{len(empty)} empty patch(es)", ", ".join(empty[:8])))
    both = edited & R.get("watcher_files", set())
    if R.get("watcher_files"):
        print(f"  patched files that also got the watcher warning: {len(both)} {sorted(both)[:8]}")
        if both:
            R["problems"].append((85, f"{len(both)} patched file(s) got the watcher warning; code_context can be stale for them",
                                  ", ".join(sorted(both)[:6])))
    print(f"== record {runs or '(none)'}")
    rec = read_jsonl(runs) if runs and os.path.exists(runs) else []
    if runs and not os.path.exists(runs):
        note(f"missing {runs}")
    R["record"] = rec
    if not rec:
        return
    stops = collections.Counter(r.get("stop_reason") for r in rec)
    tout = [r.get("instance_id") for r in rec if r.get("timed_out")]
    env = collections.Counter(r.get("env_status") for r in rec)
    print(f"  rows={len(rec)} stop_reason={dict(stops)} env_status={dict(env)}")
    print(f"  timed out: {len(tout)} {tout[:10]}")
    for r in rec:
        print(f"   {r.get('instance_id'):34} seconds={r.get('seconds')} agent={r.get('agent_seconds')} "
              f"stop={r.get('stop_reason')} patch_bytes={r.get('patch_bytes')} timed_out={r.get('timed_out')}")
    if tout:
        R["problems"].append((68, f"{len(tout)} instance(s) hit the --timeout limit", ", ".join(tout[:8])))
    odd = [r.get("instance_id") for r in rec if str(r.get("stop_reason") or "").startswith("_")]
    if odd:
        R["problems"].append((50, f"{len(odd)} instance(s) stopped by a recovery stop reason (_truncated, _repeated, ...)",
                              ", ".join(odd[:8])))


# ---------------------------------------------------------------- transcripts

def detail_of(entry):
    det = []
    for s in (entry or {}).get("segments", []) or []:
        c = s.get("contentJSON") or s.get("content") or s.get("text") or ""
        try:
            cj = json.loads(c)
            det.append(cj.get("detail", c) if isinstance(cj, dict) else c)
        except (TypeError, ValueError):
            det.append(c)
    return "\n".join(str(d) for d in det)


def content_of(row):
    """Give the text that the model got for a tool call: the segment content, else the line text."""
    segs = ((row.get("entry") or {}).get("segments")) or []
    parts = [s.get("content") or s.get("text") or "" for s in segs if isinstance(s, dict)]
    return "\n".join(p for p in parts if p) or row.get("text", "") or ""


def structured_error(j, depth=0):
    """Give the error class of a JSON result from its keys only, or None.

    Look at the keys "error", "isError", "status", "statusCode" and
    "correction". Do not look at the text values: a file or a grep result
    can contain the words "Error" or "failed" as data.
    """
    if depth > 4:
        return None
    if isinstance(j, dict):
        if j.get("error") not in (None, "", False, {}, []):
            return "error field"
        if j.get("isError") is True:
            return "error field"
        for key in ("status", "statusCode"):
            st = j.get(key)
            if isinstance(st, int) and not isinstance(st, bool) and st >= 400:
                return f"{key} {st}"
            if isinstance(st, str) and st.strip().lower() in FAIL_STATUS:
                return f"{key} {st}"
        if j.get("correction") and not j.get("results"):
            return "correction, no results"
        kids = list(j.values())
    elif isinstance(j, list):
        kids = j[:50]
    else:
        return None
    for v in kids:
        if isinstance(v, (dict, list)):
            e = structured_error(v, depth + 1)
            if e:
                return e
    return None


def graphql_error(text):
    """Give the error class of a graphql result, or None.

    A GraphQL answer tells of a failure with a non-empty top-level "errors"
    list. The class is "graphql: <extensions.code>" of the first error, or
    "graphql: errors" when it has no code.
    """
    j = json_value(text or "")
    if not isinstance(j, dict):
        return None
    errors = j.get("errors")
    if not isinstance(errors, list) or not errors:
        return None
    first = errors[0] if isinstance(errors[0], dict) else {}
    code = (first.get("extensions") or {}).get("code") if isinstance(first.get("extensions"), dict) else None
    return f"graphql: {code or 'errors'}"


def runcode_error(detail):
    """Give the error class of a runCode result, or None.

    A runCode result is an error only in these conditions:
      - the snippet failed ("The snippet failed: ..."),
      - a tools.* verb is not a function,
      - a tool argument is not valid,
      - a JSON key tells of a failure (see structured_error).
    The words TypeError, Error or failed in the text of a file or in grep
    output do not make an error.
    """
    t = (detail or "").lstrip()
    if t.startswith(SNIPPET_FAIL):
        if NOT_FN_RE.search(t):
            return "is not a function"
        if ARG_FAIL_RE.search(t):
            return "argument validation"
        return "snippet failed"
    if not t.startswith(("{", "[", '"')):
        if NOT_FN_RE.search(t[:300]):
            return "is not a function"
        if ARG_FAIL_RE.search(t[:300]):
            return "argument validation"
        return None
    # The result can be a JSON string that holds JSON again; read the keys of that only.
    return structured_error(json_value(t))


def error_verbs(detail, verbs):
    """Give the verbs that a runCode error counts for.

    The verb that the error names (in "is not a function", or the tool name
    in an argument error), else each verb of the snippet. An error with no
    verb in the snippet counts for "runCode(no tools verb)".
    """
    m = NOT_FN_RE.search(detail or "")
    if m:
        return [m.group(1)[len("tools."):]]
    a = re.search(r'Tool "([A-Za-z_]+)" argument', detail or "")
    if a:
        hit = sorted({v for v in verbs if v.split(".", 1)[1] == a.group(1)})
        if hit:
            return hit[:1]
    return sorted(set(verbs)) or ["runCode(no tools verb)"]


def execute_result(status, detail):
    """Sort one execute (shell) result. Give (sort, reason).

    sort is "ok", "nonzero" or "failure". A nonzero exitCode is normal work
    (a failed test, a script that stops), not a tool failure. A failure is a
    command that the tool could not run to its end: a timeout, a command that
    could not start, or an error key.
    """
    try:
        j = json.loads(detail)
    except (TypeError, ValueError):
        j = None
    if isinstance(j, dict):
        st = str(j.get("status", "")).strip().lower()
        if j.get("timedOut") is True or st in FAIL_STATUS or j.get("error") not in (None, "", False, {}, []):
            return "failure", f"status {st or '?'}" if st in FAIL_STATUS else "error key or timeout"
        ec = j.get("exitCode")
        if isinstance(ec, int) and not isinstance(ec, bool):
            return ("ok", "") if ec == 0 else ("nonzero", f"exitCode {ec}")
    if status == "failed":
        return "failure", "status failed"
    if re.search(r"timed out|could not start|cannot start|failed to (start|launch|spawn)", (detail or "")[:300], re.I):
        return "failure", "could not run"
    return "ok", ""


def find_live_transcripts():
    """Find the transcripts dir of the clone that the live agent uses."""
    out = []
    # The bracket keeps the pattern from finding the shell that holds it.
    for pid in sh("pgrep -f '[a]cp-agent acp'").split():
        cwd = ""
        for l in sh(f"lsof -a -p {pid} -d cwd -Fn").splitlines():
            if l.startswith("n"):
                cwd = l[1:]
        for d in (os.path.join(cwd, "repo", ".acp-agent", "transcripts"), os.path.join(cwd, ".acp-agent", "transcripts")):
            if cwd and os.path.isdir(d):
                out.append(d)
    return out


def instance_of(path):
    """The instance id of a kept transcript, or "clone" for a transcript in a clone."""
    m = re.search(r"\.transcripts/([^/]+)/", path)
    return m.group(1) if m else "clone"


def add_sample(T, key, text):
    if len(T["samples"][key]) < 2:
        T["samples"][key].append(text)


def json_value(text):
    """Give the JSON value of text, or None when text is not JSON.

    A result can be a JSON string that holds JSON again. Then give the value
    of that inner JSON, or the string when the inner text is not JSON.
    """
    try:
        j = json.loads(text)
    except (TypeError, ValueError):
        return None
    if isinstance(j, str):
        try:
            return json.loads(j)
        except ValueError:
            return j
    return j


def is_pending(result):
    """Tell whether a result is the notice that a command runs in the background.

    The execute tool gives this notice for each command. It is not the result
    of the command, so it is not a repeated result.
    """
    j = json_value(result)
    return isinstance(j, dict) and j.get("pending") is True


def add_result(groups, call, result, session=None):
    """Count one result of a model call in the groups of equal results of its instance.

    - groups: the groups of the instance. Key: the session, the tool, and the
      result with no ULID and no time field. Value: {"n": the count, "call":
      the first call}.
    - call: (the tool, the text of the arguments) of the call. The group keeps
      the call on one line, so the report gives each instance on one line.
    - result: the result that the model got.
    - session: the session of the call (the dir of its transcript). A
      session does not see the results of an other session of the instance
      (the root and each child agent), so a repeat counts in one session only.
    """
    if is_pending(result):
        return
    key = (session, call[0], ELAPSED_RE.sub(r"\1<n>", ULID_RE.sub("<id>", result or "")))
    group = groups.setdefault(key, {"n": 0, "call": re.sub(r"\s+", " ", " ".join(call)).strip()})
    group["n"] += 1


def repeats(groups):
    """Give (the count of results that repeat an earlier result, the largest group) of one instance.

    The count is the sum over the sessions of the instance of the repeats in each session.
    """
    largest = max(groups.values(), key=lambda g: g["n"], default=None)
    return sum(g["n"] - 1 for g in groups.values()), largest


def string_values(value, depth=0):
    """Give each string in a JSON value, in the order of the value. Do not go deeper than JSON_DEPTH."""
    if isinstance(value, str):
        return [value]
    if depth >= JSON_DEPTH:
        return []
    kids = value.values() if isinstance(value, dict) else value if isinstance(value, list) else []
    return [s for kid in kids for s in string_values(kid, depth + 1)]


def output_text(result):
    """Give the output lines of a shell result or a snippet result as text, with no line numbers.

    A getLines result has a "lines" list, and an execute result an "output"
    list, each line with its line number. A snippet result has the shape that
    the snippet returns: for example `{ exit: r.exitCode, out: r.output }`,
    `r.output`, or `r.output.join("\\n")`. Read each line of each string in the
    JSON value. Give a result that is not JSON as it is.
    """
    j = json_value(result)
    if j is None:
        return result or ""
    return "\n".join(LINE_NO_RE.sub("", line) for s in string_values(j) for line in s.splitlines())


def run_summaries(result):
    """Give the summary of each test run in a shell result, in the order of the output (see run_summary)."""
    text = output_text(result)
    found = []
    for ran in RAN_RE.finditer(text):
        verdict = VERDICT_RE.search(text, ran.end())
        found.append((ran.start(), f"{ran.group(0)} {verdict.group(0)}" if verdict else ran.group(0)))
    found += [(m.start(), m.group(1)) for m in PYTEST_RE.finditer(text)]
    return [summary for _, summary in sorted(found)]


def run_results(result, count):
    """Give the result of each of the count test runs of one shell command, in their order, None when unknown.

    The summaries of the output go to the runs in their order. With fewer
    summaries than runs, they go to the last runs: a `tail` keeps the summary
    of a run, and a run that stops early (a `&&` after a command that
    failed) writes none. One run with no summary and a traceback with a
    frame of a test runner crashed: CRASHED.
    """
    summaries = run_summaries(result)
    text = output_text(result)
    if not summaries and count == 1 and CRASH_RE.search(text) and RUNNER_FRAME_RE.search(text):
        summaries = [CRASHED]
    summaries = summaries[-count:]
    return [None] * (count - len(summaries)) + summaries


def run_summary(result):
    """Give the summary of the last test run in a shell result, or None.

    For example "Ran 1 test in 0.000s FAILED (errors=1)" (unittest) or
    "1 failed, 2 passed in 0.12s" (pytest).
    """
    found = run_summaries(result)
    return found[-1] if found else None


def track_tests(timeline, test_ids, seq, code, result, edited, when=None, kinds=()):
    """Add the edit and the test result of one runCode call to the timeline of its instance.

    - timeline: the (seq, "edit" or "test", test summary, time) items of the
      instance. The scan puts them in the order of time when it has read each
      transcript of the instance (see order_timeline).
    - test_ids: the command ids of the test runs of the instance.
    - code: the code of the call. A shell command with a test command in it
      starts a test run; the name of the test runner in another call (for
      example a files.grep of tests/runtests.py) does not. The command id of a
      test run in the code (a getLines call) reads the output of that run.
    - result: the result that the model got.
    - edited: True when the edits of the call count (the call changed a file
      and the snippet did not fail).
    - when: the time of the result row (seconds since 2001-01-01 UTC), or None.
    - kinds: the kinds of the events of the call in their order (see
      call_events). When the scan reads test runs in its shell commands,
      each run gets its own result (see run_results), and the edits and the
      repo test results go to the timeline in the order of the command. A
      temporary run (TEMP_RUN) and a run outside the clone give no result.
    """
    runs = [kind for kind in kinds if kind in RUN_KINDS]
    starts_tests = bool(SHELL_VERB_RE.search(code)) and bool(TEST_CMD_RE.search(code)) and (not runs or "run" in runs)
    if starts_tests:
        test_ids.update(TOKEN_RE.findall(result or ""))
    if runs:
        results = run_results(result, len(runs))
        for kind in kinds:
            if kind == "edit" and edited:
                timeline.append((seq, "edit", "", when))
            elif kind in RUN_KINDS:
                summary = results.pop(0)
                if kind == "run" and summary:
                    timeline.append((seq, "test", summary, when))
        return
    if edited:
        timeline.append((seq, "edit", "", when))
    if starts_tests or any(i in code for i in test_ids):
        summary = run_summary(result)
        if summary:
            timeline.append((seq, "test", summary, when))


def order_timeline(timeline):
    """Put the items of the timeline of an instance in the order of time, in place.

    The root session and each child session of an instance have their own
    transcript, and their calls interleave in time. The sort is stable, so the
    edit and the test result of one call keep their order. A timeline with an
    item that has no time keeps the order of the transcripts.
    """
    if all(item[3] is not None for item in timeline):
        timeline.sort(key=lambda item: item[3])


def before_after(timeline):
    """Give (the last edit, the last test result before it, the first test result after it), or None.

    Each item is a (seq, kind, summary, time) item of the timeline, or None when
    there is no such item. Give None when the timeline has no edit.
    """
    edits = [i for i, item in enumerate(timeline) if item[1] == "edit"]
    if not edits:
        return None
    last = edits[-1]
    before = next((t for t in reversed(timeline[:last]) if t[1] == "test"), None)
    after = next((t for t in timeline[last + 1:] if t[1] == "test"), None)
    return timeline[last], before, after


def is_pass(summary):
    """Tell whether a test summary is a pass: unittest `OK` (with or without
    skips), or a pytest summary with passed tests and no failure or error."""
    if summary.startswith("Ran "):
        return bool(re.search(r" OK\b", summary))
    return bool(re.search(r"\bpassed\b", summary)) and not re.search(r"\b(failed|errors?)\b", summary)


def same_test_result(before, after):
    """Tell whether two test items have the same summary. The run time does not count."""
    return bool(before and after) and RUN_TIME_RE.sub("", before[2]) == RUN_TIME_RE.sub("", after[2])


def js_literal(code, i):
    """Give (the text, the index after the end) of the JavaScript string literal at code[i], or None.

    A template literal keeps its ${...} parts as text.
    """
    quote = code[i:i + 1]
    if quote not in JS_QUOTES:
        return None
    out, j = [], i + 1
    while j < len(code) and code[j] != quote:
        if code[j] == "\\" and j + 1 < len(code):
            out.append(JS_ESCAPES.get(code[j + 1], code[j + 1]))
            j += 2
        else:
            out.append(code[j])
            j += 1
    return "".join(out), j + 1


def string_value(code, name, before, depth=0):
    """Give the text of the last string value that the snippet puts in the variable name before the index, or None.

    The value is a string expression (see js_expression): literals and
    variables joined with +, with the ${name} parts of a template resolved.
    """
    found = None
    for m in VAR_DEF_RE.finditer(code, 0, before):
        value = js_expression(code, m.end(), m.start(), depth + 1) if m.group(1) == name else None
        if value is not None:
            found = value
    return found


def resolve_template(code, text, before, depth):
    """Put the value of each variable of a ${name} part of a template literal in its place.

    A part that is not a variable with a string value stays as it is.
    """
    def value(m):
        found = string_value(code, m.group(1), before, depth)
        return m.group(0) if found is None else found
    return TEMPLATE_PART_RE.sub(value, text)


def js_expression(code, i, before, depth=0):
    """Give the text of the string expression at code[i], or None when it starts with no string.

    The expression is string literals and variable names joined with +, for
    example `"python3 - <<'EOF'\\n" + script + "\\nEOF"` (django__django-13933,
    bench default24b). A variable gets the last string value that the snippet
    puts in it before the index before; a variable with no such value adds
    nothing. A template literal gets the values of its ${name} parts.
    Variables resolve to JS_DEPTH levels only.
    """
    if depth > JS_DEPTH:
        return None
    parts, j = [], i
    while True:
        while j < len(code) and code[j].isspace():
            j += 1
        lit = js_literal(code, j)
        name = None if lit else re.match(r"[A-Za-z_$][\w$]*", code[j:])
        if lit:
            text = lit[0]
            parts.append(resolve_template(code, text, before, depth) if code[j] == "`" else text)
            j = lit[1]
        elif name:
            parts.append(string_value(code, name.group(0), before, depth) or "")
            j += name.end()
        else:
            break
        k = j
        while k < len(code) and code[k].isspace():
            k += 1
        if code[k:k + 1] != "+":
            break
        j = k + 1
    if not parts or not any(parts):
        return None
    return "".join(parts)


def shell_commands(code):
    """Give (the position, the command) of each call of a shell verb (tools.shell.run, ...) of a snippet.

    The command is a string expression in the call (see js_expression:
    literals and variables joined with +, `${name}` parts of a template), or
    the shorthand `{ command }` of a variable that the snippet sets before the
    call. A call with another form of command is not given.
    """
    out = []
    for call in EXECUTE_CALL_RE.finditer(code):
        end = CALL_END_RE.search(code, call.end())
        prop = COMMAND_PROP_RE.search(code, call.end(), end.start() if end else len(code))
        if not prop:
            continue
        if prop.group(1):
            command = js_expression(code, prop.end(), call.start())
        else:
            command = string_value(code, "command", call.start())
        if command is not None:
            out.append((call.start(), command))
    return out


def is_redirect_amp(command, i):
    """Tell whether the & at command[i] is part of a redirect (2>&1, &>file), not a command separator."""
    return command[i - 1:i] in (">", "<") or command[i + 1:i + 2] == ">"


def shell_segments(command):
    """Split a shell command into its simple commands at ;, &&, ||, |, & and new lines outside quotes."""
    return [segment for segment, _ in shell_segments_ops(command)]


def shell_segments_ops(command):
    """Give (each simple command, the operator before it: "&&", "||", ";", "|", "&", a new line or "") of a shell command."""
    parts, cur, quote, i, op, ops = [], [], None, 0, "", []
    while i < len(command):
        ch = command[i]
        if ch == "\\" and quote != "'":
            cur.append(command[i:i + 2])
            i += 2
            continue
        if quote:
            quote = None if ch == quote else quote
        elif ch in "'\"":
            quote = ch
        elif ch in ";\n|" or (ch == "&" and not is_redirect_amp(command, i)):
            parts.append("".join(cur))
            ops.append(op)
            cur = []
            op = command[i:i + 2] if command[i:i + 2] in ("&&", "||") else ch
            i += len(op)
            continue
        cur.append(ch)
        i += 1
    parts.append("".join(cur))
    ops.append(op)
    return [(p.strip(), o) for p, o in zip(parts, ops) if p.strip()]


def segment_words(segment):
    """Give the words of one simple command, with no group bracket around them."""
    try:
        words = shlex.split(segment)
    except ValueError:
        words = segment.split()
    if words:
        words[0] = words[0].lstrip("({")
        words[-1] = words[-1].rstrip(")}")
    return [w for w in words if w]


def is_source_path(path):
    """Tell whether a file that a redirect writes looks like code: a file with an extension that is not
    a log, text or out file, and not under a temp dir outside the clone (see is_outside).

    `cat > tests/model_forms/test_zz_debug.py <<'EOF'` (django__django-13933,
    bench default24b) creates a test module, so it is an edit.
    """
    extension = os.path.splitext(path)[1].lower()
    return bool(extension) and extension not in OUTPUT_EXTENSIONS and not is_outside(path, ())


def split_redirects(words):
    """Give (the words with no redirect, the files that the redirects write)."""
    kept, outputs, i = [], [], 0
    while i < len(words):
        m = REDIRECT_RE.match(words[i])
        if not m:
            kept.append(words[i])
            i += 1
            continue
        target = m.group(3)
        if not target:
            target = words[i + 1] if i + 1 < len(words) else ""
            i += 1
        if m.group(2) != "<" and target and not target.startswith("&") and target != DEV_NULL:
            outputs.append(target)
        i += 1
    return kept, outputs


def command_words(words):
    """Drop the variable settings and the wrapper commands before the command.

    A wrapper is a command of WRAPPERS with its options, the values of these
    options and its time limit: `timeout -s KILL 600`, `nice -n 10`, `env -u VAR`.
    """
    i, options = 0, None
    while i < len(words):
        w = words[i]
        wrapper_word = options is not None and (w.startswith("-") or DURATION_RE.match(w))
        if w in WRAPPERS:
            options = WRAPPERS[w]
        elif options is not None and w in options:
            i += 1
        elif not (ASSIGN_RE.match(w) or wrapper_word):
            break
        i += 1
    return words[i:]


def runner_from(table, name, rest):
    """Give (the test runner, its arguments) that the table gives for name, or (None, [])."""
    runner, sub = table.get(name, (None, None))
    if runner is None or (sub is not None and rest[:1] != [sub]):
        return None, []
    return runner, rest[1:] if sub else rest


def script_runner(name, rest):
    """Give (the test runner, its arguments) of a command or script name, or (None, [])."""
    if TEST_SCRIPT_RE.match(name):
        return name, rest
    return runner_from(TEST_SCRIPTS, name, rest)


def python_runner(args):
    """Give (the test runner, its arguments) of the arguments of the Python interpreter, or (None, [])."""
    i = 0
    while i < len(args) and args[i].startswith("-"):
        if args[i] == "-m" and i + 1 < len(args):
            return runner_from(TEST_MODULES, args[i + 1], args[i + 2:])
        if args[i] == "-c":
            return None, []
        i += 2 if args[i] in PYTHON_VALUE_OPTIONS else 1
    return script_runner(os.path.basename(args[i]), args[i + 1:]) if i < len(args) else (None, [])


def test_args(args):
    """Give the module or test arguments of a test run: no option, and no value of an option."""
    out, option = [], None
    for a in args:
        if a.startswith("-"):
            option = None if "=" in a else a
            continue
        if not (option and (option in VALUE_OPTIONS or NUMBER_RE.match(a))):
            out.append(os.path.normpath(a) if "/" in a else a)
        option = None
    return out


def test_run_key(words):
    """Give the normalized test run of one simple command: the runner and its sorted test arguments, or None."""
    if not words:
        return None
    first = os.path.basename(words[0])
    runner, args = python_runner(words[1:]) if PYTHON_RE.match(first) else script_runner(first, words[1:])
    if runner is None or HELP_OPTIONS.intersection(args):
        return None
    return " ".join([runner] + sorted(set(test_args(args))))


def git_parts(words):
    """Give (the dirs of the -C / --git-dir / --work-tree options, the sub-command and its arguments) of a git command."""
    dirs, rest = [], words[1:]
    while rest and rest[0].startswith("-"):
        name, eq, value = rest[0].partition("=")
        if name in GIT_DIR_OPTIONS:
            if eq:
                dirs.append(value)
            elif len(rest) > 1:
                dirs.append(rest[1])
        rest = rest[2:] if rest[0] in GIT_VALUE_OPTIONS else rest[1:]
    return dirs, rest


def changes_tree(words):
    """Tell whether a simple command is a git command that changes the files of the work tree."""
    if not words or os.path.basename(words[0]) != "git":
        return False
    rest = git_parts(words)[1]
    return bool(rest) and rest[0] in GIT_TREE_VERBS and not GIT_READ_ARGS.intersection(rest[1:])


def undo_marker(words):
    """Give the mark of a git command that a later command of the same shell command can undo, or None.

    - ("checkout", rev, paths): `git checkout <rev> -- <paths>`. A checkout
      of HEAD of the same paths undoes a checkout of another revision.
    - ("stash",): `git stash` or `git stash push`. `git stash pop` or
      `git stash apply` (("pop",)) undoes it.
    """
    if not words or os.path.basename(words[0]) != "git":
        return None
    rest = git_parts(words)[1]
    if rest[:1] == ["checkout"] and "--" in rest:
        cut = rest.index("--")
        revs = [w for w in rest[1:cut] if not w.startswith("-")]
        if len(revs) == 1:
            return ("checkout", revs[0], tuple(sorted(rest[cut + 1:])))
    if rest[:1] == ["stash"]:
        sub = rest[1:2]
        if sub in ([], ["push"], ["save"]):
            return ("stash",)
        if sub in (["pop"], ["apply"]):
            return ("pop",)
    return None


def undoes(first, later):
    """Tell whether the git command marked later undoes the git command marked first (see undo_marker)."""
    if first == ("stash",):
        return later == ("pop",)
    return (first is not None and later is not None and first[0] == later[0] == "checkout"
            and first[1] not in HEAD_REVS and later[1] in HEAD_REVS and first[2] == later[2])


def drop_undone(events):
    """Give the events of one shell command with each temporary change and its undo taken out.

    - events: (kind, key, mark) items; mark is the undo_marker of an edit, or
      whether a run is gated (see command_events).

    The change and its undo are no edit, and each repo test run between them
    becomes TEMP_RUN: it tested a state that the command undoes.
    """
    events = list(events)
    i = 0
    while i < len(events):
        kind, _, mark = events[i]
        end = next((j for j in range(i + 1, len(events))
                    if events[j][0] == kind == "edit" and undoes(mark, events[j][2])), None)
        if end is None:
            i += 1
            continue
        between = [((TEMP_RUN if k == "run" else k), key, m) for k, key, m in events[i + 1:end]]
        events[i:end + 1] = between
        i += len(between)
    return [(kind, key, mark if kind in RUN_KINDS else None) for kind, key, mark in events]


def is_outside(path, worktrees):
    """Tell whether a dir is outside the clone of the instance.

    A dir under a temp dir is outside unless it is in the clone (a path with
    a `repo` part: the harness clones into <temp dir>/repo). A git worktree
    that the command adds, and each dir in it, is outside too.
    """
    norm = os.path.normpath(path)
    if any(norm == w or norm.startswith(w + "/") for w in worktrees):
        return True
    return (path + "/").startswith(TEMP_DIRS) and CLONE_DIR not in norm.split("/")


def worktree_path(words):
    """Give the path of a `git worktree add <path>` command, or None."""
    if not words or os.path.basename(words[0]) != "git":
        return None
    rest = git_parts(words)[1]
    if rest[:2] != ["worktree", "add"]:
        return None
    args = [w for w in rest[2:] if not w.startswith("-")]
    return os.path.normpath(args[0]) if args else None


def split_heredocs(command):
    """Give (the command with no heredoc body, the bodies of its heredocs in their order).

    The lines of a heredoc are the input of its command, not commands of the
    shell. A body ends at the line that is its delimiter alone.
    """
    lines, kept, bodies, i = command.split("\n"), [], [], 0
    while i < len(lines):
        kept.append(lines[i])
        markers = HEREDOC_RE.findall(lines[i])
        i += 1
        for _, delimiter in markers:
            body = []
            while i < len(lines) and lines[i].strip() != delimiter:
                body.append(lines[i])
                i += 1
            i += 1
            bodies.append("\n".join(body))
    return "\n".join(kept), bodies


def is_option_with(word, letter):
    """Tell whether the word is a cluster of short options with the letter: -i, -pi, -i.bak, -ni."""
    return word.startswith("-") and not word.startswith("--") and letter in word[1:].split(".")[0]


def writes_files(words, body):
    """Tell whether a simple command changes a file in place, or runs code that writes a file.

    - words: the words of the command, with no redirect and no wrapper.
    - body: the text of the heredoc of the command, or None.

    `sed -i` and `perl -i` change their files. Python, perl, ruby or node
    code in a heredoc or in the value of -c / -e writes a file when it has a
    write call of WRITE_CODE_RE.
    """
    if not words:
        return False
    name = os.path.basename(words[0])
    if name in IN_PLACE_COMMANDS and any(is_option_with(w, "i") or w.startswith("--in-place") for w in words[1:]):
        return True
    if not (PYTHON_RE.match(name) or name in SCRIPT_INTERPRETERS):
        return False
    code = [body or ""] + [words[i + 1] for i in range(1, len(words) - 1) if words[i] in CODE_OPTIONS]
    return any(writes_code_file(c) for c in code)


def writes_code_file(code):
    """Tell whether script code has a write call (WRITE_CODE_RE) of a file that can be code.

    A write whose target is a string literal, or a variable that the code
    sets to a string literal, that is not a source path (is_source_path: a
    .txt / .log / .out file, or a file in a temp dir outside the clone) is
    no edit: django__django-14787 wrote its commit message to
    /tmp/commit_msg.txt. A write with a target that the scan cannot read is an edit.
    """
    for m in WRITE_CODE_RE.finditer(code):
        target = write_target(code, m)
        if target is None or is_source_path(target):
            return True
    return False


def write_target(code, m):
    """Give the path of the write call m of the script code, or None when the scan cannot read it.

    `open(<path>, ...)` and `Path(<path>).write_text(...)` / `<name>.write_text(...)`
    name the path as a string literal or as a variable set to one.
    """
    text = m.group(0)
    if text.startswith("open("):
        arg = code[m.start() + len("open("):]
    elif text.startswith(".write_"):
        before = code[:m.start()]
        path_call = re.search(r"""Path\(\s*((?:['"]).*?['"]|\w+)\s*\)$""", before)
        name = re.search(r"(\w+)$", before)
        arg = path_call.group(1) if path_call else name.group(1) if name else ""
    else:
        return None
    lit = re.match(r"""\s*(['"])(.*?)\1""", arg)
    if lit:
        return lit.group(2)
    name = re.match(r"\s*([A-Za-z_]\w*)", arg)
    if not name:
        return None
    sets = re.findall(rf"""^\s*{re.escape(name.group(1))}\s*=\s*(['"])(.*?)\1\s*$""", code[:m.start()], re.M)
    return sets[-1][1] if sets else None


def shell_events(command):
    """Give (the events, the files that the command writes) of one shell command (see command_events).

    Each event is (kind, key): ("edit", None), ("run", the normalized test run), ...
    """
    events, outputs = command_events(command)
    return [(kind, key) for kind, key, _ in events], outputs


def command_events(command):
    """Give (the events, the files that the command writes) of one shell command.

    Each event is ("edit", None) for a git command that changes the work tree
    or a command that writes a file in place (sed -i, python code that writes
    a file), or ("run", the normalized test run), in the order of the command.
    The body of a heredoc is not a command, but the body of `bash <<EOF` is.

    Work in a dir outside the clone (see is_outside) gives OUTSIDE_EDIT and
    OUTSIDE_RUN in place of "edit" and "run": after a `cd` into such a dir,
    or a git command whose -C / --git-dir / --work-tree is such a dir.

    Each event is (kind, key, gated). gated is True for a test run that `&&`
    joins to an earlier command that does work (not cd, echo, export, true):
    the run starts only when that command succeeds.
    """
    events, outputs = [], []
    command, bodies = split_heredocs(command)
    # Each event is (kind, key, mark) until drop_undone takes out the temporary changes.
    # The worktrees that the command adds, and whether the shell is in a dir outside the clone.
    worktrees, outside = [], False
    # Whether the `&&` chain of the segment has an earlier command that does work.
    chain_work = False
    for segment, op in shell_segments_ops(command):
        body = bodies.pop(0) if HEREDOC_RE.search(segment) and bodies else None
        words, written = split_redirects(segment_words(segment))
        words = command_words(words)
        gated = op == "&&" and chain_work
        chain_work = (op == "&&" and chain_work) or bool(words and words[0] not in NO_WORK_COMMANDS)
        if words and words[0] == "cd" and len(words) > 1:
            # A relative cd stays in the dir that the shell is in.
            target = words[1]
            outside = is_outside(target, worktrees) or (outside and not target.startswith("/"))
            continue
        added = worktree_path(words)
        if added:
            worktrees.append(added)
        git_dirs = git_parts(words)[0] if words and os.path.basename(words[0]) == "git" else []
        here = outside or any(is_outside(d, worktrees) for d in git_dirs)
        edit_kind, run_kind = (OUTSIDE_EDIT, OUTSIDE_RUN) if here else ("edit", "run")
        if words and os.path.basename(words[0]) == "tee":
            written += [w for w in words[1:] if not w.startswith("-")]
        # A write of a file that looks like code is an edit; a write of an
        # other file keeps output (the log of a test run).
        outputs += [w for w in written if not is_source_path(w)]
        if any(is_source_path(w) for w in written):
            events.append((edit_kind, None, None))
        if body is not None and words and os.path.basename(words[0]) in SHELLS:
            found, more = command_events(body)
            events += found
            outputs += more
            continue
        if changes_tree(words) or writes_files(words, body):
            events.append((edit_kind, None, undo_marker(words)))
        key = test_run_key(words)
        if key:
            events.append((run_kind, key, gated))
    return drop_undone(events), outputs


def normalize_test_command(command):
    """Give the normalized test runs of a shell command, in its order.

    A test run is the runner (runtests.py, pytest, manage.py test, django
    test, unittest, or a test script) and its sorted module or test
    arguments. Redirects, pipes into other commands, `cd ... &&` prefixes,
    `timeout` values, the path of the interpreter and the options do not count.
    """
    return [key for kind, key in shell_events(command)[0] if kind == "run"]


def edit_calls(code):
    """Give (the position, the paths) of each call of a verb that changes a file. The paths can be empty."""
    starts = [m.start() for m in VERB_RE.finditer(code)]
    out = []
    for m in EDIT_CALL_RE.finditer(code):
        end = next((s for s in starts if s > m.start()), len(code))
        found = EDIT_PATH_RE.findall(code, m.start(), end)
        out.append((m.start(), [next(p for p in groups if p) for groups in found]))
    return out


def call_events(code):
    """Give (the events in the order of the code, the files that the shell commands write) of one snippet.

    Each event is (position, "edit", paths) or (position, "run", (key, command, gated)).
    The paths are None for a git command, as it can change any file.
    gated: the run starts only when an earlier command of its `&&` chain succeeds.
    """
    events, outputs = [], []
    for pos, paths in edit_calls(code):
        events.append((pos, "edit", paths))
    for pos, command in shell_commands(code):
        found, written = command_events(command)
        outputs += written
        events += [(pos, kind, None if kind == "edit" else (key, command, gated)) for kind, key, gated in found]
    return sorted(events, key=lambda e: e[0]), outputs


def run_keys(code):
    """Give the keys of the object that a snippet returns whose values read the result of an execute call."""
    names = EXECUTE_VAR_RE.findall(code)
    found = list(RETURN_OBJECT_RE.finditer(code))
    if not names or not found:
        return []
    reads = re.compile(r"\b(?:%s)\b" % "|".join(map(re.escape, names)))
    keys = []
    for entry in object_entries(code, found[-1].end()):
        key, colon, value = entry.partition(":")
        if reads.search(value if colon else key):
            keys.append(key.strip().strip("\"'"))
    return keys


def object_entries(code, start):
    """Give the entries of the object literal whose body starts at code[start], split at its top-level commas."""
    parts, cur, depth, quote = [], [], 0, None
    for i in range(start, len(code)):
        ch = code[i]
        if quote:
            quote = None if ch == quote and code[i - 1] != "\\" else quote
        elif ch in JS_QUOTES:
            quote = ch
        elif ch in "([{":
            depth += 1
        elif ch in ")]}":
            if depth == 0:
                break
            depth -= 1
        elif ch == "," and depth == 0:
            parts.append("".join(cur))
            cur = []
            continue
        cur.append(ch)
    parts.append("".join(cur))
    return [p.strip() for p in parts if p.strip()]


def seen_state(code, result):
    """Tell what the model saw of the test run of a snippet: PENDING, NO_OUTPUT or COMPLETE.

    - code: the code of the snippet.
    - result: the result that the model got for the snippet.

    COMPLETE: the result has a test summary (see run_summary), or it is not
    PENDING or NO_OUTPUT. PENDING: the result is the notice that the snippet
    or its command still runs. NO_OUTPUT: the result is empty, the snippet
    failed, or each value of the returned object that reads the execute
    result is missing or empty.
    """
    text = (result or "").strip()
    if run_summary(text):
        return COMPLETE
    j = json_value(text)
    values = j.values() if isinstance(j, dict) else []
    if is_pending(text) or PENDING_INNER in text or any(isinstance(v, dict) and v.get("pending") is True for v in values):
        return PENDING
    if text in EMPTY_RESULTS or text.startswith(SNIPPET_FAIL):
        return NO_OUTPUT
    keys = run_keys(code)
    if isinstance(j, dict) and keys and all(j.get(k) in (None, "", [], {}) for k in keys):
        return NO_OUTPUT
    return COMPLETE


def repeat_result(notice, detail, pending):
    """Give the result of a runCode call that the repeat check reads as the result that the model saw.

    - notice: the text that the model got for the call.
    - detail: the result of the snippet. For a pending snippet, it is the
      final result of its operation event, or "" when there is none.
    - pending: True when the call gave the pending notice of the snippet.

    For a pending snippet, the model got the notice. When the final result
    has a test summary, give the final result: the session gives the model
    the final result when the snippet ends, so the model saw the test result.
    """
    return notice if pending and not run_summary(detail) else detail


def gives_output(result):
    """Tell whether a result holds the report of a command that ended: its exit code, or the completed status."""
    j = json_value(result)
    return isinstance(j, dict) and ("exitCode" in j or j.get("status") == "completed")


def new_repeat_state():
    """Give the empty state of the repeat check of one instance.

    - runs: the normalized test run -> the last run of it since the last edit.
    - outputs: the base names of the files that the shell commands write.
    - repeats: each test run that repeats an earlier one with no edit between.
    """
    return {"runs": {}, "outputs": set(), "repeats": []}


def is_edit(paths, outputs):
    """Tell whether an edit changes the files that a test run reads.

    An edit that changes only the files that the shell commands of the
    instance write (a log of a test run) does not. An edit with no known path
    does, and so does a git command (paths None).
    """
    return not paths or any(os.path.basename(p) not in outputs for p in paths)


def exit_code(result):
    """Give the exit code of a shell result or of a snippet result that returns it (exitCode, exit), or None."""
    j = json_value(result)
    if not isinstance(j, dict):
        return None
    code = j.get("exitCode", j.get("exit"))
    return code if isinstance(code, int) and not isinstance(code, bool) else None


def track_repeats(state, seq, code, result):
    """Add the edits and the test runs of one runCode call to the repeat state of its instance.

    - state: the repeat state of the session of the call (see new_repeat_state).
    - seq: the seq of the call row. The report names the call by it.
    - code: the code of the call.
    - result: the result that the model got for the call.
    """
    events, outputs = call_events(code)
    state["outputs"].update(os.path.basename(o) for o in outputs)
    started = not NOT_STARTED_RE.match((result or "").lstrip())
    status = seen_state(code, result)
    # A gated run with no result in a call that ended with a nonzero exit
    # code did not start: a command before it in its `&&` chain failed.
    runs = [kind for _, kind, _ in events if kind in RUN_KINDS]
    results = run_results(result, len(runs)) if runs else []
    failed = (exit_code(result) or 0) != 0
    for _, kind, data in events:
        if kind == "edit" and is_edit(data, state["outputs"]):
            state["runs"].clear()
        elif kind in RUN_KINDS:
            ran = results.pop(0) is not None or status != COMPLETE or not failed or not data[2]
            if kind == "run" and started and ran:
                add_run(state, seq, data, status, result)
    if gives_output(result):
        for run in state["runs"].values():
            if run["seq"] != seq and run["ids"].intersection(ULID_RE.findall(code)):
                run["state"] = COMPLETE


def add_run(state, seq, run, status, result):
    """Add one test run of the call seq. Record a repeat when the same run came before in another call.

    - run: (the normalized test run, the command, gated).
    - status: what the model saw of the result of the call (see seen_state).
    """
    key, command = run[:2]
    before = state["runs"].get(key)
    if before and before["seq"] != seq:
        state["repeats"].append({"first": before["seq"], "again": seq, "key": key, "state": before["state"],
                                 "commands": (before["command"], command)})
    state["runs"][key] = {"seq": seq, "command": command, "state": status, "ids": set(ULID_RE.findall(result or ""))}


def repeats_text(states):
    """Give the text of the repeated test runs of one instance, or "none".

    - states: the repeat state of each session of the instance (session -> state).
    """
    found = [r for state in (states or {}).values() for r in state["repeats"]]
    return "; ".join(f"seq {r['first']} -> {r['again']} {r['key']} (the earlier result: {r['state']})"
                     for r in found) or "none"


def skill_name(args, text):
    """Give the name of the skill of a skills call: from its arguments, else from its result."""
    name = args.get("id") or args.get("name")
    if name:
        return name
    m = re.search(r"use skill\W+([\w:-]+)", text)
    return m.group(1) if m else "?"


def answer_ended(r):
    """True when the transcript row r is the router mail that ends an answer."""
    if r.get("kind") != "mail":
        return False
    return any('"answerEnded"' in (s.get("contentJSON") or "")
               for s in (r.get("entry") or {}).get("segments") or [])


def row_label(path, n, row):
    """Give the name of a transcript row in the report: its seq, else <session>#<row>.

    The transcripts of bench default24b and later have no seq. Then the name is
    the last SESSION_TAG characters of the session dir of the transcript and
    the number of the row in the file, from 1.
    """
    seq = row.get("seq")
    if isinstance(seq, int):
        return seq
    return f"{os.path.basename(os.path.dirname(path))[-SESSION_TAG:]}#{n}"


def gap_output(rows, j):
    """Give (the characters, a text) of the model output that the rows written with rows[j] carry.

    The rows that end a gap come in one burst, within OUTPUT_BURST_S of
    rows[j]. A generationCall row gives its tokensOut (CHARS_PER_TOKEN
    characters each); else the output is the longest argumentsJSON of a
    toolCallStarted or toolCalls row, or the longest prompt row (the prompt
    that a model wrote for a child agent). Give (0, "") for no output.
    """
    end = rows[j]["ts"] + OUTPUT_BURST_S
    burst = [r for r in rows[j:] if r["ts"] <= end]
    tokens = [r["tokensOut"] for r in burst if r.get("kind") == "generationCall"
              and isinstance(r.get("tokensOut"), int) and r["tokensOut"] > 0]
    if tokens:
        return max(tokens) * CHARS_PER_TOKEN, f"{max(tokens)} tokens out"
    sizes = [len(c.get("argumentsJSON") or "") for r in burst if r.get("kind") in ("toolCallStarted", "toolCalls")
             for c in (r.get("entry") or {}).get("toolCalls") or []]
    sizes += [len(content_of(r)) for r in burst if r.get("kind") == "prompt"]
    chars = max(sizes, default=0)
    return chars, f"{chars} chars"


def scan_transcripts(dirs, gap_s, R):
    """Read each transcript: stalls, tool results and errors, 'running' notices, start times.

    - dirs: the transcript dirs.
    - gap_s: a gap of this many seconds between two lines is a stall.
    - R: the result to fill.
    """
    files = []
    for d in dirs:
        if not os.path.exists(d):
            note(f"missing {d}")
            continue
        files += sorted(glob.glob(os.path.join(d, "**", "transcript.jsonl"), recursive=True))
    print(f"== transcripts: {len(files)} file(s)")
    T = R["tools"]
    now = dt.datetime.now(dt.timezone.utc)
    rows_of = {}
    for f in files:
        rows_of[f] = read_jsonl(f)
        for n, r in enumerate(rows_of[f], start=1):
            if "ts" in r:
                r["ts"] = apple_seconds(r["ts"])
            r[ROW_LABEL] = row_label(f, n, r)
    # The row times of each transcript of an instance (the root and its child
    # sessions), to tell a session that waits from a session that stalls.
    times_of = {}
    for f, rows in rows_of.items():
        times_of.setdefault(instance_of(f), []).append((f, sorted(r["ts"] for r in rows if r.get("ts"))))
    for f in files:
        rows = rows_of[f]
        inst = instance_of(f)
        # The session of the transcript: the root session or a child agent session.
        session = os.path.dirname(f)
        print(f"-- {inst}: {f}  lines={len(rows)}")
        # Each instance gets a line in the loop report, also with no result.
        T["results"].setdefault(inst, {})
        T["timeline"].setdefault(inst, [])
        seqs = sorted({r.get("seq") for r in rows if isinstance(r.get("seq"), int)})
        missing = [s for s in range(seqs[0], seqs[-1] + 1) if s not in set(seqs)] if seqs else []
        if missing:
            # The seq numbers are shared with the tool-selection sessions of the
            # router (see the recordings). A gap is thus not always a lost line.
            print(f"   missing seq numbers: {missing[:30]}{' ...' if len(missing) > 30 else ''}")
            T["seq_missing"] += len(missing)
        rows_t = sorted((r for r in rows if r.get("ts")), key=lambda r: r["ts"])
        if rows_t and inst != "clone" and ts(rows_t[0]["ts"]):
            # The local time, as the times of the run log.
            first = ts(rows_t[0]["ts"]).astimezone().replace(tzinfo=None)
            R["transcript_start"][inst] = min(first, R["transcript_start"].get(inst, first))
        if rows_t:
            a, b = ts(rows_t[0]["ts"]), ts(rows_t[-1]["ts"])
            idle = (now - b).total_seconds()
            print(f"   span {a:%H:%M:%S}Z .. {b:%H:%M:%S}Z = {(b - a).total_seconds():.0f}s; last line {idle:.0f}s ago")
            if R.get("live_dirs") and any(f.startswith(d) for d in R["live_dirs"]):
                # check_live_idle decides, after the recordings show the child sessions.
                R.setdefault("live_idle", []).append((idle, f))
        for j, (r0, r1) in enumerate(zip(rows_t, rows_t[1:]), start=1):
            g = r1["ts"] - r0["ts"]
            if g < gap_s:
                continue
            # The end of a child agent session: the root waited for it, and
            # no generation ran in the root. That is not a stall.
            if CHILD_RESULT.match(r1.get("text") or ""):
                continue
            # The session ended its answer and waited, while an other session
            # of the instance (its child) worked. That is not a stall. A
            # session that was queued and did not start is still a stall.
            if answer_ended(r0) and any(
                    g2 != f and any(r0["ts"] < t < r1["ts"] for t in tl) for g2, tl in times_of[inst]):
                continue
            # The same stall can show two times, before two lines with near seq
            # numbers. Report it one time.
            seq = r1.get("seq") if isinstance(r1.get("seq"), int) else -1
            if any(s[1] == inst and abs(s[0] - g) < 2 and abs((s[2] if isinstance(s[2], int) else -1) - seq) <= 20
                   for s in T["stalls"]):
                continue
            # A gap that ends with a long model output is the generation of
            # that output, not a stall.
            chars, what = gap_output(rows_t, j)
            if chars / g >= LONG_OUTPUT_RATE:
                print(f"   long output before seq {r1[ROW_LABEL]}: {what} in {g:.0f}s")
                T["long_outputs"].append((g, inst, r1[ROW_LABEL], what))
                continue
            tok = r1.get("tokensOut")
            print(f"   stall {g:.0f}s before seq {r1[ROW_LABEL]} ({r1.get('kind')}"
                  f"{', ' + str(tok) + ' tokens out' if tok is not None else ''}) at {ts(r1['ts']):%H:%M:%S}Z")
            T["stalls"].append((g, inst, r1[ROW_LABEL], tok))

        # The tool calls of the model: call id -> (tool name, arguments).
        # The runCode arguments keep the code of the snippet.
        calls = {}
        # The seq of the row of each tool call: call id -> seq.
        call_seq = {}
        # The final operation events: correlation id -> detail. A runCode
        # result that is still pending gets its final detail from here.
        ops = {}
        # True when the transcript has an operation event of a shell command.
        # Then the scan counts the shell results from these events, else from
        # the runCode results that call a shell verb (default24b has none).
        shell_ops = False
        for r in rows:
            if r.get("kind") == "toolCalls":
                for c in (r.get("entry") or {}).get("toolCalls") or []:
                    try:
                        args = json.loads(c.get("argumentsJSON") or "{}")
                    except (TypeError, ValueError):
                        args = {}
                    calls[c.get("id")] = (c.get("toolName"), args if isinstance(args, dict) else {})
                    call_seq[c.get("id")] = r[ROW_LABEL]
            elif r.get("kind") == "toolOutput":
                m = STATUS_RE.match(r.get("text", "") or "")
                if m and m.group(4) != "running":
                    ops[m.group(3)] = detail_of(r.get("entry")) or r.get("text", "")
                if m and ((r.get("entry") or {}).get("toolName") or m.group(1)) in SHELL_TOOLS:
                    shell_ops = True

        # The made-up verbs that wait for a recovery: the next snippet that
        # succeeds and no longer calls the verb. The correct verb is often in
        # another group (tools.code.runShell -> tools.shell.run).
        last_err = set()
        for r in sorted(rows, key=lambda r: r.get("seq") if isinstance(r.get("seq"), int) else -1):
            kind = r.get("kind")
            T["kinds"][kind] += 1
            if kind == "generationCall":
                T["gen"] += 1
                T["tokens_out"] += r.get("tokensOut", 0) or 0
                continue
            if kind == "instructions":
                T["instructions"] += 1
                for m in VERB_RE.finditer(r.get("text", "")):
                    T["offered"][".".join(m.groups())] += 1
                continue
            if kind != "toolOutput":
                continue
            e = r.get("entry", {}) or {}
            tool = e.get("toolName") or "?"
            cid = str(e.get("entryId") or "")
            where = f"{inst} seq {r[ROW_LABEL]}"
            if cid not in calls and not cid.startswith("call_"):
                # An operation event: "[tool] op (ULID) running|completed|failed: ...".
                # The model gets the runCode result in its own toolOutput line
                # (see below), so count only the shell results here.
                m = STATUS_RE.match(r.get("text", "") or "")
                status = m.group(4) if m else "other"
                if status == "running":
                    # One operation can write many notices: count them by operation id.
                    T["running"][inst][m.group(3)] += 1
                    continue
                if tool not in SHELL_TOOLS:
                    continue
                T["per_inst"][inst] += 1
                count_shell_result(T, tool, status, detail_of(e) or r.get("text", ""), where)
                continue

            # The result of one tool call of the model. Pair it with its call by the id.
            name, args = calls.get(cid, (tool, {}))
            tool = tool if tool != "?" else (name or "?")
            text = content_of(r)
            T["tool"][tool] += 1
            T["per_inst"][inst] += 1
            if tool != "runCode":
                add_result(T["results"][inst], (tool, json.dumps(args, sort_keys=True)), text, session)
                if tool == "graphql":
                    cls = graphql_error(text)
                    if cls:
                        T["tool_err"][tool] += 1
                        add_sample(T, cls, f"{where}: {text[:200]!r}")
                if tool == "skills":
                    T["skills"][skill_name(args, text)] += 1
                continue
            try:
                c = json.loads(text)
            except ValueError:
                c = None
            detail = text
            outcome = None
            # The result that the model got. It is the detail, but for a pending
            # snippet with no final result it is the notice, which add_result
            # does not count.
            seen = None
            if isinstance(c, dict) and "completionToken" in c:
                outcome = c.get("outcome")
                detail = c.get("detail")
                if c.get("pending"):
                    detail = ops.get(c.get("completionToken"))
                    if detail is None:
                        T["pending"] += 1
                        detail = ""
                        seen = text
            if not isinstance(detail, str):
                detail = json.dumps(detail)
            code = args.get("code") or ""
            if cid not in calls:
                T["no_code"] += 1
            verbs = [".".join(v) for v in VERB_RE.findall(code)]
            for v in verbs:
                T["verb"][v] += 1
                if v.startswith("web."):
                    T["web"][v] += 1
            if not verbs:
                T["verb"]["runCode(no tools verb)" if cid in calls else "runCode(call not in transcript)"] += 1
            if not shell_ops and seen is None and SHELL_VERB_RE.search(code):
                # The shell result is in the runCode result only: count it here, one for each call.
                count_shell_result(T, SHELL_IN_RUNCODE, "completed", detail, where)
            groups = {v.split(".")[0] for v in verbs}
            if "code_context" in groups:
                T["code_context"] += 1
            up = UPSTREAM_RE.search(detail)
            if up and "web" in groups:
                T["upstream"].append(f"{where}: {up.group(0)[:70]}")
            if "files.grep" in verbs and ".acp-agent/transcripts" in detail.replace("\\/", "/"):
                T["self_grep"].append(where)
            cls = runcode_error(detail) or ("outcome failed" if outcome == "failed" else None)
            got = detail if seen is None else seen
            add_result(T["results"][inst], (tool, code), got, session)
            # A pending notice with no final result keeps the completion token
            # of the command, so the scan can find a later getLines read of it.
            # An edit: a files.* edit verb, or a shell command that changes the work tree.
            kinds = [kind for _, kind, _ in call_events(code)[0]]
            track_tests(T["timeline"][inst], T["test_ids"][inst], r[ROW_LABEL], code, got,
                        "edit" in kinds and not cls, r.get("ts"), kinds)
            track_repeats(T["repeat_state"][inst][session], call_seq.get(cid, r[ROW_LABEL]), code,
                          repeat_result(text, detail, isinstance(c, dict) and bool(c.get("pending"))))
            if cls:
                T["tool_err"][tool] += 1
                for v in error_verbs(detail, verbs):
                    T["verb_err"][v] += 1
                add_sample(T, cls, f"{where}: {detail[:200]!r}")
            if cls == "is not a function":
                nf = NOT_FN_RE.search(detail)
                full = nf.group(1)
                T["made_up"][full] += 1
                hint = re.search(r"Call (tools\.[a-z_]+\.[a-zA-Z_]+) instead", detail)
                T["made_up_hint"][full] = hint.group(1) if hint else "?"
                # The evidence of a made-up verb is its own "is not a function" result.
                T["made_up_ev"].setdefault(full, f"{where}: {detail[:200]!r}")
                last_err.add(full)
            elif not cls:
                for full in sorted(last_err - set(f"tools.{v}" for v in verbs)):
                    T["recovered"][full] += 1
                    last_err.discard(full)
    for timeline in T["timeline"].values():
        order_timeline(timeline)


def count_shell_result(T, tool, status, detail, where):
    """Count one shell result for the tool in the per-tool counts.

    - tool: the tool name of the operation event (execute, run, ...), or
      SHELL_IN_RUNCODE for a result that only a runCode result holds.
    - status: the status of the operation event (completed or failed).
    - detail: the result of the shell command.
    - where: the instance and the row of the result, for the samples.
    """
    T["tool"][tool] += 1
    sort, why = execute_result(status, detail)
    if sort == "nonzero":
        T["exec_nonzero"] += 1
        if len(T["nonzero_samples"]) < 2:
            T["nonzero_samples"].append(f"{where}: {detail[:160]!r}")
    elif sort == "failure":
        T["tool_err"][tool] += 1
        add_sample(T, f"shell: {why}", f"{where}: {detail[:200]!r}")


def report_tools(R):
    """Write the TOOLS part: the calls and errors of each tool and verb, and the counts of the transcripts."""
    T = R["tools"]
    print(f"== per tool (one result for each call of the model; {', '.join(SHELL_VERBS[:2])}, ... and "
          f"{SHELL_IN_RUNCODE}: the shell commands): calls / errors")
    for k, n in T["tool"].most_common():
        print(f"   {k:30} {n:5} / {T['tool_err'][k]}")
    print(f"   shell: nonzero exit (normal work: tests, scripts), not counted as errors: {T['exec_nonzero']}")
    for s in T["nonzero_samples"]:
        print(f"     e.g. {s}")
    run = T["running"]
    print(f"   'running' notices (not counted above): {sum(sum(c.values()) for c in run.values())} rows "
          f"from {sum(len(c) for c in run.values())} operations")
    if run:
        print("     per instance (operations/rows): "
              + ", ".join(f"{k}={len(c)}/{sum(c.values())}" for k, c in run.items()))
    if T["pending"] or T["no_code"]:
        print(f"   runCode results with no final result: {T['pending']}; with no call in the transcript: {T['no_code']}")
    print("== per tools.<group>.<verb> (from the code of each runCode call): calls / errors")
    print("   (an error counts for the verb that it names, else for each verb of the snippet)")
    made = {k[len("tools."):] for k in T["made_up"]}
    for k in sorted(set(T["verb"]) | set(T["verb_err"]), key=lambda k: (-T["verb"][k], k)):
        print(f"   {k + (' (made-up)' if k in made else ''):34} {T['verb'][k]:5} / {T['verb_err'][k]}")
    print("== results per instance: " + ", ".join(f"{k}={n}" for k, n in T["per_inst"].items()))
    print(f"== web: search={T['web']['web.search']} fetch={T['web']['web.fetch']} "
          f"errors={sum(n for k, n in T['verb_err'].items() if k.startswith('web.'))} "
          f"(router chose web.* {sum(n for k, n in R['rec']['chosen'].items() if k.startswith('web.'))} times)")
    print(f"== skills tool: {sum(T['skills'].values())} result(s) {dict(T['skills'])}")
    print(f"== runCode results that use code_context: {T['code_context']}")
    print(f"== 'instructions' lines: transcripts={T['instructions']} recordings={R['rec']['kinds'].get('instructions', 0)}")
    print(f"== generations: {T['gen']}, tokens out {T['tokens_out']}")
    print("== long model outputs (a gap that is the generation of a long output, not a stall): "
          + ("; ".join(f"{inst} before seq {seq}: long output: {what} in {g:.0f}s"
                       for g, inst, seq, what in T["long_outputs"]) or "none"))
    print("== made-up verbs ('is not a function'): " + (", ".join(
        f"{k} x{n} (hint {T['made_up_hint'][k]}; recovered {T['recovered'][k]})" for k, n in T["made_up"].items()) or "none"))
    print(f"== files.grep results with .acp-agent/transcripts lines (self-matches): {len(T['self_grep'])} {T['self_grep'][:6]}")
    print(f"== results that look like the upstream fix (web): {len(T['upstream'])} {T['upstream'][:5]}")
    print("== error samples")
    for k, v in T["samples"].items():
        for s in v:
            print(f"   [{k}] {s}")


def before_after_text(timeline):
    """Give the text of the test results before and after the last edit of one instance."""
    found = before_after(timeline)
    if not found:
        return "no edit"
    edit, before, after = found
    text = (f"before the last edit: {before[2] if before else 'no test run'}; "
            f"after it: {after[2] if after else 'no test run'}")
    return text + ("  SAME" if same_test_result(before, after) else "") + f"  (last edit at seq {edit[0]})"


def report_loops(R):
    """Write the loops of each instance: the repeated tool results, and the test result before and after the last edit."""
    T = R["tools"]
    print(f"== repeated tool results (the same result as an earlier call of the same session; "
          f"the sum over the sessions of the instance; more than {REPEAT_LIMIT} is a loop)")
    for inst, groups in T["results"].items():
        n, largest = repeats(groups)
        group = f"; largest group {largest['n']} x {largest['call'][:160]}" if n else ""
        print(f"   {inst}: {n} repeated results{group}{'  LOOP' if n > REPEAT_LIMIT else ''}")
    print("== the test result before and after the last edit (from the test runs that the model saw)")
    for inst, timeline in T["timeline"].items():
        print(f"   {inst}: {before_after_text(timeline)}")
    print("== repeated test runs (the same test run again in the same session with no edit between, "
          "by the seq of the calls; "
          "the earlier result as the model saw it: pending, no output or complete)")
    for inst in T["timeline"]:
        print(f"   {inst}: {repeats_text(T['repeat_state'].get(inst))}")


def loop_problems(R):
    """Add a problem for each loop of repeated results, and for each last edit that did not change the test result."""
    T = R["tools"]
    for inst, groups in T["results"].items():
        n, largest = repeats(groups)
        if n > REPEAT_LIMIT:
            R["problems"].append((57, f"{inst}: {n} tool results repeat an earlier result (more than {REPEAT_LIMIT})",
                                  f"largest group: {largest['n']} x {largest['call'][:160]}"))
    for inst, timeline in T["timeline"].items():
        found = before_after(timeline)
        # OK -> OK is a test move or a refactor; only a result after the
        # edit that is not a pass is a problem.
        if found and same_test_result(found[1], found[2]) and not is_pass(found[2][2]):
            edit, before, after = found
            R["problems"].append((56, f"{inst}: the test result is the same before and after the last edit",
                                  f"seq {before[0]}: {before[2]}; last edit at seq {edit[0]}; seq {after[0]}: {after[2]}"))
    for inst, states in T["repeat_state"].items():
        for rep in (r for state in states.values() for r in state["repeats"]):
            if rep["state"] != COMPLETE:
                first, again = rep["commands"]
                R["problems"].append((59, f"{inst}: the test run of seq {rep['again']} repeats the test run of seq "
                                          f"{rep['first']}, and the result of seq {rep['first']} "
                                          f"{UNSEEN_TEXT[rep['state']]} when the model saw it",
                                      f"seq {rep['first']}: {first[:120]!r}; seq {rep['again']}: {again[:120]!r}; "
                                      f"no edit between"))


# ---------------------------------------------------------------- recordings

def find_recordings(since):
    base = os.environ.get("TMPDIR", "/tmp")
    # A dir's own mtime does not change when a nested transcript gets a line,
    # and other processes make empty dirs. So judge each dir by its newest
    # transcript, and leave out a dir with no transcript.
    newest = {}
    for d in glob.glob(os.path.join(base, "acp-agent-recordings-*")):
        fs = glob.glob(os.path.join(d, "**", "transcript.jsonl"), recursive=True)
        if fs:
            newest[d] = max(os.path.getmtime(p) for p in fs)
    dirs = [d for d, t in newest.items() if t >= since]
    return sorted(dirs, key=newest.get)[-3:]


def check_live_idle(R, gap_s):
    """Report a live clone whose session transcripts have no new line, when no child session works.

    The clone keeps one transcript for the root session and one for each
    child agent session. A child that ended stays quiet while the root and
    the other children work (default24b, django__django-14017), so the check
    takes the newest line of all session transcripts of each live transcripts
    dir. A child agent session can also write its transcript in the
    recordings dir; while it works, that is not a stall either.
    """
    rec_idle = time.time() - R["rec_newest"] if R.get("rec_newest") else None
    # The live transcripts dir of each transcript -> [(idle, transcript)].
    by_dir = {}
    for idle, f in R.get("live_idle", []):
        d = next((d for d in R.get("live_dirs") or [] if f.startswith(d)), os.path.dirname(os.path.dirname(f)))
        by_dir.setdefault(d, []).append((idle, f))
    for found in by_dir.values():
        idle, f = min(found)
        quiet_s = idle if rec_idle is None else min(idle, rec_idle)
        if quiet_s <= max(gap_s, 300):
            continue
        if rec_idle is not None:
            child = f"newest child session line {rec_idle:.0f}s ago"
        elif len(found) > 1:
            child = f"newest of {len(found)} session transcripts"
        else:
            child = "no child session"
        R["problems"].append((72, f"live transcript has no new line for {idle:.0f}s ({child})", f))


def scan_recordings(dirs, R):
    print("== recordings (tool-selection model sessions only; no ACP traffic is kept here)")
    rec = R["rec"]
    if not dirs:
        note("no recordings dir")
    for d in dirs:
        if not os.path.exists(d):
            note(f"missing {d}")
            continue
        fs = glob.glob(os.path.join(d, "**", "transcript.jsonl"), recursive=True)
        if fs:
            R["rec_newest"] = max([R.get("rec_newest", 0)] + [os.path.getmtime(p) for p in fs])
        errs = 0
        pv = set()
        for p in fs:
            for r in read_jsonl(p):
                rec["kinds"][r.get("kind")] += 1
                raw = json.dumps(r)
                errs += len(re.findall(r'"error"\s*:', raw))
                pv |= set(re.findall(r'protocolVersion\\?"\s*:\s*(\d+)', raw))
                if r.get("kind") == "prompt":
                    m = re.search(r"Choose only from these ids: ([^\n]*)", r.get("text", ""))
                    if m:
                        for i in re.findall(r"[a-z_]+\.[a-zA-Z_]+", m.group(1)):
                            rec["offered"][i] += 1
                if r.get("kind") == "response":
                    for i in re.findall(r'\\"ids\\":\s*\[([^\]]*)\]|"ids":\s*\[([^\]]*)\]', raw):
                        for x in re.findall(r"[a-z_]+\.[a-zA-Z_]+", "".join(i)):
                            rec["chosen"][x] += 1
        print(f"  {d}: sessions={len(fs)} error-keys={errs} protocolVersion={sorted(pv) or 'none'}")
    print(f"  kinds {dict(rec['kinds'])}")
    print(f"  verbs the router chose: {dict(rec['chosen'].most_common(20))}")
    web_offered = any(k.startswith("web.") for k in rec["offered"])
    print(f"  web.* in the offered ids: {web_offered}")
    R["web_offered"] = web_offered if rec["offered"] else None


# ---------------------------------------------------------------- score

def scan_score(preds, R):
    """Read the newest score report: <preds>.score.<run id>.json."""
    print("== score")
    if not preds:
        note("no predictions file, so no score report")
        return
    reps = sorted(glob.glob(preds + ".score.*.json"), key=os.path.getmtime)
    if not reps:
        note(f"no {preds}.score.*.json yet; score after the run ends")
        return
    try:
        with open(reps[-1]) as f:
            d = json.load(f)
    except (OSError, ValueError) as e:
        note(f"cannot read {reps[-1]}: {e}")
        return
    ev, rs = d.get("evaluated"), d.get("resolved")
    print(f"  {reps[-1]}")
    print(f"  submitted={d.get('submitted')} evaluated={ev} resolved={rs} unresolved={d.get('unresolved')} "
          f"errored={d.get('errored') if not isinstance(d.get('errored'), list) else len(d['errored'])}"
          + (f"  score={rs}/{ev}={rs / ev:.1%}" if isinstance(ev, int) and ev and isinstance(rs, int) else ""))
    for k in ("resolved_ids", "unresolved_ids", "errored_ids"):
        if d.get(k):
            print(f"   {k}: {d[k][:20]}")


# ---------------------------------------------------------------- report

def same_preds(R, preds):
    """Tell whether preds is the predictions file that the run log names. True when unknown.

    The log names the path as the harness got it, relative to the repo root:
    the dir that holds the bench dir of the log.
    """
    named, log = R.get("log_preds"), R.get("log_path")
    if not (named and preds and log):
        return True
    root = os.path.dirname(os.path.dirname(os.path.abspath(log)))
    return os.path.realpath(os.path.join(root, named)) == os.path.realpath(preds)


def run_mismatches(R, preds):
    """Give the reasons why the run log and the other inputs are of different runs.

    - R: the result after the steps that read the log, the preds and the transcripts.
    - preds: the predictions file of the scan.
    """
    out = []
    if not same_preds(R, preds):
        out.append(f"the log names the predictions {R['log_preds']}, not {preds}")
    for inst, (start, *_) in R.get("started", {}).items():
        first = R["transcript_start"].get(inst)
        if start and first and not -SAME_RUN_EARLY_S <= (first - start).total_seconds() <= SAME_RUN_LATE_S:
            out.append(f"the transcript of {inst} starts at {first:%Y-%m-%d %H:%M:%S}, but the log started "
                       f"it at {start:%Y-%m-%d %H:%M:%S} (same run: {SAME_RUN_LATE_S}s after or less)")
    if not R.get("live", True):
        for inst in R.get("started", {}):
            if inst not in R.get("ended", {}) and inst in R.get("pred_ids", set()):
                out.append(f"the predictions have a row for {inst}, but the stopped log has no end line for it")
    return out


def check_same_run(R, preds):
    """Warn when the run log and the transcripts or the predictions are of different runs.

    An old log and a new run of the same NAME use the same instance ids and
    the same paths, so a scan can mix them with no other sign.
    """
    reasons = run_mismatches(R, preds)
    if not reasons:
        return
    print("== WARNING: the inputs are of different runs. Do not mix their results:")
    for r in reasons:
        print(f"   {r}")
    R["problems"].append((92, "the run log and the other inputs are of different runs", "; ".join(reasons[:3])))


def progress(R, timeout):
    """Write the PROGRESS part: done / total, and the state and time of each instance.

    An instance with no end line runs only when the run is live. Else it
    stopped, and its time against now means nothing.
    """
    print("== PROGRESS")
    started, ended = R.get("started", {}), R.get("ended", {})
    done = [k for k, v in ended.items() if v[1] not in ("skipped",)]
    print(f"  done {len(done)} / {R.get('total') or '?'}; started {len(started)}; "
          f"run {'complete' if R.get('complete') else 'not complete'}")
    now = dt.datetime.now()
    for k, (c, n, of, limit) in started.items():
        if k in ended:
            e = ended[k]
            dur = (e[0] - c).total_seconds() if e[0] and c else None
            print(f"   #{n} {k:34} {e[1]:8} {e[2] or (f'{dur:.0f}' if dur else '?')}s")
        elif not R.get("live", True):
            # The run stopped: a time against now means nothing.
            print(f"   #{n} {k:34} stopped (no end line)")
        else:
            el = (now - c).total_seconds() if c else 0
            flag = " NEAR THE LIMIT" if el > 0.8 * limit else ""
            print(f"   #{n} {k:34} RUNNING  {el:.0f}s of {limit}s{flag}")
            if flag:
                R["problems"].append((78, f"{k} runs {el:.0f}s of its {limit}s limit", "it will get session/cancel"))


def problems(R):
    """Add the problems that come from the counts, then write the PROBLEMS part, ranked."""
    T = R["tools"]
    total_results = sum(T["tool"].values())
    if R.get("web_enabled") and total_results >= 20 and not T["web"]:
        config_problem(R, 88, f"web is on in the config, but 0 web calls in {total_results} tool results",
                       f"router chose web.* {sum(n for k, n in R['rec']['chosen'].items() if k.startswith('web.'))} times;"
                       f" web.* offered to the router: {R.get('web_offered')}")
    if R.get("web_enabled") and R.get("web_offered") is False:
        config_problem(R, 89, "web is on in the config, but the tool-selection model was not offered web.*",
                       "no web.* id in 'Choose only from these ids' of the recordings: the agent did not mount tools.web")
    if R.get("web_enabled") is False:
        config_problem(R, 90, "web is OFF in the config", "tools.web.enabled: false")
    for k, n in T["made_up"].items():
        R["problems"].append((62, f"made-up verb {k} x{n}; correct verb {T['made_up_hint'][k]}; recovered {T['recovered'][k]} time(s)",
                              T["made_up_ev"].get(k, "")[:220]))
    if T["web"] and T["verb_err"]["web.search"] >= T["web"]["web.search"] > 0:
        R["problems"].append((76, f"every web.search failed ({T['verb_err']['web.search']} of {T['web']['web.search']})",
                              (T["samples"].get("correction, no results") or [""])[0][:200]))
    if T["self_grep"]:
        R["problems"].append((58, f"{len(T['self_grep'])} files.grep result(s) match the agent's own .acp-agent/transcripts",
                              f"{T['self_grep'][:4]}; .acp-agent has no ignore rule in the clone"))
    for inst, ops in T["running"].items():
        op, n = ops.most_common(1)[0]
        if n > RUNNING_FLOOD:
            R["problems"].append((52, f"{inst}: one operation wrote {n} 'running' rows (more than {RUNNING_FLOOD})",
                                  f"operation {op}; execute writes one transcript row for each output chunk"))
    for g, inst, seq, tok in sorted(T["stalls"], reverse=True)[:3]:
        R["problems"].append((45 + min(int(g / 60), 20), f"generation stall {g:.0f}s in {inst} before seq {seq}",
                              f"{tok} tokens out" if tok is not None else "no token count"))
    loop_problems(R)
    errs = sum(T["tool_err"].values())
    if total_results and errs / total_results > 0.15:
        R["problems"].append((60, f"tool error rate {errs}/{total_results}", str(dict(T['verb_err']))))
    print("== PROBLEMS (ranked; higher first)")
    if not R["problems"]:
        print("   none found")
    seen = set()
    rank = 0
    for score, what, ev in sorted(R["problems"], key=lambda p: -p[0]):
        if what in seen:
            continue
        seen.add(what)
        rank += 1
        print(f"  {rank}. [{score}] {what}\n       evidence: {ev}")


def new_result():
    """Give the empty result that the steps of the scan fill."""
    return {"problems": [], "transcript_start": {},
            "rec": {"kinds": collections.Counter(), "chosen": collections.Counter(), "offered": collections.Counter()},
            "tools": {"tool": collections.Counter(), "tool_err": collections.Counter(), "verb": collections.Counter(),
                      "verb_err": collections.Counter(), "samples": collections.defaultdict(list),
                      "kinds": collections.Counter(), "per_inst": collections.Counter(), "web": collections.Counter(),
                      "skills": collections.Counter(), "offered": collections.Counter(), "made_up": collections.Counter(),
                      "made_up_hint": {}, "made_up_ev": {}, "recovered": collections.Counter(), "self_grep": [],
                      "stalls": [], "long_outputs": [], "upstream": [], "nonzero_samples": [],
                      "running": collections.defaultdict(collections.Counter), "code_context": 0,
                      "results": collections.defaultdict(dict), "timeline": collections.defaultdict(list),
                      "test_ids": collections.defaultdict(set),
                      "repeat_state": collections.defaultdict(lambda: collections.defaultdict(new_repeat_state)),
                      "instructions": 0, "gen": 0, "tokens_out": 0, "seq_missing": 0, "exec_nonzero": 0,
                      "pending": 0, "no_code": 0}}


def main():
    """Read the arguments, then run each step of the scan. One failed step does not stop the scan."""
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--name", help="the output name: sets bench/run.NAME.log, bench/preds.NAME.jsonl, "
                                   "bench/preds.NAME.runs.jsonl, bench/preds.NAME.transcripts and bench/NAME.config.yaml")
    ap.add_argument("--bench", default="bench", help="the bench dir (default: bench)")
    ap.add_argument("--log")
    ap.add_argument("--preds")
    ap.add_argument("--runs")
    ap.add_argument("--config")
    ap.add_argument("--transcripts", nargs="*", default=[])
    ap.add_argument("--recordings", nargs="*", default=None,
                    help="default: the newest $TMPDIR/acp-agent-recordings-* dirs that changed after the log started")
    ap.add_argument("--live", action="store_true", help="also read the transcripts of the clone that the agent uses now")
    ap.add_argument("--timeout", type=int, default=3000, help="the --timeout of the run (default 3000)")
    ap.add_argument("--gap", type=float, default=60, help="a gap of this many seconds is a stall (default 60)")
    a = ap.parse_args()
    b = a.bench
    if a.name:
        a.log = a.log or os.path.join(b, f"run.{a.name}.log")
        a.preds = a.preds or os.path.join(b, f"preds.{a.name}.jsonl")
        a.runs = a.runs or os.path.join(b, f"preds.{a.name}.runs.jsonl")
        a.transcripts = a.transcripts or [os.path.join(b, f"preds.{a.name}.transcripts")]
        cfg = os.path.join(b, f"{a.name}.config.yaml")
        a.config = a.config or (cfg if os.path.exists(cfg) else None)
    if a.preds and not a.runs and a.preds.endswith(".jsonl"):
        a.runs = a.preds[:-len(".jsonl")] + ".runs.jsonl"
    if a.live:
        live = find_live_transcripts()
        print(f"== live transcripts: {live or 'none (no live agent, or no transcript yet)'}")
        a.transcripts = list(a.transcripts) + live
        R_live = live
    else:
        R_live = []

    R = new_result()
    R["live_dirs"] = R_live
    print(f"swebench scan at {dt.datetime.now():%Y-%m-%d %H:%M:%S}")
    start = run_start(a.log)
    steps = [lambda: scan_config(a.config, R, start), lambda: scan_log(a.log, a.timeout, R),
             lambda: scan_preds(a.preds, a.runs, R), lambda: scan_transcripts(a.transcripts, a.gap, R),
             lambda: check_same_run(R, a.preds),
             lambda: scan_recordings(a.recordings if a.recordings is not None
                                     else find_recordings(R.get("start_epoch", time.time() - 6 * 3600)), R),
             lambda: check_live_idle(R, a.gap),
             lambda: scan_score(a.preds, R), lambda: report_tools(R), lambda: report_loops(R),
             lambda: progress(R, a.timeout),
             lambda: problems(R)]
    for step in steps:
        try:
            step()
        except Exception as e:  # One bad step must not stop the scan.
            note(f"a scan step failed: {type(e).__name__}: {e}")


if __name__ == "__main__":
    sys.exit(main())
