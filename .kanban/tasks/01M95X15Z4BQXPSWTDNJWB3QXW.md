---
comments:
- actor: wballard
  id: 01m968fncfc739e9jzt8qhvvqm
  text: 'Coordinator, from the Marketplaces session: the package has the new type `LiveMarketplaceStore`, which follows the registry, so a sync directly after an add is correct. The host makes ONE `LiveMarketplaceStore` and gives it to the `marketplaces` endpoint, to the tool and to each reader of the layers (skills, agents, profiles). Use it in this task.'
  timestamp: 2026-12-06T18:05:00.175631+00:00
- actor: wballard
  id: 01m96bmw6b8b6a5fy7prqby5aa
  text: 'Coordinator, from the Marketplaces session (its task ^6v9djff): (1) Use `MarketplacesGraph(store:)` for a host with a storage and `MarketplacesGraph(defaultSources:)` for a host with none; the `registry` of the other `init` is not optional. (2) Each tool call must run in its `ToolContext`, as `ToolMounting` does; without it the package cannot see a child run and cannot give `CHILD_RUN`. (3) The refusal in `SettingsMarketplaceSourceStorage` can stay as a second protection; the package refuses first. (4) When the storage refuses a write as read-only, its message goes to the caller as it is: put no URL, no absolute path and no credential in that message.'
  timestamp: 2026-12-06T19:00:16.715648+00:00
- actor: claude-code
  id: 01m96m3mv2zmmgcsaeqrga8yh6
  text: |-
    Changed design (message of the coordinator, 2026-12-06; contract section "The scope of the marketplaces", TestudoApp 97641ac9). This replaces "the host makes ONE `LiveMarketplaceStore`" in the older comment.
    - A project list stays: it replaces the server list for its folder, and an empty list turns the marketplaces off.
    - The host keeps one `LiveMarketplaceStore` for each DIFFERENT list. Sessions with the same list share it. The snapshot cache on the disk is shared.
    - The endpoint, the tool, the skills, the agents and the profiles of a session use the store of the list of its folder.
    - A marketplace has the field `layer` (`USER` or `PROJECT`). A write with no `layer` changes the list in force. An add with `layer: PROJECT` and no project list starts the project list as a copy of the list in force plus the new item.
    - The read part (a store for each list) can start. The write part waits for the storage port of Marketplaces; the coordinator sends the design.
  timestamp: 2026-12-06T21:28:09.314582+00:00
- actor: claude-code
  id: 01m96m7zzx79bd4xycawhszkwv
  text: |-
    The port shape (message of the coordinator, 2026-12-06; task ^08zmrc0 of Marketplaces, not pushed yet). It replaces "one store for each different list" in the comment before this one.
    - `MarketplaceSourceStorage` stays the storage of ONE list. Make two values: the present one for the user level, and one for the project level of a folder. The project storage reads and writes ONLY the project file, not the merged settings.
    - New requirement with a default: `func storedSources() async throws -> [MarketplaceSource]?`. It gives nil when the layer has no list, and [] for an empty list. `resetSources()` of the project storage removes the key.
    - Make ONE `LiveMarketplaceStore` for the user list, and one `FolderMarketplaceStore(user:project:projectRoot:)` for each folder. Do not key the stores by the content of the list.
    - `FolderMarketplaceStore` is a `MarketplaceLayerProviding`: the skills, the agents and the profiles of the session read it, and `MarketplacesGraph(store:)` accepts it. Call its `load()` when a settings file changes.
    - The package selects the list in force and does the copy for a project write. Write no such rule here.
    - The scope of the `marketplaces` endpoint is `sessionFolder`, not `server`.
    - Do NOT mount two different lists over one cache folder before Marketplaces has pushed its cache correction. The coordinator sends the commit id.
    - The build, the tests and the push of this card wait for that commit.
  timestamp: 2026-12-06T21:30:31.805828+00:00
