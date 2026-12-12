---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffff9f80
title: 'ACPEventTranslator: a SessionEvent case of Router 32a832e falls to @unknown default (warning)'
---
Build warning on main 73b4dd8d: `Sources/FoundationModelsACPAgent/Agent/ACPEventTranslator.swift:357:5: warning: switch must be exhaustive` — a new `SessionEvent` case in Router 32a832e (lane K pin) reaches `@unknown default`. Find the case, decide what the ACP client must see for it (a translation, or a named "not sent" with the reason), handle it explicitly, and add a test that the event is translated (or not sent) as decided. No warning may stay. #acp