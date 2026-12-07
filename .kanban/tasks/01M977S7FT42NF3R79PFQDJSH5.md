---
assignees:
- claude-code
position_column: todo
position_ordinal: a780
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