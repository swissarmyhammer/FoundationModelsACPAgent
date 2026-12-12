---
comments:
- actor: wballard
  id: 01m966xmbyypbrr3h04nqdprwc
  text: 'Coordinator, from the Marketplaces session: the `Marketplace` module will have `ProfileMarketplaces` and `ProfileMarketplaceProgress`, the names that this package has today, and FoundationModelsSkills exports `Marketplace`. So the commit that first takes the engine version with the profile layer must also change this package, or the test target does not compile (two types with one name). The exact change has four items in the comment on ^5ba6r6b of the FoundationModelsMarketplaces board (`../FoundationModelsMarketplaces/.kanban/tasks`): a typealias for the progress type; the local struct sends its calls to `Marketplace.ProfileMarketplaces`; the one file rule comes from `files(in:)`; one test file gets an explicit import. The git config isolation (`CGitConfigIsolation`) stays in this package. This change was not compiled here yet.'
  timestamp: 2026-12-06T17:37:40.734353+00:00
- actor: wballard
  id: 01m96dyvkstaf6frdaa0cmshbs
  text: 'Coordinator: the Marketplaces session wrote a NEWER comment on ^5ba6r6b of its board with six points for this task; read that one. The two most important: (1) give the `policy:` of this package to `ProfileMarketplaces`; (2) with the general update switch off, a first launch clones nothing, so there is no marketplace profile then; the launch must handle that case.'
  timestamp: 2026-12-06T19:40:40.953771+00:00
- actor: wballard
  id: 01m96eawqqz5nnxeqpa7xbdy73
  text: 'Coordinator, more points from the Marketplaces session: (1) The package writes no log. The old code logged each step of the launch and a warning for each failure; do this in the `progress` closure here, or the failures are silent. (2) For the marketplace layer use `files(of:)`, which holds the lock of the snapshot, not the static `files(in:)`. This replaces step 3 of the older note. (3) A changed `sha` or `ref` installs at the launch also with `autoUpdate` false (the package does this); a CLI user still needs a way to ask for a sync. (4) A remote that does not answer can block the launch, as before; the package gets a time limit in a later task. (5) A token in the query of a URL never gave access (libgit2 does not send the query); the credentials provider of the policy is the method that works. Correct each text that tells a user to put a token in the URL.'
  timestamp: 2026-12-06T19:47:15.319083+00:00
- actor: claude-code
  id: 01m9718bsy2rrmmsnt2z5aeeq9
  text: |-
    Plan of the coordinator (2026-12-06). This step starts when the common move (^85vyvwt with ^jwb3qxw) is pushed. Send the commit id of that push to the coordinator.
    - The push of the profile layer of Marketplaces (its ^5ba6r6b) is held until then. Its product `Marketplace` gets the public types `ProfileMarketplaces` and `ProfileMarketplaceProgress`, and we have public types with the same names. Skills re-exports `Marketplace`, so a file outside our module that imports both finds each name two times: `ComposedAgentTests.swift` and `ProfileMarketplacesTests.swift` (read from the imports, not built).
    - [ ] Remove our two types, and use those of `Marketplace`, in the same step as the Marketplaces push.
    - [ ] Re-export the two types from our module. TestudoApp uses `ProfileMarketplaceProgress` in four source files and one test, and needs no new import then.
    - [ ] Open: the new signature of `startAtLaunch`. The present one makes a `MarketplaceStore` that writes to the user list of the cache, which is wrong for a project list. Marketplaces sends the signature before the code. Read it and agree, or say what is missing.
  timestamp: 2026-12-07T01:17:55.390594+00:00
- actor: claude-code
  id: 01m972hw8qk12fsw05em4b8tzh
  text: |-
    The design of Marketplaces for the launch (2026-12-06). We said yes, with three points that Marketplaces must confirm before the code.
    - `startAtLaunch` and `makeStore` go away. `updateAutomatically(reporting progress: @escaping @Sendable (ProfileMarketplaceProgress) -> Void) async throws` comes on `LiveMarketplaceStore` and `FolderMarketplaceStore` (`.cloning(ids:)`, then `.finished(event)` for each one).
    - At launch: `try await folder.updateAutomatically { step in … }`, then `profiles.files(of: sources, projectRoot: root)`, with a nil root for the user list. `ProfileMarketplaces` keeps only `folders(of:projectRoot:)` and `files(of:projectRoot:)`. `ProfileMarketplaceProgress` keeps its name and its cases. Our `firstModelChoice` and `fallbackName` stay in our package.
    - The launch obeys `autoUpdate` and the policy. Today `update()` installs each new commit also with `autoUpdate` false.
    - A cancel of our task ends the call at once with `CancellationError`, and the pass continues. We then read the profiles from the disk. The host decides when it cancels.

    Open points:
    - [ ] A call that joins a pass of `start()` still reports `.cloning` and `.finished`.
    - [ ] The work on the disk (an old snapshot with no `profiles` folder is written again) is complete before the first network read, and a remote that hangs does not hold it.
    - [ ] With the automatic updates off, the call reports an event for each marketplace with no snapshot, so the app can tell why no model is there.
  timestamp: 2026-12-07T01:40:35.735930+00:00
