---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvanbqdvsk62xmenxasbvm
  text: 'TRIAGE 2026-12-10: READY — no commit names ^khw8n3t on main or watcher/one. Measure on top of watcher/one first: the one-watcher work (^qytf60q) changes who starts the streams, and may already merge the two starts.'
  timestamp: 2026-12-10T11:27:29.143867+00:00
position_column: todo
position_ordinal: fe80
title: The agent makes two stream starts before any session (home, then home with the working directory)
---
Found in lane z45pcx5 (5havsyn): the agent process makes 2 FSEvents stream starts before any session: one for the home folder, then one for the home folder WITH the process's working directory. Each start costs 80–283 ms on m3u1 (up to 1.75 s). Find the two callers (the start.stage spans and a counting fake event service), and make them ONE `watch(folders:)` call with both folders, or start them together so they share one start. Test: an agent start with no session makes ONE stream start. #performance