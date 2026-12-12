---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9epqz45m2w79m6762s69z7w
  text: 'Multitool card ^qnrdaay (in work): `withFiles(...)` and `FilesCapability.init` get a REQUIRED `deniedPaths:`; the guard refuses each denied path and everything under a denied folder for every files verb, the files GraphQL group and the change feed (symlinks, `..`, volume case resolved; grep/glob skip it and say so; coded refusal with a person message). Our two withFiles sites change: pass the record file''s folder (AgentHome secrets folder). NOT covered: the shell tool and a runCode command can still read/write the record. Options at our layer: a sandbox/seatbelt profile for the shell process that denies the secrets folder, or keep the record where the shell''s user cannot write it (the Keychain-held bind = the user''s decision). Known limit, listed for the user with the Keychain decision.'
  timestamp: 2026-12-10T00:48:07.813548+00:00
- actor: claude-code
  id: 01m9f1009xzyq0g4zmkm3905tw
  text: 'Hotfix 3b (TestudoApp sjgz42a): with bb64a08f a model''s change of cluster.hosts made the cluster read THROW and stopped the app''s launch (no Settings without the agent): 3b turns every such throw into "off for this start + warning". TRUTH: after a changed cluster address there is NO way today for a person to turn the cluster on again: a hand edit has no viewer, `secrets confirm` was removed, the app has no cluster UI (TestudoApp). A repair by "a person''s password write records the address" reopens round-3 finding F unless the person SEES the hosts in that write (the elicitation names them; the record takes the shown hosts). Pending: TestudoApp says whether a cluster password path exists; else the repair is the user''s UI decision (coordinator asked).'
  timestamp: 2026-12-10T03:47:16.925720+00:00
depends_on:
- 01M9EF2J449RKVJ24SS42V3RRV
position_column: done
position_ordinal: ffffffffac80
title: 'A Keychain secret follows an entry''s name, not its address: a model can carry it to a new host'
---
#security. From the independent review of hotfix 2 (a8047616), 2026-12-09. One root: a secret is tied to the entry's NAME, not its ADDRESS. (1) CRITICAL: a model edits a user-level MCP server's own url/command/args, keeping its own header reference → token to the new host (SecretReferenceGuard.swift:45 checks only the project layer; SettingsStore.swift:800,834 never re-checks an unchanged reference); same for cluster.hosts + cluster-password. (2) HIGH: shared-item rule counts the model-controlled merged tree: clear tools.web.apiKeys.tavily, then add a stdio server with env T: keychain:tavily-api-key. (3) HIGH: a project server can name an item that no user-level entry names (another project's session-level item, an orphan) — lowerItems (SecretReferenceGuard.swift:50-56). (4) MEDIUM: tools.mcpTrash is writable, trash records have ownItem nil (SettingsSecretKeys.swift:141) → planted record + restore copies a token. Low: `hasValue` lets a model probe item names (SettingsEngine.swift:182-193); url/command/marketplace URLs with embedded tokens are not redacted; check SecItemCopyMatching account case-sensitivity.
PROPOSAL (waits for the coordinator/user): bind each Keychain item to its entry's key path + address in the item's own attributes; resolve only for a matching entry; else no secret, no connect, doctor line "enter its token again". Needs a one-time bind of existing items = a migration of stored data (ask the user first). Also: refuse tools.mcpTrash writes through the settings endpoint.