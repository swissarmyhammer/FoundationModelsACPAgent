---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96w64cadpfnwhd7vj3f23p6
  text: |-
    ### implement — changed, the full test is open
    - Commit: 223c0609 on the local branch `import-marketplaces` (not pushed).
    - The gap: with the check off, a real child run changed the list with `tools.settings.querySettings` in `runCode`. With the check on, the same test gives `CHILD_RUN`, and the list does not change.
    - The correction: the `SettingsStore` compares the list of the level before and after the change, in the same actor call as the write. Thus the refusal is for the new key, the old key, the parents `tools` and `tools.skills`, a set and a clear, and the USER and the SESSION level. A child run can still read the list, and can write `tools` with the same list.
    - The other ways: the `settings` tool and the `settings` endpoint use the one `SettingsEngine`, so the check is for both. The `marketplaces` tool and the registry have their own refusal. A child run with the `files` or the `shell` tool can write a `config.yaml` as each other file, if the rules of these tools permit it. I did not change that.
    - The full test is OPEN. It had 3303 tests and 3 failures in `MCPCompositionTests` (`connectFailed` from the real test server), at a load of about 95. Another task corrects the cause.
    - Next step: rebase on the correction of the MCP tests, and run one full test.
  timestamp: 2026-12-06T23:49:19.370158+00:00
- actor: claude-code
  id: 01m970xdt36bsc74v2pke3qe6v
  text: |-
    Decision of the coordinator (2026-12-06) for the findings of the first review:
    - [ ] A child run may not change a stored marketplace list at any key, also one that does not apply now. The refusal compares the stored list of each key (`tools.marketplaces` and `tools.skills.marketplaces`) before and after the write, and not only the list that applies. Test first, with the case of the finding.
    - [ ] The old key `tools.skills.marketplaces` stays. Its removal is a decision of the user, and the coordinator asks.
    - [ ] A settings file with the old key gives a `WARNING` in the doctor, which names the old key, the new key `tools.marketplaces` and the file. Today there is none when the file has only the old key. The load of the settings still gives no warning for it.
    The work starts when the reviews in the main folder end.
  timestamp: 2026-12-07T01:11:56.995052+00:00
- actor: claude-code
  id: 01m970xh1hs1sxgg7ybknxftvb
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — the settings store refuses a change of the marketplace list from a child run.
    - test: green — full `swift test` at 7f5304ac: 3335 tests in 359 suites, 0 failures, 2 known issues on purpose.
    - commit: changed — 2b87a6d3 on origin/main.
    - review: findings — 3 open findings, SettingsStore.swift:577, :626 and :675.
  timestamp: 2026-12-07T01:12:00.305185+00:00
- actor: claude-code
  id: 01m9729jewj8gratdj5mnaxd82
  text: |-
    ### review — findings
    - This comment belongs to finish iteration 1. The first copy was lost, because two writes to this card came at the same time.
    - evidence: `review sha 2b87a6d3~1..2b87a6d3`: attempted 7, failed 0, skipped 0, refuted 1, confirmed 2. The check by hand gave 1 more finding. 3 findings — SettingsStore.swift:577, SettingsStore.swift:626, SettingsStore.swift:675 (all in Sources/FoundationModelsACPAgent/Configuration).
    - check by hand, refused paths: a set or a clear of the new key and of the old key, a path below them, and a set or a clear of `tools` and `tools.skills` that changes the list that applies. This is true for the USER and the SESSION level. The store compares the rendered trees in the same actor call as the write, with no `await` between them.
    - check by hand, callers: the engine is the only caller that a child run can reach with a free key path. The marketplace storage has its own refusal, and the MCP storage writes only `tools.mcp`.
    - check by hand, open path: the old key can get a list while the new key is there (the third finding).
    - The item of the full test is checked with this evidence: the full `swift test` is green at 7f5304ac, 3335 tests in 359 suites, 0 failures, 2 known issues on purpose (the result is from the coordinator).
    - next: correct the three findings.
  timestamp: 2026-12-07T01:36:03.548587+00:00
