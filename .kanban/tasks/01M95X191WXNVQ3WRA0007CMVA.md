---
comments:
- actor: claude-code
  id: 01m961t6vn0hfpa68cze2b0g9n
  text: The coordinator answers for this task are in the newest comment of ^1ca1qaz (2026-12-06). ^1ca1qaz and this task are one change. `saveProfile`, `deleteProfile` and `profileNotes` stay as their own fields with their old arguments and types; they are not aliases.
  timestamp: 2026-12-06T16:08:25.717164+00:00
- actor: claude-code
  id: 01m962dsvscw2az727wv6k5wsa
  text: 'Research (contract at TestudoApp 7f8b6b93): `diagnostics`, the `diagnostics` field of a profile, and the new codes (`NOT_FOUND`, `PROFILE_READ_ONLY`) are tasks of ^f9z0jf1, so they stay there. This change adds only `PROFILE_EXISTS`. Until ^f9z0jf1, an update or a remove with no file gives `NO_PROFILE_FILE`, as `deleteProfile` does today. The precedent of Skills and Agents: `add` and `update` give the item type, and the payload of `remove` is `Remove<Noun>Payload { id layer <noun> }`. The fit cache has the name of the profile as its key, so an update can give the fit of the old models; the key must include the content of the profile.'
  timestamp: 2026-12-06T16:19:07.769659+00:00
- actor: claude-code
  id: 01m96301xktdp09cjq4vnssv9h
  text: 'Open question for the TestudoApp coordinator: the contract gives the item `layer { name root }`. `ModelProfile.layer` is the enum `ProfileLayer` today, and an object type breaks each old selection `{ layer }`. Does `layer` of a profile stay the enum, or does it get the object type? This change keeps the enum. It adds the contract fields `id` and `path`. It does not add `body` (a profile file is YAML and has no Markdown body) or `marketplaceId`.'
  timestamp: 2026-12-06T16:29:05.843396+00:00
- actor: claude-code
  id: 01m963my9j890z25644e286maf
  text: |-
    Coordinator answer (swissarmyhammer-92, 2026-12-06) to the question about `layer`:
    - `layer` of a profile becomes the object `ProfileLayer { name root }`. `name` has the enum type `ProfileLayerName`. `root` is nullable.
    - The `layer` of the inputs stays the enum (`ProfileLayerName`), with the same values.
    - The `models` endpoint increases its `version` in the same change.
    - The docs of the change tell the break: an old selection `{ layer }` becomes `{ layer { name } }`.
    - Extras will give the helper `addLayer` (its task ^5bg5pvd, not on main yet). Until then, write the type here with these names.
    - Do not change TestudoApp. Its task ^zf5qqnc has the change of its Models pane.
    The build hold is still active.
  timestamp: 2026-12-06T16:40:30.258119+00:00
- actor: claude-code
  id: 01m963rnqta7dvvcqd3cr9vydn
  text: |-
    The written code now has the `layer` answer: `ProfileLayer { name root }`, the enum `ProfileLayerName`, the schema version "2", and the README text about the break. `root` is the folder that holds the `profiles` folder of the layer. Also, as the contract says, an update or a remove with no `layer` now changes the writable layer of the highest precedence that has the file. Nothing is compiled, tested or committed, because the build hold is active.

    Open question for the TestudoApp coordinator: the contract gives the payload of `remove<Noun>` a `layer`, but not its type. Is the `layer` of `RemoveProfilePayload` the enum `ProfileLayerName`, or the object `ProfileLayer`? This change uses the enum, as `RemoveAgentPayload` of Agents does.
  timestamp: 2026-12-06T16:42:32.570069+00:00
- actor: claude-code
  id: 01m963seftsjax2z5e6hegyb2q
  text: 'Coordinator answer (swissarmyhammer-92, 2026-12-06): the `layer` of `RemoveProfilePayload` is the enum `ProfileLayerName`, as the written code has it. The rule is now in the contract: the `layer` of an item is the object `<Noun>Layer`; the `layer` of an input and of a remove payload is the enum `<Noun>LayerName`. No question is open on this task. The build hold is still active.'
  timestamp: 2026-12-06T16:42:57.914392+00:00
