---
assignees:
- claude-code
position_column: todo
position_ordinal: ac80
title: The documents say that each connection can call each method on a session
---
## Why
Decision of the user (2026-12-07, through the coordinator): "Keep it as today". Each connection that knows a session id can call each ACP method on it (`session/prompt`, `session/cancel`, `session/close`, `session/delete`, `session/set_config_option`, `session/fork`). There is no owner check on an inbound request, also not for an `external` connection and not for a nested session. A read at c8ec3a05 found this, and the documents must say it as a decision, not as a gap.

## Work
- [ ] ARCHITECTURE.md and the README say the rule with its date: who can call (each connection with the session id), and who gets the traffic (the owner; D11, D120 c).
- [ ] Say the effects: after a take, the old owner can still prompt, cancel, close, delete and fork the session, and a fork copies the later turns of the new owner.
- [ ] The comments at `Agent/ConnectionTable.swift:308` and `Agent/SessionResume.swift:188-192` say that the rule is only for outbound traffic.
- [ ] No code change.