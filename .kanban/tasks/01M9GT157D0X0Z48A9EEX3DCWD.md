---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2qn4pt6gye0ypq8z8f117
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:07.094240+00:00
- actor: claude-code
  id: 01m9n6zy6v6a0qypgt9cvdnzpd
  text: 'LANDED on main b682942f (lane lifecycle). SessionAgentResolution.restore: for the source option or defaultAgent, when the catalog gives no definition (the default floor counts as none) and holds a FAILED_READ or NOT_LOCAL diagnostic of that id, it throws RequestError.unreadableSessionAgent (AGENT_FILE_UNREADABLE). A recorded agent that is gone keeps the fallback. Tests (RecordedAgentUnreadableTests, 4): unreadable option agent, unreadable default agent, internal error kind, gone agent keeps the fallback. Fixture note: the agents/<id>/AGENT.md form is read with no coordinated read, so the test uses the agent folder form <layer>/<id>/AGENT.md (and the root AGENT.md for default) with bytes that are not UTF-8 (NOT_LOCAL). Red run first: the 3 error tests failed with ''an error was expected but none was thrown''.'
  timestamp: 2026-12-12T13:27:32.827419+00:00
position_column: done
position_ordinal: ffffffffffa480
title: A resume does not silently change the agent when the recorded catalog agent cannot be read
---
Found by the review of port/read-ends 70c925f3 (finding 4), card ^bzk6xe7.

`SessionAgentResolution.restore` with a recorded choice of source `.option` or `.defaultAgent` reads the agent from the catalog. When the file of that catalog agent cannot be read (FAILED_READ or NOT_LOCAL: a placeholder, no permission, bytes that are not UTF-8, a failed coordinated read), the catalog has no such agent, and the resume falls back to the agent of a new session with only a log warning. The resumed session then runs another agent with no word to the client.

^bzk6xe7 gives the coded error AGENT_FILE_UNREADABLE only for the root AGENT.md of the working directory.

## Acceptance Criteria
- [ ] A resume whose recorded catalog agent is there but cannot be read gives a coded error to the client, and does not take another agent.
- [ ] A recorded agent that is gone keeps the present fallback.

## Tests
- [ ] A red test first: record a session with a catalog agent, make its AGENT.md unreadable, resume.

#bug