- actor: claude-code
  id: 01m96pnpnd9r0t4vq37zh6mbky
  text: |-
    ### implement — first mount, changed
    - Commit: 977af622 on the local branch `import-marketplaces` (not pushed), with Agents 923c778 and Marketplaces ef37c17.
    - Evidence: the build is complete with no warning from `Sources/` or `Tests/`; the full `swift test` passed (3268 tests in 350 suites).
    - The agent has one `LiveMarketplaceStore` over the USER list and one `marketplaces` endpoint. Each session and each agent run has the `marketplaces` tool. A run can only read and check. An external client can only read. The `skills` tool gets no marketplace list. The storage writes `enabled: false`.
    - Open points: (1) the tool gives the USER list also in a folder with a project list; (2) a running session does not see a sync of the endpoint before the list changes; (3) a child agent run can still change the list through the general `settings` tool.
    - Next step: the folder store (`FolderMarketplaceStore`), after Marketplaces pushes it. Points 1 and 2 go away with it.
  timestamp: 2026-12-06T22:12:58.157945+00:00
- actor: claude-code
  id: 01m96smkr14c93ke3mp215w02q
  text: |-
    ### review — findings
    - scope: the first part only (the first mount), `review sha 32ffdb74~1..32ffdb74`.
    - evidence: 2 findings (21 parts attempted, 0 failed; 17 files reviewed, 2 refuted). `SessionLifecycle.swift:229` and `SettingsMarketplaceSourceStorage.swift:134`, both `duplication/duplication`. The present code at 31e4434b still has the two faults at these lines.
    - The column did not change, because the card has more work (the folder store).
    - next: correct the two findings, then do the folder store.
  timestamp: 2026-12-06T23:04:48.129716+00:00
- actor: claude-code
  id: 01m96w5xv85wdsd8r552vqtzf8
  text: |-
    ### implement — the two findings, and the source of the folder store
    - Findings: c9265505 on the local branch `import-marketplaces` (not pushed). The two findings are corrected.
    - The full test of this commit is OPEN. The full test of 223c0609 (with this commit in it) had 3303 tests and 3 failures in `MCPCompositionTests`, at a load of about 95: `aClientServerThatConnectsGivesAConnectedOutcome`, `aConfigServerThatFailsAfterAConnectedConfigServerGivesAFailedOutcome` and `eachOutcomeWritesOneRecordWithItsNameTransportOriginAndResult`. Each one got `connectFailed` from the real test server. Another task corrects the cause.
    - Folder store: a4e65c18 (`wip:`) on the local branch `jwb3qxw-marketplaces-tool`, on top of 223c0609. It is NOT compiled. Only the syntax is checked. The Marketplaces pin did not move. The calls agree with the source of `FolderMarketplaceStore` on the local branch `marketplaces-layers-step2` of FoundationModelsMarketplaces.
    - Open points: the profiles (`ProfileMarketplaces`) still read the cache of the merged list with no session, but a project list will have its data in `<cache>/.lists/<key>/`. Thus the profiles of a project list need an API of Marketplaces, or a read through the folder store.
    - Next step: rebase on the correction of the MCP tests and run one full test. After the push of Marketplaces, move the pin, compile the `wip:` source and test it.
  timestamp: 2026-12-06T23:49:12.680164+00:00
