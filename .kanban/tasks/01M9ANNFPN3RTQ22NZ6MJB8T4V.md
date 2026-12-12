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
- actor: claude-code
  id: 01m9bme5k7qt2ysvcyq1fvtd9a
  text: 'Agents shared check built (local main 56509ce, in review; id follows): `AgentCatalog.sessionAgent(named:) throws(SessionAgentRefusal) -> AgentDefinition?` (`default` → catalog.defaultAgent, or nil for the built-in agent, never refused; another id: in catalog, then isEnabled, then isUserInvocable; `SessionAgentRefusal { cause: unknown|off|notUserInvocable, id, reason }`, reason lists the startable agents). BREAK for our host: `ScheduleSessionRequest(schedule:title:agent:prompt:folder:)`, `title: String`, `agent: AgentDefinition?` (nil = our built-in default). AT THE AGENTS PIN: call `sessionAgent(named:)` from `SessionAgentResolution.catalogAgent` (delete our guards; map the refusal to our `invalidConfigOptionValue`), handle `agent == nil` in DirectoryScheduleSessionHost, use the title. CORRECTION of our commit 70470b15''s claim: Agents says an off agent stays IN the catalog with isEnabled false in BOTH cases (off in its own file, and off from a nearer file). So our two tests passed before the guard for another reason (perhaps the agent option''s values, or how `makeCatalog` of the test reads): find why, and make the test fail without the guard.'
  timestamp: 2026-12-08T20:10:06.311270+00:00
- actor: claude-code
  id: 01m9bmmdwnnda7cmcn6khh8rx6
  text: 'Agents PUSHED main b028b59 (holds 56509ce; 1548 tests): `AgentCatalog.sessionAgent(named:)`, `ScheduleSessionRequest(schedule:title:agent:prompt:folder:)` (agent optional, title), the `.newFolder` doc, and `ScheduleDefinition.displayTitle` (the title, else the id). Its pins: Extras 376065e, registry 7dcd617, Router 2d2fedbd. Take it at the Agents pin after lane K (with the EmptyTrash*Input renames of 018d30b and `SchedulesTool.make(...graph:)`, card ^eb385cf).'
  timestamp: 2026-12-08T20:13:31.413261+00:00
- actor: claude-code
  id: 01m9fvaqrhhs06mxvj250mxfsp
  text: 'TRIAGE 2026-12-10: DONE — on origin/main: d19cd1ae (a firing opens a root session with no client; DirectoryScheduleSessionHost; Agents'' shared ScheduleSessionStarter), 70470b15 (an agent that is off is refused), and the follow-up at the Agents pin e73dbbf9 (^hc9q8th: the request''s `title`, `agent == nil` = the default agent, `catalog.sessionAgent(named:)` in SessionAgentResolution.swift:198; DirectoryScheduleSessionHost.swift:76-77). Still open from the comments: an ARCHITECTURE.md section on the process scheduler.'
  timestamp: 2026-12-10T11:27:31.601390+00:00
- actor: wballard
  id: 01m9n264svaf0f5mw9wz7xpmm0
  text: A schedule firing opens a root session with no client; an agent that is off is refused. Commits d19cd1ae, 70470b15 and e73dbbf9; tests DirectoryScheduleSessionHostTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:33.307377+00:00
position_column: done
position_ordinal: ffffffffe680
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