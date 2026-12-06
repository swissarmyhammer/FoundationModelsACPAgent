---
comments:
- actor: claude-code
  id: 01m961kxhg8k69h3mbd9yk0nc1
  text: |-
    Research (implement step, base origin/main 8ad0a787):
    - Extras origin/main has the table type: `NounAliasTable` (Sources/FoundationModelsExtras/Aliases/NounAliasTable.swift, commit 6eec128) with `makeCatalog(singular:plural:)`, and `GraphQLNameRules(nouns:)` reads it. The first subtask condition is true.
    - The `models` tool is a `GraphQLTool` over the `models` endpoint (`ToolCatalog.makeModelsTool`). Thus the tool reads the same `ModelsGraph.rules` as the endpoint. It becomes an operation tool only in ^3s0wqmm.
    - Today `ModelsGraph.rules` has `Query.models: [slots]`, `Query.profiles: [modelProfiles, presets]`, `Subscription.changes: [modelChanges]`.
    - Today the schema has `saveProfile(name:profile:layer:cwd:)`, `deleteProfile(name:layer:cwd:)`, `profileNotes(cwd:)` (type `ProfileNote`). There is no `profile(id:)`, no `addProfile`, no `updateProfile`, no `removeProfile`, no `diagnostics`. ^007cmva adds them, and ^007cmva depends on this task.
    - `ModelsEngine.saveProfile` -> `ProfileStore.save(text:as:level:)` writes the file also when it exists. It is an upsert: it is not only an add and not only an update.
    - No sibling package (Skills, Marketplaces) uses `NounAliasTable` yet. There is no precedent.
  timestamp: 2026-12-06T16:04:59.568638+00:00
- actor: claude-code
  id: 01m961m9bwkjym5461q25fd1fb
  text: |-
    Blocker. The contract and the task do not cover these cases. I did not choose names, and I wrote no code.
    1. `saveProfile`: D251 (g) says that it stays as an alias, but not of which field. It is an upsert today. As an alias of `addProfile` it fails for an existing profile. As an alias of `updateProfile` it fails for a new profile. An alias cannot have two targets (AMBIGUOUS_NAME).
    2. `profileNotes`: the task keeps it as an alias, but the contract does not name it or its target. The probable target `diagnostics` has a different type (`Diagnostic` has `message`, `ProfileNote` has `text`), so an old selection breaks (D86).
    3. Order: the test subtask needs `getProfile` and `showProfile` to resolve, but `profile(id:)` comes only in ^007cmva, which depends on this task. The same is true for `deleteProfile` -> `removeProfile` and `name` -> `id`: before ^007cmva these aliases have no canonical field to resolve to.
    4. The argument shape: `saveProfile(name:profile:layer:cwd:)` and `deleteProfile(name:layer:cwd:)` are not `addProfile(input:)` and `removeProfile(input:)`. A root field alias alone does not keep an old call working.
    The question for the TestudoApp coordinator is in the step record below. The other cases wait for the answer of that question.
  timestamp: 2026-12-06T16:05:11.676115+00:00
- actor: claude-code
  id: 01m961mc3p0d3qpqjj35ww1xjg
  text: |-
    ### implement — stuck
    - evidence: no files changed. Extras `NounAliasTable` is on main (6eec128). The contract does not give the target of the old name `saveProfile` (an upsert today), and the other gaps are in the blocker comment above.
    - question for the TestudoApp coordinator: `saveProfile` is an upsert today. Is it an alias of `addProfile`, an alias of `updateProfile`, or a separate mutation that stays?
    - next: the coordinator answers. Then the next open case of the blocker comment.
  timestamp: 2026-12-06T16:05:14.486587+00:00
