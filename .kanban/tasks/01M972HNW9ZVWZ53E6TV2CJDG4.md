---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9730xk4dbf3tmd8nk2pwqmk
  text: 'State of `swift-sdk` (coordinator, 2026-12-06): 1d52968 has part (b): the first GET gets the stored messages in order, one time. It corrects a SERVER that uses this SDK, and it does not change our client side. Part (c) is in work: a question inside a call goes on the answer stream of that POST, as MCP 2025-11-25 says with SHOULD. It includes a check of `HTTPClientTransport`. Move the pin only when the coordinator sends the id of (c).'
  timestamp: 2026-12-07T01:48:48.612689+00:00
- actor: claude-code
  id: 01m973cy8az1jz5er35fss8m0w
  text: |-
    This card can start (coordinator, 2026-12-06): `swift-sdk` 4db6a0f on its `main` (562 tests there; nobody built our package against it). Move the pin with step 2, the FoundationModelsACP move, not in the common move.
    - A request of the server inside a call goes on the answer stream of that POST, and only there. A request after the end of the call, and each one with no call, goes on the event stream.
    - `HTTPClientTransport` needed no correction on Apple platforms. A third-party server that sends its question on the answer stream already worked with our client. The hang needed a server of this SDK.
    - No public API changed. Two more corrections are in work there: the notifications of a call on its answer stream, and a stateless server transport that fails a request of the server at once.
    - The test of this card stays the same: an elicitation in the first call after a connect.
  timestamp: 2026-12-07T01:55:22.506105+00:00
- actor: claude-code
  id: 01m973mx6ze94n0nhfsjz577kb
  text: |-
    Use `swift-sdk` 0286fc2 in place of 4db6a0f (coordinator, 2026-12-06; 567 tests there, nobody built our package against it). It adds:
    - Each notification that a handler sends during its call (progress, log, `list_changed`) goes on the answer stream of that call, and only there. The client gets the progress of its call with no GET open. A test of ours that expects a progress notification on the GET stream must change.
    - `StatelessHTTPServerTransport` fails a request of the server at once, with the error -32603 that names the method and the transport. It still drops a notification.
    - [ ] `list_changed` during a call now comes on the answer stream. Test that the surface refresher still gets it and changes the tools of the session.
  timestamp: 2026-12-07T01:59:43.583643+00:00
- actor: claude-code
  id: 01m97456x001bwyed6t1dvdr5g
  text: |-
    Multitool ran its full suite with `swift-sdk` exactly 0286fc2: 3822 tests, 0 issues, no change of product code (coordinator, 2026-12-06; its branch is not on `main` yet).

    **The shape of its test, which we use too.** It has no time limit as the proof and no check of the stream. Through `MCPServer`, a gate holds the GET of the client, and the tool asks question 1. After the server transport took question 1, the gate opens and the event stream is served. Then the tool asks question 2 in the same call. When question 2 comes without question 1, question 1 is lost, and the disconnect ends the call. With the old SDK dbea702 it fails in less than 0.03 s, with no hang. A second test does the same with two notifications that belong to no call.

    **What a user can do with a call to an MCP server that never ends.** A server of another vendor can have the same fault, and a client cannot correct it. The rule: a cancel of the prompt ends the call at once and says that the call was cancelled. The session stays usable after it.
    - [ ] Test this rule with a server that never answers, through stdio and through HTTP. Check the final status of the tool call on the client side, and that the next prompt of the session works. This test is not proven yet; if it fails, correct it on this card.
    - [ ] Say in the README what the user does: cancel the prompt, and then turn the server off in the settings if it happens again.
  timestamp: 2026-12-07T02:08:37.792693+00:00
