---
assignees:
- claude-code
position_column: todo
position_ordinal: ba80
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