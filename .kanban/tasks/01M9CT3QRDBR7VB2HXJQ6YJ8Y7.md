---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffffa180
title: 'ExternalSessionRealDiskTests: memory increase 863 MB against a 100 MB limit'
---
Seen by Kanban's helper (card 6drbxrp) in a full IntegrationTests run on m3u1, 2026-12-09, main c8d2cddd: ExternalSessionRealDiskTests.swift:83 `increase < Self.memoryLimit` failed: 863 MB against 100 MB. Two questions: (1) the SOURCE of the 100 MB limit (the user's rule: a limit needs a named source; if none, measure the real need and name it); (2) why the external session index grew 863 MB: what does it hold in memory for a real disk (the whole of each file? every session's text?). Measure with one filtered run of this suite (allocations by type, or a `heap` of the process at the check), then fix the cause (stream the files; keep only the index rows). Note: the stub no longer reads the real ~/.claude (q28vtzz), but this test reads a real disk on purpose. #performance #tests