- actor: claude-code
  id: 01m98c5gkg19tsefzyf9276p7y
  text: |-
    State after step 2 (pin `swift-sdk` 0286fc2 with FoundationModelsACP cfd3791):
    - The pin moved, and no other pin moved for it. The correction is on the server side, so our client code does not change. The full test of step 2 runs with this pin.
    - The gated HTTP test (a question before the GET event stream is open) is NOT done in step 2. It needs `LoopbackHTTPServer(beforeEventStream:wrapServerTransport:)` and `ScriptedServer.addTwiceElicitingTool` of MCPTestServer. They are not in Multitool 73c22ce3; they are in Multitool ffedd331. The test comes with the Multitool move of step 3 (decision of the coordinator).
    - The test "a cancel of the prompt ends a call to an MCP server that never answers, and the session works after it" is NOT done. With Multitool 73c22ce3, `mcp-test-server` has no mode with a tool that never answers (`longRunning` ends after its progress steps), and no test fixture of ours runs a prompt that calls an MCP tool and then cancels. It stays open on this card.
  timestamp: 2026-12-07T13:47:50.768851+00:00
- actor: claude-code
  id: 01m98f68d64vsy1w067nphre3b
  text: 'Step 3 (Multitool a95e3a06) keeps `swift-sdk` 0286fc26 (decision of the coordinator, 2026-12-07). Multitool has not tested a8a0126: its code expects `internalError` after `disconnect()`, but a8a0126 throws `connectionClosed` there. So the test "a cancel of the prompt ends a call to an MCP server that never answers" stays open until the later move with a8a0126 (a8a0126 makes a cancel end `Server.sendAndAwait`). The gated HTTP test is part of step 3: a95e3a06 has `LoopbackHTTPServer(beforeEventStream:)` and `ScriptedServer.addTwiceElicitingTool`.'
  timestamp: 2026-12-07T14:40:40.870732+00:00
- actor: claude-code
  id: 01m9fvanget5f0ctytj9epp5pd
  text: 'TRIAGE 2026-12-10: READY — the pin moved (swift-sdk now at main 071ef766), but the two tests are not on origin/main or watcher/one: no test uses `LoopbackHTTPServer(beforeEventStream:)` or `ScriptedServer.addTwiceElicitingTool`. Both are now in the Multitool `MCPTestServer` support that our tests already import (`Tests/Support/MCPTestServer/LoopbackHTTPServer.swift`). Size: small, two tests (the gated elicitation and the cancel of a call to a server that never answers).'
  timestamp: 2026-12-10T11:27:29.294245+00:00
- actor: claude-code
  id: 01m9fxpqerz58h7aeg2mt9jc79
  text: 'Cancel through HTTP is not tested: needs a way to give the composition its HTTP session configuration. `MCPComposition.httpTransportFactory` builds its own ephemeral `URLSessionConfiguration`, so a session cannot reach the in-process `LoopbackHTTPServer` (it needs `protocolClasses`). Decision of the lead (2026-12-10): no production seam only for a test now; left open. The stdio cancel test is `MCPCallCancelTests` (lane I, branch lane/mcp-elicit-docs).'
  timestamp: 2026-12-10T12:09:01.656405+00:00
- actor: claude-code
  id: 01m9g98ekqxed7m5a8v98ffvj5
  text: |-
    Multitool main 4ec7182a: `import MCPTestServer` gives public, documented `WrappingTransport`, `SendReportingTransport` and `ReceiveRecordingTransport`. Use them and DELETE our own copies (shared code first).
    - `SendReportingTransport(wrapping: StatefulHTTPServerTransport, reporting method:)` has no TestGate. Use `await waitUntilSent()`: it ends on the send, a disconnect, the end of the wrapped stream (for example `LoopbackHTTPServer.stop()`), a reader stop, or a cancel. Then read `hasSent`. Thus an HTTP test FAILS and does not hang.
    - `ReceiveRecordingTransport(wrapping:recording:)` has `messages`, and no wait.
    - The loopback makes the double inside its start, so keep a reference to it (a small slot class).
    - A limit: a close that is not the double's own disconnect reaches the wait only after something called `receive()` after connect.
    Take it at the joined set's pin lane, or after it.
  timestamp: 2026-12-10T15:30:56.759509+00:00
