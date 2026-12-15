---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9dyvj9yb5wdncpb6z9cx0kq
  text: 'Agents main a876ded (pushed): `runner.stop()` no longer waits for a `claimCompletion` or `callerMail` call that does not return; the result send goes on in its own task (Agents card 01M9DR3TNH). Take it at the next Agents pin.'
  timestamp: 2026-12-09T17:50:39.934234+00:00
- actor: claude-code
  id: 01m9fv7tfwt68nmy790gsbj81t
  text: 'TRIAGE 2026-12-10: READY — no commit names ^hqr34pp on any branch. The work is ours: a memory graph of a filtered resume-suite run to find the owner, then release the runner at close and add a weak-reference test. The Agents side (a876ded, runner.stop() no longer waits) is already on Agents main and comes with the next Agents pin.'
  timestamp: 2026-12-10T11:25:56.092442+00:00
- actor: wballard
  id: 01m9n4a9x1z2p3n18geyzfyfmq
  text: 'Lane tests: not done. Findings: SessionSurface.closedCopy() keeps the agents mount of a closed session (its runner, its tool, its announcer), and AgentsTool holds the runner (AgentsToolContext(runner:)), so a closed entry in the session table keeps the runner and each AgentRun in runner.runs until the agent itself is released. Existing AgentReleaseTests watch the release of the runner only after the AGENT is released, not at session close. Readers of agents on a closed entry: waitForWatchStops (environment.skills), linkUpdate (tool.name), noteCancelledWork (announcer.hurryEnd), cancelActiveRuns. A fix needs a reduced closed mount (keep environment, tool name and announcer; drop runner and tool) and a test with a weak reference to a runner after session close. I did not make it: I could not show by measurement that the entry (and not a test object) keeps the 76 runs. Next step: leaks --traceTree on a filtered run of the resume suites.'
  timestamp: 2026-12-12T12:40:46.753039+00:00
- actor: wballard
  id: 01m9p61s87dvsqm1v5jy04shqw
  text: 'lane teardown: started'
  timestamp: 2026-12-12T22:30:19.143539+00:00
- actor: wballard
  id: 01m9p6rrdqjq6yv6e0vs90eqfz
  text: 'lane teardown, landed b994e6bb: test ClosedSessionRunnerReleaseTests.theRunnerOfAClosedSessionIsFreed (weak AgentRunner is nil after session/close) is green. Since a closed root session leaves the session table at the end of its teardown, nothing of ours keeps the runner. Agents side (a876ded) already pinned.'
  timestamp: 2026-12-12T22:42:51.959289+00:00
position_column: done
position_ordinal: ffffffffffbb80
title: 76 AgentRun objects stay in memory after their tests end (who keeps the runner?)
---
From Agents (2026-12-09), reading a task dump of our full run (s3full3.hang.txt): the 76 restored-run "drivers" in the dump are NOT stuck: they are ended driver tasks (a repro in /tmp/sah-shared/repro/ shows the same `swift-inspect` shape: flags=future, the closure on top, no `enqueued`, in no actor queue). The real leak: 76 `AgentRun` objects stay in memory after their tests end; each keeps its ended driver task through `AgentRun.storage.driver`. In Agents, a restored run that ends with no `stop()` frees its run and runner (no cycle there). So OUR side keeps them: candidates: the session table (we keep a closed session's entry by design until Trash or delete: does the entry hold its `AgentRunner`?), the `AgentRunHost` closures, or a shared test object. WORK: a `leaks --traceTree` or a memory graph at the end of a filtered run of the resume suites names the owner; release the runner at session close (or at the end of the run) in the product if the product keeps it; a test (weak reference to the runner is nil after close). Also: Agents card 01M9DR3TNH (runner.stop() waits for ever if our claimCompletion/callerMail never returns): a fix on the Agents side; check our two closures always return. #performance #memory