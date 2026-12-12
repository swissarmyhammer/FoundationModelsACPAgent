---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2qn4pt6gye0ypq8z8f117
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:07.094240+00:00
position_column: todo
position_ordinal: ffa780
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