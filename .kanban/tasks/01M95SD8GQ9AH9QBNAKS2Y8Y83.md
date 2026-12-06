---
assignees:
- claude-code
position_column: todo
position_ordinal: '8380'
title: A shell or MCP spawn fails with EBADF when the agent holds more than 10240 file descriptors
---
## Problem
Found during ^wt1ads5. On macOS, `posix_spawn_file_actions_adddup2` returns EBADF for a descriptor number of OPEN_MAX (10240) or more, also when RLIMIT_NOFILE is higher (the soft limit is 1048576 on this machine). A C probe showed it: `adddup2` of descriptor 10300 gives 9 (EBADF). swift-subprocess then throws "Failed to launch the new process. Underlying error: Bad file descriptor". Thus an agent process that holds more than 10240 open descriptors (many sessions, each with pipes, databases, watchers and MCP children) cannot start a shell command or a stdio MCP server.

The test process hit this limit in full `swift test` runs under load. Card ^wt1ads5 limits the tests with harnesses that run at the same time, so the tests stay below the limit. The production agent has no such limit.

## Change
- [ ] Decide if the agent needs a guard: for example a bound on the open descriptors, or a spawn that moves its pipe descriptors below OPEN_MAX (Multitool ShellRunner, MCP StdioServerProcess, or swift-subprocess upstream).
- [ ] When a guard is needed, add it with a test.