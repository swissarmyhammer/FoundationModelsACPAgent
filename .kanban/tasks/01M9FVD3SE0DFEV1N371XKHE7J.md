---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9g6k2p0fajw7ee9zvg2tq45
  text: 'Kanban main 986afa0c: kanban group name hints (a far guess such as Task.description or Mutation.removeTask gets the real name in extensions.correction); the change log has no 1024 bound (a cursor it cannot resume gets RESYNC_REQUIRED with read-again steps). Pins unchanged (Extras 2ba803a0, Multitool a7a795e6). Take it at the next Kanban pin move. KanbanHost.close() is still in review (card 30w4z4s).'
  timestamp: 2026-12-10T14:44:19.264431+00:00
position_column: todo
position_ordinal: ff9d80
title: 'Leftovers of closed cards: MCP server tags lost; progress line; ARCHITECTURE note'
---
From the triage (2026-12-10), work left inside cards that were closed as done: (1) from ^zjbkcwk: the MCP server settings storage drops server TAGS, so a tag is lost at the next read (a test: write a server with tags, read it back); (2) from ^bvb4ck3: item F (the progress line) is not done (read ^bvb4ck3 for F); (3) from ^mjb8t4v: an ARCHITECTURE.md note is left. Also: tell TestudoApp the new codes of ^zwscner (MCP_SERVER_EDITED, with MCP_SERVER_DISABLED and MCP_SERVER_TRASHED) when watcher/one merges.