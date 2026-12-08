---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9axp948jrh3sa3hdz271w34
  text: '`KanbanHost.purgedFiles(inFolder:)` is on Kanban main dd8b30b (code at 69cc748). Lane H pins Kanban origin/main, so it may already have it; do the doctor row after lane H.'
  timestamp: 2026-12-08T13:32:34.824025+00:00
position_column: todo
position_ordinal: d380
title: 'Doctor line: kanban files that Empty Trash removed are on disk again'
---
The coordinator decided: Kanban gives the call, our doctor prints the line, Kanban prints nothing. Kanban API (branch lane/T2 7d62ba9, in review; Kanban sends the main id): `KanbanHost.purgedFiles(inFolder folder: URL) async throws -> [URL]` gives the node log files that `emptyTrash` removed but that are on disk again (for example after a late sync from another Mac); [] for a folder with no `.kanban/` or no such files. Our part: a doctor row for the working folder (proposal: warning, category "kanban", the count and the paths, and what to do: empty the Trash again). Needs the Kanban main id and a Kanban pin move (Kanban must compile against the Extras of that time). #doctor #step-3-followup