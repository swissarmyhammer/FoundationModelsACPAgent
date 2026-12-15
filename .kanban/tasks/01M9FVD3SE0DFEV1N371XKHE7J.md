---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9g6k2p0fajw7ee9zvg2tq45
  text: 'Kanban main 986afa0c: kanban group name hints (a far guess such as Task.description or Mutation.removeTask gets the real name in extensions.correction); the change log has no 1024 bound (a cursor it cannot resume gets RESYNC_REQUIRED with read-again steps). Pins unchanged (Extras 2ba803a0, Multitool a7a795e6). Take it at the next Kanban pin move. KanbanHost.close() is still in review (card 30w4z4s).'
  timestamp: 2026-12-10T14:44:19.264431+00:00
- actor: wballard
  id: 01m9n3t8bbrhzgp6g6b6hmaqww
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:00.875665+00:00
- actor: wballard
  id: 01m9n6cmctsnkpx4vj7s2gvh5x
  text: 'secrets lane: nothing in this card is secret-address or item-rule work; the MCP tags part landed in 3bbdb34a (ka82wzy). Left open for its other parts (progress line, notice codes for the app).'
  timestamp: 2026-12-12T13:17:00.186317+00:00
- actor: wballard
  id: 01m9p766b04n0dfwz5tjbvbv23
  text: 'Status: (1) tags: done, 3bbdb34a with MCPServerTagStorageTests. (3) ARCHITECTURE note: section ''Schedule firings and the agent of a session'' exists. (2) item F, the progress line before the judge call: WAITS on Rules: RuleChecker/RuleGate (pin 67e3c0d5) has no observer before the judge call (only records after), so we cannot know the rule ids or the judge LOAD ahead of the verdict. Need from Rules: a before-judge callback with rule ids and whether the judge model must load. Also open: tell TestudoApp the codes MCP_SERVER_EDITED/DISABLED/TRASHED (another repo; waits on watcher/one merge).'
  timestamp: 2026-12-12T22:50:12.192205+00:00
- actor: wballard
  id: 01m9qgdc5gkmkamhspfpsnzdty
  text: 'PARTLY LANDED on main: tags 3bbdb34a, ARCHITECTURE.md section e81e82c5. LEFT OPEN: the judge progress line ''Checking the rules'' does not exist; it needs a Rules API (progress callback with the judge candidates) because Rules builds the subject internally. Waits on Rules. TestudoApp codes are in another repo.'
  timestamp: 2026-12-13T10:50:39.152133+00:00
- actor: wballard
  id: 01m9qgsck80238yptap2wagfbz
  text: 'Last item done: /tmp/sah-shared/acpagent-breaks-for-the-app.md (36 breaks, 7fc77ca7..cf5c8d9d), sent to testudoapp-30.'
  timestamp: 2026-12-13T10:57:12.808066+00:00
position_column: done
position_ordinal: ffffffffffc380
title: 'Leftovers of closed cards: MCP server tags lost; progress line; ARCHITECTURE note'
---
From the triage (2026-12-10), work left inside cards that were closed as done: (1) from ^zjbkcwk: the MCP server settings storage drops server TAGS, so a tag is lost at the next read (a test: write a server with tags, read it back); (2) from ^bvb4ck3: item F (the progress line) is not done (read ^bvb4ck3 for F); (3) from ^mjb8t4v: an ARCHITECTURE.md note is left. Also: tell TestudoApp the new codes of ^zwscner (MCP_SERVER_EDITED, with MCP_SERVER_DISABLED and MCP_SERVER_TRASHED) when watcher/one merges.