- actor: claude-code
  id: 01m972k51cr7tyt06zk2fs78m7
  text: |-
    The three points are accepted, and the names are final (coordinator, 2026-12-06). Both calls are on `LiveMarketplaceStore` and `FolderMarketplaceStore`:
    ```swift
    public func prepareSnapshots() async throws
    public func updateAutomatically(reporting progress: @escaping @Sendable (ProfileMarketplaceProgress) -> Void) async throws
    public enum ProfileMarketplaceProgress: Sendable, Hashable {
      case cloning(ids: [String]); case finished(MarketplaceEvent)
      case automaticUpdateOff(id: String, reason: AutomaticUpdateOffReason, keptVersion: String?)
    }
    public enum AutomaticUpdateOffReason: Sendable, Hashable { case policy, environment }
    ```
    - `prepareSnapshots()` is the work on the disk, with no network: it applies each snapshot that waits for the next launch, and writes each old snapshot again. It is the launch of the store; a later `start()` does not do it a second time. A cancel ends the wait at once.
    - A call that joins a pass gets the same steps as the call that started it, also from `start()`. A marketplace whose pass ended before the call is not in `cloning`.
    - With the automatic update off (the policy, `checkOnly`, or `SKILLS_MARKETPLACE_AUTOUPDATE=0`), each marketplace that is on gets one `automaticUpdateOff` before a network read. A nil `keptVersion` means no snapshot, thus no model. A source with `autoUpdate` false does not get this step, and its first install works.

    The launch of the host, in this order:
    1. `try await folder.prepareSnapshots()`
    2. `try await folder.updateAutomatically { step in … }` (the host cancels when it wants)
    3. `let files = profiles.files(of: sources, projectRoot: root)`
    4. Later, in a task: `try await folder.start()`
    The shared user store starts in the same way.

    - [ ] The new case needs each `switch` with no `default`: `Sources/acp-agent/AgentComposition.swift:375`, and TestudoApp. With a nil `keptVersion`, the CLI tells the person why no model is there, and how to turn the update on.
    - [ ] An error of `prepareSnapshots()` or of `load()` at launch does not stop the host: log it, and read the profiles that the disk has.
  timestamp: 2026-12-07T01:41:17.484821+00:00
- actor: claude-code
  id: 01m977h7yphmx2fvf991q8ptfa
  text: |-
    A fact from ^jwb3qxw (2026-12-06, by reading): the FIRST start of a marketplace store in a folder waits for its first pass, and Marketplaces has no time limit for `remoteHead`. So a remote that hangs holds the first session start of that folder. This is not new.
    - [ ] With this card, a session start waits only for `prepareSnapshots()` (no network). `start()` and the automatic pass run in a task. Gate test: a remote that hangs does not hold the first `session/new` of a folder, and not the shutdown.
  timestamp: 2026-12-07T03:07:37.814961+00:00
- actor: claude-code
  id: 01m988rrw98z5t2y2h7z43gyts
  text: |-
    Do this with the card (coordinator, 2026-12-07): `MarketplacePolicy` already has `init(…, environment: [String: String] = ProcessInfo.processInfo.environment)` as its last parameter. Today we use `MarketplacePolicy()` at `ProfileMarketplaces.swift:131-133`, so the policy reads the process environment, and `layers(...)` and the store read `settingsFolders.environment`.
    - [ ] Use `MarketplacePolicy(environment: settingsFolders.environment)`. The policy can then not be a static value.
    - [ ] Test: a temporary environment with `SKILLS_MARKETPLACE_AUTOUPDATE=0` turns the automatic update off, and the real process environment has no effect.
  timestamp: 2026-12-07T12:48:27.529317+00:00
