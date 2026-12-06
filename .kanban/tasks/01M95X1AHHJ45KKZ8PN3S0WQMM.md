---
comments:
- actor: claude-code
  id: 01m96b00g8ewaq1qkpb1vkrwhr
  text: |-
    Research (base 59335a65):
    - Pattern: `RulesTool` of Rules 9fc6229. It holds an `OperationTool`, gives the endpoint in `graphQLEndpoints`, and throws the `CodedError` of an operation.
    - The host gives a thrown error to the model as `String(describing:)` (`ToolFailureDelivery` of Extras). `ModelsGraphError` has no description today, so it gets one with the code and the message.
    - The `@Operation` macro has no object type. Thus each model of a slot is a text in the tool: the reference, or the JSON text of `{repo, drafter}`.
    - The library must link the product `Operations` of Extras. It is already in the package graph.
    - Open question for the TestudoApp coordinator: does an operation of the `models` tool take `cwd`? The endpoint has it, and the contract gives no `cwd` for an operation. This change gives none: the project layer is the folder of the session. The catalog check of Extras (^y27bewn) gives a problem for each `cwd` of the endpoint that the tool does not have.
  timestamp: 2026-12-06T18:48:53.000918+00:00
- actor: claude-code
  id: 01m96b0bkpzcd0ckh9h8ssnswd
  text: 'Coordinator answer (2026-12-06) to the question about `cwd`: the `models` tool has no `cwd`, and its project layer is the folder of the session. `cwd` is a name that only the endpoint has, because the scope of the endpoint is the server. The rule goes in the contract, and Extras gets a way to state such a name in the conformance check for ^y27bewn. This card does nothing for the check. No question is open.'
  timestamp: 2026-12-06T18:49:04.374197+00:00
- actor: claude-code
  id: 01m96bqfj38mqs3t0b7trkxydd
  text: |-
    ### implement — changed
    - evidence: new `Models/ModelsTool.swift`, `ModelsToolOperations.swift`, `ModelsToolContext.swift`, `ModelsToolAnswers.swift` and `ModelsToolTests.swift`. The mutations of the endpoint and the operations of the tool use the same `ModelsEngine` functions. `Package.swift` links the product `Operations` of Extras. README, ARCHITECTURE and the texts of the settings are changed. Build complete with no warning from Sources or Tests. The card filter: 3258 tests in 350 suites pass (2 known issues that the tests expect). The full suite did not run.
    - The tool can no longer do: read an other project folder (`cwd`), add or change in one call (`saveProfile`), read `profileNotes` or `cursor`, select fields, or do more than one read or change in one call.
    - next: commit and review. No question is open.
  timestamp: 2026-12-06T19:01:42.083549+00:00
- actor: claude-code
  id: 01m96c5vvxqx1r8k9gh69safbf
  text: |-
    ### review — findings
    - evidence: `review sha a508b880~1..a508b880`: 2 findings (2 confirmed, 3 refuted; 14 validator tasks attempted, 0 failed, 0 tool errors) — Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:248, Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:427. The two lines are in the commit.
    - note: `dead-code-swift` completed its build and its periphery scan with 0 findings. It read the working tree at that time, which had work of other tasks, and not the exact tree of a508b880.
    - next: correct the two findings, then review again.
  timestamp: 2026-12-06T19:09:33.437525+00:00
- actor: claude-code
  id: 01m96c6hdx8kj0h60jp6bbdwg9
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — the `models` operation tool, 20 files
    - test: green — a filter that also matched the module name: 3258 tests in 350 suites, 0 failures
    - commit: a508b880 (local, not pushed yet)
    - review: findings — Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:248, Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:427 (`test-integrity/no-test-cheating`)
    - note: the dead-code check of the review reads the working tree, which had uncommitted work of ^behdc79. The next review needs a quiet tree.
    - next: correct the two findings after ^behdc79 is committed, because both change ModelsToolTests.swift
  timestamp: 2026-12-06T19:09:55.517974+00:00