- actor: claude-code
  id: 01m96w9jsz9ec2zser77yxed87
  text: |-
    Answer of Marketplaces for the snapshot of a project list (coordinator, 2026-12-06). It is ordered for the engine step 2 of ^08zmrc0, and it is not written or tested yet.
    - `MarketplaceStore.layers(of sources: [MarketplaceSource], layout: MarketplaceLayout, projectRoot: URL? = nil, cacheDirectory: URL = MarketplaceStore.cacheDirectory(), environment: [String: String] = ProcessInfo.processInfo.environment) -> [MarketplaceLayer]`: static, synchronous, no network, writes nothing.
    - `MarketplaceStore.listings(of:cacheDirectory:projectRoot:)` gets the new parameter `projectRoot`.
    - `ProfileMarketplaces.layers(of:)` calls `MarketplaceStore.layers(...)` in place of a temporary store. The order is the lowest precedence first, so our `.reversed()` stays.
    - `projectRoot` is the folder of the project ONLY when `sources` is the project list. It is nil when the user list is in force. It is the same folder as `projectRoot` of `FolderMarketplaceStore`.
    - A project list that no session opened yet gets the snapshot of the user list when the fields are equal. With other fields, there is no layer before the first sync. Test both.
    - For a sync of a project list use `FolderMarketplaceStore`. A `MarketplaceStore(sources:)` writes to the user list of the cache, so `startAtLaunch(cwd:)` must not make one for a project list.
    - The source a4e65c18 (`wip`, branch `jwb3qxw-marketplaces-tool`) follows `marketplaces-layers-step2`, a copy of work in progress. The final source is `marketplaces-layers`, and then `main`. Compare the calls again when the commit id comes.
  timestamp: 2026-12-06T23:51:12.447206+00:00
- actor: claude-code
  id: 01m96zdj8hvswymk4xy67m7c8t
  text: |-
    The folder store can start (coordinator, 2026-12-06). FoundationModelsMarketplaces `main` is 520784b, with `FolderMarketplaceStore` and `storedSources()`. It was tested with the Extras `main` of that day. Our Extras hold at d66db41 stays; say at once if 520784b does not build with it.
    Rules of Marketplaces:
    - One `LiveMarketplaceStore` for the user list, and one `FolderMarketplaceStore(user:project:projectRoot:)` for each folder. The host starts the user store itself.
    - `storedSources()` of the project storage gives nil for no list, and [] for an empty list, which stays in force. An error is thrown and is never nil.
    - `resetSources()` of the project storage removes the list.
    - Call `load()` of the folder store when the settings file changes in another way than through that package.
    - While `state.json` of the cache is damaged, each sync refuses the install and keeps the version. A person must correct or delete the file. The doctor must show this.
    - Not in 520784b, it comes as a small push: `MarketplaceStore.layers(of:layout:policy:projectRoot:cacheDirectory:environment:)` and `projectRoot` of `listings`. The profile catalog waits for that one. The name has a `policy` parameter now, which the earlier comment does not have.
    Work folder: the worktree `wt-folder`, branch `jwb3qxw-marketplaces-tool`, e7404b92 on ecc501e5.
  timestamp: 2026-12-07T00:45:48.689508+00:00
- actor: claude-code
  id: 01m970s88mpy0cazpheqncreb5
  text: |-
    Open items of the folder store (coordinator, 2026-12-06). No push before all of them are complete.
    - The endpoint and the tool of a folder (scope `sessionFolder`): not in Marketplaces 520784b, because `MarketplacesGraph` takes only a `LiveMarketplaceStore` there. It is in `main` b00c007, which needs a newer Extras, Router and Multitool. The source is written as a `wip:` commit on top, with no build.
    - The profile catalog: `MarketplaceStore.layers(of:layout:policy:projectRoot:cacheDirectory:environment:)` and `projectRoot` of `listings` are in 95bdd75. `layers` holds no snapshot: read the layers again for each use, and keep no URL. Use the policy of the store. When a sync deletes a snapshot between the read of the layers and the read of a file, read one more time from new layers. The source is in the same `wip:` commit.
    - The automatic pass at each session start blocks the push. The stores are shared now, and a second `start()` does no new pass. Thus a long-running host gets a new commit only after a restart, a change of the list or a sync by hand. Marketplaces accepted `public func updateAutomatically() async throws` on `LiveMarketplaceStore` and `FolderMarketplaceStore`. It is not on `main` yet. Rules: call it at each session start in a task that the table of the stores owns; a session start does not wait for the network; the end of one session does not cancel the pass of a different one; log an error of `load()`. The call and its test are in the `wip:` commit.
    - Last step: one common move of the pins (Marketplaces, Extras, Router, Multitool). The coordinator gives the ids.
  timestamp: 2026-12-07T01:09:40.244233+00:00
