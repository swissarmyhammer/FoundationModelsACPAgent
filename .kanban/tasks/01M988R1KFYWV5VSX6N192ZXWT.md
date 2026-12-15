---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvb4x9ybh0zr38970a25c6
  text: 'TRIAGE 2026-12-10: READY — docs only, not done: ARCHITECTURE.md and README.md on origin/main do not state the rule (each connection with the session id can call each method; the owner gets the traffic), and no commit names ^192zxwt. Size: small. Check first that the security cards ^xh0zmsz and ^m3t79d4 do not change the decision "Keep it as today".'
  timestamp: 2026-12-10T11:27:45.065154+00:00
- actor: wballard
  id: 01m9n3tm6jt0jy4hjnr0mj2kb3
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:13.010686+00:00
- actor: wballard
  id: 01m9n5q0mj1sgxz2rftwtxrzan
  text: 'LANDED on main: 21502b1e (cherry-pick of dde1e2fe from lane/mcp-elicit-docs, adapted: main has no SESSION_HAS_OWNER and no takeSession any more, so the README step of session/resume now says each connection takes each session). ARCHITECTURE.md and README.md state the rule with its date (2026-12-07), the effects after a take, and the comments of ConnectionTable.take and SessionResume say the owner is for outbound traffic only. No code change.'
  timestamp: 2026-12-12T13:05:11.826624+00:00
position_column: done
position_ordinal: ffffffffff9a80
title: The documents say that each connection can call each method on a session
---
## Why
Decision of the user (2026-12-07, through the coordinator): "Keep it as today". Each connection that knows a session id can call each ACP method on it (`session/prompt`, `session/cancel`, `session/close`, `session/delete`, `session/set_config_option`, `session/fork`). There is no owner check on an inbound request, also not for an `external` connection and not for a nested session. A read at c8ec3a05 found this, and the documents must say it as a decision, not as a gap.

## Work
- [ ] ARCHITECTURE.md and the README say the rule with its date: who can call (each connection with the session id), and who gets the traffic (the owner; D11, D120 c).
- [ ] Say the effects: after a take, the old owner can still prompt, cancel, close, delete and fork the session, and a fork copies the later turns of the new owner.
- [ ] The comments at `Agent/ConnectionTable.swift:308` and `Agent/SessionResume.swift:188-192` say that the rule is only for outbound traffic.
- [ ] No code change.