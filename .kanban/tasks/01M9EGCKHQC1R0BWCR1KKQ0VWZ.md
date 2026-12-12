---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9egh4sea9knhmdh8an3tgp3
  text: 'Extras safety-required is now 19dcc69 (docs only). ONE rule: personOnly: true and parentOnly: true are the DEFAULT for a mutation; false only with a one-line reason. Before we merge our side: add our `false` rows (settings: setReasoningEffort and sessions.recap at the session level, each with its reason) to the shared table /tmp/sah-shared/model-change-table.md, and paste the output of `GraphQLCatalogGroupConformance.modelChanges(of:)` for our groups beside them.'
  timestamp: 2026-12-09T22:59:32.782051+00:00
- actor: claude-code
  id: 01m9ehj4hfq5cqb4ep16z486jd
  text: 'Extras `numbers-required` ac089a0 (on safety-required): the host states at MountSite/ToolContext init (1) `inlineSettleGrace:` (ToolMount.defaultInlineSettleGrace removed; our CatalogContext.defaultInlineSettleGrace points at it) and (2) `correctiveRetryCap: Int?` (OperationTool no longer takes retryCap:). Ours: correctiveRetryCap = nil (a corrective for each wrong call; no measured reason for a cap). Settle grace: the 6 s came in Extras c18a9aa (2026-10-08) with no measured source; the number waits for the coordinator''s/user''s decision (see message 2026-12-09); state it in CatalogContext with that source.'
  timestamp: 2026-12-09T23:17:33.871713+00:00
- actor: claude-code
  id: 01m9ej8jdgwe1jzcnhf44y63ns
  text: 'Extras `numbers-required` 8a4fddc: `GraphQLGate.check` requires `schema: GraphQLGateSchema`. Build it ONE time per endpoint (`GraphQLGateSchema(endpoint:)`, or `GraphQLGateSchema(schema: composedSchema)` for the one composed endpoint) and pass it at GraphQLTunnel.swift:117 AND at SettingsTool.swift:158 (the settings tool builds its schema one time in init, from its SettingsGraph). A schema that did not build refuses each call with GATE_CANNOT_CHECK (2.48 s → 1.37 s per 1000 checks).'
  timestamp: 2026-12-09T23:29:48.976971+00:00
- actor: claude-code
  id: 01m9ejbgpveekg7764zbe6mhcg
  text: 'CORRECTION (/tmp/sah-shared/model-change-rule.md replaces the "person only by default" rule): state the marks that describe main''s behaviour BEFORE 2026-12-09, no narrowing, no widening. Settings mutations (updateSetting, clearSetting, setReasoningEffort): personOnly: false (a model could run them, D100 (a)); parentOnly: true for the ones a child run was refused before (marketplace/template/profile changes are refused for a child run inside SettingsStore/Engine; check which fields map to that), else false. Rows for the capability keys go into model-change-table.md as "FOR THE USER", not as closed.'
  timestamp: 2026-12-09T23:31:25.531105+00:00
- actor: claude-code
  id: 01m9epatks3spnjqf741pfhdph
  text: 'Router branch `extras-numbers` 9faf2dd550cfe423483a9da05a1bb642c7e80034 (on Extras numbers-required 1e93f63; merges at the Extras window): SessionConfiguration(…), makeSession(instructions:…), makeGuidedSession(…), restoreSession(…), restoreSessionTree(…) REQUIRE inlineSettleGrace (6 s, source c18a9aa, "no measurement" in the doc; card ^fzesm5t), correctiveRetryCap (nil), personNoticeSink (our per-session sink; also scheduled firings; DroppingPersonNoticeSink only with no person). Sites on main a041e3ab: Sources Agent/SessionSetup.swift:1656, :1730, Tools/RoutedSelectionModel.swift:69, Tools/CatalogContext.swift:91 (ToolMount.defaultInlineSettleGrace removed); Tests AgentCompositionTests.swift:251, ProfileResolutionTests.swift:182,186, RecordedSessionTranscriptReaderTests.swift:234, RoutedSelectionModelTests.swift:106, SentOutputsWaitTests.swift:67, SessionLifecycleTests.swift:145, SessionResumeTests.swift:728, SessionSetupNestedTests.swift:37, SubagentAnnouncerOutputTests.swift:46, Support/ResumeSessionFixture.swift:311, TranscriptRecordingFixtures.swift:191, TranscriptStoreTests.swift:244,475. Together with ^59ggexs (the sink posts SessionUpdate.notice and records it).'
  timestamp: 2026-12-10T00:40:57.209299+00:00
