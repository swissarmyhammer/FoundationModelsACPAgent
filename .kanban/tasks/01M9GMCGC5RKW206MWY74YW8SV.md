---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gx50aa229jhsy27av88s99
  text: 'Done on lane/secret-redact (3f5dc167, 42fed96c): Router 112a1772 gives `RouterHookSetup(dispatcher:argumentsView:)`; `AgentHooks.routerSetup` passes SecretArgumentRedaction to each router; `SecretArgumentRedactionTests.aModelsSecretValueIsInNoToolHookPayload` checks the three payloads (red with the stub, green with the redaction). Close this card when the lane is merged.'
  timestamp: 2026-12-10T21:18:35.338599+00:00
- actor: wballard
  id: 01m9n27c8hhppbcm98nadhg248
  text: Router gives each hook event its arguments through the secret redaction view. Commits 3f5dc167 and 42fed96c; test aModelsSecretValueIsInNoToolHookPayload. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:13.713605+00:00
position_column: done
position_ordinal: fffffffff580
title: 'Router: the hook events of a tool call carry the arguments with no secret value (D100 d)'
---
From ^ydpf5mm. Router builds PreToolUse / PreToolResult / PostToolUse with the raw `argumentsJSON` (ToolCallHooks.swift `identify`, :153, :188, :226 at 9156ebc4). Hooks has no transform seam, and `.replace` of a visitor changes the arguments that run. So a secret value that a model types (`headerSecrets`/`envSecrets`) is in each hook payload. Today only our own visitors (SnapshotHook, RuleGateHook) get them, and RuleGateHook redacts before it uses them; `registerHookVisitors` is internal (tests).
Asked API (Router): the hook layer gives each event the arguments through `SecretArgumentPaths.redact` of Multitool, or Router takes a host transform, for example `SessionConfiguration.hookArgumentsTransform: (@Sendable (String) -> String)?` applied to `argumentsJSON` of the three events only (the tool still runs with the raw arguments). Then add a recording hook visitor to `SecretArgumentRedactionTests` and assert the marker is in no payload. #security