- actor: wballard
  id: 01m9n4ac572rz9bhhgd97t901y
  text: 'Lane tests: left open. The pin swift-sdk 071ef766 holds the server fix (1d52968, the first GET gets the early server messages; 4db6a0f). A test needs a loopback HTTP MCP server with a gate before the event stream: Multitool''s MCPTestServer has LoopbackHTTPServer (beforeEventStream gate, URLProtocol based), but MCPComposition.httpTransportFactory builds HTTPClientTransport over URLSessionConfiguration.ephemeral with no seam for protocolClasses, so the composition cannot connect to the loopback. Needs a seam (a transport factory or protocol classes in the session configuration of MCPComposition) first.'
  timestamp: 2026-12-12T12:40:49.063020+00:00
- actor: claude-code
  id: 01m9p05sftk39kgzdjxd0egmms
  text: 'Lane mcpset, landed c877e096 (partly). DONE: the seam MCPComposition.HTTPConfiguration (agent.useMCPHTTPConfiguration, ScriptedPromptFixture.make(mcpHTTPConfiguration:)) routes an http MCP server to Multitool''s LoopbackHTTPServer; HTTPElicitationTests.anElicitationBeforeTheEventStreamIsOpenGetsItsAnswer holds the event stream until the first tools/call arrives and the call ends with the person''s answer (green). The pin of swift-sdk is 071ef766 (main) and no commit id was sent, so no pin move. LEFT: the old-SDK test (the event stream never opens, a cancel of the prompt must end the call). A test with Rig(releasesEventStream: never) hangs in ScriptedPromptFixture.make before any HTTP request, 100% reproducible, while the same rig with the release passes and a probe test that only builds and closes the rig passes: cause not found (idle threads, no CPU; looks like a lost continuation in agent start, not in the MCP code). Needs a person or a next lane to find it; then add the test (body: prompt, wait for the tools/call, session/cancel, expect idle cancelled).'
  timestamp: 2026-12-12T20:47:39.002699+00:00
- actor: wballard
  id: 01m9p6221ysv0agx9vz84qps56
  text: 'lane mcp: started'
  timestamp: 2026-12-12T22:30:28.158403+00:00
- actor: claude-code
  id: 01m9qggchyzeaxqavsjs2jeph9
  text: 'mcp2 lane started: running aCancelEndsAnElicitationThatNeverArrives (HTTPElicitationTests) with a 600 s timeout.'
  timestamp: 2026-12-13T10:52:17.854917+00:00
- actor: claude-code
  id: 01m9qk25hb0z4ehqrz87x10edz
  text: 'mcp2: findings so far. (1) The old-SDK cancel test never saw its call because its check read the body as "tools/call", and the client writes "tools\/call"; the test now parses the JSON. (2) The old-SDK server is now played by a transport double that drops each elicitation/create (QuestionDroppingTransport). (3) Separate fault: the first agent (ScriptedPromptFixture.make -> makeStubAgent, model load spans enter, never exit; process fully idle in `sample`) hangs when a LoopbackHTTPServer was started before it; one agent made before the loopback start avoids it. Cause not found yet; test helper has a marked workaround. Run in progress: HTTPElicitationTests, MCPSessionDisconnectTests, MCPConnectEndTests with a 300 s timeout.'
  timestamp: 2026-12-13T11:36:57.643252+00:00
- actor: claude-code
  id: 01m9qkpv9f5bq75j59prv31r7g
  text: 'Landed 5e1d1d25: aCancelEndsACallWhoseQuestionNeverArrives (QuestionDroppingTransport plays the old-SDK server; the call check parses the JSON, since the wire has tools\/call); anElicitationBefore... waits for the result by mail (idle with result, or 2 idles). LEFT OPEN: the hang you named. Evidence: first agent of the process, made after LoopbackHTTPServer.start(), hangs in makeStubAgent (3 model.load spans enter, none exit; `sample` of the helper: all threads idle, no cooperative thread, main thread in CFRunLoop). A control suite (MCPServerStatusReportTests) with no loopback is fine, and one agent made BEFORE the loopback start removes the hang (marked workaround makeAgentBeforeTheLoopback in HTTPElicitationTests). Tried: print bisect (stalls inside makeStubAgent, before ''stub agent made''); read LoopbackHTTPServer (process-wide ConcurrencyGate held from start() to stop(); no use of it in the agent code found). Not tried: a debugger on the suspended tasks; reading Router model-load code for a process-wide lock shared with the loopback gate. Test cause needed before the workaround can go.'
  timestamp: 2026-12-13T11:48:15.279650+00:00
