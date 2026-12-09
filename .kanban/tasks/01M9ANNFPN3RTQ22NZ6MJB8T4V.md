---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b8wae8p63ndkaqgze6jmvc
  text: 'PRODUCT FAULT (found in lane H, 2026-12-08): in the real agent no schedule firing can start its session: `AgentSessionLauncher.launchRootSession` throws `noLauncher` (no launcher of a root session with no client). So schedules never run in production. `ScheduledAgentEndToEndTests` now checks only that the schedule fires at the time of a clock the test moves; the test of the firing''s answer waits for this card (and ^7d5gpam, the shared `ScheduleSessionStarter` of Agents). Proposed as the next card after lane H.'
  timestamp: 2026-12-08T16:48:07.112358+00:00
- actor: claude-code
  id: 01m9bf5mswxskxhkq911m507v9
  text: |-
    Lane L research (2026-12-08), pins Agents 131f6a6, Router bea719e:
    - Agents 131f6a6 HAS `ScheduleSessionHost`, `ScheduleSessionRequest`, `ScheduleFiringFolder`, the shared `ScheduleSessionStarter(registry:host:)`. No pin move needed.
    - The shared path for a root session with no client is `RouterSessionDirectory.start(_:)` -> `SessionLauncher.launchRootSession(for:)`; our `AgentSessionLauncher.launchRootSession` throws `noLauncher`. Restore (`restoreSessionForDirectory`) and import (`importTarget`) already compose with no client. Plan: implement `launchRootSession` with `composeSession` + the `session/new` session make (shared, no copy) + `activateSession` with no owner; user presence `.headless` (no connection).
    - Host: a small `ScheduleSessionHost` over `any SessionDirectory` that `ProcessSchedules` owns (the agent owns `ProcessSchedules`). `.newFolder` is decided in the Agents docs (LoadingTheCatalog.md): the host makes a new empty folder for the schedule in its app container -> our `<local>/schedules/folders/<schedule id>/`.
    - Router `lastReply(of:)` is not on our Router pin: the result stays `lastSummary` (500 characters).
    - Gaps to report: `ScheduleSessionRequest` has no title (the session gets the default name); `firingDefinition` accepts an agent that is not user-invocable, but the session composition refuses it.
  timestamp: 2026-12-08T18:38:04.092770+00:00
- actor: claude-code
  id: 01m9bjcqrj0xrsr5pf2k0a68dr
  text: |-
    ### implement — changed
    - evidence: commit d19cd1ae on lane/L (pushed, not merged). Runs: here 122/122 (12 suites: Schedules*, ScheduledAgentEndToEnd, AgentSessionLauncher, SessionList, SessionCapability, SessionFolder, StartedSessionParts, SessionForkHandler); after the last test change here ProcessSchedules+DirectoryScheduleSessionHost 19/19; remote ScheduledAgentEndToEndTests alone 2/2 (0.42 s). RED seen first: both end-to-end tests failed (no session started).
    - pin: FoundationModelsRouter 1f1ad117a498c6c3932deb9b3ed96a9561418ca6 (lastReply(of:)).
    - found: the shared `firingDefinition` of Agents needs a catalog definition: a schedule of the default agent fails ("No agent has the name default. No agents are available.") when no layer has a root AGENT.md, though our session composition accepts the built-in default agent. Also `ScheduleSessionRequest` has no title.
    - hang of my remote run L5 (m5u1): ProcessSchedulesTests.theScheduleOfThisMacFiresByTheClock waited for a `started` event that cannot come when the start fails; replaced by a read of the directory after the pass.
    - next: /review. ARCHITECTURE.md needs a section on the process scheduler and the root launch.
  timestamp: 2026-12-08T19:34:22.226384+00:00
- actor: claude-code
  id: 01m9bje2bt8mhvask16thdw88c
  text: 'Lane L DONE: d19cd1ae on lane/L (pushed; merges with lane K''s full run). Router pin 1f1ad117 (`lastReply`). New: Agent/SessionRootLaunch.swift (root session with no client via the shared `makeRootSession` of session/new; a question is cancelled at once with no client), Schedules/DirectoryScheduleSessionHost.swift (the ScheduleSessionHost; mail only to a live session; result = full `lastReply`); ProcessSchedules uses Agents'' shared `ScheduleSessionStarter` (our copy deleted, ^7d5gpam done). Test: ScheduledAgentEndToEndTests moves the clock, the result holds the prompt (stub echo), session/list gives exactly one session. Runs: RED 0/2; 122/122; 19/19; remote 2/2. Hang cause (L5): the firing failed "No agent has the name default" (no AGENT.md in the test layer) and ProcessSchedulesTests waited for a `started` that could not come; it now reads the directory after the scheduler''s pass. OPEN: (1) product gap: a default-agent schedule with no root AGENT.md fails (asked Agents: `agent: AgentDefinition?`, nil = built-in default); (2) the end-to-end test still waits for the run''s end with no end if the session never goes idle; (3) AgentSessionLauncherTests ~37 s; (4) ARCHITECTURE.md section on the process scheduler and the root launch; (5) title (asked Agents), one agent rule (asked Agents), mail sender `schedules` user message (keep), unknown agent error of launchRootSession (follow-up). `.newFolder` = `<local>/schedules/folders/<schedule id>/`.'
  timestamp: 2026-12-08T19:35:05.850790+00:00
- actor: claude-code
  id: 01m9bjh59qntvdmt022vd8tcb2
  text: 'Agents AGREED (2026-12-08; its card, after its current work): (1) `ScheduleSessionRequest.agent: AgentDefinition?`, nil = the built-in default agent, the host composes it as session/new does; (2) `ScheduleSessionRequest.title: String?` (the schedule''s title, else its id); (3) ONE shared check for the agent of a firing with our session rule (`SessionAgentResolution.catalogAgent`, SessionAgentResolution.swift:192–203: `default` → catalog.defaultAgent; else in the catalog AND isUserInvocable; an agent that is off is not in the catalog). When it lands: use the title, handle `agent == nil`, and call the shared check from `catalogAgent` (delete our guards). Agents adds `.newFolder` = `<local>/schedules/folders/<schedule id>/` to its doc.'
  timestamp: 2026-12-08T19:36:47.159794+00:00
position_column: doing
position_ordinal: '9380'
title: The launcher of the schedule sessions (ScheduleSessionHost)
---
Decision of the coordinator (2026-12-08), lane G (2c93147f), question 1: a separate card. Now `launchRootSession` throws `noLauncher`. This card is on the critical path of the schedules. It gets a lane when lane H is merged.

The host protocol of Agents (its branch `lane/s4`, merges after its lane A):
```swift
public protocol ScheduleSessionHost: Sendable {
  func openRootSession(for request: ScheduleSessionRequest) async -> ScheduleFiringStart
  func mail(_ text: String, toOpenSession session: ULID) async -> Bool
}
// ScheduleSessionRequest { schedule: String, agent: AgentDefinition, prompt: String, folder: ScheduleFiringFolder }
// ScheduleFiringFolder = .folder(URL) or .newFolder
```
Wiring: `ScheduleRunner(registry:, machine:, store:, starter: ScheduleSessionStarter(registry:, host:))`.

Our work: make `RoutedACPAgent` conform to `ScheduleSessionHost` (open a root session, send mail to an open session), and give it to `ScheduleSeams.live`. If the protocol needs a change, tell Agents (foundationmodelsagents-8f).

Lane G items 2, 3, 5, 6 went to Agents, item 4 to Router (from the coordinator).

#step-3-followup