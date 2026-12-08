---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b8wae8p63ndkaqgze6jmvc
  text: 'PRODUCT FAULT (found in lane H, 2026-12-08): in the real agent no schedule firing can start its session: `AgentSessionLauncher.launchRootSession` throws `noLauncher` (no launcher of a root session with no client). So schedules never run in production. `ScheduledAgentEndToEndTests` now checks only that the schedule fires at the time of a clock the test moves; the test of the firing''s answer waits for this card (and ^7d5gpam, the shared `ScheduleSessionStarter` of Agents). Proposed as the next card after lane H.'
  timestamp: 2026-12-08T16:48:07.112358+00:00
position_column: todo
position_ordinal: c580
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