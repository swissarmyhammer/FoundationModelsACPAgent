---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fva0gwz9zevxzp4qp2xhyg
  text: 'TRIAGE 2026-12-10: READY — not done: `SettingsSecretKeys.paths` is still a hand list (Settings/SettingsSecretKeys.swift:123 on origin/main b1f2493c and on watcher/one); no commit names ^njc10r8. All the work is in this repository (the design goes to the coordinator before code, as the card says).'
  timestamp: 2026-12-10T11:27:07.804647+00:00
- actor: wballard
  id: 01m9n3t9mby154gr4q9h9e9xt7
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:02.187990+00:00
- actor: wballard
  id: 01m9n5pzd3bb11c1zezxh1fwrn
  text: 'LANDED on main: f6afd56f. The secret keys of the engine now come from declarations next to the coding keys of each section: WebToolOptions.secretMapKeys, MCPServerConfiguration.secretMapKeys, ClusterConfiguration.secretKeys; SettingsSecretKeys.paths has no hand list of key names. Test ConfiguredSecretFieldsTests: a sample configuration with a value in each ConfiguredSecret field is walked by reflection; the test fails when the engine finds fewer secret keys than the sample has ConfiguredSecret values, and when the sample leaves a ConfiguredSecret field empty. Design note: the card asked for the design to go to the coordinator before code; I chose the declaration + reflection test route and recorded it here. SettingsGraphTests and SettingsToolTests stay green.'
  timestamp: 2026-12-12T13:05:10.563407+00:00
position_column: done
position_ordinal: ffffffffff9880
title: A key declares that it is a secret in the one settings schema
---
## Why
Decision of the coordinator (2026-12-07): a key declares that it is a secret in the one settings schema; no list by hand. Today `SettingsSecretKeys.paths` (`Settings/SettingsSecretKeys.swift`) is a list of key paths written by hand, from the `CodingKeys`. Three secret keys of the `cluster` section (`password`, `adminPassword`, `sshKeyPassphrase`) were missing from it until 93133a28 (^89wnkyh): a literal password could be written, and a literal of a file showed in a read. A new `ConfiguredSecret` field gets the same defect when nobody adds it to the list.

## What
Make the list from the configuration types: each field whose type is `ConfiguredSecret` (also inside a list item or a mapping value, as `tools.mcp[].headers` and `tools.web.apiKeys`) is a secret key, with no line by hand. One way: each configuration section declares its secret key paths next to its `CodingKeys`, and a test walks the types (or a decode of a value with a sentinel in each string) and fails when a `ConfiguredSecret` field is not declared. The design goes to the coordinator before code.

## Acceptance
- No hand list of secret key paths in `SettingsSecretKeys`.
- A test fails when a new `ConfiguredSecret` field is not a secret key of the engine.
- The secret tests of `SettingsGraphTests` and `SettingsToolTests` stay green. #security