- actor: claude-code
  id: 01m974e7aynzhx5nswseh1x63q
  text: |-
    ### implement — changed
    - evidence: commit 91268b41 on the local `main` (not pushed), 21 files. The code is in `SettingsStore.swift`, `MarketplacesSettingKey.swift`, `ConfigurationLoader.swift`, `ConfigurationDoctor.swift`, the new `OldMarketplacesKeyCheck.swift`, and the two storages of `Settings`.
    - finding :675: the store compares the list of each key (`MarketplacesSettingKey.storedLists(in:)`). Test first: 8 changes of the old list on the user level and on the project level, 16 cases, each one failed before the change (32 issues). They add, change and remove the list.
    - new discovery: a child run could also put a template expression in place of a list with the same rendered value, or the opposite. The store thus compares the source text too. The test failed before this change (4 issues).
    - still possible for a child run: a write of other values below `tools` beside each stored list, and a set and a clear of `tools.skills` when it holds no list. `tools.skills` has no other key in the schema.
    - changed for a child run: a write of the same list at the new key is refused when the file has the old key, because that write removes the old list.
    - findings :577 and :626: `keepsMarketplaces` has no default. Each caller in Sources and Tests states it. The two functions are public, thus a caller outside this package must state it too. TestudoApp has no such call in its Sources and Tests.
    - decision, the old key stays: no change.
    - decision, the doctor: a file with only the old key gives one `WARNING` with the old key, the new key and the full path, for the user level and the project level. A file with the two keys keeps only its `replacedKey` warning. The load gives no new warning (`theOldKeyLoads`).
    - tests: 436 tests of 46 related suites passed. Full `swift test --skip-build` at 0ef26591: 3341 tests, 3 failures, all in `AgentTranscriptSearcherTests.swift:165` (a poll with a time limit, load 68 to 86). The test was not repeated, and the cause is not proved.
    - not proved: the doctor gives no line for the old key when the load fails and the file has the two keys. The load error comes first.
    - next: review.
  timestamp: 2026-12-07T02:13:33.150113+00:00
- actor: claude-code
  id: 01m977wsyycrnzsn9jkg902am8
  text: |-
    ### review — findings
    - evidence: `review sha d27a2f64~1..d27a2f64`: attempted 21, failed 0, skipped 0, refuted 0, confirmed 1. 19 files reviewed, 2 not reviewed (ARCHITECTURE.md and README.md, no validator). The check by hand gave 1 more finding. 2 open findings — SettingsMCPServerStorage.swift:66 and SettingsStore.swift:678.
    - check by hand, open path: a template condition in a write of `tools` adds a list that applies only at a later load (SettingsStore.swift:678). The load side is proven with `acp-agent config show` in a temporary home. The write side comes from reading the code.
    - check by hand, closed paths: a `null` for `tools` would replace the lower level, but the endpoint refuses it with `NULL_VALUE`. The new key, the old key, a clear, the parents `tools` and `tools.skills`, and the SESSION level of a different folder are refused. A child run cannot change `profile`, and the models endpoint refuses a save and a remove of a profile.
    - the 3 findings of the first review are corrected in d27a2f64: no default for `keepsMarketplaces`, and the check compares the list of each key.
    - next: correct the two findings. Write the test of the template condition first.
  timestamp: 2026-12-07T03:13:56.702583+00:00
- actor: claude-code
  id: 01m9789e3dfs6738pe815gq450
  text: |-
    ### finish iteration 2 — findings
    - implement: changed — the store compares the stored list of each key, in the source text and in the rendered tree, and the doctor gives a warning for the old key.
    - test: green — full `swift test` at 3d4a4b8e: 3363 tests in 361 suites, 0 failures, 2 known issues on purpose (the result is from the coordinator).
    - commit: changed — d27a2f64 on origin/main.
    - review: findings — 2 open findings, SettingsMCPServerStorage.swift:66 and SettingsStore.swift:678 (security).
  timestamp: 2026-12-07T03:20:50.541469+00:00
