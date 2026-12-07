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
- actor: claude-code
  id: 01m97032erza81bgcqav6a0tjn
  text: |-
    ### review — findings
    - evidence: `review sha 84ba9866~1..84ba9866`: attempted 7, failed 0, skipped 0, refuted 0, confirmed 1. 1 finding — Sources/FoundationModelsACPAgent/Tools/ShellStoreLease.swift:57.
    - check by hand, new items: `mkdir` with 0700 and `open` with `O_CREAT | O_EXCL` and 0600 run before the store opens. Thus a new folder or log of the agent has no moment when another user can read it. In the temporary fallback folder, Multitool makes an empty log with the default mode, and the agent corrects it before the first output.
    - check by hand, limit: in a folder that the user names, the process records of Multitool keep the default mode. They have process ids and start times, and no command output. The implement comment has this request to Multitool.
    - check by hand, symbolic links: `lstat` and `lchmod` do not follow a link at the last part of the path. The enumerator does not go into a link. When the default store folder is itself a link, the agent gives a warning and does not change the mode of the target folder. But the file `log` in the target folder gets 0600, because that file is the log of the store.
    - check by hand, fallback test: the comparison of `store.directory.path` and `directory.path` cannot see a folder of the user as the fallback folder. A test of 17 path forms (for example `..`, `//`, a relative path) with 3 ways to make the URL gave no difference.
    - check by hand, failure: a mode that cannot change gives a warning with the path and the errno, and the store opens. The output then goes to a log that other users can possibly read. The card asks for this behavior.
    - next: correct the finding.
  timestamp: 2026-12-07T00:57:33.400027+00:00
- actor: claude-code
  id: 01m97037sfcd3tayfe34t3x841
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — the agent sets the modes of the shell store before the store opens.
    - test: green — full `swift test` at 7f5304ac: 3335 tests in 359 suites, 0 failures, 2 known issues on purpose.
    - commit: changed — 84ba9866 on origin/main.
    - review: findings — 1 open finding, ShellStoreLease.swift:57.
  timestamp: 2026-12-07T00:57:38.863692+00:00
- actor: claude-code
  id: 01m975t8zmw1w561d4s1zpnzzb
  text: |-
    ### implement — changed (the finding of the review)

    Commit 9476f8cd.

    - A lease with the owner `.agent` also corrects the modes of a store that is open.
    - The path tells whose folder it is, and not the setting (`ShellStores.owner(of:agentFolder:)`). The default folder of the project is the folder of the agent, also when `tools.shell.storeDirectory` names it, and also through a symbolic link.

    The first rule is also necessary, because the settings of one project can name the default folder of an other project.

    Tests: the two sequences of the leases (`user`, `agent` and `agent`, `user`), and the owner of a path. RED: the sequence `user`, `agent` failed for the folder and for the other items, and the owner test failed. Full `swift test --skip-build` of 204d3b04: 3355 tests in 361 suites passed, 2 known issues of the harness.
  timestamp: 2026-12-07T02:37:36.628667+00:00
position_column: review
position_ordinal: '80'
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

## Review Findings (2026-12-06 18:46)

> Scope: `review sha 84ba9866~1..84ba9866` — reviewed the diffs only — lines this change added or modified. 7 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — no validator matched:
> - `README.md` — no validator matches this file
> - `Sources/FoundationModelsACPAgent/Resources/builtin.config.yaml` — no validator matches this file

- [x] `Sources/FoundationModelsACPAgent/Tools/ShellStoreLease.swift:57` `completeness/invariant-propagation` — The `owner` argument of `acquire` is used only when no lease holds the directory. A later lease of the same resolved directory with a different owner reuses the open store. It does not run `ShellStorePermissions.prepare()` or `protectOtherItems()` for the new owner. The same folder can be opened first as `.user` and then as `.agent`, for example when `tools.shell.storeDirectory` names the default store path. Then the agent-owned folder mode and the other items are not corrected. The fix covers the first open only. Either make the registry key include the owner, or on a cache hit with `.agent` ownership run the same `prepare()` and `protectOtherItems()` steps before returning the lease. Add a test that opens a folder as `.user` and then as `.agent` and checks the folder mode and the other item modes. If the two owners for one directory cannot happen by configuration, state that in the doc comment of `acquire`.