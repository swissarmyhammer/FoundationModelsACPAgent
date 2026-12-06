---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9616n3t9jt4pakwra31jr4v
  text: |-
    Research (implement step).

    Spawn sites: this repository does not spawn the shell or the MCP children itself. Multitool does: `ShellRunner.run` calls swift-subprocess (`Subprocess+Darwin.swift`, `posix_spawn_file_actions_adddup2` result -> `SubprocessError.spawnFailed(Errno 9)`), and `StdioServerProcess.spawnChild` calls `posix_spawn` directly. `EditorLauncher` (acp-agent) uses Foundation `Process` for `$EDITOR`.

    Probe (C, scratchpad): with descriptors filled to 10300 and soft limit 20000, `pipe()` gives 10303..10306, `adddup2` returns 9 for both, `addclose` returns 9, and `posix_spawn` returns 0. The child output went to the stdout of the PARENT, not to the pipe. `StdioServerProcess.spawnChild` ignores the results of `adddup2` and `addclose` (Multitool `Sources/FoundationModelsMultitool/Capabilities/MCP/StdioServerProcess.swift`, in `spawnChild`). Thus above OPEN_MAX a stdio MCP server does not fail to spawn: it starts with the stdin and stdout of the agent, which in `acp-agent acp` are the ACP wire. The connect then times out with `connectFailed`.

    The agent cannot classify the spawn error of an MCP connect: `MCPServer.connect(via:backoffPolicy:)` wraps it in `MCPServerError.backoffExhausted(lastError: String)` or `.connectConfigurationFailed(underlying: String)`, and `FailureReason` reads type and case only, never a description. The shell path is fully inside Multitool, with no hook for this repository (`runWillSpawn` is internal).

    Kernel: `kern.maxfilesperproc` 245760, shell soft limit 1048576 on this machine.

    Decision: the guard in this repository is a bound on the descriptors of the agent process. At start, `acp-agent` lowers the soft RLIMIT_NOFILE to OPEN_MAX (10240) when it is higher. Then no descriptor of the agent gets a number of 10240 or more: `pipe()` fails with EMFILE, and both paths give a clear error ("Failed to create pipe ... Too many open files" from swift-subprocess, `pipeCreationFailed` "Too many open files" from Multitool) in place of a raw EBADF or a child on the ACP wire. The hard limit does not change. Cost: each child inherits the soft limit 10240; a child can raise it again up to the hard limit.
  timestamp: 2026-12-06T15:57:44.954209+00:00
- actor: claude-code
  id: 01m961h32x7mgh71faq28scaqv
  text: |-
    ### implement — changed
    - evidence: 3 files — Sources/acp-agent/DescriptorLimitBootstrap.swift (new: `bound()` and `bound(calls:)`, `LimitCalls` seam over getrlimit/setrlimit, `Outcome` with log level, message and metadata), Sources/acp-agent/AcpAgentCommand.swift (`launch` calls `DescriptorLimitBootstrap.bound()` after the telemetry bootstrap), Tests/FoundationModelsACPAgentTests/DescriptorLimitBootstrapTests.swift (new, 7 tests, 9 cases, no real descriptors). RED: the build failed with "cannot find 'DescriptorLimitBootstrap' in scope". `swift build --build-tests`: Build complete, zero warnings from Sources/Tests. `swift test --skip-build --filter "DescriptorLimitBootstrapTests|AcpAgentCommand|CLIParsingTests"`: 20 tests in 2 suites passed. Full suite not run (as told).
    - dependency needs: written on the card under "## Dependency needs" (Multitool StdioServerProcess.swift:531/:538/:620, BackoffPolicy.swift:134/:146; swift-subprocess Subprocess+Darwin.swift:245). The most serious one: above OPEN_MAX a stdio MCP child starts on the stdin and stdout of the agent (probe-verified); the bound here prevents it in `acp-agent`, but an app that embeds the library and does not bound its own limit still has the defect.
    - next: /review. ARCHITECTURE.md needs no change (it does not list the CLI bootstrap steps).
  timestamp: 2026-12-06T16:03:26.941031+00:00
- actor: claude-code
  id: 01m963g3q2w78hzk2m4y8wcttt
  text: |-
    ### test — red
    - evidence: commits e2ce750d and 00d478b4 (format fix), local. The two full runs are the same runs as on ^4332fjs: run 1 passed (3183 tests), run 2 had 6 failures at a load of 81 to 276. DescriptorLimitBootstrapTests passed in both runs.
    - next: one full run after the coordinator releases the build hold, then review and push. Not pushed.
  timestamp: 2026-12-06T16:37:51.970352+00:00