- actor: claude-code
  id: 01m977htw2z3ycrt03s9mrz1n6
  text: |-
    ### implement — the hang of one test run (cause not proven)

    One run of the filtered tests (703 tests, build on 7f5304ac with the pins of the common move) stopped with 0 % CPU for more than 4 minutes. I ended it. The next run of the same filter passed. This does not prove that the fault is gone.

    **Evidence**
    - Old log: `/private/tmp/claude-501/s/005059072056/scratchpad/fld-t1-hang.log`. It has exactly 35 blocks of 4096 bytes. 33 tests and 11 suites have no end line. These lines need only 3930 bytes, so the output buffer can hide almost all of them. Possibly only one test was stuck.
    - The sample of the process had no thread in our code, in libgit2 or in a file lock. I kept only its filtered lines. So the cause was a suspended task, and not a blocking call.
    - The 33 tests are in these suites: TranscriptSearchHostReadTests, ExternalContentCatalogTests, AgentTranscriptSearcherTests, TranscriptSearchUpdatesTests, AgentsToolTests, AgentSessionImporterTests, SessionImportTests, TranscriptSearchExternalTests, BoardContentCatalogTests, TranscriptSearchAgentUpdatesTests, SessionImportWiringTests.

    **The best candidate, found by reading only:** `BoardContentCatalogTests.theAdapterGivesTheTaskOfAWriteAndTheIdOfADelete` (a40fd85b, not in this work). The catch-up of `BoardContentCatalog.follow` can give a new task before the Kanban feed reads it. When the test then deletes the task, the feed compares "no task" with "deleted task" and gives no removal. The test waits for the removal with no limit. The coordinator made a card for it.

    **The waits of this work**
    - `MarketplaceStoreTable.stop()`: a FAULT, corrected. It waited for each automatic pass, and a pass in `git_remote_connect` does not see a cancel. Now it cancels the passes, then stops the stores, and does not wait for a pass. Gate test: `aRemoteThatHangsDoesNotHoldASessionOrTheStop`. It was not the cause of the hang, because no thread was in libgit2.
    - `updateAutomatically()` in the task of the table: nobody waits for it. It starts no new pass after a cancel.
    - The first start of a store waits for the first fetch, as before. A remote that hangs holds the first session start (comment on ^zq7zaf4).
    - The follow of the settings: the stream is open before its task starts. The end is the cancel in `release` or `stop`.
    - `load()` of Marketplaces dbc5330: each read waits for the read before it, and ends with its storage. I found no cycle.
    - `WriteQueue` of Marketplaces: `end()` is in a `defer`.
    - The profile catalog with `layers(...)`: no asynchronous wait, and at most one more read.
    - `waitUntilApplied()` of 3d4a4b8e: the new stream is open before the old stream ends. I found no lost wake-up. It was not in the build that stopped.

    `/private/tmp/claude-501/s/005059072056/scratchpad/hang-watch.sh` runs a test, and saves the sample and the open tests when it stops.
  timestamp: 2026-12-07T03:07:57.186122+00:00
