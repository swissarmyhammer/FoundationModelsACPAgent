---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9ex1ezpwrbhg8stfq42zc3f
  text: 'Who connects over a transport with no connection header (stdio, InMemoryTransport) and so counts as `userDevice` (ConnectionTable.swift:65-77: no ACPConnectionInfo → userDevice; HTTP only with a bearer token in userDeviceTokens): (1) the app''s in-process UI (InMemoryTransport); (2) the local CLI `acp-agent` (`acp-agent acp` over stdio, Sources/acp-agent/AcpCommand.swift) as started by an editor or ACP client of the user (Zed, a terminal client); (3) ANY process of the same OS user that starts `acp-agent` and speaks ACP on its stdio — including a model''s shell command (`tools.shell` or a runCode command: `acp-agent acp` piped from a script), which can then call `_sah/graphql` settings/mcpServers mutations as a "person" and record addresses, or start `acp-agent --home /tmp/x` with its own config and no record (first use trusts it; the Keychain service does not depend on the home). The doc at ConnectionTable.swift:115 states the design: "The in-process UI and stdio are the same OS user as the agent". So the weak point is the same as the shell boundary: it goes to the user with the shell decision (a sandbox of the agent''s shell processes, or the Keychain-held record). A cheap partial step without that decision: the shell tool''s child processes get an environment marker, and `acp-agent` started with that marker refuses to serve as userDevice (bypassable by `env -u`, so only a speed bump).'
  timestamp: 2026-12-10T02:38:10.422520+00:00
- actor: claude-code
  id: 01m9fv8kz50fh83xbmj48qrf0e
  text: 'TRIAGE 2026-12-10: BLOCKED ON the user''s shell-boundary decision: a sandbox of the agent''s shell processes, or the Keychain-held record, or a proof for a person connection such as the App Group socket. The card and its comment give the options to the user. No commit names ^m3t79d4. On origin/main, ConnectionTable still gives every connection with no header the userDevice trust. Its dependency ^m9df7c5 is done.'
  timestamp: 2026-12-10T11:26:22.181273+00:00
- actor: wballard
  id: 01m9n42w46t0r3yvnc5qqvhbsy
  text: 'Obsolete: user decision 2026-12-12 (no path or folder protection, no redundant security; the OS sandbox protects files; rule event per call).'
  timestamp: 2026-12-12T12:36:43.270547+00:00
- actor: wballard
  id: 01m9n6cgfs5mz4hz7151s37sn4
  text: 'obsolete: user decision 2026-12-12 (no redundant security). The address record, the person write mark (SettingsPersonWrite) and the cluster item binding are removed on main 10e37b42; nothing replaces them.'
  timestamp: 2026-12-12T13:16:56.185825+00:00
depends_on:
- 01M9EKVBXDHQ93FGTX2M9DF7C5
position_column: done
position_ordinal: ffffffffff9080
title: A "person" write is any stdio ACP connection; a new --home has no record
---
#security. From the hotfix 3 review (63066bce), separate from it. (a) ConnectionTable.swift:75-78: every stdio or in-memory ACP connection is `userDevice`, so a model's shell can start `acp-agent` over stdio and call settings/mcpServers through the tunnel as a PERSON (it records addresses). (b) `acp-agent --home /tmp/x` with its own config.yaml: that home has no record file, so first use trusts the model's entries, and the Keychain service does not depend on the home (KeychainSecretStore.swift:69), so the user's real items resolve. (c) Any app-side model that wraps SAHGraphQLEndpoint in a GraphQLTool would make its writes person writes (check the app). All need the shell (the known boundary); options belong to the user's decision (a sandbox of the agent's shell / the Keychain-held record). Possible cheap steps: the first-use marker per Keychain service (not per home); a person viewer only for the app's connection with a proof (e.g. the App Group socket) rather than any stdio peer.