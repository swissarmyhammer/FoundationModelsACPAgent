---
comments:
- actor: wballard
  id: 01m9hqtmnxxkvdxrctnafmvrn6
  text: 'Merge record of main fb19fe6b (also a git note on it): 3973 passed, 0 failed; the run then deadlocked in ACP''s Connection.close on the in-memory transport; the 7 tests that it never finished passed alone. For step 5: merge main into lane/step5 with ACP''s NEW step-5 line (the fix goes into step5-one-endpoint, replacing df832de4). Kanban''s step-5 line is the last one missing.'
  timestamp: 2026-12-11T05:04:47.293099+00:00
- actor: wballard
  id: 01m9hsb42r64ve7fbskz2j45n3
  text: 'ACP fixed it: main 756516b2db54eee5154c50c12e299e4bef2a0838; step-5 line step5-one-endpoint 41e6692aaa17537e6292ba981bd6b802db402eb4 (replaces df832de4). No API change; the peer stream now ends just after a cancel, not during it. Our part: audit our onTermination/onCancel handlers for one that finishes, yields to or resumes ANOTHER task''s stream or continuation.'
  timestamp: 2026-12-11T05:31:15.928355+00:00
position_column: todo
position_ordinal: ffbb80
title: Take the ACP fix of the deadlock in Connection.close (in-memory transport)
---
A full run hung in BuiltinCommandsTests.compactReturnsBeforeItsCompactionEnds: AgentSideConnection.close -> Connection.shutDown:1410 task.cancel() -> stream cancel handlers run under the task status lock -> InMemoryTransport.swift:48 continuation.finish resumes a task -> __ulock_wait for ever. ACP b0f1bda1. Sample: /tmp/sah-shared/acp-connection-close-deadlock-sample.txt. Sent to the ACP session. The app uses the in-memory transport, so it needs the fix on its line too.