- actor: claude-code
  id: 01m96h91w15p5tj8qqrx0mt4ks
  text: |-
    ### implement — changed
    - evidence: 1 file — `Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift`. No product code changed, and no stronger assertion showed a bug. `swift build --build-tests`: Build complete, no warning from Sources or Tests. `swift test --skip-build --filter 'ModelsTool'`: 30 tests in 2 suites pass. `swift format lint -s` of the file: no finding.
    - finding 1: `addProfileWritesTheKeysToTheUserLayer` compares `kvCacheQuantization` with `.bits8`. It also compares the exact `requires` version, and the values of `flash`, `embedding`, `decision` and `decisionContext`, because the test says that it writes each key.
    - finding 2: `aVerbAliasRunsItsOperation` is now four tests: `aReadAliasRunsItsOperation`, `anAddAliasWritesANewFile`, `anEditAliasChangesTheFile` and `aRemoveAliasRemovesTheFile` (this one replaces `deleteProfileRemovesTheFile`). A read alias must give the values that only its operation gives. A change alias must make its change in the file.
    - same cause in other tests, also corrected: `aChildRunCanRead` (only "no error"), `aChildRunCannotChangeAProfile` (did not look for the new file), `aParameterAliasGivesItsValue` (the layer was the default layer, thus an ignored alias passed), `listProfilesGivesEachLayer` (`selected` of one row only), `showProfileGivesTheWholeProfile` (only the slot of the first model), `showProfilesWithNoIdGivesTheList` and `listModelsGivesTheRowsOfTheEndpoint` (two empty lists passed).
    - proof that the assertions can fail: two rounds of temporary wrong code, all reverted. Round 1 (each verb alias to a wrong operation, `kvBits` 4, wrong `requires`, mixed slots, no `layer` aliases, each profile selected, a missing model, a file of `new`): 34 issues. Round 2 (empty profile list, empty model list, diagnostics with no session folder, empty content): 25 issues. Each new or changed test failed in one of the rounds.
    - not changed: `anAddWritesTheKeysToTheUserLayer` in `ModelsGraphProfileCatalogTests.swift` has the same weak `kvCacheQuantization != nil` and `requires` checks for the endpoint. That test is older than a508b880 and is not in the scope of this step.
    - next: the full test suite, commit, then review again.
  timestamp: 2026-12-06T20:38:40.769266+00:00
- actor: claude-code
  id: 01m96he7fry20q68s9k8t1rmfb
  text: |-
    ### implement — changed
    - evidence: 2 files — `ModelsGraphProfileCatalogTests.swift` and `ModelsToolTests.swift`. No product code changed. Build complete, no warning from Sources or Tests. `swift test --skip-build --filter 'ModelsTool|ModelsGraph'`: 128 tests in 7 suites pass. `swift format lint -s` of the two files: no finding.
    - `anAddWritesTheKeysToTheUserLayer` now gives each key and compares each exact value. The test of the tool uses the same values (`FullProfile`) and the same check (`Catalog.expectFullProfile()`), thus the check is written one time.
    - same cause, also corrected: `aChildRunCannotChangeAProfile` and `anExternalClientCannotChangeAProfile` (no file of the new id), `anUpdateWithNoLayerChangesTheHighestLayerThatHasTheProfile` (the changed description), `eachOldFieldStaysItsOwnField` (the exact note, and the file is removed).
    - proof: one round of temporary wrong product code gave 39 issues, and each stronger assertion failed. The code is reverted.
    - This replaces the "not changed" item of the comment before this one.
    - next: the full test suite, commit, then review again.
  timestamp: 2026-12-06T20:41:30.360158+00:00
- actor: claude-code
  id: 01m96j0twh1gatab65y3vg1zaj
  text: |-
    ### review — findings
    - evidence: `review sha b61e9e54~1..b61e9e54`: 1 finding, 1 confirmed, 0 refuted; 7 parts attempted, 0 failed, 0 skipped; 2 files reviewed. The finding is `Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:535` `reuse/reuse`: the assertion reads the user file of `new` with its own `String(contentsOf:)`, and does not use `Catalog.userText()`. I checked it against the present code, and it is correct.
    - earlier findings: the two findings of 2026-12-06 13:02 are corrected in the code and checked on the card. `expectFullProfile()` compares `kvCacheQuantization` with `.bits8`. Each alias test checks the answer or the file change of its own operation.
    - next: give `userText` a `name` parameter with the default `"custom"`, use it in `anAddAliasWritesANewFile`, and review again.
  timestamp: 2026-12-06T20:51:40.049754+00:00
- actor: claude-code
  id: 01m96j1cgkgzcfw6xhp1nb8tdd
  text: |-
    ### finish iteration 2 — findings
    - implement: changed — ModelsToolTests.swift and ModelsGraphProfileCatalogTests.swift, exact values in the assertions
    - test: green — full swift test, 3264 tests in 350 suites, 0 failures
    - commit: b61e9e54 (local, not pushed)
    - review: findings — Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:535 (`reuse`, a copy of `Catalog.userText()`)
  timestamp: 2026-12-06T20:51:58.099662+00:00