- actor: claude-code
  id: 01m968ehzcqx0gmc1we3r9tcc8
  text: |-
    ### review — clean
    - evidence: `review sha e2ce750d~1..e2ce750d`: 0 findings, 3 files reviewed, 7 attempted, 0 failed (the 2 files not reviewed are `.kanban/` files). `review sha 00d478b4~1..00d478b4`: 0 findings, 2 files reviewed, 7 attempted, 0 failed.
    - The caller reported the full `swift test --skip-build` at 371be25c as green: 3185 tests in 346 suites, 0 failures, 2 known issues on purpose.
    - next: none on this card. The items under "Dependency needs" are for other repositories.
  timestamp: 2026-12-06T18:04:23.916426+00:00
- actor: claude-code
  id: 01m968fmaw8e0dse7xewtfxy3n
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — 3 files; acp-agent bounds its soft open file limit to 10240
    - test: green — full swift test at 371be25c, 3185 tests, 0 failures
    - commit: e2ce750d and 00d478b4 (pushed)
    - review: clean — 0 findings; task in done
    - The need of Multitool is its card ^2jfp1wk.
  timestamp: 2026-12-06T18:04:59.100583+00:00
position_column: done
position_ordinal: ffffffe880
title: A shell or MCP spawn fails with EBADF when the agent holds more than 10240 file descriptors
---
## Problem
Found during ^wt1ads5. On macOS, `posix_spawn_file_actions_adddup2` returns EBADF for a descriptor number of OPEN_MAX (10240) or more, also when RLIMIT_NOFILE is higher (the soft limit is 1048576 on this machine). A C probe showed it: `adddup2` of descriptor 10300 gives 9 (EBADF). swift-subprocess then throws "Failed to launch the new process. Underlying error: Bad file descriptor". Thus an agent process that holds more than 10240 open descriptors (many sessions, each with pipes, databases, watchers and MCP children) cannot start a shell command or a stdio MCP server.

The test process hit this limit in full `swift test` runs under load. Card ^wt1ads5 limits the tests with harnesses that run at the same time, so the tests stay below the limit. The production agent has no such limit.

## Change
- [x] Decide if the agent needs a guard: for example a bound on the open descriptors, or a spawn that moves its pipe descriptors below OPEN_MAX (Multitool ShellRunner, MCP StdioServerProcess, or swift-subprocess upstream).
- [x] When a guard is needed, add it with a test.

## Decision
The agent needs a guard. A second probe showed that a stdio MCP server does not fail above OPEN_MAX: it starts with the stdin and stdout of the agent (the ACP wire), because `StdioServerProcess` does not read the results of the file actions. This repository spawns nothing itself, and it cannot classify the spawn error (Multitool gives it as a string). Thus the guard here is a bound: at start, `acp-agent` lowers a soft RLIMIT_NOFILE above OPEN_MAX to OPEN_MAX (`Sources/acp-agent/DescriptorLimitBootstrap.swift`, called from `AcpAgentCommand.launch`). Then `pipe()` fails with EMFILE ("Too many open files") before a spawn can get a descriptor that it refuses. The hard limit stays. Each child inherits the soft limit 10240 and can raise it to the hard limit.

## Dependency needs (not changed here)
- Multitool `Sources/FoundationModelsMultitool/Capabilities/MCP/StdioServerProcess.swift:531` and `:538` (rev 109c6b2b, `spawnChild`): the results of `posix_spawn_file_actions_adddup2` and `posix_spawn_file_actions_addclose` are not read. Above OPEN_MAX both return EBADF, `posix_spawn` returns 0, and the child writes to the stdout of the parent. Read each result and throw `spawnFailed` (or a new case that names the descriptor limit).
- Multitool `Sources/FoundationModelsMultitool/Capabilities/MCP/StdioServerProcess.swift:620`: `spawnFailed` is non-retryable for each errno. EBADF (and EMFILE from a spawn) are descriptor pressure in the parent, not a bad command.
- Multitool `Sources/FoundationModelsMultitool/Capabilities/MCP/BackoffPolicy.swift:134` and `:146`: `backoffExhausted` and `connectConfigurationFailed` carry the underlying error as a `String`, so a host cannot classify a spawn failure by type and case (`MCPComposition.ServerOutcome.FailureReason` reads type and case only).
- swift-subprocess `Sources/Subprocess/Platforms/Subprocess+Darwin.swift:245` (rev 40243d0) and the other `adddup2`/`addclose` calls in that function: EBADF becomes `spawnFailed` "Bad file descriptor" with no word about OPEN_MAX. Upstream could name the cause, or move a descriptor at or above OPEN_MAX lower before the file action.