---
comments:
- actor: wballard
  id: 01m9hg310fy6mmkpywjfywdp8j
  text: '3. (Multitool, 2026-12-10) Selection depth 100 is NOT safe: in a debug build a 100-deep document still kills the process through the engine''s validate (GraphQL 4.4.0 compares OperationDefinition structurally, one frame per level; a 544 KiB cooperative stack ran out near level 51). Multitool is measuring a safe number; change GraphQLDocumentLimits on the app line and main when it comes. Not a regression: the earlier pins have no limit at all.'
  timestamp: 2026-12-11T02:49:33.455867+00:00
- actor: wballard
  id: 01m9n2x1nzs71bztprqandp35s
  text: 'Lane rules (2026-12-12): picked up on main 7fc77ca7, worktree FoundationModelsACPAgent-rules, branch lane/rules. Reading the code first; a landing comment follows.'
  timestamp: 2026-12-12T12:16:03.775060+00:00
position_column: todo
position_ordinal: ffb780
title: 'Overlap pre-check: two small follow-ups from the review of cf328618'
---
Review verdict SHIP. Not blocking:
1. The value-depth limit does not bound the engine's printing cost when a string is long: {__type(name:[[[[[[[[[["<1 MB>"]]]]]]]]]]){name}} is about 1 GB of string work (several seconds). A byte limit with a named source would close it, or Extras' engine fix.
2. GraphQLDocumentLimits.swift says that releasing 100,000 comment tokens overflows the stack. The compiled Token deinit of GraphQL 4.4.0 releases the chain in a loop, so the sentence is probably false: measure it, or remove the sentence (keep the comment counting).