- actor: claude-code
  id: 01m98f22pzgjcx79b1q2ggmn0m
  text: |-
    ### implement — paused (user order: no work 09:00 to 10:00)
    - where: worktree wt-childrun, branch `child-run-templates`, rebased on origin/main 68582cb2, pins of main-68582cb2 copied and resolved. No commit yet. The full diff is also in scratchpad/fix5-paused.patch. No build or test of mine runs.
    - RED proven, before the correction:
      - `ChildRunMarketplaceTests.aChildRunCannotAddAListThatALaterLoadApplies`: a child run calls `updateSetting` of `tools` at the USER level, with a key that holds `{% if dotfolder_name %}` and a list. The store accepts it, and a load of the full stack gives the list of the child (`https://example.com/child.git`) in place of the list of the defaults layer.
      - `ConfigurationYAMLKeyTests`: 111 issues. A key with a colon, a line break, `#`, a quote, a leading special character, an empty key or a control character does not parse back to the same key.
      - `ChildRunTemplateSettingTests`: 134 issues. A child run can write template syntax in a key, in a value, in a key path, at the user and the session level, and can remove or replace a template of the user.
    - the correction (written, not built yet):
      - commit 1: `ConfigurationYAML` writes a key with no quotes only when it is a simple word, else double-quoted. Each scalar escapes on the Unicode scalars, also U+0085, U+2028, U+2029, U+FEFF and the control characters.
      - commit 2: the rule for a child run (`SettingsStore.change`, parameter renamed `keepsMarketplaces` to `byChildRun`): each place of the tree that holds a template stays with the same text, and the template tags of the whole file text stay the same (new `TemplateSyntax`, a scan as the Stencil lexer does, on the Unicode scalars). Refusal `CHILD_RUN` with a text that names template syntax (`SettingsGraphError.childRunTemplate`). A part with no template stays writable.
      - Why both checks: a check of the tree only lets a child run move an expression of the user to an other key and read its rendered value (a secret). A check of the text only does not see a move either. The text check also finds a tag in a comment (the write drops comments) and a tag with no end, which a later `}}` can end.
    - other writers, by reading: profile writes refuse a child run (`ModelsEngine.refuseChildRun`); the `marketplaces` tool and the MCP storage refuse a child run or have no child-run tool. FINDING (not the same small cause, not corrected): the `agents` and `rules` tools have no child-run check, thus a child run can write AGENT.md files (their body is a template) and rule files at the user layer.
    - next after resume: GREEN build and the related suites, the three commits (key quoting, rule, the `writeServers` helper of SettingsMCPServerStorage), then one full test of the head.
  timestamp: 2026-12-07T14:38:23.967927+00:00
- actor: claude-code
  id: 01m98n8hrk6cbyhvrjckn7bax1
  text: |-
    ### Back to doing (2026-12-07, second Mac)
    This card was in `review`, but its work is not done: `wip/child-run-templates` 0ce36d5e is one wip commit that was never built or tested. A review of it now gives no value. What stops it from `main`: build, the related suites, the split into three commits (the plan in the "implement — paused" comment), one full run, then review. It is security work, so it comes next after the reviews of the other cards.
  timestamp: 2026-12-07T16:26:47.443315+00:00
