---
assignees:
- claude-code
position_column: todo
position_ordinal: e480
title: 'Test folders: a per-user or unique folder in place of the fixed /private/tmp/acpa-tests'
---
From the remote Mac fault (2026-12-08): on m3u1 `/private/tmp/acpa-tests` belonged to the `runner` account while a run of the old account was still at work there, so one of the two could not write ("You don't have permission to save the file … in the folder acpa-tests"). A fixed folder in /private/tmp for tests is shared by each account and each parallel run of a Mac. Change the test support (the `makeResolvedDirectory` root / `AgentHomeFixture`) to a folder with the user id or a unique name, as CodeContext's `...Tests-501`. Not urgent (the coordinator's hint). #tests