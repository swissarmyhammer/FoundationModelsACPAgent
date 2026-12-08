---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m99aqj51mn5b1yd24nc8jpnr
  text: 'Answer of the coordinator (2026-12-07, via SnapshotViewKit): an orphan timeline (no session record) is NOT a thing in the Trash. Only `acp-agent snapshots` handles it, and that command prints what it will delete and asks before it deletes.'
  timestamp: 2026-12-07T22:41:59.457276+00:00
depends_on:
- 01M998QVCJHXYHP4BM0Q293D42
position_column: todo
position_ordinal: c180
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