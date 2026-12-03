---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffd980
title: The restored context starts with the live transcript (after the Router run-event change)
---
## Context
The Router session (decision of 2026-12-03) will change `ContextRenderer.context`:
1. A run event whose run mail a `.prompt` entry delivered: the render drops its journal entry.
2. A run event whose run mail was never delivered: the render keeps its journal entry, after the last rendered entry.
3. After a compaction checkpoint, the same rule applies.

Now the restore of `RestoreChatTemplateTests` gives `system, tool, tool, tool, user, assistant, tool, assistant`, and the live session has `system, user, assistant, tool, assistant`.

## Task
Do this after the Router change lands. The Router session sends the sha.
- [ ] Move ACPAgent to that Router commit.
- [ ] In `RestoreChatTemplateTests`, check that the live roles are a prefix of the restored roles, and that the other entries are exactly the undelivered run events. Do not check equality.
- [ ] The full `swift test` passes. Push.