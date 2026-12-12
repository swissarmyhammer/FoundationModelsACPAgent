---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9hbayagj6by8gt67nr86mvc
  text: 'FolderWatch: the APP line (3256d473) does NOT have the gap (read at that revision: startWaiting/watchEachFolder are synchronous on the actor). So only main (9bef2c3a) needs it: the fix goes to FolderWatch main today (window open); it sends the id. No break for us (adds FolderWatchError.cancelled). Move main''s pin then.'
  timestamp: 2026-12-11T01:26:29.968902+00:00
- actor: wballard
  id: 01m9heaxe1qsjbd9fzs38zs478
  text: FolderWatch fix on its main 0a41fca1cf1fe3766da83d92f6bca88db7461ec1 (new case FolderWatchError.cancelled). The shared pins file now has it; verify with the next full run of main (the overlap port's merge gate), then close.
  timestamp: 2026-12-11T02:18:54.785475+00:00
- actor: wballard
  id: 01m9hgr36tdpwqkezx2h3xw5v8
  text: 'main 5d5546b3 pins FolderWatch 0a41fca1 and its full run passed (4034 tests, 4 known issues, no hang). Pins: /tmp/sah-shared/acpagent-main-5d5546b3-Package.resolved.'
  timestamp: 2026-12-11T03:01:03.834724+00:00
- actor: wballard
  id: 01m9n26faw6t2v58mf2ehydqjx
  text: main pins FolderWatch 006e9b47 (contains the 0a41fca1 fix of the lost watch call); full run of main 5d5546b3 had no hang. The app line never had the gap. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:44.092854+00:00
position_column: done
position_ordinal: ffffffffea80
title: 'A session open can hang for ever: FolderWatch loses a watch call made under a preferred executor'
---
## What
FolderWatch found the cause of a hang in our run of 2026-12-10 (89 session opens stuck): a `watch` call from a task with a preferred task executor can suspend between "a start is pending" and joining its waiters; if the start ends in that gap, the call is never resumed. Our `BlockingFileReads.withReadExecutor { registry.load() }` (AgentsComposition.swift, SessionAgentResolution.swift) puts `AgentRegistry.load()`, and so the watch, on that executor. It is on main and on the app line. The workaround FolderWatch gave (watch outside the executor) is not possible here: the watch is inside the Agents package.

Fix is in FolderWatch (written, not on its main: it adds FolderWatchError.cancelled). Asked FolderWatch whether the app's pin 3256d473 has the gap and for backports.

## Acceptance Criteria
- [ ] main pins a FolderWatch with the fix
- [ ] The app line pins a FolderWatch with the fix, if its pin has the gap

## Tests
- [ ] FolderWatch's own test proves the gap closed; our session-open suites pass on the new pin