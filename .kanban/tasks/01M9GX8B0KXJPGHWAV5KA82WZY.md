---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n3t6n4w38v9txtjspy1yg9
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:31:59.140996+00:00
- actor: wballard
  id: 01m9n5pxs0p275zs1nyvxzcnaz
  text: 'LANDED on main: 3bbdb34a (a push of lane settings; main tip 0b084eeb). MCPServerConfiguration has a tags key; SettingsMCPServerStorage (live list and Trash records) writes and reads it. Tests: MCPServerTagStorageTests (a tag edit, an untag and a restore from the Trash survive a reload). Filtered suite run green (505 tests in 30 suites).'
  timestamp: 2026-12-12T13:05:08.896271+00:00
position_column: done
position_ordinal: ffffffffff9780
title: 'A tag edit of an MCP server is lost: the agent does not save MCP server tags'
---
Seen by the security fix lane (2026-12-10): `yamlValue` and `MCPServerEntry.init(_:)` in Settings/SettingsMCPServerStorage.swift drop the tags of an MCP server, so a person's tag edit is not saved. Not a security fault. Work: save and load the tags; a test that a tag edit survives a reload. #bug