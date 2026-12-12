---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9ct3ynn9eg0xpdns5b1gzh2
  text: 'MEASURED (Kanban''s helper, m3u1): initialize 12–34 s (profile `large`: 27B 8-bit, CoreML embedding, decision; TierThreeFixture writes `{}` config, decision dy1x4cm); session/new 1–3 s; THE PROMPT 47–54 s alone, 126 s in the full run (other live-model suites on the same GPU): ONE model call of 15,375 tokens, 96% TOOL DEFINITIONS; shell child, framing, teardown <0.5 s; no wait on an event, pipe, deadline or FSEvents. Fix = cut the tool definitions: card 3q2q8t8 (and 0scg71p). Comment fixes merged (e1c389b5: "small model" was wrong). This card closes; the cost is tracked on 3q2q8t8.'
  timestamp: 2026-12-09T07:08:37.429847+00:00
position_column: done
position_ordinal: ffffffff9c80
title: StdioContractTests.framingSurvivesTheProcessBoundaryWhileAShellChildRuns took 157 s
---
Seen in a local full run (Kanban's helper, q28vtzz, 2026-12-09): this one test took 157 s. A long test is a fault (user rule). Measure what it waits on (the shell child's start, its output, the framing read, the end): stamp each step in one filtered run; if the wait is on FolderWatch's stream start or the event id read, it is the hotspot of FolderWatch ^afd0rnm; else fix the wait at its cause. No sleep, no time limit. #tests #performance