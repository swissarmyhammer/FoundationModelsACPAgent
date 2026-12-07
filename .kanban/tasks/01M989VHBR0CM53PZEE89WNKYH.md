---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m98adk9d285etzhzmnshv840
  text: |-
    Research (worktree wt-settings, branch settings-external, base 1310adb9):
    - The `settings` endpoint of a session (SettingsTool.graphQLEndpoints) is the same instance as the agent endpoint. The tunnel finds the agent endpoint first (GraphQLTunnel.swift tunnelEndpoint). Thus one check in the endpoint covers both routes.
    - Prevailing helper: `GraphQLViewer.requireMutationAccess(for:)` in FoundationModelsExtras (GraphQLViewer+MutationAccess.swift). Rules, agents and marketplaces use it. The correction uses it too.
    - SettingsGraphContext has no viewer today. The correction adds `viewer` to the context. Each of the three mutation resolvers (updateSetting, clearSetting, setReasoningEffort) calls the check first. SettingsTool keeps the call with no viewer.
    - RED test: Tests/FoundationModelsACPAgentTests/SettingsExternalViewerTests.swift (external update of tools.mcp, external clear, external setReasoningEffort, external read, userDevice update and clear, call with no viewer).
  timestamp: 2026-12-07T13:17:18.509699+00:00
- actor: claude-code
  id: 01m98aeexkjwb60yp73nss4pg4
  text: |-
    Step 3 — reads of `settings` that an external viewer gets (by reading, not changed). Paths are relative to Sources/FoundationModelsACPAgent.
    1. `Query.setting(keyPath:)` gives the raw merged YAML of each key (Configuration/SettingsStore.swift `value(at:cwd:)`). Settings/SettingsEngine.swift `reading` redacts only the two secret paths of Settings/SettingsSecretKeys.swift `paths`: `tools.web.apiKeys.*` and `tools.mcp[*].headers.*`. For these, the read gives the `keychain:<name>` reference name and `hasValue` (whether the keychain has the item). It never gives the secret value.
    2. `tools.mcp[*].env` values show as plain text, by design (SettingsSecretKeys doc comment: "An `env` value of an MCP server is not a secret key"). A token in `env` (for example GITHUB_TOKEN) is readable. Also the `command`, `args` and `url` of each MCP server. Note: the `mcpServers` endpoint refuses each READ of an external viewer with UNTRUSTED_CLIENT (Multitool MCPServersGraph.swift `requireTrusted`), but `settings` gives the same list.
    3. `cluster.password`, `cluster.adminPassword`, `cluster.sshKeyPassphrase` are ConfiguredSecret values (Configuration/ClusterConfiguration.swift), but they are not in SettingsSecretKeys `paths`. A literal that a user wrote in config.yaml shows as plain text in a `setting(keyPath: ["cluster"])` read. A `keychain:` reference shows only the name. `cluster.sshKey` (a key file path), `cluster.user` and `cluster.hosts` show too.
    4. Paths of the user: `tools.files`/`tools.shell` options (for example `storeDirectory`), `cluster.workerDirectory`, the marketplace list (`tools.marketplaces`, sources with local paths or URLs), the profile, `profiles`.
    5. `Query.problems` gives the absolute path of the config.yaml of the user level (it holds the home folder and the user name), and the line of the error.
    6. `cwd` is free on the agent endpoint: an external viewer can give the absolute path of ANY folder to `setting`, `problems`, `cursor` and `Subscription.changes`, and read the session level of a project that it does not own. The tunnel checks the folder only for an endpoint with the session-folder scope (Agent/GraphQLTunnel.swift `requireVisibleFolder`); `settings` has the server scope. `cursor(cwd:)` also starts to watch that folder.
    7. `Subscription.changes` without cwd gives each key path of each change of the user level; with a cwd, also the cwd of each session level change.
  timestamp: 2026-12-07T13:17:46.803648+00:00
