---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96vcm5vqm7mt0952k142fy3
  text: |-
    ### implement — the commit is ready, the full test is not green yet

    Commit 3162edf3 on origin/main 9f384474 (branch `spawn-and-limits`).

    - RED: 6 of 7 tests of `ShellStorePermissionsTests` failed before the change. GREEN: 7 of 7.
    - `swift build --build-tests`: complete, zero warnings. Lint: no finding on the changed lines.
    - Full test, run 1: 3297 tests, 3 failed, all in `MCPCompositionTests`:
      - `aClientServerThatConnectsGivesAConnectedOutcome`
      - `aConfigServerThatFailsAfterAConnectedConfigServerGivesAFailedOutcome`
      - `eachOutcomeWritesOneRecordWithItsNameTransportOriginAndResult`
    - Each of the 3 tests starts a real stdio MCP server, and the server got the outcome `failed`. The load of the computer was approximately 80, and each test took approximately 14 s. The probable cause is the connect limit of 10 s with one attempt (^4f67w8y), and not this commit. With the filter `MCPCompositionTests|ShellStorePermissionsTests`, the same build passed 39 tests in 1.2 s.
    - Run 2 was stopped on the instruction of the coordinator. The next commit corrects the connect limit, and then one full test runs for the two commits.

    What we need from Multitool (it makes the files of the store):
    - `ShellState.prepareDirectory` makes the folder with 0700 and the files with 0600, also for the temporary fallback folder. Until then, the empty log of the fallback folder is readable for a short time, before the agent corrects it. It has no output at that time.
    - `ProcessLedger.record` writes each record file with 0600 in a folder with 0700. The records have process ids and start times only. In the default folder, the mode 0700 of the store folder protects them.
    - A public name for the log file. The agent has the name `log` as its own constant now.
  timestamp: 2026-12-06T23:35:23.579397+00:00
- actor: claude-code
  id: 01m96wsajqm4zmg3ba9tssczbx
  text: |-
    ### implement — changed

    The commit after the rebase on 83ae00e5 is 84ba9866. One full `swift test --skip-build` of ac8139cf (this commit and the MCP connect commit): 3312 tests in 356 suites passed in 297 s, at a load of 65 to 80. The 2 known issues are the `withKnownIssue` tests of the harness. The 3 failures of the first run had their cause in the connect limit of the MCP servers. ac8139cf corrects that cause.
  timestamp: 2026-12-06T23:59:48.311092+00:00
position_column: doing
position_ordinal: '8580'
title: Only the user can read the shell log and its folder
---
## Why
Report of the coordinator, from Multitool (2026-12-06). The log of the shell commands in the local root of the agent has the mode 0644. The output of a command can have secrets. The code of this repository sets no permissions: a search of Sources for `posixPermissions`, `0o600` and `0o700` finds nothing.

## Facts
- The agent gives the folder: `AgentHome.shellStoreDirectory(of:)` (`Configuration/AgentHome.swift:315`), or the folder that `tools.shell.storeDirectory` names (`Tools/ToolCatalog.swift:807`). `Tools/ShellStoreLease.swift` holds it.
- Multitool makes the file `log` in that folder (`Capabilities/Shell/ShellState.swift`).

## Work
- [x] The default store folder of the agent has the mode 0700, and each file in it has 0600. This applies to new files, and also to a folder and to files that exist, when the agent opens the store.
- [x] There is no moment when a new file is readable for other users: set the mode of the folder before the store opens.
- [x] A folder that the user names in `tools.shell.storeDirectory` can have other files of the user. Change only the files of the store there, not the mode of the folder and not other files.
- [x] A symbolic link in the folder is not followed for a change of the mode.
- [x] A failed change of the mode gives a warning in the log with no command output in it, and the session continues.
- [x] If the correct place for a part is Multitool (it makes the file), write what we need from it, and do not change that repository.
- [x] Tests with a temporary home only, never the real home. The full `swift test` is green. #bug