- actor: claude-code
  id: 01m96j2wzpkv82p6scehvzt1tc
  text: |-
    ### implement — changed
    - evidence: 2 files — `ModelsGraphProfileCatalogTests.swift` and `ModelsToolTests.swift`. Build complete, no warning from Sources or Tests. `swift test --skip-build --filter 'ModelsTool|ModelsGraph'`: 128 tests in 7 suites pass. `swift format lint -s` of the two files: no finding.
    - the finding: `Catalog.userText` has a `name` parameter with the default `"custom"`, and `anAddAliasWritesANewFile` uses `catalog.userText("new")`.
    - other direct reads: two stay in `ModelsGraphProfileCatalogTests.swift`, in `aProfileQueryGivesTheProfileThatWins` and `theContentIsTheTextOfTheFileInEachLayer`. They read the file at the `path` that the endpoint gives, and that path is a part of the test. The second one also reads the project and the marketplace layers. `userText` makes its own path, thus it cannot replace them.
    - next: the full test suite, commit, then review again.
  timestamp: 2026-12-06T20:52:47.734030+00:00
- actor: claude-code
  id: 01m96j8h6gzd7mcqz0hsv66y00
  text: |-
    ### review — clean
    - evidence: `review sha 7d5ea39b~1..7d5ea39b`: 0 findings, 0 confirmed, 0 refuted; 7 parts attempted, 0 failed, 0 skipped; 2 files reviewed.
    - earlier findings: the three earlier findings are checked on the card. The `reuse/reuse` finding is corrected in the code: `Catalog.userText` takes the name of the profile, and `anAddAliasWritesANewFile` uses it.
    - next: none. The card moves to `done`.
  timestamp: 2026-12-06T20:55:52.272887+00:00
- actor: claude-code
  id: 01m96j8w0scytxhwcq7zr12k0t
  text: |-
    ### finish iteration 3 — clean
    - implement: changed — the helper `Catalog.userText(_:)` and its use, 2 test files
    - test: green — full swift test, 3264 tests in 350 suites, 0 failures
    - commit: 7d5ea39b (local, not pushed)
    - review: clean — 0 findings; task in done
  timestamp: 2026-12-06T20:56:03.353096+00:00
depends_on:
- 01M95X191WXNVQ3WRA0007CMVA
- 01M95X19SBHGF8NKFXEF9Z0JF1
position_column: done
position_ordinal: ffffffee80
title: The `models` tool becomes an operation tool
---
Today the `models` tool is a `GraphQLTool`.

- [x] Operations: `list profiles`, `show profile`, `add profile`, `edit profile`, `remove profile`, `list models`, `list diagnostics`.
- [x] The tool conforms to `GraphQLEndpointTool` and still gives the `models` endpoint. The model no longer sends a GraphQL document to it.
- [x] Each parameter has the name of the field of the endpoint, and each alias comes from the one table.
- [x] A child agent run can read, and cannot change a profile (D193).
- [x] Update the description of the `settings` tool and of the other tools that tell the model to use the `models` tool.
- [x] Tests and docs.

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

## Review Findings (2026-12-06 13:02)

> Scope: `review sha a508b880~1..a508b880` — reviewed the diffs only — lines this change added or modified. 17 file(s) reviewed, 13 not reviewed.

> 10 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 10 file(s)

> 3 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file
> - `Sources/FoundationModelsACPAgent/Resources/builtin.config.yaml` — no validator matches this file

- [x] `Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:248` `test-integrity/no-test-cheating` — The test `addProfileWritesTheKeysToTheUserLayer` checks only that `written.kvCacheQuantization` is not nil. The input sets `kvBits: 8`, but the assertion does not compare the stored value to 8. A wrong quantization value, or a value dropped by the writer, still passes. This is a weakened assertion that cannot detect the defect it names. Assert the exact stored value, for example `#expect(written.kvCacheQuantization == <the value for kvBits 8>)`, so the test fails when the written value is wrong.
- [x] `Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:427` `test-integrity/no-test-cheating` — The test `aVerbAliasRunsItsOperation` asserts only that the call returns no error code. It does not check which operation ran. An alias mapped to a different read operation, such as `all models` mapped to `list diagnostics`, still returns nil and passes. The test proves nothing about the alias target. For each alias, assert the answer shape or content that only its target operation produces, for example the `layer` or row keys of `list models` versus `list diagnostics`.

## Review Findings (2026-12-06 14:47)

> Scope: `review sha b61e9e54~1..b61e9e54` — reviewed the diffs only — lines this change added or modified. 2 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

- [x] `Tests/FoundationModelsACPAgentTests/ModelsToolTests.swift:535` `reuse/reuse` — The added assertion reads the user file of `new` with `String(contentsOf: catalog.userFile("new"), encoding: .utf8)`. This reimplements `Catalog.userText()`, which already reads the user file as text. `userText()` only reads the default `custom` file, so the fix is to extend it, not to copy its body. A parallel copy leaves two ways to read a user file that can drift apart. Give `userText` a `name` parameter with the default `"custom"`, as `userFile` has, for example `func userText(_ name: String = "custom") throws -> String { try String(contentsOf: userFile(name), encoding: .utf8) }`. Then change line 535 to `#expect(try catalog.userText("new") == text)`.