- actor: claude-code
  id: 01m98af68n62h08mewkbgsn1gz
  text: |-
    Step 4 — other endpoints: mutations that an external viewer can call (by reading at 1310adb9 with the pinned checkouts; not changed in this card). Paths under .build/checkouts are of the pinned packages.

    REFUSE each mutation of an external viewer (no gap found):
    - `models` (agent): addProfile, updateProfile, removeProfile, saveProfile — Sources/FoundationModelsACPAgent/Models/ModelsGraphProfileMutations.swift:196,205,214 and Models/ModelsGraph.swift:268 (`refuseExternal`, ModelsGraph.swift:279).
    - `mcpServers` (agent): add/update/remove/setMCPServerEnabled, and the reads too — FoundationModelsMultitool/.../MCP/Registry/MCPServersGraph.swift:172 (`requireTrusted`, code UNTRUSTED_CLIENT, not EXTERNAL_CLIENT_READ_ONLY).
    - `files` (session folder): addFile, updateFile, removeFile, patchFiles, addFolder, removeFolder — FoundationModelsMultitool/.../Files/FilesGraphMutations.swift:409 (`write(in:)`).
    - `agents`: addAgent, updateAgent, removeAgent, addSchedule, updateSchedule, removeSchedule — FoundationModelsAgents/.../Graph/AgentsGraphMutations.swift:321 (`writableRegistry`), AgentsGraphScheduleMutations.swift:155,184,213.
    - `skills`: addSkill, updateSkill, removeSkill — FoundationModelsSkills/.../GraphQL/SkillsGraphMutations.swift:167,198,224.
    - `rules`: addRule, updateRule, removeRule — FoundationModelsRules/.../Graph/RulesGraphMutations.swift:85,94,104.
    - `marketplaces`: each mutation through `mutate` — FoundationModelsMarketplaces/.../GraphQL/MarketplacesGraphSchema.swift:131,135.
    - `codeContext`: no mutation.

    OPEN to an external viewer (a mutation runs):
    - `snapshots` (agent, server scope): `rollbackTimeline` — FoundationModelsMultitool/.../Snapshots/SnapshotsGraphSchema.swift:251, check `canRollBack` :167 admits an external viewer for a session that it OWNS. It restores files of the session folder.
    - `kanban` (session folder): each mutation (initBoard, updateBoard, add/update/delete/undelete/move/copy/complete/assign/unassign/tag/untag/reject Task(s), comments, tags, renameTag, columns, actors, checklist items, undoChange, redoChange, repairLinks, collectBoards, patch) on the board of the folder of its own session — FoundationModelsKanban/.../GraphQL/BoardReach.swift:23 (`.ownBoard`), KanbanGraph.swift:300,361. No trust refusal; only the reach is limited.
    - `sessions`: addSession/startSession REFUSE (SessionsGraphMutations.swift:458); continueExternalSession and rebuildExternalSessionIndex REFUSE (SessionsGraphExternal.swift:559,591). OPEN: updateSession, tagSession, untagSession, renameSession, pinSession, unpinSession (owned session; `changedSession` SessionsGraphMutations.swift:740, `ownedSummary` :306); removeSession, archiveSession, unarchiveSession (a VISIBLE session, not only owned: :746-747); forkSession (owned, :653); sendMessage (to an owned session, else a not-owned receipt, :679); replyMessage (visible, :706). Note: pinSession changes the Pinned list of the server (shared by all clients).
    - `settings` in a session: the same instance as the agent endpoint (SettingsTool.graphQLEndpoints gives `endpoint`), thus this card closes it too.
  timestamp: 2026-12-07T13:18:10.709318+00:00
- actor: claude-code
  id: 01m98db70y8640mpryq9q85my8
  text: |-
    RED proven (the fault is real). `swift test --skip-build --filter SettingsExternalViewerTests` at 1310adb9 + the new test file only, after "Build complete!" (log /private/tmp/claude-501/s/005059072056/scratchpad/settings-red-test.log): 7 tests, 5 issues.
    - anExternalUpdateOfTheMCPServersIsRefused: no error code, and then `setting(tools.mcp).level` is USER. The external connection (bearer token "other") WROTE an MCP server with `command: /usr/bin/true` to the user level.
    - anExternalClearIsRefused: no error code, and the USER value of compaction.trigger is gone. The external connection CLEARED a user key.
    - anExternalReasoningEffortChangeIsRefused: the code is not EXTERNAL_CLIENT_READ_ONLY (the endpoint gives NO_SESSION).
    - Pass as expected: the external read, the userDevice update and clear, the call with no viewer.
    Note: the build folder copy held a ModuleCache of wt-import; the first build failed with "missing required module 'SwiftShims'". I removed only wt-settings/.build/out/ModuleCache.noindex and built again.
  timestamp: 2026-12-07T14:08:26.142048+00:00
