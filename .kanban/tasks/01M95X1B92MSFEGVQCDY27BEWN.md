---
comments:
- actor: claude-code
  id: 01m96jsweb8dws58n6zzvrcj7f
  text: |-
    This card waits for the coordinator (message of swissarmyhammer-92, 2026-12-06).
    - Extras `main` is f246351: it has no `Marketplace` targets, and the conformance check has `columns:` and `oneSided:`. Do not move the Extras pin yet.
    - The coordinator sends the commit ids after the pushes of Marketplaces, Skills and Agents. Then do ^d7ty0p4, ^cmwz24j, ^jwb3qxw and ^y27bewn in one group.
    - ^zq7zaf4 goes with the profile layer push of Marketplaces, on a later word of the coordinator.
    - A sub agent started this card for some minutes and stopped. It changed no file.
  timestamp: 2026-12-06T21:05:20.843500+00:00
- actor: claude-code
  id: 01m96w60rr6cqkhmxnzcs96pg7
  text: |-
    ### implement — changed, the full test is open
    - Commit: 5ace8abc on the local branch `import-marketplaces` (not pushed).
    - The new suite `ModelsConformanceTests` has the full conformance check of Extras and one same-answer test for each catalog operation: list, show, list diagnostics, add, edit and remove. All of its tests passed.
    - The full test is OPEN. The full test of 223c0609 (with this commit in it) had 3303 tests and 3 failures in `MCPCompositionTests` (`connectFailed` from the real test server), at a load of about 95. Another task corrects the cause.
    - Open question for Extras: the check gives the problem "The field Mutation.removeProfile has no alias deleteProfile." But `deleteProfile` is an older field with its own arguments and its own type, and rule 3 says that no caller breaks. Can a package state this exception in the check? The test expects exactly this one problem until then.
    - Next step: rebase on the correction of the MCP tests, and run one full test.
  timestamp: 2026-12-06T23:49:15.672176+00:00
- actor: claude-code
  id: 01m96waesx2cewh181bq1rs5f0
  text: |-
    ### implement — `deleteProfile` is an alias, not compiled
    - Decision of the coordinator: no exception in the conformance check. `deleteProfile` is a true alias of `removeProfile`, with the same `input` and the same payload. The older field is gone.
    - Commit: the `wip:` commit on top of the local branch `import-marketplaces` (not pushed). It is NOT compiled and NOT tested. Only the syntax and the format are checked.
    - `ModelsConformanceTests` expects no problem. The tests of the old field have the new form, and the checks for a layer, a missing file, a child run and an external client stay.
    - The schema version stays "2", as for the changed error codes of ^f9z0jf1, and the notes of version 2 have the change. `saveProfile` and `profileNotes` do not change.
    - Next step: build and full test in the main tree.
  timestamp: 2026-12-06T23:51:41.117114+00:00
- actor: claude-code
  id: 01m971nvsdw0qn00dakc0grcbb
  text: |-
    ### review — findings
    - evidence, scope 1: `review sha 67801553~1..67801553`: attempted 7, failed 0, skipped 0, refuted 1, confirmed 1.
    - evidence, scope 2: `review sha ab2e786d~1..ab2e786d`: attempted 7, failed 0, skipped 0, refuted 0, confirmed 0.
    - 1 finding — Tests/FoundationModelsACPAgentTests/ModelsConformanceTests.swift:105.
    - The four work items at the top of the card are not checked. The review does not check them. The implementer must check each one with its evidence.
    - next: correct the finding, and check the four work items.
  timestamp: 2026-12-07T01:25:17.741733+00:00
- actor: claude-code
  id: 01m971p2are6jj8aqm1bv797bw
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — the conformance tests of the `models` tool and endpoint, and `deleteProfile` is an alias of `removeProfile`.
    - test: green — full `swift test` at 7f5304ac: 3335 tests in 359 suites, 0 failures, 2 known issues on purpose.
    - commit: changed — 67801553 and ab2e786d on origin/main.
    - review: findings — 1 open finding, ModelsConformanceTests.swift:105.
  timestamp: 2026-12-07T01:25:24.440839+00:00
