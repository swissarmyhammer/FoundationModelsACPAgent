---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9by3x6rx2smj9p8f7wjxk6t
  text: 'HELP CARD (investigation first). OWNER: NOT KNOWN yet. The shell command runs in Multitool''s shell runner (swift-subprocess pipes), and its output is kept by OUR shell store (the session''s shell store lease, Tools/StartedSessionParts `shellStoreLease`; Agent/TerminalStream.swift). FILES: read only first: the census (help/2x6wdc2 Benchmarks `DescriptorCensus.swift`) to list the 4 pipes and 2 kqueues after the command ends, then name the holder. ACCEPTANCE: the 6 are named with their holder (file:line). If ours: give back what is not needed after the end (a later read of the output may need the output FILE, not a pipe), with a census test (a command that ended leaves +0 pipes and +0 kqueues while the surface is open). If Multitool''s: STOP and report to the lead with file:line (the lead sends it to Multitool). Base: origin/main; branch `help/6c6pszb`.'
  timestamp: 2026-12-08T22:59:15.800584+00:00
- actor: claude-code
  id: 01m9dhdmeyaspe4wvr61sx2vsy
  text: 'FOUND (Marketplaces'' helper): the 6 descriptors (4 pipes, 2 kqueues) are NOT a leak: two process-wide singletons of swift-subprocess (40243d0), which Multitool''s ShellRunner calls (`Subprocess.run`, ShellRunner.swift:444): (1) the process monitor, global `setup` in Subprocess+BSD.swift:324 (kqueue :337, pipe :347, thread :374); (2) `AsyncIO.shared` in AsyncIO+KQueue.swift:59 (kqueue :72, pipe :84, thread :124). Made once at the FIRST command, kept for the process life; 3 more commands +0; surface shutdown keeps them (by design). Next: a regression test in the main test target (a warm-up command, then N commands + a shutdown leave +0 pipes and +0 kqueues).'
  timestamp: 2026-12-09T13:55:51.902284+00:00
position_column: done
position_ordinal: ffffffffa380
title: 'Descriptors: 6 stay open after a shell command ends (4 pipe, 2 kqueue)'
---
Measured by the descriptor census (help card ^2x6wdc2): a running shell command adds 11 descriptors; after it ENDS, 6 stay (4 pipe, 2 kqueue) while the session surface is open. Find which part holds them (the shell store, the terminal stream, the output files of Multitool's shell), decide if they are needed after the end (for a later read of the output), and give back the rest at the end; a test with the census. Multitool owns the shell runner: send it the facts if the cause is there. #bug #performance