- actor: claude-code
  id: 01m988b3csxvdvbbjfecfzc70k
  text: |-
    ### implement — changed
    - evidence: commit 1310adb9 on the branch jwb3qxw-marketplaces-tool, on c8ec3a05 after 2f44b617. Not pushed. Items 1 to 5 are complete, and no part is `wip:`. Pins: Marketplaces dbc5330, Extras 39db949, Router e82be3df, Multitool 73c22ce3.
    - tests: the filter of the related suites passed one time with 796 tests in 81 suites. The full `swift test` passed with 3375 tests in 363 suites, 0 failures and 2 planned known issues. The build gives 0 warnings. Log: /private/tmp/claude-501/s/005059072056/scratchpad/fld-full.log.
    - red proof: with the old wait for the passes in `MarketplaceStoreTable.stop()`, the gate test `aRemoteThatHangsDoesNotHoldASessionOrTheStop` hangs.
    - changes that a user sees: the `marketplaces` tool and endpoint work on the list in force of the folder of the session. The agent has no `marketplaces` endpoint with the server scope, so a call needs a session. Each later session start reads the remote heads again, and the session does not wait for this. `acp-agent doctor` shows a damaged `state.json`.
    - not proven: the hang of one earlier run (see the comment before this one). The first session start still waits for the first fetch, so a remote that hangs holds it (^zq7zaf4). `IntegrationTests/` was not built.
    - next: review.
  timestamp: 2026-12-07T12:40:59.545753+00:00
- actor: claude-code
  id: 01m988bwz32v8q44z2bgzq8rm9
  text: |-
    ### test — green
    - evidence: one full `swift test` of 1310adb9 with the watcher: 3375 tests in 363 suites, 0 failures, 0 stops, 2 planned known issues (`withKnownIssue` in ClosesHarnessesTraitTests and HarnessSmokeTests). The build of Sources and Tests gives 0 warnings. Log: /private/tmp/claude-501/s/005059072056/scratchpad/fld-full.log.
    - commit: 1310adb9 is on main (the coordinator pushed it).
    - next: review.
  timestamp: 2026-12-07T12:41:25.731446+00:00
- actor: claude-code
  id: 01m9fv9wrykxcgmznckabs48ty
  text: 'TRIAGE 2026-12-10: DONE — on origin/main: 32ffdb74 (each session has the marketplaces tool and endpoint), 1310adb9 (folder store), eaf3d468, 9f384474 (docs). The unchecked "Tests and docs" item is covered: `MarketplaceRegistryMountTests.swift`, `ChildRunMarketplaceTests.swift`, `MarketplaceStoreTableTests.swift` and the docs commit 9f384474.'
  timestamp: 2026-12-10T11:27:03.966632+00:00
depends_on:
- 01M95X1572FNVVGV350CMWZ24J
position_column: done
position_ordinal: ffffffffaf80
title: Mount the `marketplaces` tool in each session
---
- [x] Do this task after FoundationModelsMarketplaces has the `marketplaces` tool.
- [x] `ToolCatalog` makes the `marketplaces` tool as a top-level tool, so the session gives the `marketplaces` endpoint.
- [x] The tool gets `SettingsMarketplaceSourceStorage` as its storage port.
- [x] A child agent run can read and check, and cannot change the list (D193).
- [x] Add `marketplaces` to the reserved names of the MCP servers.
- [x] The `skills` tool of the session no longer gets the marketplace option.
- [ ] Tests and docs.

## Context

This task is one part of one piece of work on eight packages: the model tool and the GraphQL endpoint of each catalog noun get one shape, and the marketplaces get their own package. The full design is in the TestudoApp repository: `features/catalog-contract.md` and `features/decisions.md` (D249, D250, D251). The contract below is a copy. Build exactly these names, so each package agrees with the others. If the contract and this task do not agree, or the contract does not cover a case, stop and ask the TestudoApp coordinator; do not select a name of your own.

The profiles are in `Sources/FoundationModelsACPAgent/Models` (`ModelsGraph`, `ModelsEngine`, `ModelsGraphError`) and `Configuration` (`ProfileStore`, `ProfileMarketplaces`). The marketplace list is in `Settings/SettingsMarketplaceSourceStorage.swift`. The tools are made in `Tools/ToolCatalog.swift`.

### The rules

1. The tool and the endpoint of one noun have the same parameter names and the same aliases.
2. A package writes the names and the aliases of a noun one time, in one table that the operation resolver and `GraphQLNameRules` both read (EXTRAS-13).
3. When a name changes, the old name stays as an alias on the two sides. No caller breaks (D86).
4. The contract is for the catalog. An operation that runs work (`start agent`, `send agent`, `use skill`, `run script`) stays only in the tool.

