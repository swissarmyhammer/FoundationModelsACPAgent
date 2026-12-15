---
comments:
- actor: wballard
  id: 01m9nkmwjsdy6d3dx6sx655adw
  text: 'Landed on main 2403cbff: pins Multitool 3cd8e78e (read inbox and Query.inbox removed). No call, schema text or test of Query.inbox / read inbox / tools.sessions.readInbox was in this repo (grep of Sources, Tests, README, ARCHITECTURE: none); the stale comments that named the `inbox` operation (SubagentMessageProjector, ACPEventTranslator, DirectoryMessage and two test comments) now name updateMessage (read: true) of the sessions group. The unread read is { sessions { messages(sessionId:, filter: "not:read", first: 10, after:) { items nextCursor } } } and the mark is updateMessage(input: { id, sessionId, read: true, upTo: true }).'
  timestamp: 2026-12-12T17:08:42.201574+00:00
position_column: done
position_ordinal: ffffffffffa980
title: Use Query.messages with not:read instead of Query.inbox (Multitool 5w4gapn)
---
Multitool removes Query.inbox once ACPAgent uses Query.messages with the filter not:read. Switch our uses (sessions tool, tunnel, docs, tests) to Query.messages(not: read).