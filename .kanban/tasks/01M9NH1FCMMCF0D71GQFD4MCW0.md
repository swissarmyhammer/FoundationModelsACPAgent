---
comments:
- actor: wballard
  id: 01m9nkmx8yxw7tjyq68kvcn4tg
  text: 'Landed on main 2403cbff: stale comment in PromptContent.swift now says the plain read carries no line number (the format plain stays in Multitool; only the hashline format is gone). Pins taken: Multitool 3cd8e78e (includes 939f5ec6/66a9fc11 web page to a file, eaed9b53 find=search, 158c5dd2 no 0700), MetadataRegistry d6b497e, Kanban 178fc06d. README and WebComposition doc: read web answers path, no address guard. No test of the old web cursor or of 0700 on the Multitool folders existed here, so none was deleted.'
  timestamp: 2026-12-12T17:08:42.910655+00:00
position_column: done
position_ordinal: ffffffffffaa80
title: Remove the stale no-hashline-anchor comment in PromptContent.swift (Multitool 646fd337)
---
Multitool 646fd337 removed line anchors, so the comment 'no hashline anchor' in PromptContent.swift is stale: delete it. Also take Multitool 939f5ec6 (a web fetch writes the page to a file; read web has no cursor and answers path), eaed9b53 (find = search), 158c5dd2 and MetadataRegistry d6b497e (trashGroup, additive) in the next pin move.