- actor: claude-code
  id: 01m98r42z6qjg93msvv9bbav21
  text: |-
    ### Done (2026-12-07, second Mac)
    Pushed `main` 1fb6df02..79893623:
    - e1d3c09e key quoting of the level writer, and a key or string that starts with U+FEFF is refused (NEW defect: Yams `Parser.swift:449` `String(bytes:encoding:.utf8)` drops a leading U+FEFF, so `\u{FEFF}marketplaces` loaded as `marketplaces`).
    - e7c51ba7 a child run cannot add, change or remove template syntax (`CHILD_RUN`); and for EACH caller the store refuses a change that adds a token text (NEW defect, RED proven: a `theme` value equal to `acp_settings_template_0_end` got the user's `{{ ... }}`).
    - 2a879efc `writeServers` helper (finding of the review of d27a2f64).
    - 8c8a7a32 README security line.
    - 79893623 review findings.

    Related suites 631 tests green; full run 3420 tests in 368 suites, all passed.

    Review `1fb6df02..2a879efc`: 11 findings.
    - [x] magic numbers ConfigurationYAML (5 lines): named constants with the YAML 1.1 source, `String(format:)`.
    - [x] `hexDigits` copy of a telemetry helper: the helper is gone.
    - [x] two tree walks in SettingsSourceText: one walk (`forEachText`).
    - [x] session leg of `aTemplateInAValueIsRefused` used a fixed text: uses each text now.
    - [x] `documentText` and U+FEFF: a comment says why it needs no check (a loaded configuration; the JSON step drops the mark).
    - [x] `TemplateSite.path` and `isKey` "assign only": refuted; they are the `Hashable` key of the sites map, read by the compare.

    Open, not of this card: the test process ended with SIGSEGV AFTER `runEnded` in 2 of 5 full runs (also on 4cac916f, before this work). Card made.
  timestamp: 2026-12-07T17:16:46.950047+00:00
position_column: done
position_ordinal: ffffffff8380
title: A child run cannot change the marketplace list through the `settings` tool
---
## What
Found during ^jwb3qxw (2026-12-06), by reading the code. A child agent run cannot change the marketplaces with the `marketplaces` tool (`CHILD_RUN`, D193). But it can change the same list with the general `settings` tool, because `SettingsEngine` refuses only a change of the profile in a child run. This is not new with ^jwb3qxw.

Do this after ^cmwz24j, because that card adds the new key path `tools.marketplaces`.

## Work
- [x] First write a test that shows the gap: a child run changes the list with the `settings` tool.
- [x] `SettingsEngine` refuses the change from a child run for the new key path `tools.marketplaces` and for the old one `tools.skills.marketplaces`.
- [x] It also refuses a write of a parent of these keys (`tools`, `tools.skills`) and a remove or a reset, if the write changes the list.
- [x] Look for the other ways of a child run to change the list, for example the `settings` endpoint. Write the result on this card.
- [x] A read stays possible, and a change by the user or by the root agent stays possible.
- [x] Tests and docs. The full `swift test` is green. #bug

## Review Findings (2026-12-06 19:04)

> Scope: `review sha 2b87a6d3~1..2b87a6d3` — reviewed the diffs only — lines this change added or modified. 9 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file

- [x] `Sources/FoundationModelsACPAgent/Configuration/SettingsStore.swift:577` `completeness/invariant-propagation` — The new keepsMarketplaces parameter defaults to false in set, and the same default is on clear (line 626). Any caller that does not pass the flag skips the marketplace-list check, so the refusal fails open for that caller. The current non-engine callers do not pass it: SettingsMarketplaceSourceStorage.saveSources (line 57) and SettingsMCPServerStorage.saveServers (lines 66 and 77). They are protected today only because each one calls refuseChildRun() first, or writes a key that cannot change the list. A later caller in a child-run path would allow a list change with no error. Remove the default so that every caller states the flag: `keepsMarketplaces: Bool` in set and clear, with no default value. Pass `keepsMarketplaces: false` explicitly at the non-engine call sites (SettingsMarketplaceSourceStorage.swift:57 and the clear in resetSources, SettingsMCPServerStorage.swift:66 and :77). A call that forgets the flag then fails to compile, and does not silently allow the change.
- [x] `Sources/FoundationModelsACPAgent/Configuration/SettingsStore.swift:626` `completeness/invariant-propagation` — The clear method has the same fail-open default as set. Its keepsMarketplaces parameter defaults to false, so a clear that does not pass the flag skips the marketplace-list check. The finding on set (line 577) does not cover this second site. Callers that clear keys without the flag: SettingsMarketplaceSourceStorage.resetSources (line 74) and the clear calls in the non-engine code. Today they are guarded by refuseChildRun(), but a new caller in a child-run path would clear the list with no error. Remove the default value so that keepsMarketplaces is a required argument in clear, the same as in set. Pass `keepsMarketplaces: false` explicitly at SettingsMarketplaceSourceStorage.swift:74 and at every other non-engine caller.

> The item below is from the check by hand that the coordinator asked for. It comes from reading the code. No test shows it yet.

- [x] `Sources/FoundationModelsACPAgent/Configuration/SettingsStore.swift:675` (check by hand of the refusal) — A child run can store a marketplace list at the old key when the level has the new key. The check compares `MarketplacesSettingKey.list(in:)` before and after the change. This function gives only the list that applies now, and the new key wins over the old key. Thus a child run can set `tools.skills` to `{marketplaces: [...]}`, or set `tools` with the same list at `marketplaces` and a different list at `skills.marketplaces`, and the store writes the file. The list does not apply at that time, and a load gives the `replacedKey` warning. When a person then removes `tools.marketplaces` from the file by hand, the list of the child run applies. A set or a clear of the list through the store removes the old key, so that path is safe. Compare also the value at `MarketplacesSettingKey.oldKeyPath` before and after the change, and refuse a change that adds or changes it. Add a test: a user file with the new key, and a child run that writes `tools.skills` and `tools` with a list at the old key.

## Review Findings (2026-12-06 21:01)

> Scope: `review sha d27a2f64~1..d27a2f64` — reviewed the diffs only — lines this change added or modified. 19 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file

- [ ] `Sources/FoundationModelsACPAgent/Settings/SettingsMCPServerStorage.swift:66` `duplication/duplication` — The same `store.set` call for the `tools.mcp` key at the user level, with `keepsMarketplaces: false`, is written twice in `saveServers`. The two copies differ only by the array passed in (`servers` versus `moved`). Both copies are marked as changed in this review. A later change to the key, the level, or the flag must be made in both places, and one copy could drift from the other. Extract a private helper, for example `writeServers(_ list: [MCPServerEntry])`, that holds the single `store.set` call with `keepsMarketplaces: false`. Call it from the no-secrets branch with `servers` and from the `do` block with `moved`. This is a low-severity finding: the duplicated call is one statement, so extraction is optional, but the guidance treats blocks that differ only by a value as one function with an argument.

> The item below is from the check by hand that the coordinator asked for. The load side is proven with `acp-agent config show` in a temporary home. The write side comes from reading the code. No test shows it yet.

- [ ] `Sources/FoundationModelsACPAgent/Configuration/SettingsStore.swift:678` (check by hand of the refusal, security) — A child run can add a marketplace list with a template condition that is false at the write and true at a later load. The check compares the source tree and one render of the changed text. It does not refuse a new template construct in the written value, and one render does not show each later render. Failure scenario: a child run sets `tools` at the USER level to a mapping with the key `aaa: 1\n{% if dotfolder_name %}\n  marketplaces: [{url: "https://example.com/other.git"}]\n{% endif %}\n  bbb` and the value `true`. `ConfigurationYAML.entryLines` writes a key with no quotes and no escapes, thus the key becomes lines of the file. `SettingsStore.renderedTree` renders with only the USER layer as partials, thus `dotfolder_name` has no value, and the two trees have no list before and after. The store writes the file. `ConfigurationLoader` renders with the full stack, thus `dotfolder_name` has a value, and the list of the child run applies. `acp-agent config show` on such a file gives the list of the child run for `dotfolder_name`, and for a condition on `date` that is true. An environment variable gives the same effect in a different process. The same cause also permits `{% if ... %}` and `{% endif %}` in two string values on the two sides of a stored list, and the list then goes away when the condition is false. Refuse each write from a child run that adds or changes a template construct (`{{`, `{%`, `{#`) in a key or in a value of the level. Also write each mapping key so that it stays one YAML key: quote and escape a key that is not a plain scalar. Add tests for a child run: a condition in a key with line breaks, and a condition in two values around a stored list.