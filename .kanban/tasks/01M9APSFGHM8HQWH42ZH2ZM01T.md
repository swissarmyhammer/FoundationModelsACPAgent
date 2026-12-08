---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9aq2djtgwwt51jsrn3423y6
  text: 'Registry (2026-12-08): (c) already on main: `SearchPage.unknownKeys` and `SearchGroupPage.unknownKeys`; for two searchers a key is unknown when it is in both lists, so remove our extra limit-0 search. (a)/(b) new API on a registry card (after its SessionSummary and cursor lanes): each hit gives `matchedKeys: [String]`, and SearchPage/SearchGroupPage give `total`. The session keys (agent, agent.id, agent.name, ...) come in `SearchableSession`, a wrapper of SessionSummary; map a page with `Page.map`. The registry sends the commit ids.'
  timestamp: 2026-12-08T11:36:52.570119+00:00
- actor: claude-code
  id: 01m9aqneh07dtbtkajrb1fq43f
  text: 'Registry main 26fcbdd (pushed): `SearchableSession(_ summary: SessionSummary)` wraps a summary; `id` = the ULID text; map a page back with `Page.map`. Keys: id; name and title; agent (matches agent.name OR agent.id), agent.id, agent.name; workingDirectory; tags; kind, state, origin; parentID; startedBy; created; updated; pinnedAt; lastUsedAt; trashed. The long texts are not keys: keep them in our own search item. Shared helper for a reference to another noun: `SearchMetadata.noun(_ noun: String, id: String, name: String?) -> [String: MetadataValue]` gives `<noun>.id`, `<noun>.name` and `<noun>` = [id, name]. USE THESE in place of our own `agent` key of `TranscriptSessionMetadata`; we give the display name of the agent to the summary. This needs the registry pin move (with the Extras move of lane H).'
  timestamp: 2026-12-08T11:47:16.128934+00:00
- actor: claude-code
  id: 01m9ayrcyzwxnwwh48pvgcrfrv
  text: 'Multitool (coordinator Q-T1): the archived names stay until step 3, then all go together: the search request key `archived:` becomes `trashed` at step 3, with `ARCHIVED`/`archivedAt`. Multitool card 01M9APSJ1KB087APV8G7AH429Q removes the first search port `search(SessionSearchRequest)`; its request type may go before then: then delete our `firstPortRefused`.'
  timestamp: 2026-12-08T13:51:12.863263+00:00
- actor: claude-code
  id: 01m9b2emftzt4akpk5nfqegm10
  text: 'Registry main d498023 (only API added, 482 tests): (a) `SearchHit.matchedKeys: [String]` (sorted): the key of each query/filter test the hit passes (`#bug` → `tags`) and each short text a query word finds (`id`, `name`); a test under "not", `not:key` and the default query give none; a long-text-only match gives []. Use it: show "matched: name" when the snippet has no marked word. (b) `SearchPage.total` / `SearchGroupPage.total`: the count of the matches of this page and each page after it (first page = all matches; a count, not a score; in searchGroups it counts matches, not groups): DROP our second `searchGroups` call that counts (Find Next Hit). (c) `unknownKeys` already there: drop our extra limit-0 search. Also 136be3b: `list: PageList?` on search and searchGroups; a cursor of another list throws SearchCursorMismatch (INVALID_CURSOR). Take at the registry move (lane H bumps the registry to e090360+; d498023 if it is the head).'
  timestamp: 2026-12-08T14:55:47.194896+00:00
position_column: todo
position_ordinal: c780
title: Search keys agent.name and agent.id for the agent of a session
---
The user's decision (2026-12-08, F5): "name -- call it name -- so we can have name, and id". The agent of a session has TWO keys: `agent.name` (the display name) and `agent.id`. Plain `agent:<text>` matches the name OR the id. The session keeps its own `id` and `title`.

Examples: `agent.name:reviewer`, `agent.id:01K…`, `agent:reviewer`.

The session keys come from the registry's `SessionSummary: SearchableMetadata` (the one source; the coordinator tells the registry). Our part: give the display name of the agent where the summary needs it (`TranscriptSessionMetadata` / the summary build). Build it behind one function. Lane F (533052fb) put only the agent id under `agent`.

testudoapp-a4 knows the three forms. Tell it when this is pushed.

#step-3-followup #search