- actor: claude-code
  id: 01m96927h99za3ymvve1v5dnet
  text: |-
    ### implement — changed
    - evidence: commit 6275ec22 on the branch worktree-agent-a4ba749310e5f9ca7, one change with ^1ca1qaz, 14 files. Tests/Fixtures/models.graphql is recorded, read and compared with the contract. 310 tests in 30 suites pass (filter `ModelsGraph|Profile|GraphQLTunnel|ToolCatalog`). No warning from Sources or Tests.
    - discovery: a subscription test must require that the mutation had no error before it waits for the event. The first RED run waited with no end, because the mutation failed and no event came.
    - not in this change, because other cards own them: `diagnostics`, `NOT_FOUND` and `PROFILE_READ_ONLY` (^f9z0jf1), and `marketplaceId` (01M964NXVNNH5693Q1PBEHDC79).
    - open question for the TestudoApp coordinator: the contract gives each item and each input the field `body`, the Markdown body of the file, and the `content` column of `profile` says yes. A profile file is YAML and has no Markdown body. Does a profile have no `body`? This change has none.
    - next: merge, full test, review.
  timestamp: 2026-12-06T18:15:08.585376+00:00
- actor: claude-code
  id: 01m96935kr0weqnj67vqpt4xfx
  text: 'Coordinator answer (swissarmyhammer-92, 2026-12-06): a profile has no `body`. `body` is the Markdown body of a file with frontmatter; a noun whose file has none does not have the field. A profile has `content` (the full YAML text) in the add, in the edit and on the item. The contract has this rule now. No question is open on this task.'
  timestamp: 2026-12-06T18:15:39.384928+00:00
- actor: claude-code
  id: 01m969pt942efc7krgjwrc90sq
  text: |-
    ### implement — changed (commit C: `content` on the item)
    - evidence: commit a06538e7 on the branch worktree-agent-a4ba749310e5f9ca7 (base 49de9301), 6 files. RED: the new cases failed, because `ModelProfile` had no field `content`. GREEN: 312 tests in 30 suites pass (filter `ModelsGraph|Profile|GraphQLTunnel|ToolCatalog`). No warning from Sources or Tests. The difference of Tests/Fixtures/models.graphql is only the field `content: String!`.
    - nullability: the contract does not say it. On origin/main, no item of Rules, Skills or Agents has `content`; Rules and Skills have it only in the inputs. The file text of their items is `body: String!`, so `content` is `String!` too.
    - fields of the item against the contract: `id`, `name`, `description`, `path`, `layer { name root }` and `content` are there. `enabled` and `body` do not apply to a profile. Missing: `diagnostics` (^f9z0jf1) and `marketplaceId` (^behdc79).
    - the list still reads each file one time to decode it, as before. The read for `content` occurs only when the query selects it; a test proves it.
    - next: merge, full test in the main tree, review.
  timestamp: 2026-12-06T18:26:23.140727+00:00
- actor: claude-code
  id: 01m96ayyf8mtn4z2gv2w92wzex
  text: |-
    ### review — clean
    - evidence: `review sha 5c3e9f3a~1..5c3e9f3a`: 0 findings, 0 confirmed, 1 refuted, 7 validator runs attempted, 0 failed. 4 files reviewed. No validator matches README.md and Tests/Fixtures/models.graphql.
    - note: the main part, commit 49de9301, was reviewed on ^1ca1qaz. Its 1 finding is corrected in 04d8c70d, and the review of that commit is clean. The full `swift test --skip-build` at 59335a65 was green, as the caller reported (3233 tests in 349 suites, 0 failures, no warning from Sources or Tests). This card has no subtask about the full test.
    - next: none. The task moves to done.
  timestamp: 2026-12-06T18:48:18.152789+00:00
- actor: claude-code
  id: 01m96b8p93d61e17axccxetsf3
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — the profile catalog (one change with ^1ca1qaz) and `content` on the profile item
    - test: green — full swift test at 59335a65, 3233 tests, 0 failures
    - commit: 49de9301 and 5c3e9f3a (local, not pushed yet)
    - review: clean — 0 findings in 5c3e9f3a; the review of 49de9301 is on ^1ca1qaz; task in done
  timestamp: 2026-12-06T18:53:37.443823+00:00
depends_on:
- 01M95X17H2T93NQQR8T0DDKFW9
- 01M95X18AB2XXFY00QF1CA1QAZ
position_column: done
position_ordinal: ffffffeb80
title: '`profile(id:)`, `addProfile`, `updateProfile` and `removeProfile` in the `models` endpoint'
---
- [x] Query `profile(id:cwd:)` gives one profile, or null.
- [x] Mutations with one `input`: `addProfile`, `updateProfile`, `removeProfile`. The input has `id`, `layer`, `cwd` and the keys of the profile file, or `content` for the full file text.
- [x] `addProfile` of an id that the layer has gives `PROFILE_EXISTS`. `saveProfile` stays as an alias that adds or updates, as it does today.
- [x] The payload of `removeProfile` has `id`, `layer` and the profile that applies after the remove. `deleteProfile` stays as an alias.
- [x] A profile has no `enabled`: the user selects one profile with the `settings` endpoint.
- [x] Tests, docs and the schema fixture.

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