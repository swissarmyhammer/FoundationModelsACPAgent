---
comments:
- actor: claude-code
  id: 01m969teghnhtgdjwme9cyt01h
  text: |-
    Research and open questions for the TestudoApp coordinator (base 5c3e9f3a, Extras 5292621):
    1. The contract gives no diagnostic `code` for a profile file whose `requires` is higher than the agent version. The base set does not cover it, and Agents, Skills and Rules have no such code. What is the code? (The severity is ERROR: the item does not load.)
    2. A profile file that cannot be read or does not decode gives no finding today, and `ProfileNote.requires` is not null, so `profileNotes` cannot give one. The answer "both give the same findings" thus limits `diagnostics` to the `requires` findings. Must `diagnostics` also give `FAILED_READ` and `DECODE_FAILURE`?
    Discoveries:
    - `addDiagnostics(at:)` of Extras takes no arguments. The project layer needs `cwd`, as `profiles(cwd:)` and `profileNotes(cwd:)` have it. Graphiti keeps the last root field of a name, so a later `addQuery` gives `diagnostics` its `cwd` argument and keeps the shared types.
    - Each `requires` finding has a file, so the `path` that is not null in Extras 5292621 is no problem.
    - Contract: an id that only a read-only layer holds gives `PROFILE_READ_ONLY`; an id that no layer holds gives `NOT_FOUND`. Thus `NO_PROFILE_FILE` has two new codes.
  timestamp: 2026-12-06T18:28:22.161991+00:00
- actor: claude-code
  id: 01m969tyn1ywacag7z2kvg2n8j
  text: |-
    Coordinator answers (2026-12-06), which win over the rule "both give the same findings":
    1. The code of a profile file whose `requires` is higher than the agent version is `REQUIRES_NEWER_VERSION`, with the severity `ERROR`. It is a new shared code of the contract.
    2. `diagnostics` also gives `FAILED_READ` and `DECODE_FAILURE` for a profile file, so it gives more than `profileNotes`. `profileNotes` keeps only its old findings. The rule: each finding of `profileNotes` is also in `diagnostics`.
  timestamp: 2026-12-06T18:28:38.689391+00:00
- actor: claude-code
  id: 01m96a7tmxq4tr0h108zs7m4ds
  text: |-
    ### implement — changed
    - evidence: 15 files (README.md, ARCHITECTURE.md, 8 files of Sources, 4 test files, Tests/Fixtures/models.graphql). RED: 42 issues before the code. GREEN: 326 tests in 32 suites pass (filter `ModelsGraph|Profile|GraphQLTunnel|ToolCatalog`). `swift build --build-tests` completes with no warning from Sources or Tests. The full suite did not run. Nothing is committed.
    - codes: `READ_ONLY` -> `PROFILE_READ_ONLY`; `INVALID_NAME` -> `INVALID_PROFILE`; `NO_PROFILE_FILE` -> `NOT_FOUND`, or `PROFILE_READ_ONLY` when only the marketplace layer has the id, also when the call names `USER` or `PROJECT`.
    - findings: one list, `ModelsEngine.diagnostics(cwd:)`. `diagnostics` of a profile gives the findings of its id in each layer, as `Agent.diagnostics` does.
    - open question for the TestudoApp coordinator: a profile file with an unknown key, or with a `name` that is not the file name, does not load. This change gives `DECODE_FAILURE` (`ERROR`) for the two, because the answer names only three codes. The base set also has `UNKNOWN_KEY` and `MISMATCHED_NAME`; in Agents the item loads with these. Does `DECODE_FAILURE` stay? The answer is a change in `ProfileDiagnosticCode.init(_:)` only.
    - next: commit, full test, review.
  timestamp: 2026-12-06T18:35:40.573770+00:00
