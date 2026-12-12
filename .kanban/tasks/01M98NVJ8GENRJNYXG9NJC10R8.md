---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fva0gwz9zevxzp4qp2xhyg
  text: 'TRIAGE 2026-12-10: READY — not done: `SettingsSecretKeys.paths` is still a hand list (Settings/SettingsSecretKeys.swift:123 on origin/main b1f2493c and on watcher/one); no commit names ^njc10r8. All the work is in this repository (the design goes to the coordinator before code, as the card says).'
  timestamp: 2026-12-10T11:27:07.804647+00:00
position_column: todo
position_ordinal: b880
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