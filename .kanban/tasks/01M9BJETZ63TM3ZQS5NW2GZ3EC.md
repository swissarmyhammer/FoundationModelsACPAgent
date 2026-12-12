---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9bngqgs2n646jtwh227e2r4
  text: 'HELP CARD (self-contained). FILES: test support only: the root of `makeResolvedDirectory` / `AgentHomeFixture` (Tests/FoundationModelsACPAgentTestSupport and Tests/.../Support), where the fixed `/private/tmp/acpa-tests` comes from. ACCEPTANCE: the test root holds the user id (for example `acpa-tests-<uid>`, as CodeContext''s `...Tests-501`), so two accounts on one Mac never share it; a small test checks that the root path contains `getuid()`; a filtered run of a few suites that make folders (SessionListTests, AgentHomeFixture users) passes on the remote Mac. Base: origin/main; branch `help/w2gz3ec`.'
  timestamp: 2026-12-08T20:28:58.777804+00:00
position_column: done
position_ordinal: ffffffff8e80
title: 'Test folders: a per-user or unique folder in place of the fixed /private/tmp/acpa-tests'
---
From the remote Mac fault (2026-12-08): on m3u1 `/private/tmp/acpa-tests` belonged to the `runner` account while a run of the old account was still at work there, so one of the two could not write ("You don't have permission to save the file … in the folder acpa-tests"). A fixed folder in /private/tmp for tests is shared by each account and each parallel run of a Mac. Change the test support (the `makeResolvedDirectory` root / `AgentHomeFixture`) to a folder with the user id or a unique name, as CodeContext's `...Tests-501`. Not urgent (the coordinator's hint). #tests