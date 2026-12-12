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
position_column: todo
position_ordinal: 9f80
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