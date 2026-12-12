---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9cavse7r2qt3h9cmr2jjny1
  text: 'Coordinator decision (2026-12-08): Agents changes it: the live caller''s claim completes ALSO when the end mark fails (the mark error is its reason); the run stays unended on disk for the restore. The coordinator sends it to Agents. OUR part: when Agents gives its id, add the test with the injected mark error (the root becomes idle with no work), and a real failed save (a folder that cannot be written).'
  timestamp: 2026-12-09T02:42:01.287091+00:00
- actor: claude-code
  id: 01m9ctgmkw69bncvm90wfadxnv
  text: 'Agents c6883bf (main 8d700ad): the caller already got the END when the mark failed since Agents 5e61bfb (2026-12-07, after this card''s read at b60bdf10); what was missing was the REASON. Now the claim completes with the run''s own outcome (.succeeded for a finished run, so a later restore does not mark it failed), and its detail is the run''s report plus the two-part error `AgentRunEndError.notSaved(reason:)` (code INTERNAL; person text "The end of this run couldn’t be saved."). The run stays unended on disk; a later restore finds it and marks it finished. `SessionEndMark.failed` → `.failed(reason: String)`. OUR TEST at that pin (lane z45pcx5): an injected mark error → the root becomes idle with no work, and the person text reaches the caller; a real failed save (a folder that cannot be written).'
  timestamp: 2026-12-09T07:15:33.116675+00:00
position_column: done
position_ordinal: ffffffffa680
title: A resumed root stays `running` when the end mark of a restored child fails
---
## Why
Found during ^ghbbv6h (2026-12-06). A cold `session/resume` drives the interrupted child runs again. When the end mark of such a child fails, the root never gets the result, and it says `running` with an empty background list. A user then sees a session with no work that does not become idle. A real cause is a save of `index.md` that fails, for example with a full disk or a folder that cannot be written. A probe showed the state with an injected error, not with a real disk error.

## The cause and the owner
The owner is FoundationModelsAgents (read at b60bdf10). `AgentRun.conclude` in `Run/AgentRun.swift` calls `resultMail` only when `markEnded` succeeded. `resultMail` is the only step that completes the claim on the `start agent` call of the caller. After a failed mark, the run ends, but the claim of the caller stays open in that process. The doc comment says that this is on purpose: the run stays unended, so the host restores it again at the next start. It does not tell what the live caller does until then.

A live run that is not restored does not have the fault: its caller reads the final state of the run.

## What must happen
The live caller must learn that the child ended, also when the mark fails. The product must not say `running` with no work. The repeat of the work after a restart is a second question, and Agents must decide it.

## Work
- [ ] Write the test. The idea is the probe of ^ghbbv6h: `AgentRunLinks.makeAgentRunHost` gives `sessionEnding`. Let the first mark succeed (the grandchild) and let the second mark throw (the child). Then `RestoredRunStateTests.theRootSaysIdleWithNoWorkWhenTheRedrivenRunsEnd` does not get the `idle` of the root. The probe gave this for both stops, `.kill` and `.shutDown`. The test needs a place to inject the error, because the probe changed the source.
- [ ] Also test it with a real failed save, for example a session folder that cannot be written.
- [ ] Check if a `session/cancel` or a `session/close` of the root ends the state. This was not tested.
- [ ] Ask Agents for the correction. Do not complete the claim in this repository.
- [ ] The full `swift test` is green. #bug