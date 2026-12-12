---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b8wy929rhsgyrq1bp8eyjx
  text: 'Lead (lane H agent): Swift Testing shows the failed `#expect` with `try await` as `<not evaluated>`, so the session directory most likely did register a fork: under load, the fork got its call record BEFORE the cancel arrived. Read the path from the tool fork to its call record and the cancel: if the cancel can come after the record, the test needs a gate that holds the record until the cancel is in (or the product must remove a fork whose call was cancelled after its record).'
  timestamp: 2026-12-08T16:48:27.426200+00:00
- actor: claude-code
  id: 01m9bngxycg3xa6fw869f8qdk7
  text: 'HELP CARD (self-contained). FILES: Tests/FoundationModelsACPAgentTests/SessionForkHandlerTests.swift (the known-issue mark of `aCancelEndsTheWaitOfAToolForkForItsCallRecord`), and if the cause is in the product, the tool-fork cancel path (Sources/FoundationModelsACPAgent/Agent/SessionFork*.swift). ACCEPTANCE: the cause is named (the order of the call record and the cancel; read the code, no repeat runs); the test is deterministic with a gate on that event (no sleep, no time limit); the `withKnownIssue` mark is removed; SessionForkHandlerTests passes filtered on the remote Mac. Base: origin/main; branch `help/a902gj3`.'
  timestamp: 2026-12-08T20:29:05.356711+00:00
position_column: done
position_ordinal: ffffffff8d80
title: 'Find the cause: SessionForkHandlerTests.aCancelEndsTheWaitOfAToolForkForItsCallRecord red once (403 s, :1421)'
---
Coordinator (2026-12-08): a test that was red one time with no known cause is not closed. In full run full-h1 (lane H, pins of 57198880) `SessionForkHandlerTests.aCancelEndsTheWaitOfAToolForkForItsCallRecord()` failed after 403.626 s at SessionForkHandlerTests.swift:1421: `try await Self.forks(in: source.fixture).isEmpty` was false (the fork node was not removed after the cancel). Green in two later full runs and alone. No gate was added because the cause is unknown. Find the event or the order that can leave the fork node (read the cancel path of a tool fork and its call record; look for a wait that a timeout of another layer ends), then make the test deterministic with a gate on that event. Do not use repeat runs to find it. #test-failure #fork