- actor: claude-code
  id: 01m9eqspaahvt41qg414d4aph0
  text: 'Extras numbers-required 2ba803a: `GraphQLEndpoint.nameHints: [String: String]` is a REQUIRED requirement (no default). Ours: SettingsGraph and ModelsGraph (and any other GraphQLEndpoint we define, e.g. the tunnel''s wrappers) state their hints (or `[:]` with a reason); the tunnel (GraphQLTunnel.swift ~117) and the settings tool pass `endpoint.nameHints` to the gate''s `nameHints:` (today `[:]`, watcher/one 44ead24d).'
  timestamp: 2026-12-10T01:06:32.906584+00:00
- actor: claude-code
  id: 01m9erbvh8symqkje2d5w92fwq
  text: 'Our safety side: branch `safety/side` (ec644abc). Dep mains with safety-required (on Extras 9969799): Skills 69638be, Rules c3a1ba3; Router said 2683261d had RunPlane userPresence (check RoutedLLM.swift:534 on 9969799; tell foundationmodelsrouter-80 with the line if it fails). Still to come: Agents, Multitool, Marketplaces, CodeContext (Extras sends each). Build safety/side when all are in.'
  timestamp: 2026-12-10T01:16:28.072766+00:00
- actor: claude-code
  id: 01m9esh18fw3s804ktzt8s2vjd
  text: 'Agents `prep/numbers-required` 8b45ef9 (at the numbers window): `AgentEnvironment.make(...)` REQUIRES `personNoticeSink:` (our per-session sink; each session of a run, new or restored, posts there); `AgentEnvironment.defaultInlineSettleGrace` (6) replaces ToolMount''s — we do NOT use it: CatalogContext states our 6 s with source c18a9aa and the "no measurement" note, and passes it to AgentEnvironment.make(inlineSettleGrace:). Agents main 1bb84c6: machines files moved to `_machines/` (our sources name no machines path: checked).'
  timestamp: 2026-12-10T01:36:46.351821+00:00
- actor: claude-code
  id: 01m9esw19tng870ytjw866vc2n
  text: 'Agents numbers branch (after 3de62f0): `AgentEnvironment.make(...)` REQUIRES `inlineSettleGrace:` (our 6 s), `personNoticeSink:` (our per-session sink) and `correctiveRetryCap: Int?` (we pass nil); each session of a run, new or restored, gets the host''s values; Agents'' constant 2 is removed (it was applied at AgentRun.swift:522 and AgentSessionMaker.swift:100 on 3de62f0). New head follows from Agents.'
  timestamp: 2026-12-10T01:42:46.842524+00:00
- actor: claude-code
  id: 01m9eth31jvnn3vr4emk5dd2zp
  text: Extras `numbers-required` is on Extras MAIN 2ba803a (required personNoticeSink, endpoint nameHints, inlineSettleGrace, correctiveRetryCap, gate schema). Take it in the joined set together with Kanban's strict catch-up (Kanban main still 319d2f49 with GraphQLNameRules at 01:50). Send Extras our main id when it moves.
  timestamp: 2026-12-10T01:54:16.754901+00:00
- actor: claude-code
  id: 01m9ethmvpsvfaaeywyq6aprz4
  text: 'Router main 2bd824b8 (on Extras main 2ba803a) MERGED the numbers break and the sink (^ebteqkp, ^65zcdf3), plus the one-root rule (^8q3chn7) and the safety change: one pin move to 2bd824b8 takes all three. Same public API as 9faf2dd5.'
  timestamp: 2026-12-10T01:54:34.998948+00:00
