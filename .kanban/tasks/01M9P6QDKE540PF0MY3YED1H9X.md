---
comments:
- actor: claude-code
  id: 01m9vwhs3xedcrw0gf3vnk9fzx
  text: 'Closed by the coordinator''s drive to done, 2026-12-14: parked for good. No real permission source exists in production (only the stub script backend produces a permission wire call), so there is nothing to open or close on the run plane. Reopen when one exists.'
  timestamp: 2026-12-15T03:39:44.125086+00:00
position_column: done
position_ordinal: ffffffffffcd80
title: A real permission source opens and closes its request on the run plane
---
When a real permission source exists, the relay opens and closes the permission request on the run plane (needs a public seam on RoutedSession). Today only the stub script backend produces a permission wire call, so none can open in production; questions already end the settle wait as elicitations. Decided by the coordinator 2026-12-12.