### The operations of the tool

In the table, `<noun>` is the singular and `<nouns>` is the plural. Each operation accepts the two numbers.

| Operation | Aliases of the verb | Parameters |
|---|---|---|
| `list <nouns>` | `all` | none |
| `show <noun>` | `get` | `id` |
| `add <noun>` | `create`, `new` | `id`, `layer`, the fields of the noun, `content` |
| `edit <noun>` | `update`, `change` | `id`, `layer`, the fields of the noun, `content`, `path` |
| `remove <noun>` | `delete`, `rm`, `del` | `id`, `layer` |
| `enable <noun>` | none | `id` |
| `disable <noun>` | none | `id` |
| `list diagnostics` | `all` | none |

### The fields of the endpoint

| Root | Field | Aliases |
|---|---|---|
| Query | `<nouns>` | `list<Nouns>`, `all<Nouns>` |
| Query | `<noun>(id:)` | `get<Noun>`, `show<Noun>` |
| Query | `diagnostics` | `listDiagnostics` |
| Query | `cursor` | none |
| Mutation | `add<Noun>(input:)` | `create<Noun>` |
| Mutation | `update<Noun>(input:)` | `edit<Noun>` |
| Mutation | `remove<Noun>(input:)` | `delete<Noun>` |
| Subscription | `changes(after:)` | `<noun>Changes`, `<nouns>Changes`; `since` for `after` |

- Enable and disable are `enabled` in the input of `update<Noun>`. There is no separate mutation.
- The subscription gives the shared `IDChange` type: `cursor`, `at`, `added`, `changed`, `removed`. A cursor that cannot resume gives `RESYNC_REQUIRED`.
- Each mutation refuses a viewer with the trust `external` with `EXTERNAL_CLIENT_READ_ONLY`.

### The parameters

These names are the same in an operation, in an argument and in an input field.

| Name | Meaning | Aliases |
|---|---|---|
| `id` | The key of the item. | `name`, `<noun>Name`, `<noun>Id`, `<noun>ID`; `path` is the key of a file, with `id` as an alias |
| `layer` | The layer to read or write. | `source`, `target` |
| `enabled` | False for an item that is off. | none |
| `description` | The description of the item. | `sentence` for a rule |
| `body` | The Markdown body of the file of the item. | none |
| `content` | The full text of the file of the item. It is used in place of the separate fields. | `text` |
| `path` | Another file of the folder of the item, relative to that folder. | `document`, `file` |

- The values of `layer` are upper case in the endpoint and lower case in the tool, and the tool accepts the two: `USER`, `PROJECT`, and for a read also `DEFAULTS`, `MARKETPLACE` and `BUILT_IN`. A rule has also `FOLDER` and `AGENT`; `everywhere` is an alias of `USER`.
- A write with no `layer` writes `USER`.

### The state operations

A noun whose items come from a remote source has state operations. Today only `marketplace` has them. They are not catalog operations, and they are in the tool and in the endpoint.

| Operation of the tool | Aliases of the verb | Parameters | Mutation of the endpoint | Aliases |
|---|---|---|---|---|
| `check <nouns>` | `status` | `id` (optional: all the items when absent) | `check<Nouns>(input:)` | `<noun>Status` |
| `sync <noun>` | `refresh`, `pull` | `id` (optional), `force` | `sync<Noun>(input:)` | `refresh<Noun>` |
| `pin <noun>` | none | `id`, `sha` | `pin<Noun>(input:)` | none |
| `unpin <noun>` | none | `id` | `unpin<Noun>(input:)` | none |

