---
position_column: todo
position_ordinal: ffb880
title: 'App line: SessionStartWatchTests.theSessionsThatCloseWatchNoFolder can find folders still watched after the close'
---
Full run of security/app-overlap cf328618 (3887 tests, width 4, m5u1, 2026-12-10): SessionStartWatchTests.swift:74 kept.isEmpty failed; the bundled skills folder and a session cwd were still watched after three sessions closed. The change under test touches only GraphQL checks (7 files), and the full run of fbc5b4e1 passed, so it is an intermittent fault of the close: some watch stop ends after session/close returns (see ^h3netq2 and ^fx2rjdq for the same shape on main). Make the cause deterministic with a gate; do not repeat runs.