- actor: claude-code
  id: 01m974eaenyw6nzb8nexjsrjxn
  text: |-
    ### implement — changed
    - evidence: commit 062819fe on the local `main` (not pushed), 3 files — README.md, ModelsConformanceTests.swift, ModelsToolTests.swift.
    - finding :105: `ModelsToolTests.catalog(_:projectProfile:contents:isChildRun:)` is the one fixture. `catalogWithFinding`, `readCatalog` and three other tests of `ModelsToolTests` with the same setup use it.
    - work item 1, complete: the pinned Extras 4ef14861 has `GraphQLCatalogConformance`, and 67801553 uses it.
    - work item 2, complete with 67801553 and ab2e786d: `theToolAndTheEndpointHaveTheShapeOfTheContract` expects no problem, with the columns `layer`, `diagnostics` and `content`, and without `enabled`.
    - work item 3, complete with 67801553: one test for each of list, show, list diagnostics, add, edit and remove.
    - work item 4, NOT complete with the two pushed commits. The schema fixture was current. But the README did not list the fields `models` (with `listModels`, `allModels`, `slots`) and `cursor`, the alias `modelsChanges`, and the code `RESYNC_REQUIRED`. 062819fe adds them, thus the item is complete now. I compared the README with the fixture, `ModelsNouns` and the alias table of Extras by hand. No test does this.
    - tests: `ModelsConformanceTests` and `ModelsToolTests` passed in the full test. Full `swift test --skip-build` at 0ef26591: 3341 tests, 3 failures, all in `AgentTranscriptSearcherTests.swift:165` (a poll with a time limit, load 68 to 86). The test was not repeated, and the cause is not proved.
    - next: review.
  timestamp: 2026-12-07T02:13:36.341758+00:00
- actor: claude-code
  id: 01m98bjy5rh79zqvw4gn19q0tf
  text: |-
    ### review — clean
    - evidence: `review sha 4f07c858~1..4f07c858`: attempted 7, failed 0, skipped 0, refuted 1, confirmed 0. 2 files reviewed, 1 not reviewed (README.md, no validator).
    - the earlier finding (ModelsConformanceTests.swift:105) is checked, and 4f07c858 corrects it: `ModelsToolTests.catalog(_:projectProfile:contents:isChildRun:)` is the one fixture. Each item of the work is checked.
    - next: none. The card goes to `done`.
  timestamp: 2026-12-07T13:37:42.072514+00:00
- actor: claude-code
  id: 01m98bk05dyqs931vy30229rpa
  text: |-
    ### finish iteration 2 — clean
    - implement: changed — one fixture for a catalog with a project profile file, and the README lists each field, alias and code of the endpoint.
    - test: green — full `swift test` at 3d4a4b8e: 3363 tests in 361 suites, 0 failures, 2 known issues on purpose.
    - commit: changed — 4f07c858 on origin/main.
    - review: clean — 0 findings.
  timestamp: 2026-12-07T13:37:44.109914+00:00
depends_on:
- 01M95X1AHHJ45KKZ8PN3S0WQMM
position_column: done
position_ordinal: fffffffa80
title: Conformance of the `models` tool and endpoint
---
- [x] Do this task after FoundationModelsExtras has the conformance checks.
- [x] The conformance checks pass for the noun `profile`: `layer` and `diagnostics` apply, `enabled` does not.
- [x] One test for each catalog operation: the tool and the endpoint give the same answer for the same input.
- [x] The schema fixture is current, and the docs list each operation, field, alias and code.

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

## Review Findings (2026-12-06 19:12)

> Scope: `review sha 67801553~1..67801553` — reviewed the diffs only — lines this change added or modified. 3 file(s) reviewed, 1 not reviewed.

> 1 file(s) not reviewed — no validator matched:
> - `README.md` — no validator matches this file

> Scope: `review sha ab2e786d~1..ab2e786d` — reviewed the diffs only — lines this change added or modified. 8 file(s) reviewed, 3 not reviewed. This scope gave 0 findings.

> 3 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file
> - `Tests/Fixtures/models.graphql` — no validator matches this file

- [x] `Tests/FoundationModelsACPAgentTests/ModelsConformanceTests.swift:105` `reuse/reuse` — `catalogWithFinding` rebuilds the fixture that `ModelsToolTests.readCatalog` already builds. Both make a catalog with `catalog(label)`, then write a profile file into `catalog.fixture.sessionRoot(of: catalog.fixture.firstDirectory)` with `writeProfileFile`. The only differences are the file name and its contents. This is a near-match that was not extended, so the same setup now lives in two places and can diverge. Generalize `ModelsToolTests.readCatalog` to take the file name and its contents as parameters, make it non-private, and call it from `catalogWithFinding`, or move the shared helper into `ModelsGraphProfileCatalogTests` beside `Catalog`. Keep the per-case contents (`broken` text, `requires: 999.0.0` text) at their call sites.