---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvb39tsnpy0b7n4x6mbfsn
  text: 'TRIAGE 2026-12-10: READY — not done on origin/main: `ElicitationRelay.withdrawOpenQuestions()` (`Agent/ElicitationRelay.swift:830-837`) still skips each id in `awaitingCompletion`, so case (1) of the card remains; no commit names ^mmvyrnk. Nothing outside this repo blocks it (the card asks only to read what ACP permits first). Size: medium (three gate tests and three fixes).'
  timestamp: 2026-12-10T11:27:43.418332+00:00
- actor: wballard
  id: 01m9n2qnzwa8tnk4phqkqs8bng
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:07.964002+00:00
- actor: claude-code
  id: 01m9n709amd3x3bvy889ybc3nc
  text: 'lane lifecycle, on main 8b388297. The three leaks are fixed, each with a gate test (ElicitationTakeTests and HotResumeTests). (1) CHOICE for the accepted URL flow: ACP sends elicitation/complete on the connection of the create, and the new owner never got that create. So the take MOVES the flow: withdrawOpenQuestions marks each awaitingCompletion flow as moved (movedFlows). The flow still ends for the ledger and the URL ids when it completes, and NO notification goes to anyone. The new owner ends the wait with session/cancel. Test: the old owner gets no elicitation/complete (wire tap read after a client round trip). (2) The relay reads the outbound path in the same actor step that puts the question in pendingAnswers, and checks the mode of the client there. Test with a hold after the first path read (holdAfterReadingThePath): the question is asked on the new owner. (3) SessionHistory.deliver drops a send whose route has no hold when a take came since (another owner, or a hold of the same owner): isTakenSince. The old test anUpdateRecordedBeforeTheTakeGoesToTheOldConnection asserted the old behavior. It is now anUpdateRecordedBeforeTheTakeDoesNotGoToTheOldConnection. Added: theOldConnectionGetsNoUpdateOfAGrandchildAfterAHotResume (depth 2) and theFirstTwoOwnersGetNoUpdateAfterASecondTake (A to B to C, after the sync of B ended). Red run first: the three leak tests failed for the right reason; the two added coverage tests passed at once. LEFT OPEN: (a) the take A to B to C WHILE THE HOLD IS ACTIVE (the first frame of B held): the resume sync of B reads its connection before the take of C, so B may still get its sync snapshots after C took. This is not proven either way, and the trace helpers wait for a state_update of B that the take of C would end. (b) the cold take while a sub agent runs: no scenario exists in one process, because a cold resume happens only for a session that is not live, and the resume itself restores its sub agents. The full swift test is the lead''s.'
  timestamp: 2026-12-12T13:27:44.212803+00:00
- actor: wballard
  id: 01m9p61rgbt2vf7c6a2p9mdy1c
  text: 'lane teardown: started'
  timestamp: 2026-12-12T22:30:18.379573+00:00
- actor: wballard
  id: 01m9p6rqngpayv7y4j08be0wkt
  text: 'lane teardown: the code is already on main (8b388297): URL flow moves with the take (ACP permits the complete on the connection of the create only), the relay reads the path in the step that enters the question, a send drops an update recorded before a take. Tests on main: ElicitationTakeTests (3 gate tests), HotResumeTests (depth 2 grandchild, second take A-B-C, update recorded before the take). Ran ElicitationTakeTests green. A cold take has no old owner (the owner row leaves at close, see cds52e0), so no separate test.'
  timestamp: 2026-12-12T22:42:51.184999+00:00
position_column: done
position_ordinal: ffffffffffba80
title: After a take, the old owner gets no question and no held update of the session
---
## Why
A read of each path after a take (2026-12-07, code at c8ec3a05, no run). The live updates go to the new owner. Three paths do not:
1. **An accepted URL elicitation** (`awaitingCompletion`) is not withdrawn (`Agent/ElicitationRelay.swift:809`). `elicitation/complete` goes to the old owner (`:960-981`). The new owner cannot end the flow, and the session stays `requires_action` until the flow ends or the new owner cancels.
2. **A race, by reading:** `relayRequest` reads the path at `:381` and then suspends (`:404`, `deliverRoundTrip`). The question is not yet in `pendingAnswers`, so a hot take in that time does not withdraw it. When the hold already ended (`:711`), the question goes to the old owner, and its answer drives the run.
3. **An update of a sub agent that is not announced yet** waits in `SessionAnnouncementGate` with the route of the old owner (`Agent/SessionHistory.swift:549-556`). It goes to the old owner when the gate opens after the take (`SubagentAnnouncer.swift:1036`, `SessionResumeChildSync.swift:92`).

## Work
- [ ] A gate test for each of the three, before the correction.
- [ ] (1) The take withdraws or moves an accepted URL flow, or the new owner gets a way to end it. Read what ACP permits first (the complete goes on the connection of the create), and write the choice here.
- [ ] (2) The relay checks the owner again when it sends the question, and a take withdraws a question that is not yet in the table.
- [ ] (3) A held update of the gate takes the route at the time of the send, or the take moves it to the replay of the new owner.
- [ ] Tests that are missing: a running sub agent tree at depth 2 during a take, a second take (A to B to C) while the hold is active, and a cold take while a sub agent runs. The old owner gets nothing after the take.
- [ ] The full `swift test` is green. #security