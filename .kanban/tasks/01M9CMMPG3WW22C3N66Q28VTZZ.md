---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffff9b80
title: The stub agent takes about 8 s from its start to the end of its first turn
---
Found in 615bxmz: in ChildDeadlineTests, the `acp-agent-stub` child must start, answer `initialize` and `session/new`, and finish one turn: 8.2 s on the remote Mac (initialize was not answered at 2 s). The user's rule: a long run is a fault to fix. MEASURE first (no guess): stamp the stub process from launch to the `initialize` answer, then to `session/new`, then to the turn end (an environment flag that writes each stage's time to stderr only in a test, or `sample` of the child during the wait); name the slow stage (candidates: the model and profile load of the stub, the tool catalog and skills build, the transcript search index load, the rule book, the folder watches). Fix the slow stage at its cause. A test that the stub answers initialize with no wait on work that the answer does not need. #tests #performance