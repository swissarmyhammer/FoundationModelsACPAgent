---
comments:
- actor: wballard
  id: 01m9n24de2z39amtr9dtg6937j
  text: The FolderWatch pin contains 8b999c7b (main has 006e9b47); no wrapper of the event service exists on main, so nothing else is needed. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:02:36.610912+00:00
position_column: done
position_ordinal: ffffffffd880
title: 'After the step 5 window: pin FolderWatch 8b999c7b (adding a folder costs one marker)'
---
FolderWatch main 8b999c7b8f44b381cda6d56de6dc8a1cde474f5b: adding a folder costs one marker and one rescan, however many are watched (fixes the stall of runs with thousands of watches; may let full runs drop the width-4 limit). Take it AFTER the step 5 window (keep 0a41fca1 for the round). When taken: a test that waits for a .live batch after ANOTHER folder's add must change; a StoppableFolderEvents wrapper around SystemFolderEvents, if one exists then, must forward hasEventLog(onDevice:).