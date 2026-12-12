---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv8rekz7zv1q0fbbcffz81
  text: 'TRIAGE 2026-12-10: READY — not done on either branch. MCPServerChangeRefusal is still a plain `Error, LocalizedError` at SettingsMCPServerStorage.swift:292 on both origin/main and watcher/one. The four secret codes (SettingsGraphError.swift:128) still have model-style messages. The work is small: four person messages, a CodedError CHILD_RUN with a correction, and endpoint tests.'
  timestamp: 2026-12-10T11:26:26.771575+00:00
- actor: claude-code
  id: 01m9fxn9w72tfsmbedbfqakyf3
  text: 'Lane C ready (worktree FoundationModelsACPAgent-laneC, not committed: waits for a run turn). Person messages: SECRET_NEEDS_REFERENCE "The secret of <keyPath> must be a Keychain reference."; SECRET_NOT_OWN_ITEM "<keyPath> names the Keychain item of another key."; SECRET_SHARED_ITEM "<keyPath> and <otherKeyPath> name the same Keychain item."; MCP_TRASH_READ_ONLY "The MCP Trash is changed only through the MCP servers."; MCPServerChangeRefusal.childRun → CodedError CHILD_RUN "A child agent run cannot change the MCP Trash.". Model text moved to `correction`. PUBLIC CHANGE: `SettingsStoreError.secretSharedItem` and `SettingsGraphError.secretSharedItem` gain `otherKeyPath` (tell TestudoApp). 12 new tests green; a wide run is queued (Settings|SecretItemOwnership|SecretReference|SettingsStoreErrorCode|MCP).'
  timestamp: 2026-12-10T12:08:14.983963+00:00
position_column: done
position_ordinal: ffffffffc680
title: Person messages of the secret codes; MCPServerChangeRefusal coded
---
From TestudoApp's contract check (app main 04b8027e) and Multitool: on the `settings` endpoint the four codes SECRET_NEEDS_REFERENCE, SECRET_NOT_OWN_ITEM, SECRET_SHARED_ITEM, MCP_TRASH_READ_ONLY are coded but their message is model-style: give each a PERSON message (first sentence only: what happened; the "what to do" sentence waits for the user's ruling on help text), with a test that reads it through the endpoint. Also: `MCPServerChangeRefusal.childRun` (SettingsMCPServerStorage.swift:292) is a plain Error, so it arrives at Multitool's mcpServers as INTERNAL: make it a CodedError (CHILD_RUN, person message, correction) with a test. After the joined set merges (or on main if quick). Send the id to testudoapp-a4 and foundationmodelsmultitool-29.