- actor: claude-code
  id: 01m961nsaa55dhkppdrsxn682k
  text: |-
    ### implement — stuck (after the coordinator update)
    - evidence: I read the current contract file TestudoApp/features/catalog-contract.md (250a598b, no local changes). It does not name `saveProfile`, `deleteProfile` or `profileNotes`, and it does not say which mutation an upsert becomes. Its changes against the task copy (the `Diagnostic` and `DiagnosticSeverity` names, a null `path`, "a field name of an input is never an alias of another field there") do not answer the question. No files changed. The worktree was removed because it had no change.
    - note for the next run: the main tree Package.resolved pins FoundationModelsExtras at 615882f. That revision does not have `NounAliasTable` (6eec128). The next run must resolve Extras to 5292621 or newer in its own worktree.
    - question for the TestudoApp coordinator: `saveProfile` is an upsert today. Is it an alias of `addProfile`, an alias of `updateProfile`, or a separate mutation that stays?
    - next: the coordinator answers. Then the other open cases of the blocker comment (`profileNotes`, the order against ^007cmva, the argument shape).
  timestamp: 2026-12-06T16:06:00.778655+00:00
- actor: claude-code
  id: 01m961t5e0vxn3ad9dqpxfxpdx
  text: |-
    Coordinator answers (swissarmyhammer-92, 2026-12-06; contract file commit 12515145, rule 3: an alias has one target with the same arguments and the same result type; an old field that does not agree stays as its own field). These answers win over the text of ^1ca1qaz, ^007cmva and ^f9z0jf1:
    1. `saveProfile` stays a separate mutation (adds or replaces) with its arguments of today. Not an alias. Its description tells the caller to use `addProfile` or `updateProfile`. It writes through the same code as the two new mutations.
    2. `profileNotes` stays its own field (`ProfileNote`, field `text`). `diagnostics` is the new field with the shared `Diagnostic` type. Both give the same findings. Not an alias.
    3. The old argument shapes stay: `saveProfile(name:profile:layer:cwd:)` and `deleteProfile(name:layer:cwd:)` are their own fields. `removeProfile(input:)` is new; `deleteProfile` is not its alias. In the tool, `delete profile` is the verb alias of `remove profile`.
    4. ^1ca1qaz and ^007cmva are one change; mark both tasks.
    The conformance check of Extras sends each mutation as an external client, so `saveProfile` and `deleteProfile` must refuse it too.
  timestamp: 2026-12-06T16:08:24.256381+00:00
- actor: claude-code
  id: 01m96923w9xz5kk6vgt47x93ez
  text: |-
    ### implement — changed
    - evidence: commit 6275ec22 on the branch worktree-agent-a4ba749310e5f9ca7, one change with ^007cmva. `ModelsNouns` has the tables of `profile` and `model`; `ModelsGraph.rules` reads them, and the `models` tool runs through the endpoint. Each alias has a test in the endpoint and in the tool. 310 tests in 30 suites pass (filter `ModelsGraph|Profile|GraphQLTunnel|ToolCatalog`). No warning from Sources or Tests.
    - note: `saveProfile`, `deleteProfile` and `profileNotes` are kept as their own fields, not as aliases, as the coordinator answered. The full `swift test` did not run in the worktree.
    - next: merge, full test, review.
  timestamp: 2026-12-06T18:15:04.841559+00:00
- actor: claude-code
  id: 01m969vtwj28cb3cq40srg7srp
  text: |-
    ### review — findings
    - evidence: `review sha 49de9301~1..49de9301`: 1 finding, 1 confirmed, 0 refuted, 14 validator runs attempted, 0 failed. 11 files reviewed. No validator matches ARCHITECTURE.md, README.md and Tests/Fixtures/models.graphql.
    - finding: Sources/FoundationModelsACPAgent/Models/ModelsGraphProfileMutations.swift:30 `code-hygiene/dead-code-swift` — generic_type_param `Mutation` is unused.
    - note: the commit is one change for this task and ^007cmva. The finding is recorded only here. The doc comment of the type says that `Mutation` is a mark that makes one Swift type for each GraphQL input type; a fix must keep the two GraphQL types `AddProfileInput` and `UpdateProfileInput`. The full `swift test --skip-build` at 49de9301 was green, as the caller reported (3215 tests in 347 suites).
    - next: implement removes the cause of the finding. Then review again.
  timestamp: 2026-12-06T18:29:07.602509+00:00
