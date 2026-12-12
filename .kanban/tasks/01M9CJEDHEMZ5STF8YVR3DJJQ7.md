---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9cjeyvmsb4bg76dhrfnajv2
  text: 'Facts (Kanban''s helper): the test is in Tests/FoundationModelsACPAgentTests/SubagentAnnouncerOutputTests.swift; it failed with lookups 2 (expected 1), at about 25 s per test on a loaded machine; it passed alone. 25 s per test is itself a fault to look at (what does the test wait on under load?).'
  timestamp: 2026-12-09T04:54:49.460495+00:00
position_column: done
position_ordinal: ffffffff9880
title: theSessionIsLookedUpOnceWhenTheDirectoryFindsIt fails in a related-suite run and passes alone
---
Seen by Kanban's helper (card 3qqc60w, filtered remote run of the related suites, 213 tests): 1 issue in `theSessionIsLookedUpOnceWhenTheDirectoryFindsIt`; it passed alone; it uses neither message projector. The user's rule: no repeat runs to find a flaky test. Read the test: it counts directory lookups, so a shared directory or a lookup of another test in the same process can add one. Make it deterministic: a directory of its own (a counting seam owned by the test), or count only lookups of its own session id; no sleep, no time limit. Show that the count cannot see another test's lookup (a red step with a second lookup from a parallel task of another session). #tests