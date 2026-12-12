---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffff9580
title: An export of a closed fork gives noHistory
---
## Why
Found during ^61z6qzq. A fork records in the folder of its source: `<root>/<source>/<fork>/`. `RouterSessionDirectory.summary(of:)` reads only the sessions at the top of each recording root (`RecordedSessions.listedEntries()`). So a fork that is not live has no summary, and `RoutedACPAgent.exportedHistory(of:summary:)` gives `noHistory`. A resume of the same fork works, because it reads the transcript tree.

## Work
- [ ] Test first: close a fork, open a second agent over the same folder, and export the fork. Expect the history that a resume of the fork restores.
- [ ] Decide with the Router owner: a summary of a nested recorded session in `summary(of:)`, or another way to find the folder of the fork.