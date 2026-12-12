---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv7jarft2ms6waydkeg1as
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 7cd4b844 and 5102cc55 move both logs to KeyedChangeLog (watcher/one SettingsStore.swift:280, ModelsGraphChanges.swift:37). The main merge 01881b34 names ^dcw3jvw in its message but does not contain those commits: origin/main still has ModelsGraph.swift:63 `changeLogCapacity = 256` and SettingsStore.swift:258 `defaultChangeCapacity = 1024`.'
  timestamp: 2026-12-10T11:25:47.736569+00:00
- actor: wballard
  id: 01m9n2722cd56stthwm2cmtd93
  text: The settings and models change logs keep the newest change of each key with no capacity (KeyedChangeLog). Commit 7cd4b844. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:03.276427+00:00
position_column: done
position_ordinal: fffffffff080
title: 'The settings and models change logs have a capacity with no named source: move them to Extras'' KeyedChangeLog'
---
The coordinator's Q9 (the user's rule: no limit with no named source), from Multitool: `Sources/FoundationModelsACPAgent/Models/ModelsGraph.swift:63` `static let changeLogCapacity = 256`, and `Configuration/SettingsStore.swift:342/348` `changeCapacity: Int = SettingsStore.defaultChangeCapacity` → `ChangeLog(capacity:)`. When a feed reader's cursor is older than the capacity, it loses changes (check what it gets: a gap event or nothing). Extras' `KeyedChangeLog` keeps the NEWEST change of each key with no capacity (Multitool moves its four logs to it). WORK: move both logs to `KeyedChangeLog` (one entry per setting key / profile id), remove the capacity parameters and constants, and test: more changes than the old capacity, then a reader from an old cursor gets the newest state of every changed key; a removed key reads as removed. #no-made-up-limits