- actor: claude-code
  id: 01m98dwg7w0xh82x7py8z09s63
  text: 'Marketplaces (coordinator, 2026-12-07): a `cloning` step always gets its end now. If the list removes the marketplace before its first install ends, the end is `finished(.failed(id, error: "cancelled", keptVersion: nil))`. This form is good for us: the app shows it as a failed install. The reset removal of the same push breaks `MarketplaceRegistryMountTests.swift:96` (card "No reset marketplaces").'
  timestamp: 2026-12-07T14:17:52.636397+00:00
- actor: claude-code
  id: 01m98ynnqzbkbx6y3e7t0r18c9
  text: |-
    Marketplaces facts (coordinator, 2026-12-07 ~13:20 CST). Its profile layer is merged there and pushes after its run; no public signature changes.
    LAUNCH ORDER (user: "sync … on start … 'before start' to get the model profiles"): before the host reads the model profiles and before the first session: `try await store.prepareSnapshots()` (no network), then `try await store.updateAutomatically(reporting:)` (returns when each pass ended; progress `cloning(ids:)`, `automaticUpdateOff`, `finished`), then the profile read (`ProfileMarketplaces`), then `start()`. Today nothing calls the two before the profile read, and `MarketplaceStoreTable.swift:216-231` calls `updateAutomatically()` at each session start: that goes to the host start. The user also REMOVED the periodic pass (`checkInterval` goes away): no timer.
    FACTS: an absent network ends the pass at once with `FAILED_SYNC`, the installed snapshot stays in use. A SILENT server has no deadline today (`MarketplacePolicy.fetchTimeout` nil by default; libgit2 can block); only a cancel of our call ends our wait (the pass continues in the background; the installed snapshot is used). The launch deadline must be a value with a source in the host, or none; design to the coordinator after the first step 3 build result.
  timestamp: 2026-12-07T19:11:14.687849+00:00
- actor: claude-code
  id: 01m98z35qe8pzzph88be99t899
  text: 'DECISION of the user (2026-12-07): "Wait, show progress, let me skip". No number. The launch waits for the sync with a progress line ("Syncing marketplaces: <ids>"); a person can skip the wait; at a skip the host goes on with the installed snapshot, says so in the doctor and a progress event, and the pass continues in the background. A headless launch waits until the server answers or the connection fails (say it in the README). The host gives a skip that the app can call (a cancel of the launch sync; name the ACP method or the GraphQL field and send it to the coordinator for TestudoApp). `SKILLS_MARKETPLACE_AUTOUPDATE=0` stays the way to start with no sync. The periodic pass is removed (no `checkInterval`).'
  timestamp: 2026-12-07T19:18:37.038620+00:00
- actor: claude-code
  id: 01m98zhqwm23qqmy9qpk6shpk5
  text: |-
    Marketplaces main edc3ea3 (2600b46 profile layer + edc3ea3 review fixes; tested with Extras 7061284; no public signature changed): take it in place of 0ee6df1.
    (1) NAME CLASH: our `public struct ProfileMarketplaces` (`Configuration/ProfileMarketplaces.swift:36`) vs `Marketplace.ProfileMarketplaces`: uses at `ComposedAgent.swift:284`, `ProfileStore.swift:359`, `RoutedACPAgent.swift:683`/`:716`, `Tools/MarketplaceStoreTable.swift:81`, `acp-agent/AgentComposition.swift:353`, `Tests/…/MarketplaceStoreTableTests.swift:56`; doc links `ComposedAgent.swift:201`, `ConfigurationLoader.swift:526`, `DefaultProfiles.swift:10`, `ProfileStore.swift:17`/`:143`, `RoutedACPAgent.swift:627`, `AgentComposition.swift:317`. Delete ours, use theirs; our `startAtLaunch(cwd:reporting:)` becomes the launch order: `prepareSnapshots()`, `updateAutomatically(reporting:)`, the profile read, `start()`, with the progress line and the skip (user decision).
    (2) `MarketplaceRegistryMountTests.swift:96` (`registry.reset()` gone). (3) `ChildRunMarketplaceTests.swift:47` (`check marketplaces` gone). (4) `README.md:570-573`.
    Fact: with `nextLaunch`, a launch that a preparation begins now serves only the snapshot that waited at that time. To come: the periodic pass and `checkInterval` go away (we set none), then the silent server.
  timestamp: 2026-12-07T19:26:34.388492+00:00
