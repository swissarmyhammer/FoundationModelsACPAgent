---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m99a0nt0z59zj0f5rrzndrgv
  text: 'Coordinator, 2026-12-07 (found by Router): two defects of today in `SessionLifecycle.deleteSession`. (a) A delete of a SOURCE session removes `<root>/<id>/`; its forks and sub-agent children record inside that folder, so they go too (breaks D205, "a fork is a top-level session"). (b) A delete of a FORK removes only the host folder `<root>/<forkID>/` (session-tag, session-agent.json); the fork''s recording `<root>/<sourceID>/<forkID>/` stays, so the fork stays listed. Accepted design: the delete moves INTO Router (it knows where a fork records), with a hook for our own files (folder, snapshots, search items, usage); ACP `session/delete` becomes Move to Trash; Empty Trash is the one delete; a fork not in the Trash moves out before its source is emptied. After step 3; Router holds its part on a card.'
  timestamp: 2026-12-07T22:29:29.536704+00:00
- actor: claude-code
  id: 01m99s9n4qeb3mbdqckz31edxq
  text: 'Protocol from AgentViewKit (2026-12-07): FoundationModelsACP `trash-sessions` 6c676b1 (client 4c530b4). Agent side: `ExtensionHandlers.registerTrash(trash:putBack:emptyTrash:)` serves `_sah/session/trash|putBack|emptyTrash`; types `SAH.Trash` (`TrashRequest`, `PutBackRequest`, `EmptyTrashRequest(sessionIds: [SessionId]?)`: nil empties all, [] deletes nothing). Capability `SAH.InitializeMeta(trash: true)`. List: `SAH.TrashFilter.extract(from: request._meta)` → exclude (default)/only/include; mark each trashed SessionInfo with `SAH.Trashed(at:).inject(into:)`. Errors: `SAH.Trash.EmptyTrashError.notTrashed(sessionIds:)` (-32090), `.liveSession(sessionIds:)` (-32091), thrown from a handler (RequestErrorConvertible). Unknown id → -32002 `SessionNotFoundErrorData` (confirmed); an id already in the state succeeds. `session/delete` = Move to Trash on an agent with the capability. Map Router `notInTrash` → NOT_TRASHED, `liveSession` → LIVE_SESSION. Take as the first step after step 3, with Router trash-sessions.'
  timestamp: 2026-12-08T02:56:32.407101+00:00
- actor: claude-code
  id: 01m99sbyqx1wm7v8ps3qwxdzpg
  text: 'Pushed by AgentViewKit (2026-12-07): FoundationModelsACP main = 6c676b1, FoundationModelsACPClient main = 4c530b4 (needs an ACP with 6c676b1). Move both pins (full ids) when this card starts.'
  timestamp: 2026-12-08T02:57:47.774042+00:00
- actor: claude-code
  id: 01m9aq89zzydp6at3hjztw3q3h
  text: 'Extras main 5bf1fa5 has the session Trash. BREAKS our build at the Extras pin move: `SessionState.archived` is now `.trashed`; `SessionSummary.archivedAt` is now `trashedAt` (the old key is not read); archive/unarchive is now trash/putBack/emptyTrash. A Put Back that renames on a name clash sends `factsChanged` between `stateChanged` and `putBack`. Do this card in the same lane as that pin move. (`TranscriptStore.maximumPageSize` goes too: card 6v5sqd5.)'
  timestamp: 2026-12-08T11:40:05.503976+00:00
