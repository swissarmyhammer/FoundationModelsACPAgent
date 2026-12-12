---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m99aqj51mn5b1yd24nc8jpnr
  text: 'Answer of the coordinator (2026-12-07, via SnapshotViewKit): an orphan timeline (no session record) is NOT a thing in the Trash. Only `acp-agent snapshots` handles it, and that command prints what it will delete and asks before it deletes.'
  timestamp: 2026-12-07T22:41:59.457276+00:00
- actor: claude-code
  id: 01m9fvag0hehb1v8dzab84dck3
  text: 'TRIAGE 2026-12-10: READY — items 1-3 are done by the session Trash (a90d068a ^q293d42: Agent/SessionLifecycle.swift:115-155 removes the timeline only in `deleteHostFiles` at Empty Trash, when no other recorded session uses the key; dependency q293d42 is done). Not done: item 4 (`acp-agent snapshots remove` deletes with no list and no confirmation or `--yes`, Sources/acp-agent/SnapshotsCommand.swift:115-180) and item 5 (the Hooks doc comment, sent to Hooks). Small.'
  timestamp: 2026-12-10T11:27:23.665573+00:00
- actor: claude-code
  id: 01m9fxptvgn16a0wg9d2sjjwf7
  text: 'Work item 5 (Hooks, another repository: send to the Hooks session). In FoundationModelsHooks main 35e8810, `Sources/FoundationModelsHooks/Snapshots/SnapshotStore.swift:255-256`, the doc comment of `remove(sessionKey:)` says "The host calls it when the user archives the session, and when the user removes an orphan timeline (D104: there is no sweep at start)." Change it to: "The host calls it at Empty Trash, when no other session of the key is left (a session in the Trash still counts), and when the user removes an orphan timeline with `acp-agent snapshots remove` (D104: there is no sweep at start)." ACPAgent lane D (branch lane/trashed-session) does not change Hooks.'
  timestamp: 2026-12-10T12:09:05.136410+00:00
- actor: claude-code
  id: 01m9fxq79ynh0hp83yd7ew981p
  text: 'DECIDED (coordinator, 2026-12-10): option A. The `snapshots` endpoint stays as it is (no trashed field, no coded error): a trashed session''s timeline stays readable until Empty Trash. SnapshotViewKit takes "trashed" from its HOST, as it takes isClosed: `_meta.sah.trashed.at` on each `session/list` entry. The Hooks doc line ("archives" → Empty Trash) goes to the user (Hooks has no session).'
  timestamp: 2026-12-10T12:09:17.886604+00:00
depends_on:
- 01M998QVCJHXYHP4BM0Q293D42
position_column: done
position_ordinal: ffffffffc580
title: The snapshot timeline of a trashed session stays until Empty Trash; `acp-agent snapshots` says what it will delete before it deletes
---
From SnapshotViewKit (2026-12-07), under the user's Trash decision (see q293d42).

## Facts
- `SessionLifecycle.deleteSession` (:71-115) calls `removeSnapshotTimeline` (:689-705) → `SnapshotStore.remove(sessionKey:)` (Hooks SnapshotStore.swift:269), a removeItem with no undo, only when no other session of the key is left. session/close and the agent start keep the timeline. An archive does not remove it.
- `Sources/acp-agent/SnapshotsCommand.swift:204-219`: removes named keys, or each unrecorded key with --unrecorded, with no list first.

## Work
1. Move to Trash does not call SnapshotStore.remove; Put Back opens the session with its full timeline (a changed work tree gives a "changed while closed" checkpoint).
2. Empty Trash is the only path to removeSnapshotTimeline; the last-session rule counts trashed sessions that are not emptied.
3. A trashed session is still recorded: SnapshotInventory (:173-279) does not list its timeline as unrecorded.
4. `acp-agent snapshots` remove prints each key with its timelineSummary first, and deletes only with a confirmation or `--yes`.
5. Hooks: the doc comment of SnapshotStore.remove (:255-256) names Empty Trash (send to the Hooks session).

Open question for the coordinator: is an orphan timeline a thing in the Trash, or only for `snapshots`?

## Acceptance
- [ ] Move to Trash of the last session keeps the shadow directory; Put Back shows the same checkpoints.
- [ ] Empty Trash removes it; with another session of the key left, it stays.
- [ ] `snapshots --unrecorded` does not list a trashed session's timeline.
- [ ] `snapshots` with no confirmation prints the keys and removes nothing.