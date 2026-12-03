---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffd580
title: A restore and a fork send the context use before the first new turn
---
## Bug
The user forked "Thursday Stocks". The gauge showed 0% context use, and after the first turn it changed to 8%.

## Cause
After a restore (session/resume, the restore at launch) or a fork, the agent sends no `usage_update` until the first new turn ends.

## Fix
Send one `usage_update` (used, size, `_meta.sah.contextBreakdown`) right after a restore and right after a fork opens. `used` is the token count of the restored model transcript. `size` is the window of the slot of the profile.

## Acceptance
- [ ] A resume of a recorded session with turns sends a `usage_update` before any prompt. Its `used` is the token count of the restored transcript.
- [ ] A fork does the same.
- [ ] The tests fail before the fix.
- [ ] The full `swift test` passes. Push, and send the sha to the coordinator.