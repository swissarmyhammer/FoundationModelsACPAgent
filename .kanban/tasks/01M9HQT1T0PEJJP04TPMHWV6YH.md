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
- actor: wballard
  id: 01m9n4a633pyedpyr7qvjyx9jg
  text: 'AUDIT (lane tests, 24d7a9b6). Handlers of onTermination and onCancel in Sources (36 sites) re-read. Handlers that finish or resume a stream or continuation of ANOTHER task, inside the cancel: (1) Sources/acp-agent/InboundEndTransport.swift: forwardedContinuation.onTermination calls forwarding.cancel() (nested cancel of another task, which cancels the upstream stream, the shape of the ACP sample) AND endContinuation.finish() (resumes the task that waits in waitForInboundEnd). This is a HIT: same shape as the ACP deadlock sample (stream cancel handler under the task status lock, nested cancel and finish). A fix would hop out of the handler: Task { forwarding.cancel(); endContinuation.finish() }. Not changed here (no deterministic test of the lock cycle; the lead decides). (2) SessionProjector.swift two onCancel handlers call inbox.yield(...): a yield resumes the consumer task of the inbox (the projector). Not a cycle by itself (the projector never cancels the waiter in its inbox read), but the same class. Handlers that only cancel another task (nested cancel, no finish/resume): SettingsEngine, ModelsGraph, GatedStubModel, ScriptedSessionBackend (playback.cancel), CommandRegistry, BuiltinCommands, SessionContentCatalog, BoardContentCatalog, ExternalSessionContentCatalog, SpotlightFolderSettings, AgentSessionImporter+ExternalSessionHost, ExternalSessionIndex 1307, KanbanBoardContentSource, HostProcessEnd, ProcessEndWindow, MarketplaceLaunchSync, BlockingFileReads (abandon: gives its own result, cancels the work task): a nested cancel takes the status lock of the other task; no handler of the list cancels back the task that runs the handler, so no cycle found. Handlers that touch only their own continuation or a lock-guarded table (safe): ScriptedPassStep, KeyedWaiters, ProfileStore, SettingsStore, SubscriberFeed/SubscriberBuffer, AppliedExternalChanges, ScriptedSessionBackend 428; handlers that hop with Task { } (safe): MCPComposition, PromptExecution, PromptState, ExternalSessionIndex 905, SettingsEngine release. So the earlier answer ''none among 34'' is wrong for InboundEndTransport. Left open for the lead: decide the hop in InboundEndTransport (the ACP fix of Connection.close does not cover our own handler).'
  timestamp: 2026-12-12T12:40:42.851691+00:00
- actor: wballard
  id: 01m9p61pzva2mm0ppkgyzrcw8f
  text: 'lane teardown: started'
  timestamp: 2026-12-12T22:30:16.827531+00:00
- actor: wballard
  id: 01m9p6rp6fyjqyxdykca97cfdh
  text: 'lane teardown: ACP e50b3c7f (the pin) has the fix. BuiltinCommandsTests (with compactReturnsBeforeItsCompactionEnds) ran green on that pin, no deadlock. No wait on ACP.'
  timestamp: 2026-12-12T22:42:49.679918+00:00
position_column: done
position_ordinal: ffffffffffb880
title: Take the ACP fix of the deadlock in Connection.close (in-memory transport)
---
A full run hung in BuiltinCommandsTests.compactReturnsBeforeItsCompactionEnds: AgentSideConnection.close -> Connection.shutDown:1410 task.cancel() -> stream cancel handlers run under the task status lock -> InMemoryTransport.swift:48 continuation.finish resumes a task -> __ulock_wait for ever. ACP b0f1bda1. Sample: /tmp/sah-shared/acp-connection-close-deadlock-sample.txt. Sent to the ACP session. The app uses the in-memory transport, so it needs the fix on its line too.