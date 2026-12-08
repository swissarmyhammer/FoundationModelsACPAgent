---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9ayrbj2j97ya010ejr50vr4
  text: 'Router accepted (card ^72berpc there, with ^snydnn8 public `SessionDeletionError`): `SessionDeletionHost.deleteHostFiles(of sessions: [SessionSummary]) async`; summaries read before the delete, with `workingDirectory`; only the deleted sessions, oldest first, with their children. Router sends the main id.'
  timestamp: 2026-12-08T13:51:11.426187+00:00
position_column: done
position_ordinal: ffffffff8a80
title: Empty Trash through any path deletes the snapshot timeline (Router deleteHostFiles with summaries)
---
Coordinator decision D1 (2026-12-08). Today `SessionDeletionHost.deleteHostFiles(of ids:)` runs after the index.md files are gone, so the host cannot find the working directory (the snapshot key) of a session that did not run in this process. Lane H's interim: our ACP `emptyTrash` reads the keys before the delete; an Empty Trash through the Multitool sessions tool (or any other path) keeps the snapshot timeline. Asked Router (foundationmodelsrouter-80) for `deleteHostFiles(of sessions: [SessionSummary])` with the summaries read before the delete. When it lands: move the snapshot-timeline delete into the deletion host, remove the interim read, and add a test that an Empty Trash through the sessions tool deletes the timeline. Related: ^618h1fj, ^q293d42. #step-3-followup