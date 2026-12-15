---
comments:
- actor: wballard
  id: 01m9n4997yr9m12sb96s2hfc56
  text: 'Landed on main 24d7a9b6. Cause: the close does not wait for a skills watch whose start is in progress (by design: a start can wait behind the system with no limit; that watch stops itself when its start ends). The test read the watched folders right after the close. Fix: the test waits for RoutedACPAgent.waitForWatchStops() (Skills waitForWatchStops, an event) before it reads. SessionStartWatchTests green (filtered run, 354 tests in 22 suites).'
  timestamp: 2026-12-12T12:40:13.310206+00:00
position_column: done
position_ordinal: ffffffffff9180
title: 'App line: SessionStartWatchTests.theSessionsThatCloseWatchNoFolder can find folders still watched after the close'
---
Full run of security/app-overlap cf328618 (3887 tests, width 4, m5u1, 2026-12-10): SessionStartWatchTests.swift:74 kept.isEmpty failed; the bundled skills folder and a session cwd were still watched after three sessions closed. The change under test touches only GraphQL checks (7 files), and the full run of fbc5b4e1 passed, so it is an intermittent fault of the close: some watch stop ends after session/close returns (see ^h3netq2 and ^fx2rjdq for the same shape on main). Make the cause deterministic with a gate; do not repeat runs.