- actor: claude-code
  id: 01m9etj352mzykw2mfpraef8h7
  text: 'Multitool break at the numbers window (with Extras 2ba803a, Router 2bd824b8): `ComposedGraphQLGate.init` requires `checks:` and `isChildRun:`; `ComposedGraphQLEndpoint.init(groups:gate:)` and the composed run/subscribe entry points require `gate:`; Multitool''s own MountSite/ToolContext state the three numbers. Our origin/main has no direct ComposedGraphQLEndpoint(/ComposedGraphQLGate( call; check watcher/one (the strict merge 3229cf60, GraphQLTunnel) — exact lines follow with Multitool''s main id. Our gate value: the session''s RuleGateFieldCheck and the true child-run flag.'
  timestamp: 2026-12-10T01:54:49.634479+00:00
- actor: claude-code
  id: 01m9etxw8a2h3dggna3tfcdq5f
  text: 'Agents main c2dd270 (on Extras 2ba803a, Skills e591288, Router 2bd824b8) has the numbers change: AgentEnvironment.make requires personNoticeSink, inlineSettleGrace, correctiveRetryCap (we pass our sink, 6 s, nil). 1639 tests green. Numbers-window mains so far: Extras 2ba803a, Router 2bd824b8, Agents c2dd270, Skills e591288; Multitool''s comes; Kanban strict still missing.'
  timestamp: 2026-12-10T02:01:15.786408+00:00
- actor: claude-code
  id: 01m9ftm8f8nt0vmje51e1srdks
  text: 'Extras branch `working-directory` c4d09aa (held for the coordinator''s window): `workingDirectory: URL?` with no default on MountSite''s public inits, ToolContext(sessionID:…) (after personNoticeSink:) and childSite (the child''s own folder). Our 3 lines (/tmp/sah-shared/extras-working-directory-breaks.md): Sources/…/Agent/SessionSetup.swift:1300, Tests/…/SessionToolFactoryTests.swift:66, Tests/…/SessionTagResumeTests.swift:27. Value: the session''s working directory (the child''s own folder for a child site); nil only for a site with no folder.'
  timestamp: 2026-12-10T11:15:15.048892+00:00
- actor: claude-code
  id: 01m9fv8dg949sr52tdnfejzj83
  text: 'TRIAGE 2026-12-10: BLOCKED ON Extras branch `working-directory` c4d09aa reaching Extras main (held for the coordinator''s window). The safety and numbers part is DONE ON watcher/one (not main): 73139f11 (marks, child-run flag), a7e18e15 (gate schema and nameHints, GraphQLTunnel.swift:157), and e6d43920 (inlineSettleGrace, correctiveRetryCap, personNoticeSink at SessionSetup.swift:864/873). Still open: the required `workingDirectory:` at MountSite/ToolContext from that Extras branch, at 3 lines.'
  timestamp: 2026-12-10T11:26:15.561384+00:00
- actor: claude-code
  id: 01m9g0a0r7hvzh1r2b5ny13byz
  text: 'Router branch `working-directory` b64fd89e (on Router main b39f5db4, Extras c4d09aa; at Extras'' working-directory window): `SessionConfiguration(workingDirectory:)`, `makeSession(instructions:workingDirectory:…)`, `makeGuidedSession(…workingDirectory:…)` REQUIRE `workingDirectory: URL?` (no default; nil on purpose). Our sites (on main b1f2493c; on watcher/one the same plus the numbers values already added): Sources/…/Tools/RoutedSelectionModel.swift:69 (the selection model''s session: nil, it has no folder); Tests RoutedSelectionModelTests.swift:106, ProfileResolutionTests.swift:182, :186, and every `.standard.makeSession(` call that the joined set''s test catch-up touched (10 test files: pass the test''s folder or nil). Do at that window, on the joined set.'
  timestamp: 2026-12-10T12:54:30.919518+00:00