- actor: claude-code
  id: 01m96a92706cxwv8w74wp08b7n
  text: |-
    Coordinator answer (swissarmyhammer-92, 2026-12-06), which replaces the `DECODE_FAILURE` of these two cases in commit 7cfbe8f0:
    - [ ] A profile file with an unknown key gives `UNKNOWN_KEY` with the severity `ERROR`. The message names the key.
    - [ ] A profile file whose `name` is not the file name gives `MISMATCHED_NAME` with the severity `ERROR`. The message names the two names.
    - [ ] `DECODE_FAILURE` is for a file that does not decode for another cause.
    - [ ] Tests, README, ARCHITECTURE and the schema fixture (if a description names the codes).
    The rule for each noun: the same finding has the same code, and `ERROR` means that the item does not load.
  timestamp: 2026-12-06T18:36:21.088126+00:00
- actor: claude-code
  id: 01m96ajvnp4c963bjj2ff9br91
  text: |-
    ### implement — changed (UNKNOWN_KEY and MISMATCHED_NAME)
    - evidence: 5 files on top of 04d8c70d: ModelsGraphDiagnostics.swift, ModelsGraphDiagnosticsTests.swift, Tests/Fixtures/models.graphql, README.md, ARCHITECTURE.md. RED: 4 issues. GREEN: 328 tests in 32 suites pass (filter ModelsGraph|Profile|GraphQLTunnel|ToolCatalog). No warning from Sources or Tests. Nothing is committed.
    - the code comes from the case of ProfileFileError, not from the text of a message. A file with more than one fault gives one finding, for the first fault that stops the load: an unknown key (the first in key order), then a wrong name, then a wrong value. The decode stops at the first fault, so it does not give all of them.
    - no question is open.
    - next: commit, full test, review.
  timestamp: 2026-12-06T18:41:42.070902+00:00
- actor: claude-code
  id: 01m96b81m96f9n5gzr1fkrpz6n
  text: |-
    ### review — findings
    - evidence: `review sha 7cfbe8f0~1..7cfbe8f0`: 1 finding, 1 confirmed, 0 refuted, 14 validator runs attempted, 0 failed, 12 files reviewed. `review sha 59335a65~1..59335a65`: 0 findings, 0 refuted, 7 validator runs attempted, 0 failed, 2 files reviewed. No validator matches ARCHITECTURE.md, README.md and Tests/Fixtures/models.graphql.
    - finding: Sources/FoundationModelsACPAgent/Configuration/ProfileStore.swift:233 `reuse/reuse` — `notLoaded(cwd:)` is a parallel copy of `unsupported(cwd:)`. It is open at 59335a65: that file did not change after 7cfbe8f0.
    - note: the full `swift test --skip-build` at 59335a65 was green, as the caller reported (3233 tests in 349 suites, 0 failures, no warning from Sources or Tests). This card has no subtask about the full test.
    - next: implement removes the cause of the finding. Then review again.
  timestamp: 2026-12-06T18:53:16.297033+00:00
- actor: claude-code
  id: 01m96b8r618r50mxpj3nvb1jky
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — the standard error codes, and `diagnostics`
    - test: green — full swift test at 59335a65, 3233 tests, 0 failures
    - commit: 7cfbe8f0 and 59335a65 (local, not pushed yet)
    - review: findings — Sources/FoundationModelsACPAgent/Configuration/ProfileStore.swift:233 (`reuse/reuse`: `notLoaded(cwd:)` is a parallel copy of `unsupported(cwd:)`)
    - next: correct the finding after the work of ^3s0wqmm in the main tree ends
  timestamp: 2026-12-06T18:53:39.393871+00:00
- actor: claude-code
  id: 01m96bwvr8h0gzhb698bhp1ea4
  text: |-
    ### implement — changed
    - evidence: 2 files on top of a508b880: Sources/FoundationModelsACPAgent/Configuration/ProfileStore.swift, Sources/FoundationModelsACPAgent/Models/ModelsEngine.swift. 182 tests in 14 suites pass (filter `ModelsGraph|ModelsTool|ProfileStore|ProfileFile`). `swift build --build-tests` completes with no warning from Sources or Tests. The full suite did not run. Nothing is committed.
    - finding: `unsupported(cwd:)` is now `notLoaded(cwd:)` with no error (the second shape of the finding). The `!isSupported` filter is in one place. The result is the same, because an entry with an error has no `requires`.
    - same cause, also corrected: `read` and `ModelsEngine.profile(named:)` each had a copy of the search for a name in the list; the two now call `ProfileLayers.entry(named:cwd:)`. `ProfileStore.add` and `existingFile` each had a copy of the check for a file; the two now call `ProfileLayers.hasFile(of:level:)`.
    - no new test: the behavior did not change, and the existing tests cover each changed function. `eachProfileNoteIsAlsoADiagnostic` checks that a broken file is not in `profileNotes`.
    - next: full test, commit, review.
  timestamp: 2026-12-06T19:04:38.408411+00:00