- actor: claude-code
  id: 01m969xfvxj8vvzdsc52rz3dc5
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — alias tables and the profile catalog, one change with ^007cmva
    - test: green — full swift test at 49de9301, 3215 tests, 0 failures
    - commit: 49de9301 (local, not pushed yet)
    - review: findings — Sources/FoundationModelsACPAgent/Models/ModelsGraphProfileMutations.swift:30 (`code-hygiene/dead-code-swift`: generic_type_param `Mutation` is unused)
    - next: correct the finding after the work of ^f9z0jf1 in the main tree ends, because the two can change the same files. `AddProfileInput` and `UpdateProfileInput` must stay two GraphQL types.
  timestamp: 2026-12-06T18:30:01.853105+00:00
- actor: claude-code
  id: 01m96aergr2mrkgabjh18yd7ca
  text: |-
    ### implement — changed
    - evidence: 1 file, Sources/FoundationModelsACPAgent/Models/ModelsGraphProfileMutations.swift. The generic parameter `Mutation` and the two mark types are removed. `ModelsGraphProfileInputFields` has the shared fields one time. `ModelsGraphAddProfileInput` and `ModelsGraphUpdateProfileInput` each hold it and decode it from the same decoder. The protocol `ModelsGraphProfileInput` lets the one schema function read the fields of the two types. `ModelsGraphInputArguments` is now only `Decodable`, because no code encodes it.
    - evidence: Tests/Fixtures/models.graphql did not change. `swift build --build-tests` is complete with no warning from Sources or Tests. 326 tests in 32 suites pass (filter `ModelsGraph|Profile|GraphQLTunnel|ToolCatalog`). `swift format lint -s` is clean on the file.
    - evidence: a `periphery` scan with the flags of the rule gives no finding in the Swift files of 49de9301, 5c3e9f3a and 7cfbe8f0, and no unused generic parameter in the package.
    - next: full test, commit, review.
  timestamp: 2026-12-06T18:39:27.768535+00:00
- actor: claude-code
  id: 01m96awavzhns9gxgcq28355jz
  text: |-
    ### review — clean
    - evidence: `review sha 04d8c70d~1..04d8c70d`: 0 findings, 0 confirmed, 0 refuted, 7 validator runs attempted, 0 failed. 1 file reviewed (ModelsGraphProfileMutations.swift). The finding of the first round is checked. The full `swift test --skip-build` at 59335a65 was green, as the caller reported (3233 tests in 349 suites, 0 failures, no warning from Sources or Tests).
    - note: this card has no subtask about the full test.
    - next: none. The task moves to done.
  timestamp: 2026-12-06T18:46:52.543819+00:00
- actor: claude-code
  id: 01m96b8mpb0xbk3v8y5zk3egvk
  text: |-
    ### finish iteration 2 — clean
    - implement: changed — the unused generic parameter of the profile inputs is gone
    - test: green — full swift test at 59335a65, 3233 tests, 0 failures
    - commit: 04d8c70d (local, not pushed yet)
    - review: clean — 0 findings; task in done
  timestamp: 2026-12-06T18:53:35.819548+00:00
position_column: done
position_ordinal: ffffffea80
title: The alias tables of the nouns `profile` and `model`
---
- [x] Do this task after FoundationModelsExtras has the alias table type and the standard table.
- [x] Write the names and the aliases of `profile` and of `model` one time. The `models` tool and the `models` endpoint read these tables.
- [x] Keep each name that callers use today as an alias: `slots`, `modelProfiles`, `presets`, `modelChanges`, `saveProfile`, `deleteProfile`, `profileNotes`, and `name` for `id`.
- [x] New from the contract: `listProfiles`, `allProfiles`, `getProfile`, `showProfile`, `profileChanges`, `profilesChanges`, `since`.
- [x] Tests: each alias resolves in the tool and in the endpoint.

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

## Review Findings (2026-12-06 12:21)

> Scope: `review sha 49de9301~1..49de9301` — reviewed the diffs only — lines this change added or modified. 11 file(s) reviewed, 3 not reviewed.

> 3 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file
> - `Tests/Fixtures/models.graphql` — no validator matches this file

- [x] `Sources/FoundationModelsACPAgent/Models/ModelsGraphProfileMutations.swift:30` `code-hygiene/dead-code-swift` — generic_type_param `Mutation` is unused.