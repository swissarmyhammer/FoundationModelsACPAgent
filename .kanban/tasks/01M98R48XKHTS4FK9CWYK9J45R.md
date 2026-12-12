---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m99q2mbky3nhmhdtkqxd6frr
  text: 'CAUSE FOUND (2026-12-07, full run under lldb, scratchpad full-m1.log line ~9362): EXC_BAD_ACCESS at process exit in thread ''Task 358854'': frames #0-#9 read a destroyed static `std::map<std::string, std::function<shared_ptr<jinja::value_t>(...)>>` (jinja''s built-in table) from `jinja::identifier::execute_impl` ← `jinja::caps_get` ← `common_chat_template::common_chat_template` ← `common_chat_templates_init` ← `fmlc_templates_init` ← `ChatTemplates.init` ← `LlamaTokenizer.renderChatTemplate` ← `LlamaCppChatTemplateRenderer.render` ← `ChatTemplateCheck.check` ← `ScriptedTestObserver.passWillStart(prompt: "Below are the facts of a work session ... recap")`. So: a RECAP pass of some test still runs after the test ended, and at process exit the C++ static destructors run while that task renders a chat template. Two fixes, both right: (1) ours: the harness close must end (cancel and await) the recap/background passes of its sessions, so no pass outlives its test (find which test leaves a recap running: the recap prompt is in the backtrace); (2) FoundationModelsLlamaCpp: make jinja''s built-in table a function-local static that is never destroyed (a leaked `static auto& table = *new map(...)`), so a late render at exit cannot read freed memory — send to that session through the coordinator.'
  timestamp: 2026-12-08T02:17:45.075563+00:00
- actor: claude-code
  id: 01m99s2mezyjk2qpj7mdfq209x
  text: 'Where the late recap comes from (Router da6a96f0, Directory/SessionRecapper.swift): after a turn ends, `startWait(of:)` starts a Task that sleeps on the recapper''s clock until a deadline, then queues a recap call (`runQueue`). `cancelAll()` (:418) only CANCELS the tasks (no await) and runs only at the directory shutdown (RouterSessionDirectoryLaunch.swift:32). So a test that leaves a session idle gets a recap pass seconds after it ended, on the real clock; the test observer''s `ChatTemplateCheck` then renders the template in C++ (no cancel point), and at process exit that collides with the static destructors. Fix on our side: the stub agent of the tests gives the recapper a clock that the test drives (`recapper.use(clock:)` exists in Router; check how a host gives it), so no recap fires unless a test asks; and/or the harness close shuts the directory and AWAITS the recapper''s tasks (Router would need an awaiting `cancelAll`). Plus the LlamaCpp fix (a never-destroyed jinja table).'
  timestamp: 2026-12-08T02:52:42.335256+00:00
- actor: claude-code
  id: 01m9fva4h1av474xw53d2n3myt
  text: 'TRIAGE 2026-12-10: STALE — duplicate of ^30w4z4s ("The test process crashes with signal 11 at its exit in some whole runs"), which holds the current work on the same crash at exit (branch fix/exit-crash, the exit order, the watcher stops). Move the cause found here (a late recap pass that renders a jinja template while the C++ statics are destroyed, Router SessionRecapper `cancelAll()` with no await) to ^30w4z4s before this card is closed.'
  timestamp: 2026-12-10T11:27:11.905316+00:00
position_column: done
position_ordinal: ffffffffb380
title: The test process ends with SIGSEGV after the run ended
---
## What
In 2 of 5 full runs on 2026-12-07 (second Mac), each test passed and the event stream has `runEnded` (pass), but then `swiftpm-testing-helper` ended with "unexpected signal code 11", so `swift test` gives exit 1. Trees: 4cac916f (before ^m9778hf) and 79893623. No crash report is written (`/Library/Logs/DiagnosticReports` has none for it). Core files are not possible: `/cores` is root-owned 755.

## How to get the cause (no repeat runs for luck)
- Run each full test under lldb: scratch script `lldb-full.sh` (`lldb --batch -o run -k "thread backtrace all"` on `swiftpm-testing-helper` with `DYLD_FRAMEWORK_PATH` and `DYLD_LIBRARY_PATH` of the Xcode platform). On the crash it prints the backtrace of each thread. One run under lldb on 4cac916f did not crash.
- Or the user makes `/cores` writable (an admin action; ask first), and `ulimit -c unlimited` in the hang watcher.
- Likely kinds of cause, from the time (after `runEnded`, at process exit): a detached task or a dispatch source that runs after the static state of a test is torn down; an `atexit` of a C library (llama, MLX, GRDB); a file watcher (FSEvents) callback.

## Acceptance
- A backtrace of the crash, the cause, a deterministic test or a seam that shows it, and the fix. #bug