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
position_column: todo
position_ordinal: ff8680
title: 76 AgentRun objects stay in memory after their tests end (who keeps the runner?)
---
From Agents (2026-12-09), reading a task dump of our full run (s3full3.hang.txt): the 76 restored-run "drivers" in the dump are NOT stuck: they are ended driver tasks (a repro in /tmp/sah-shared/repro/ shows the same `swift-inspect` shape: flags=future, the closure on top, no `enqueued`, in no actor queue). The real leak: 76 `AgentRun` objects stay in memory after their tests end; each keeps its ended driver task through `AgentRun.storage.driver`. In Agents, a restored run that ends with no `stop()` frees its run and runner (no cycle there). So OUR side keeps them: candidates: the session table (we keep a closed session's entry by design until Trash or delete: does the entry hold its `AgentRunner`?), the `AgentRunHost` closures, or a shared test object. WORK: a `leaks --traceTree` or a memory graph at the end of a filtered run of the resume suites names the owner; release the runner at session close (or at the end of the run) in the product if the product keeps it; a test (weak reference to the runner is nil after close). Also: Agents card 01M9DR3TNH (runner.stop() waits for ever if our claimCompletion/callerMail never returns): a fix on the Agents side; check our two closures always return. #performance #memory