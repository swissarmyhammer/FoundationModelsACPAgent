---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffffad80
title: compactReturnsBeforeItsCompactionEnds saw an idle while the summarizer was held (127 s)
---
Failed once in the hotfix 3 filtered run on 7beb84a3 (2026-12-09; the hotfix does not touch compaction or this test; it passed in six earlier runs of the same filter). BuiltinCommandsTests.swift:342: `idleCount(in: whileHeld) == 0` failed: an `idle` came while the summarizer was still held at the gate; the test took 127 s. Suspects: `gate.waitForArrival(beforeSettleOf: fixture.collector)` (:335) returns on the collector's settle instead of the summarizer's arrival, so `whileHeld` is read late or the arrival never happened; or the product sends idle before the compaction it started ends. Make it deterministic: tie the wait to the arrival event only (no settle/quiet fallback), and check the product order (idle only after the compaction update `.completed`). No repeated runs to reproduce: read the code and the gate.