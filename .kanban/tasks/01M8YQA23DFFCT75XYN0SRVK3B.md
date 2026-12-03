---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffda80
title: A restore of a run that its call settled inline gives the live transcript (after Router card 01M8YQ9S7RBKV3W12742XN8S8Y)
---
## Context
With Router 1e44588d, a restore appends the run events of a run that its `runCode` call settled inline (inside the settle grace) as "undelivered" entries. The model already got that result inline. The Router session agreed to count those events as delivered (Router card 01M8YQ9S7RBKV3W12742XN8S8Y).

## Task
Do this after the Router change lands. The Router session sends the sha.
- [ ] Move ACPAgent to that Router commit.
- [ ] In `RestoreChatTemplateTests`, the run of `echo journal` settles inline: check that the restored roles equal the live roles.
- [ ] Add a case with a run that goes to the background and whose mail is not delivered before the close (for example, a run that waits on a named pipe): the live roles are a prefix, and the rest are its run events.
- [ ] The full `swift test` passes. Push.