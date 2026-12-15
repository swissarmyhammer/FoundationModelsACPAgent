---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9nnghvd98df0p10c5qd87rj
  text: 'Last sample of the same run: 64.8 GiB RSS at 25 min, then the run ended (1546 s, 3860 tests). The peak is about 65 GiB, and the growth is linear, about 2.4 GiB for each minute. Samples (min: GiB): 1: 3.4, 3: 8.7, 5: 12.2, 7: 17.4, 9: 20.4, 11: 24.3, 13: 30.3, 15: 37.5, 17: 42.3, 19: 48.2, 21: 52.8, 23: 58.7, 25: 64.8. No test hung in this run.'
  timestamp: 2026-12-12T17:41:17.293400+00:00
- actor: wballard
  id: 01m9nsjd3ffzpkmwb9te759xkz
  text: 'memgrow: owner = GraphQLSwift never frees a built schema; landed 2ebc9a02, 878aa71a, f2b18980; per-owner table in the lane report; open work in the card of the packages.'
  timestamp: 2026-12-12T18:52:12.271746+00:00
- actor: wballard
  id: 01m9nskh07tgkb7bdqr3fthgyz
  text: 'Done: cause named and fixed on main (2ebc9a02, 878aa71a, f2b18980): GraphQLSwift never frees an SDL schema; one start schema per agent, shared library groups, settings schema once. Full run 3866 tests in 397 s, peak ~6.2 GiB (was 64.8 GiB, 26 min). The per-package schema builds are card 4grxwzc.'
  timestamp: 2026-12-12T18:52:49.031328+00:00
position_column: done
position_ordinal: ffffffffffac80
title: The test process of a full run grows by about 2.3 GiB each minute (Malloc Small, 42 GiB at 17 minutes)
---
Found by lane pins2 on 2026-12-12 in the full run of main 4ec10efb (rebased on 2403cbff, pins4) on runner@m3u1.local, width 4.

Samples of swiftpm-testing-helper (RSS): 3.4 GiB at 1 min, 8.7 at 3, 12.2 at 5, 17.4 at 7, 24.3 at 11, 30.3 at 13, 42.3 at 17 min. The growth is steady, about 2.1 to 2.3 GiB for each minute, and it does not fall.

ONE vmmap -summary at 17 minutes (physical footprint 42.1 GiB, peak 42.1 GiB): Malloc Small 41.9 GiB resident in 10897 regions. Malloc Large 74 MiB, Malloc Tiny 0.3 MiB, the libraries 1.6 GiB, the stacks 1.6 MiB. So the memory is small heap objects (up to about 15 KiB each) that nothing frees, not a few large buffers, not the models, not thread stacks.

The earlier hung run held 67.7 GB. This run has no hung test, so the footprint is not only the hung harnesses: the memory of the process grows with the number of tests that ran.

Next step (not done): at the same point of a run, run `heap <pid> -s` (or `leaks`) once to name the type that holds the memory; then find the owner (a harness, an agent, a router or a recording that a test does not release). Check the release tests (AgentReleaseTests) for the owner.