- actor: claude-code
  id: 01m997cqr9jbsnfbtj9sh5ae6f
  text: 'Marketplaces main 7006f76 (the silent server; in place of b35e82c): (1) `LibGit2Transport()` has NO default: write `LibGit2Transport(stream: .cancellableStream)` (a cancel, `stop()` and `fetchTimeout` then end a call to a server that sends nothing) or `.streamOfTheHost`; each `LibGit2Transport()` and each short `MarketplaceStore` init that relied on the default breaks: search `LibGit2Transport(`. (2) The registration is for the whole process, the last one wins: register our own libgit2 socket stream (if any) before the first cancellable transport. (3) The launch skip (a cancel of the call) and `stop()` now really end a fetch against a silent server. `LibGit2Transport.isCancellableStreamRegistered` tells the doctor whether the stream is in use: show it there.'
  timestamp: 2026-12-07T21:43:39.017266+00:00
- actor: claude-code
  id: 01m99jaz7e7jb9km8gmzh10qer
  text: |-
    Lane D (2026-12-07): commit 3595943d on lane/D (merges after lane H). Pin Marketplaces 5a29bebf8f17e2032eaa6d97190051b94ce1c159. Done: the launch order in `firstModelChoice(cwd:using:launch:)` (prepareSnapshots → updateAutomatically(reporting:) → the profile read); the progress line "Syncing marketplaces: <ids>"; `MarketplaceLaunchSync.skip()` for TestudoApp (state .waiting/.synced/.skipped(ids:)/.failed(errors:)); errors are logged and do not stop the host; each transport is `LibGit2Transport(stream: .cancellableStream)`; doctor rows for the cancellable stream and the launch sync. D2 68/68, D3 24/24. API change for TestudoApp: `compose(...)`/`RoutedACPAgent.init` take `marketplaceLaunch: MarketplaceLaunchSync` in place of `marketplaceProgress:`.
    NOT DONE: a session start still waits for the network at the first `session/new` of a folder (the card wants only prepareSnapshots, with the pass in a task); `MarketplacePolicy(environment:)` and its test; the CLI line when the automatic update is off and no snapshot exists.
    QUESTIONS (to the coordinator): (1) one store or two: the launch syncs through its own store, not the session table store (that store needs the profile name at init); proposal: make the SettingsStore fallback name settable once, make the stores before the choice in `compose`, and give them to RoutedACPAgent; (2) the skip name `MarketplaceLaunchSync.skip()`, and whether an ACP method or GraphQL field is wanted; (3) should Marketplaces' `ProfileMarketplaceProgress` get a `skipped` case in place of our host `MarketplaceLaunchStep.skipped`?
  timestamp: 2026-12-08T00:54:55.470036+00:00
- actor: claude-code
  id: 01m9fv9zf0msp6mwde6afm9np1
  text: 'TRIAGE 2026-12-10: READY — the launch order is on origin/main (3595943d: prepareSnapshots → updateAutomatically → profile read, skip, progress line; our `ProfileMarketplaces` is gone, now `SettingsProfileMarketplaces.swift`). Still open, all in this repo: (1) `SettingsProfileMarketplaces.swift:120` still calls `MarketplacePolicy()`, not `MarketplacePolicy(environment: settingsFolders.environment)`, and its test; (2) the first session of a folder still waits for the network: `MarketplaceStoreTable.start(_:of:key:)` awaits `store.start()` (the comment of 2026-12-07T03:07 wants only `prepareSnapshots()` there, the pass in a task, with the gate test of a hanging remote); (3) the CLI line when the automatic update is off and no snapshot exists. The "one store or two" question is card ^akxw489.'
  timestamp: 2026-12-10T11:27:06.720829+00:00
- actor: wballard
  id: 01m9n27jc96amcmjpf94xqb389
  text: The profile layer comes from the Marketplaces package and the launch waits for the sync. Commits 3595943d and 236ba7ed. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:19.977380+00:00
depends_on:
- 01M95X14E4E4C7N11DQD7TY0P4
position_column: done
position_ordinal: fffffffff880
title: Use the profile layer of FoundationModelsMarketplaces
---
- [ ] Do this task after FoundationModelsMarketplaces has the profile layer (its task "Move the profile layer of the marketplaces from FoundationModelsACPAgent").
- [ ] Remove the moved part of `Configuration/ProfileMarketplaces.swift` and call the package.
- [ ] The decode of a profile file and `ProfileStore` stay here.
- [ ] The sync at launch still runs before the first model choice.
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