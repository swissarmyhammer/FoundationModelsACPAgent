---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b8wy929rhsgyrq1bp8eyjx
  text: 'Lead (lane H agent): Swift Testing shows the failed `#expect` with `try await` as `<not evaluated>`, so the session directory most likely did register a fork: under load, the fork got its call record BEFORE the cancel arrived. Read the path from the tool fork to its call record and the cancel: if the cancel can come after the record, the test needs a gate that holds the record until the cancel is in (or the product must remove a fork whose call was cancelled after its record).'
  timestamp: 2026-12-08T16:48:27.426200+00:00
position_column: todo
position_ordinal: df80
title: 'Find the cause: SessionForkHandlerTests.aCancelEndsTheWaitOfAToolForkForItsCallRecord red once (403 s, :1421)'
---
Coordinator (2026-12-08): a test that was red one time with no known cause is not closed. In full run full-h1 (lane H, pins of 57198880) `SessionForkHandlerTests.aCancelEndsTheWaitOfAToolForkForItsCallRecord()` failed after 403.626 s at SessionForkHandlerTests.swift:1421: `try await Self.forks(in: source.fixture).isEmpty` was false (the fork node was not removed after the cancel). Green in two later full runs and alone. No gate was added because the cause is unknown. Find the event or the order that can leave the fork node (read the cancel path of a tool fork and its call record; look for a wait that a timeout of another layer ends), then make the test deterministic with a gate on that event. Do not use repeat runs to find it. #test-failure #fork