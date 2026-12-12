---
assignees:
- claude-code
position_column: todo
position_ordinal: ffac80
title: 'A tag edit of an MCP server is lost: the agent does not save MCP server tags'
---
Seen by the security fix lane (2026-12-10): `yamlValue` and `MCPServerEntry.init(_:)` in Settings/SettingsMCPServerStorage.swift drop the tags of an MCP server, so a person's tag edit is not saved. Not a security fault. Work: save and load the tags; a test that a tag edit survives a reload. #bug