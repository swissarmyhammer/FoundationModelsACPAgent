---
assignees:
- claude-code
position_column: doing
position_ordinal: '8480'
title: A failed spawn of a stdio MCP server has its own reason
---
## What
FoundationModelsMultitool 89d2ff1e (head 00e94576, its task ^2jfp1wk) checks each file action of a stdio spawn. A failure gives `StdioServerProcessError.spawnFailed(command:errno:)`. `MCPServerError.backoffExhausted` and `connectConfigurationFailed` carry it as the typed `stdioError`.

Today `FailureReason` in `Sources/FoundationModelsACPAgent/Tools/MCPComposition.swift:175` has no row for a failed spawn. It gives the general text "The connect to the server failed.". Its table also matches only a direct `StdioServerProcessError`, not one that an `MCPServerError` carries.

Do this after the first mount of the `marketplaces` tool is pushed. The local pin of Multitool is 109c6b2b.

## Work
- [x] Move the Multitool pin to 00e94576 or newer. The build has zero warnings from Sources/ and Tests/.
- [x] `commandNotAbsolute` and `notAvailable` still get their own reason. (Changed solution: since ac8139cf the agent calls `connect(via:)` with no policy. It throws the stdio error directly, so no `MCPServerError` carries it in our path, and the code does not read `stdioError`.)
- [x] A failed spawn has its own reason. With EBADF, EMFILE or ENFILE, the text tells of too many open files.
- [x] The text has no secret and no environment value.
- [x] Tests for each row, with the real error types.
- [ ] The full `swift test` is green.