- actor: claude-code
  id: 01m96hnb3h6bh0psrbk8y8gqar
  text: |-
    ### review — clean
    - evidence: `review sha 16e27702~1..16e27702` gave 0 findings, 0 confirmed, 0 refuted. 7 parts attempted, 0 failed, 0 skipped. 2 source files reviewed (`ProfileStore.swift`, `ModelsEngine.swift`); 2 files in `.kanban/` not reviewed because of the ignore rule.
    - earlier finding: the `reuse/reuse` finding of 2026-12-06 12:48 is checked on the card and corrected in the present code. `unsupported(cwd:)` is now `notLoaded(cwd:)` without the entries that have an error. The filter is in one function only.
    - next: none. The card goes to `done`.
  timestamp: 2026-12-06T20:45:23.441723+00:00
- actor: claude-code
  id: 01m96hnzjsvfwmy9tmp0r892dk
  text: |-
    ### finish iteration 2 — clean
    - implement: changed — ProfileStore.swift and ModelsEngine.swift, the `reuse` finding
    - test: green — full swift test, 3264 tests in 350 suites, 0 failures
    - commit: 16e27702 (local, not pushed)
    - review: clean — 0 findings; task in done
  timestamp: 2026-12-06T20:45:44.409298+00:00
depends_on:
- 01M95X191WXNVQ3WRA0007CMVA
position_column: done
position_ordinal: ffffffec80
title: The error codes and the diagnostics of the profiles
---
- [x] Do this task after FoundationModelsExtras has the shared diagnostic type.
- [x] The codes are `NOT_FOUND`, `PROFILE_EXISTS`, `PROFILE_READ_ONLY`, `INVALID_PROFILE`, `EXTERNAL_CLIENT_READ_ONLY`. `READ_ONLY`, `INVALID_NAME` and `NO_PROFILE_FILE` go; the docs of the change list the old and the new code.
- [x] `MISSING_CWD`, `INVALID_CWD` and `NO_LEVEL` stay: the standard codes do not cover them.
- [x] The `diagnostics` query and the `diagnostics` field on a profile, with the shared type. A profile file that needs a higher agent version is a diagnostic.
- [x] `profileNotes` stays as its own field, not as an alias of `diagnostics` (coordinator answer). Each of its findings is also in `diagnostics`.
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

## Review Findings (2026-12-06 12:48)

> Scope: `review sha 7cfbe8f0~1..7cfbe8f0` — reviewed the diffs only — lines this change added or modified. 12 file(s) reviewed, 21 not reviewed.

> 18 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 18 file(s)

> 3 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file
> - `Tests/Fixtures/models.graphql` — no validator matches this file

- [x] `Sources/FoundationModelsACPAgent/Configuration/ProfileStore.swift:233` `reuse/reuse` — The new `notLoaded(cwd:)` is a parallel copy of the existing `unsupported(cwd:)` (line 222-224). Both filter `allEntries(cwd:)` with the same `!isSupported` predicate. `notLoaded` adds only `$0.error != nil`. The author wrote a second function instead of extending `unsupported` with a parameter or a predicate. Two copies of the same filter can drift apart over time. Generalize `unsupported` into one private helper that takes the predicate, for example `entries(cwd:where:)`, and have `unsupported` and `notLoaded` both call it. Or make `notLoaded` the only function and derive `unsupported` as `notLoaded` filtered by `error == nil`. Keep the public `unsupported` contract unchanged for its existing callers in ModelsEngine.profileNotes.