- `update` is not an alias of `sync`: it is the alias of `edit`.
- Each item has the state fields `currentSha`, `latestSha`, `pinnedSha`, `syncedAt` and `syncError`. Each one is null when it is not known.
- `check` reads the remote and gives the items with a new `latestSha`. It installs nothing. `sync` installs the newest snapshot.
- A sync that ends gives one change in `changes(after:)`, with the id in `changed`.
- Each of the four mutations refuses an external client. A child agent run can `check`, but cannot `sync`, `pin` or `unpin` (D193).

### The content of a marketplace

A marketplace item has the fields `skills`, `agents` and `profiles`: the ids of the items that it gives. `show marketplace` gives the same three lists.

### The item

Each item has these fields: `id`, `name`, `description`, `body`, `path`, `layer { name root }`, `enabled` and `diagnostics`. A noun adds its own fields.

An item that comes from a marketplace has `marketplaceId`, the id of that marketplace; it is null for a local item. The older `marketplace` fields of `Agent` and `Skill` stay as they are.

Not each field applies to each noun:

| Noun | `layer` | `enabled` | `diagnostics` |
|---|---|---|---|
| `agent`, `skill`, `rule` | yes | yes | yes |
| `marketplace` | no: the list is one setting | yes | yes |
| `profile` | yes | no | yes |
| `file` | no | no | no |

A noun gives no operation and no field for a column that says no, and the conformance check knows this table.

The payload of `remove<Noun>` has `id`, `layer`, and the item that applies after the remove, or null.

### The diagnostics

One type, from the GraphQL toolkit of Extras: `code` (UPPER_SNAKE), `severity`, `id` (the id of the item, or null), `path` and `message`. The severity is `ERROR` (the item does not load), `WARNING` or `ADVISORY`.

### The error codes

`NOT_FOUND`, `<NOUN>_EXISTS`, `<NOUN>_READ_ONLY`, `INVALID_<NOUN>`, `EXTERNAL_CLIENT_READ_ONLY` and `RESYNC_REQUIRED`. A noun adds a code only for a failure that these codes do not cover.

### The order of the work

One package at a time, in the dependency order:

1. FoundationModelsExtras: the one alias table, the shared diagnostic type and the conformance checks.
2. FoundationModelsMarketplaces: the new package, the engine, the profile layer, the `marketplaces` endpoint and the `marketplaces` tool, with the state operations.
3. FoundationModelsSkills.
4. FoundationModelsAgents.
5. FoundationModelsRules.
6. FoundationModelsMultitool.
7. FoundationModelsACPAgent.
8. TestudoApp.
9. FoundationModelsExtras again: remove the `Marketplace` targets and libgit2.

#tool-consistency

## Review Findings (2026-12-06 16:41)

> Scope: `review sha 32ffdb74~1..32ffdb74` — reviewed the diffs only — lines this change added or modified. 17 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file

- [x] `Sources/FoundationModelsACPAgent/Agent/SessionLifecycle.swift:229` `duplication/duplication` — The new `await marketplaceStore.stop()` and `await settingsStore.stopWatching()` pair in `shutdown()` repeats the same two-line stop tail that the change also adds to `closeOpenSessions()`. If one copy changes, for example when a new store needs stopping, the other copy can drift out of sync. Move the two stop calls into one private helper, for example `stopStores()`, and call it from both `closeOpenSessions()` and `shutdown()`. Keep the call order the same. The helper is new code in this change, so the fix stays inside the change.
- [x] `Sources/FoundationModelsACPAgent/Settings/SettingsMarketplaceSourceStorage.swift:134` `duplication/duplication` — The new `if !enabled` block is a copy of the `if !autoUpdate` block just above it. Both write a `false` flag into `fields` when the flag is off. They differ only by the key name and the flag. The same change adds a second copy of a pattern that the function already handles with a loop over a list of pairs. Replace both `if` blocks with one loop over `[("autoUpdate", autoUpdate), ("enabled", enabled)]` that writes `.bool(false)` for each key whose flag is off. Keep the `select` branch as it is, because its value is not a boolean.