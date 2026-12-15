---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n3sew5cvxpxpqtnjq152ze
  text: 'Landed on main (677e7114, pushed as part of 5d8a5fa4): AgentRunHost.callRecording wired like withSessionEnding to directory.recordCompletedCall. Tests CallRecordingTests: the links record the completed call of a non-live root; a second start does not restore the recorded run; a live caller refuses the record. The notice for a failing write is Agents'' own behavior (RestoreEndToEndTests in Agents).'
  timestamp: 2026-12-12T12:31:34.789320+00:00
position_column: done
position_ordinal: ffffffffff8880
title: Wire Agents' withCallRecording so a restored run is not run again
---
Agents main fa2f626 (on Router b39f5db4): new host seam `AgentEnvironment.withCallRecording(_:)`. Wire it like `withSessionEnding`: `{ caller, key, outcome, detail in try await directory.recordCompletedCall(key, of: caller, outcome: outcome, detail: detail) }`. With it, a restored run whose caller is not live records its completed call before its result goes as mail, so the next start does not run it again. Without it, or when the write fails, the person gets the notice "The result of “<agent>” couldn’t be saved. It may run again when the app starts." Do on the joined set at its next pin move (Agents ≥ fa2f626, Router ≥ b39f5db4). Test: a restored run with no live caller → the completed call is recorded, and a second start does not run it; a failing record write → the notice.