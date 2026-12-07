---
assignees:
- claude-code
position_column: doing
position_ordinal: '9280'
title: Search, resume and export read a history with one function
---
## Why
Found during ^cajqphe, and accepted by the coordinator (2026-12-06). The search index, a resume and an export can give the same message a different position. `read session` (^rsq4fbr) needs one number for each message. The three cases, with file and line, are in the comment on ^rsq4fbr. They come from reading the code at b05818c4.

This card needs no new pin, so it can start when ^cajqphe is on `main`. `read session` then uses the same function.

## Work
- [ ] Tests first, one for each case: a history file of an earlier build with another order, missing turns and plans, and a history file that is missing or cannot be read.
- [ ] One function reads a history. The search reconcile at launch, a resume and an export use it.
- [ ] A rebuilt history (from the journal) gives new ids to the agent messages and the thoughts. The search index is rebuilt from the same rebuilt history in the same step, so no hit with an old id stays in the index.
- [ ] Write on this card how the code makes that sure, also when the process ends between the two writes. The coordinator asked for this.
- [ ] A read only action (an export or a search) must not change a history file of the user without a reason. Say on this card which action writes.
- [ ] The time of a launch with many sessions: measure it before and after, and write the numbers here.
- [ ] The full `swift test` is green.