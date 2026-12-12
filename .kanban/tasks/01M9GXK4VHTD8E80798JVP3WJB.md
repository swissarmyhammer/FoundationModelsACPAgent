---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gz9c5gd1645715kgsrnjmz
  text: 'ACPClient step5-one-endpoint 0d7b6b2e (on ACP d1dfbe87; 1052 tests) already uses these names on `sah`, from Multitool 1234ed44, with NO session id (server scope): `query { sessions { cursor } }` and `subscription($after: String) { sessionsChanged(after: $after) { added changed removed } }`. A refused subscription and STORE_NOT_BOUND end its follow. So our `sessions` group must be SERVER scope in the start composition and keep those names; test it against a real agent. Note main''s TerminalEntry.bytes now throws. Pin this ACPClient head at the next step-5 pin move.'
  timestamp: 2026-12-10T21:55:55.696041+00:00
- actor: claude-code
  id: 01m9gz9wqnmvg145zvcpw10sbm
  text: 'CORRECTION of the id above: the ACPClient head is 0d7b6b0a57ebddcc2fb8ffecf98afde7fdc372b8 (not 0d7b6b2e). If our head answers SESSION_REQUIRED or STORE_NOT_BOUND, the client just ends the follow; nothing breaks.'
  timestamp: 2026-12-10T21:56:12.661941+00:00
- actor: claude-code
  id: 01m9h7pdfg9hw57r4frwmax657
  text: |-
    ### implement — changed
    - evidence: commit 7d474efa on lane/step5 (pushed). The agent holds `sessionsEndpoint` (SessionsGraph of its directory) and gives its group with the agent's own groups. New suite TunnelSessionsTests (4 tests; 3 seen red with STORE_NOT_BOUND): cursor query with no session before the first session; `sessionsChanged` subscription with no session gets the first session in `added`; a user rule denies `sessions { trash }` with no session; an unknown caller is refused (UNKNOWN_CALLER).
    - field names for ACPClient (unchanged): `query { sessions { cursor } }`, `subscription($after: String) { sessionsChanged(after: $after) { added changed removed } }`.
    - next: review (with the step-5 branch).
  timestamp: 2026-12-11T00:22:51.632454+00:00
- actor: wballard
  id: 01m9n258k81jb5j9zab3ft9nxk
  text: 'The agent serves the sessions group at server scope: cursor and sessionsChanged work with no session; the gate still refuses an unknown caller. Commit 7d474efa, suite TunnelSessionsTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:03:04.424079+00:00
position_column: done
position_ordinal: ffffffffda80
title: 'The sessions endpoint is served with no session: ACPClient''s lists follow changes before the first session'
---
Asked by ACPClient (its card ^18enm2r, 2026-12-10). Serve the `sessions` GraphQL endpoint at SERVER scope in `agentGraphQLEndpoints`, so that `_sah/graphql/endpoints`, `_sah/graphql/execute` (`query { cursor }`) and `_sah/graphql/subscribe` (`subscription($after: String) { changes(after: $after) { added changed removed } }`) work with NO sessionId, before any session exists. Today we serve it only while a session is live, so a window that shows only the session and Trash lists does not follow changes made elsewhere. No new wire type.
Under step 5's one `sah` endpoint it is a server-scope group: when it is built, send ACPClient the field names.
Check the gate and the viewer rules apply the same with no session (a mutation from an unknown caller stays refused).