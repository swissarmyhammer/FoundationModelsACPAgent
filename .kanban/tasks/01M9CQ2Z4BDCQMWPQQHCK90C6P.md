---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffff9e80
title: Two SubagentAnnouncerTests assert before the gate opens
---
Found in lane hc9q8th's measure run under load: `SubagentAnnouncerTests.aGateTakenAfterTheAnnouncementIsOpen` and `aSessionRegisteredAgainGetsTheSameOpenGate` fail: the test waits for the outlet delivery, but `complete()` opens the gate AFTER that delivery. Fix: assert after `await announcer.stop()` (or wait for the gate's own open event), so the order is fixed; a red step that holds `complete()` between the delivery and the gate open. (The third failure of that run, theSessionIsLookedUpOnceWhenTheDirectoryFindsIt, is fixed on main by r3djjq7.) #tests