---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffffffcf80
title: A cancelled CI run left swift-test and swiftpm-testing-helper alive for three days
---
Pids 47636 (swift-test) and 48365 (swiftpm-testing-helper) on m3u1 survived the cancel of a run from 2026-12-12 and held the SwiftPM lock of the runner's build folder, so a later `swift package resolve` hit its 600 s limit twice (run 49522922949). Answer: our harness starts no detached child. No setsid, no setpgid, no ignored SIGTERM in Tests/ or IntegrationTests/Tests/. The spawned acp-agent / acp-agent-stub children read stdin and exit at end of input, and acp-agent ends on SIGTERM (TerminationHandler). The leaked processes were swift-test itself and its test helper, idle at 0.1% CPU: a run that hung (a test waiting on a call that never returns, as in the 120 s deadline hangs) whose parent shell the cancel killed, so they were re-parented to pid 1 and the runner's orphan cleanup did not match them. What can stop it: the shared workflow's test step runs `swift test` under its own time limit and kills the test process group (it already samples and kills after N minutes), but a cancel kills only the shell; the step should run swift test in its own process group and kill the group on cancel (trap). That is the workflow's file (swissarmyhammer/workflows), not this repo.