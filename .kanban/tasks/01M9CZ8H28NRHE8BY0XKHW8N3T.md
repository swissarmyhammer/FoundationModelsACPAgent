---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvanbqdvsk62xmenxasbvm
  text: 'TRIAGE 2026-12-10: READY — no commit names ^khw8n3t on main or watcher/one. Measure on top of watcher/one first: the one-watcher work (^qytf60q) changes who starts the streams, and may already merge the two starts.'
  timestamp: 2026-12-10T11:27:29.143867+00:00
- actor: wballard
  id: 01m9n49bzjc15466wtyw660y0c
  text: 'Landed on main 24d7a9b6. Cause: two sequential watches at the agent start: RuleRegistry.load watches the home rules folder (start 1: [home]); the process rule book then watches the process working folder in the background (start 2: [cwd, home]). Test anAgentStartWithNoSessionStartsOneStream was red first (2 starts, the folders in the message). Fix: RoutedACPAgent.watchRuleRootsTogether makes ONE FolderWatcher.watch(folders:) of the roots of the rules stack of the process before the load; the two later watches join that stream. The shared watch stays until the shutdown (a stop earlier shrinks the stream and the book watch then made a third start: seen in a run). Green.'
  timestamp: 2026-12-12T12:40:16.114860+00:00
position_column: done
position_ordinal: ffffffffff9480
title: The agent makes two stream starts before any session (home, then home with the working directory)
---
Found in lane z45pcx5 (5havsyn): the agent process makes 2 FSEvents stream starts before any session: one for the home folder, then one for the home folder WITH the process's working directory. Each start costs 80–283 ms on m3u1 (up to 1.75 s). Find the two callers (the start.stage spans and a counting fake event service), and make them ONE `watch(folders:)` call with both folders, or start them together so they share one start. Test: an agent start with no session makes ONE stream start. #performance