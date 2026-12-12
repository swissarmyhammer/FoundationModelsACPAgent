---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9by3ztc34k5scxgq24b51ar
  text: 'HELP CARD. FILES: Benchmarks package only (`Benchmarks/Sources|Tests/.../TranscriptSearchBenchmarks*`). BASE: origin/help/2x6wdc2 (it changes `Benchmarks/Package.swift` and adds the descriptor census; it merges into lane K), NOT origin/main, so no conflict. ACCEPTANCE: `swift build --package-path Benchmarks --build-tests` has 0 errors; the benchmark measures the same thing on the registry search form (`TranscriptIndexSearchRequest` with `SearchQuery` and `sessions`, `search(_:)`, the hits/total), with no copy of product code; its tests pass filtered on the remote Mac. Branch `help/txzay16`.'
  timestamp: 2026-12-08T22:59:18.476948+00:00
position_column: done
position_ordinal: ffffffffa480
title: 'Benchmarks: TranscriptSearchBenchmarks does not compile on main'
---
Found by Router (help card ^2x6wdc2): `Benchmarks/TranscriptSearchBenchmarks` uses names that lane F removed or renamed (`SessionSearchRequest`, `TranscriptSearchVisibleSession`, `visibleSessions:`, `matches`), so `swift test --package-path Benchmarks` fails to build. Move it to the registry search form (`TranscriptIndexSearchRequest` with `SearchQuery` and `sessions`, `search(_:)`, the hits), keep what it measures, and build the Benchmarks package. A good help card. #tests