- actor: claude-code
  id: 01m9ax9nvjcty9nbg12s9h252q
  text: 'Router main 89fdc87d (on Extras 25d493e) has the session Trash. BREAKS: (1) `RouterSessionDirectory.archive(_:by:)`→`trash(_:by:)`, `unarchive`→`putBack(_:by:)`, new `emptyTrash(_ ids: [ULID]?, by:) -> [ULID]` (the one delete; nil = each recorded session in the Trash; deleted ids oldest first, with sub-agent children). (2) `SessionFacts.archivedAt`→`trashedAt` (index.md still reads an old archivedAt). (3) Extras: `SessionState.trashed`, `SessionSummary.trashedAt`, events `.trashed/.putBack/.deleted`, error `.trashedSession`. (4) `SessionQuery.trashed` default false. (5) NEW REQUIRED `SessionUsageStore.removeUsages(of:) throws` for our conforming store. (6) New `SessionDeletionHost.deleteHostFiles(of:)` via `RouterSessionDirectory.use(deletionHost:)`: delete our own files (host folder, snapshots, search items) there. (7) `emptyTrash` errors before any delete (unknownSession, notInTrash, liveSession; plan errors, card snydnn8 makes them public); after a partial delete the gone ones still get `.deleted`. (8) Put Back renames on a clash: `.stateChanged`, `.factsChanged`, `.putBack`; keeps updatedAt. (9) Send to a trashed session: receipt note "trashed"; audit keys session.trashed_by / put_back_by / deleted_by. Router: the two delete defects of card ^v9d0w61 are now fixable on this API.'
  timestamp: 2026-12-08T13:25:41.874804+00:00
- actor: claude-code
  id: 01m9ay7mv751p3ss5nq2q3w86b
  text: 'Lane H (2026-12-08), work in progress in the main tree on lane/H. Written (not built yet): `session/delete` = Move to Trash (`moveToTrash`: tear down our table entry, then `RouterSessionDirectory.trash`); new `Agent/SessionTrash.swift` serves `_sah/session/trash|putBack|emptyTrash` (registered with the tunnel handlers of each connection), `SAH.InitializeMeta(trash: true)`; `session/list` reads `SAH.TrashFilter` (exclude default) and marks each trashed `SessionInfo` with `SAH.Trashed`; `AgentSessionDeletionHost` → `deleteHostFiles(of:)` deletes `<root>/<id>/` host folders (fixes defect (b): the host folder of a deleted fork), the transcript search items, the content catalog record and the snapshot timeline. Router errors map: notInTrash → NOT_TRASHED, liveSession → LIVE_SESSION, unknownSession → -32002 with `sessionId` in data. FINDING: `SessionDeletionHost.deleteHostFiles(of: [ULID])` gets only ids, after the `index.md` is gone, so the host cannot find the working directory (the snapshot key) of a session that did not run in this process. Work-around: the ACP emptyTrash reads the keys of the trashed records before the call; a delete through another caller (Multitool sessions tool) keeps the timeline. Shared API proposal: `deleteHostFiles(of sessions: [SessionSummary])` or the working directory of each id. BLOCKER: Multitool main 3485afdd does not compile against Extras 25d493e (SessionsGraphTypes/Pages/Mutations/Changes still name `.archived`, `archivedAt`, `archivedSession`); a Multitool session adopts the Trash on branch `session-trash-pin` (not pushed).'
  timestamp: 2026-12-08T13:42:03.879408+00:00
position_column: done
position_ordinal: ffffffff8b80
title: 'The Trash: each removable thing goes to the Trash; Empty Trash is the only delete'
---
## Decisions of the user (2026-12-07), for AFTER step 3
- Each thing that can be removed gets the Mac metaphor of a Trash: `trash <noun>` with `remove`, `delete`, `rm`, `del` as aliases; `restore <noun>`; `empty trash`, the only delete; the list filter `is:trashed`.
- For a session, "Archive becomes the Trash": Move to Trash hides the session and keeps it; Put Back returns it; Empty Trash deletes it for good, with its snapshots.
- The ACP method `session/delete` (AgentViewKit's Delete button sends it at once, with no undo) becomes Move to Trash on the agent side.
- An MCP server and a marketplace are hard removes in our settings today; they get the Trash too, in the design of Extras.

## Facts of today (checked 2026-12-07)
- The snapshot timeline of a folder is removed ONLY by `session/delete` (`deleteSession`, `Agent/SessionLifecycle.swift:111` → `removeSnapshotTimeline(of:recorded:)` → `SnapshotStore.remove(sessionKey:)` at :698), and only when no other session of the folder is left. An archive does NOT remove it. With the Trash, that removal moves to Empty Trash.
- `session/delete` today removes the transcript folder, the index record and the search items, with no undo.

## Work
A design to the coordinator first (the noun operations come from the Extras design).