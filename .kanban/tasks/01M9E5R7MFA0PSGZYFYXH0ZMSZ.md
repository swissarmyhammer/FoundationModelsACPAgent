---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9e5tsejsgdst5ms8ztea5w8
  text: 'Extras branch `gate-required` 5d8fb7e (to Extras main right after the dotfolder watch): `refusesUnknownCaller` is REQUIRED (no default). Our line: Sources/FoundationModelsACPAgent/Agent/GraphQLTunnel.swift:~117 `GraphQLGate.check(…, refusesUnknownCaller: true)`. Extras'' `GraphQLTool` states `true` too. Every other `GraphQLGate.check` call of ours (grep) states it explicitly.'
  timestamp: 2026-12-09T19:52:34.514671+00:00
- actor: claude-code
  id: 01m9fv83w4f2hezd4s4ag49s5m
  text: 'TRIAGE 2026-12-10: READY (on watcher/one) — part (2) and the tests are done on watcher/one only, in 3c074533 (^xh0zmsz): viewer(of:) gives no viewer for a closed connection, the tunnel refuses with UNKNOWN_CALLER, and the code uses refusesUnknownCaller: true. Part (1) is not done: the public API still takes an optional viewer. Watcher/one ModelsGraph.swift:192/215 and SettingsGraph.swift:137/167/193 have `viewer: GraphQLViewer?`; a nil viewer is only refused at run time by KnownCallerGate. The rest is small: a required viewer or a named model-run caller at about 8 signatures and their callers.'
  timestamp: 2026-12-10T11:26:05.700634+00:00
- actor: wballard
  id: 01m9n3tnyd3h9tnexdnaq62dfn
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:14.797089+00:00
- actor: wballard
  id: 01m9n5vx0gfwghha6bmrdh0kfh
  text: 'PARTLY LANDED on main: 9bddb3e7 (part 2, UNKNOWN_CALLER for a closed connection, was on main in 3c074533 with its tests; GateFailsClosedTests asserts the refusal). Part 1: the public execute and subscribe of SettingsGraph, ModelsGraph and the tunnel folder check are requirements of the protocols GraphQLEndpoint and GroupFolderCheck of Extras, which fix viewer: GraphQLViewer? (nil = a model run); I cannot make that REQUIRED inside our package. I added the named value GraphQLCaller (person(viewer) | modelRun) for the entry point of ours: SettingsGraph.execute(sessionDirectory:caller:), and SettingsTool passes .modelRun. LEFT OPEN for the lead: accept this (the gate refuses a nil viewer outside a model run), or ask Extras to make the viewer of GraphQLEndpoint.execute non-optional (an Extras card; a break for all packages).'
  timestamp: 2026-12-12T13:07:51.952630+00:00
- actor: wballard
  id: 01m9n6e179n53h384k1mpb7s35
  text: 'Obsolete: user decision 2026-12-12 (no caller trust, no refusal of a change with no known caller; the GraphQLCaller value from 9bddb3e7 goes with the defense lane).'
  timestamp: 2026-12-12T13:17:46.089057+00:00
- actor: claude-code
  id: 01m9n74448y29g5hpas28e6ksq
  text: 'obsolete: user decision 2026-12-12 (no redundant security; rule event per call). Landed on main 27163f5a (lane defense): KnownCallerGate, UNKNOWN_CALLER, GraphQLCaller and the refusal of a closed connection with UNKNOWN_CALLER are removed. A closed connection now gets NOT_FOUND.'
  timestamp: 2026-12-12T13:29:49.960420+00:00
position_column: done
position_ordinal: ffffffffffa680
title: 'The caller says who it is: no nil viewer in our API, and a closed connection is refused (not `.external`)'
---
Coordinator (2026-12-09), the user's rule "the gate fails closed", from the door audit (card 5j5xn1p):
(1) Our public API takes an OPTIONAL viewer, and nil means "unknown": `ModelsGraph.execute(viewer:)`, `SettingsGraph.execute(viewer:)`, `RoutedACPAgent.modelsEndpoint`/`mcpServersEndpoint`, `CatalogContext.settingsEndpoint`/`modelsEndpoint`, `SettingsTool.call`/`perform`. Make the caller say who it is: a REQUIRED viewer, or a named caller value for "a model run" (taken from its ToolContext), never nil. TestudoApp already passes its viewer (`GraphQLViewer(clientId: "testudo", trust: .userDevice)`).
(2) `ConnectionTable.viewer(of:)` (Agent/ConnectionTable.swift:~421-430) gives a connection with NO row (closed or unknown) the trust `.external`, and since the user removed the external client, `.external` passes each marked field like a person (Extras GraphQLGate.swift:164-165). A call in flight across a close is then treated as the person. FIX: no `.external` fallback: `viewer(of:)` gives nil (or a named "closed connection") for a connection with no row, and the tunnel refuses that call with `UNKNOWN_CALLER` before the endpoint.
WITH: Extras' `refusesUnknownCaller` (a REQUIRED parameter in Extras; 190a058 is after strict), so this goes with our strict branch. Tests: a call on a closed connection gets UNKNOWN_CALLER; each public execute needs a caller; GateFailsClosedTests asserts UNKNOWN_CALLER for every group. #security