- actor: claude-code
  id: 01m9g43ag63ev85610bw5mh11s
  text: 'Extras `working-directory` is on Extras MAIN 7589cd8 (window opened). Our 3 call sites (1 in Sources: SessionSetup.swift ~1300; tests SessionToolFactoryTests.swift:66, SessionTagResumeTests.swift:27) plus Router''s `working-directory` lines (RoutedSelectionModel.swift:69 and the test session calls) are the FIRST step after the joined set merges.'
  timestamp: 2026-12-10T14:00:45.830484+00:00
- actor: claude-code
  id: 01m9g4n3tjbx8hm24zk9sr0ym1
  text: 'Router main f67477db6b2665b4b3798b0602d428e734739478 (^jbvw7sk, on Extras main 7589cd8) has the working-directory break and f7644a39 (fit needs). Our sites: Tools/RoutedSelectionModel.swift:69, tests RoutedSelectionModelTests.swift:106, ProfileResolutionTests.swift:182, :186 (+ the joined set''s test session calls) need `workingDirectory:` (nil where there is none). First step after the joined set merges, with Extras 7589cd8.'
  timestamp: 2026-12-10T14:10:28.818682+00:00
- actor: claude-code
  id: 01m9g6ce0tbp0mdykfrbb7kdjf
  text: Agents main 94e95eb is on Extras 7589cd8, Router f67477d and Skills e8cd10a. A model's addSchedule takes its folder from ToolContext.workingDirectory, so our ToolContext must carry the session's folder. The notice of an unsaved result is `.notSaved` with the Extras text (card 59ggexs). No new API since fa2f626 (withCallRecording, card 6sxfxve). Take it with the post-joined-set working-directory step (lane E's step-5 branch is already on Extras 379c99a and Router f67477db).
  timestamp: 2026-12-10T14:40:41.498705+00:00
- actor: claude-code
  id: 01m9g7py30rnsx74tjp6rp6hpp
  text: Multitool main b42f48db is on Extras 7589cd8 and Router f67477db, and contains `ask` (984ead5b) and B2 (f516027b). There is no Swift API change. The post-joined-set step pins it, with the `ask` change of card s5ars3s in the same commit.
  timestamp: 2026-12-10T15:03:54.208232+00:00
- actor: wballard
  id: 01m9n26jgy249hjxnqdvmwcnpa
  text: All call sites of the Extras safety-required and numbers-required changes are on main. Commits 070aeaec, e6d43920 and 0840ebda; tests ModelChangesTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:47.358662+00:00
position_column: done
position_ordinal: ffffffffeb80
title: 'Extras safety-required (deb1c52): state the safety parameters at our call sites'
---
Extras branch `safety-required` deb1c52 (after window 213c738) removes the defaults; notes /tmp/sah-shared/extras-safety-breaks.md. Our lines: `GraphQLGate.check(isChildRun:)` at GraphQLTunnel.swift:117 and SettingsTool.swift:158 (pass the run's true child-run flag: `ToolContext.current?.parentSessionID != nil`, the ChildAgentRun test); each MUTATION mark states `personOnly:` and `parentOnly:` at EndpointChangeMarks.swift:43-49 (with the settings allowlist of ^42v3rrv: each settings mutation outside the model allowlist is personOnly) and tests RuleGateTests.swift:585, Support/RemotesTestGroup.swift:86-89; `RunPlane(userPresence:)` wherever we make one (.interactive for a session with a user, .headless for a scheduled firing); `API.respond/subscribe(nameHints:)`, `GraphQLTool.init(checks:)`, `CatalogTags.write/untag(check:)`, `derivedFieldMarks` field sets: the compiler lists them. Use `GraphQLCatalogGroupConformance.modelChanges(of:)` in a test that pins what a model may change. Do at the window when deb1c52 is on Extras main, with the move to the newest mains (watcher/one).