- actor: claude-code
  id: 01m98f8xbb78gg2pv7wyvrhm9p
  text: |-
    ### implement — changed
    - evidence: commit 9260a96c on branch settings-external (worktree wt-settings), rebased on origin/main 68582cb2, Package.resolved = main-68582cb2.Package.resolved (no diff). 4 files: Sources/FoundationModelsACPAgent/Settings/SettingsGraph.swift, Settings/SettingsGraphSchema.swift, Settings/SettingsTool.swift, Tests/FoundationModelsACPAgentTests/SettingsExternalViewerTests.swift. SettingsGraphContext holds the viewer; updateSetting, clearSetting and setReasoningEffort call `GraphQLViewer.requireMutationAccess` first (EXTERNAL_CLIENT_READ_ONLY). The reads do not change.
    - related suites on 68582cb2: "Build complete!", zero warnings from Sources/ and Tests/, 100 tests in 7 suites passed (log scratchpad/settings-rebase-test.log). One earlier run on 1310adb9 had a failure in GraphQLTunnelTests.anUnsubscribeEndsOnlyTheSubscriptionOfItsOwnConnection: the probe endpoint recorded the two viewers in the other order (a race of two subscribe calls, not in `settings`). It passed on the new base.
    - full test (hang-watch.sh, behind the lock): 3390 tests in 365 suites passed after 81.035 s with 2 known issues (the harness self-tests), exit 0, no hang. Log /private/tmp/claude-501/s/005059072056/scratchpad/settings-full.log. Load average 11.10 at the start, 18.49 at the end (08:41).
    - not pushed. origin/main is now f902f49c (no pin change); the coordinator decides on a rebase.
    - stopped here for the pause (09:00 to 10:00). Card stays in doing for review.
  timestamp: 2026-12-07T14:42:07.851385+00:00
- actor: claude-code
  id: 01m98nv8kprzxrcdpxdprg81mz
  text: |-
    ### Review (2026-12-07, second Mac)
    Pushed to `main`: 5c6a0480 (write refusal), ead2c08f (read refusal, `UNTRUSTED_CLIENT`), 93133a28 (cluster secret keys), 4cac916f (README trust text, tool redaction test). Full run 3401 tests in 366 suites green.

    `review sha 013a6da9..4cac916f`: 1 finding confirmed, 2 refuted.
    - [x] `SettingsGraphSchema.swift:356` reuse: the `external` trust test is written twice (here and `ModelsGraphResolver.refuseExternal`). Not corrected here: `GraphQLViewer` is in Extras, and the one home of this rule is the field mark table that Extras builds now. Moved to the card "The external refusals of `settings` and `models` become field marks of Extras".

    No finding stays open on this card. Done.
  timestamp: 2026-12-07T16:37:00.662908+00:00
position_column: done
position_ordinal: ffffffff80
title: An external client cannot change the settings through the GraphQL tunnel
---
## Why
Security, found by reading 1310adb9 (2026-12-07), not by a run. The `settings` endpoint is an endpoint of the agent with the server scope (`Agent/GraphQLTunnel.swift:31-32`), so each connection reaches it through `_sah/graphql/execute`. `SettingsGraph.execute` ignores the viewer (`Settings/SettingsGraph.swift:132`, `:176`: `viewer _:`). So a client with the trust `external` can call `updateSetting` and `clearSetting` at the user level.

The `models` endpoint refuses each mutation of an external viewer (`ModelsGraph.swift:280`, `externalClientReadOnly`). The `mcpServers` endpoint of Multitool does too (`MCPServersGraph.swift:173`). The settings endpoint does not.

## The effect (by reading)
An external client can write `tools.mcp` with a server command, the shell settings, a marketplace list, the profile, the hooks. A new session then starts that MCP server command. This is code execution by a client that has only the trust `external`.

## Work
- [ ] A test first: an `external` connection calls `updateSetting` and `clearSetting` through the tunnel, also for `tools.mcp`. It must be refused before the correction. Today it is not refused, if the reading is right.
- [ ] Each mutation of `settings` refuses a viewer with the trust `external` with `externalClientReadOnly`, the same as `models`. Reads stay. Check which reads give secrets (an API key, a token, an environment value) to an external viewer, and write it here.
- [ ] Check each other endpoint of the agent (`snapshots`, and each session endpoint: `files`, `kanban`, `agents`, `skills`, `rules`, `sessions`) for a mutation that an external viewer can call, and list it here.
- [ ] A `userDevice` viewer keeps each write, as today.
- [ ] The full `swift test` is green. #security