- actor: wballard
  id: 01m9qmhgj3wt15gr7kba3y9dsj
  text: 'Closed as not reproducible. Fixed: (1) the cancel test searched tools/call but the wire writes tools\/call (now parsed as JSON, test aCancelEndsACallWhoseQuestionNeverArrives with QuestionDroppingTransport); (2) anElicitationBeforeTheEventStreamIsOpenGetsItsAnswer assumed one idle (a call that opens a question now answers pending at once; the result comes as mail). The hang in makeStubAgent after a LoopbackHTTPServer did not reproduce in 5 runs on m5u1 (lane hangrepro; Extras found no blocking primitive in model.load and closed its card). In the product the first model load always comes before any HTTP MCP connect (RoutedACPAgent.init resolveResident, then session/new createSession), so a person cannot meet it. The tests keep the marked workaround makeAgentBeforeTheLoopback (card v2cjdg4) so full runs stay stable. REOPEN IF: a process hangs on a named Mac: send sample <pid> 5 taken while hung, the pins, stub or real load, and what else ran in the process.'
  timestamp: 2026-12-13T12:02:49.027544+00:00
- actor: wballard
  id: 01m9r50k3smkjv1k069atf4ban
  text: 'Note for the next reader of the model-load logs (2026-12-13): the reading ''the decision model load never reaches StubModelLoader.loadLLM, a lost wakeup in the pool'' was WRONG. Extras reproduced the two PromptFollowUpTests hangs in a scratch copy: all three loads finish, init returns, the prompt posts its question; the test sits in its own clock.waitForSleepers inside askInTheBackground: since the settle-wait change (Extras 23808f5) a run that waits on an open question ends its settle wait at once, so no settle sleeper registers on the ManualRunClock; tools.shell.run asks nothing, so it still settles on the clock (that is why the script text mattered). The debug lines misled because the load spans for the embedding and decision models are printed when the loads start, and the last ''enter FoundationModelsExtras.model.load'' line is also the last model line of a passing stub run: a model-load line is NOT evidence of a pool hang. The earlier ''first agent hangs after a loopback HTTP server'' (workaround makeAgentBeforeTheLoopback) may have had the same cause: lane poolhang checks.'
  timestamp: 2026-12-13T16:50:40.377144+00:00
- actor: wballard
  id: 01m9rhxg9q758vne74c9k9xmnf
  text: 'Landed 4b6ecb19: makeAgentBeforeTheLoopback removed; HTTPElicitationTests|MCPSessionDisconnectTests|MCPConnectEndTests passed 3 of 3 runs (18 tests each). The hang was the same stale settle-sleeper wait (Extras 23808f5), not a model-load fault.'
  timestamp: 2026-12-13T20:36:10.679650+00:00
position_column: done
position_ordinal: ffffffffffca80
title: An elicitation in the first call to an HTTP MCP server does not hang
---
## Why
Found by Multitool (coordinator, 2026-12-06). In the SDK fork `swift-sdk`, a request of an MCP server (an elicitation) can come before the GET event stream of `HTTPClientTransport` is open. The server transport then stores the request and never sends it, and the call never ends. We give a plain `HTTPClientTransport` to `MCPServer` in `MCPComposition.httpTransportFactory`, so we have this gap with each server that uses the transport of this SDK.

## Waits for
The commit id of `swift-sdk`. The card is on the board of that repository, and the FoundationModelsACP session corrects the server side there. The coordinator sends the id. Our pin is dbea7021.

## Work
- [ ] Move the pin of `swift-sdk`, and check that no other pin moves.
- [ ] A test with a real HTTP test server of this SDK: the first tool call after a connect asks the user with an elicitation, and the call ends with the answer. Use a gate so that the request comes before the event stream is open. Use no time.
- [ ] The correction is on the server side, so a server with an old SDK can still hang. Test that a cancel of the prompt ends such a call, and write the result on this card.
- [ ] The full `swift test` is green. #bug