---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9awecaw6zj5vgejwns2r6nm
  text: 'ORDER CORRECTION (coordinator): do NOT start step A before Extras says by name that its A0 is on `main`. Reason: Extras'' catalog conformance still requires each mutation to refuse an external client, and `GraphQLFieldMark(externalViewer:)` and `GraphQLViewer(trust:)` are required arguments; A0 removes that first. The step 3 push comes first in each case. Then step A needs an Extras pin move to A0 (or later).'
  timestamp: 2026-12-08T13:10:47.388785+00:00
- actor: claude-code
  id: 01m9awk6dzjtc9vhmbev43jg3x
  text: 'Extras A0 is on main 25d493e: step A may start (after the step-3 push). Use `GraphQLFieldMark(operation:)` and `GraphQLViewer(clientId:…)` with no `trust`; the catalog conformance no longer requires the external refusal; the gate keeps its rule until B. Remove each `.external` check, test and golden; tell Extras "no use left". NOTE: this needs our Extras pin at 25d493e or later, which also brings `list:` required (5e3ca01, lane H), the session Trash 5bf1fa5 (BREAKING, card q293d42), and K2 67aeb60 (each catalog list takes `filter`, page has `unknownKeys: [String!]!`; texts "The operation list <nouns> has no parameter filter.", "The field Query.<nouns> has no argument filter.", "The field unknownKeys of <Item>Page is not [String!]!."). So step A goes in the same lane as the Extras pin move (lane H + q293d42), or right after it.'
  timestamp: 2026-12-08T13:13:25.183361+00:00
- actor: claude-code
  id: 01m9bdm8aq78z1zqhc66hzcbs9
  text: 'Multitool main 5c9d47c2: the external client is gone there (a valid token has full access to sessions, snapshots, files, mcpServers). No compile break: `SessionAccessSource` and the `accessSource:`/`directory:` parameters stay with no effect until Extras step B. AT THAT PIN two of our tests fail and must go in step A: `SessionAccessSourceTests.aClientThatLostASessionGetsNoMoreOfItsSessionChanges` and `...SnapshotChanges` (they expect a client that lost a session to stop getting its changes). Also: snapshots `Checkpoint.owner` and `SnapshotChange.owner` are now `ID!` (not `ID`): check our goldens/tests. Do step A together with the Multitool pin move to 5c9d47c2+.'
  timestamp: 2026-12-08T18:11:05.687785+00:00
- actor: claude-code
  id: 01m9e6qtbb2e8xb41tnvx8sawv
  text: 'Extras'' card ^7z1abeh (external client step B) removes `GraphQLViewer.Trust.external`, EXTERNAL_CLIENT_READ_ONLY / EXTERNAL_CLIENT_NOT_ALLOWED, `userDeviceTokens`, `GraphQLFieldMark.externalViewer` and the gate''s external rule. OUR uses on main 01881b34: 45 lines: Sources RoutedACPAgent.swift (9), ComposedAgent.swift (7), Settings/SettingsGraphSchema.swift (4), Models/ModelsGraph.swift (3), Agent/ConnectionTable.swift (3), Settings/SettingsGraph.swift (1), Configuration/GatedStubModel.swift (1), Agent/GraphQLTunnel.swift (1), acp-agent/AgentComposition.swift (1); Tests StubProfileFixtures (4), ModelsGraphProfileFileTests (4), GraphQLTunnelTests (4), StubComposition (3), SettingsExternalViewerTests (3), ConnectionTrustTests (2), CredentialTransport, SessionSettingsStoreTests, RuleGateTests, ModelsGraphProfileCatalogTests, IntegrationTests SkillsMarketplaceNetworkTests (1 each). Remove all in this card (one connection trust; no `.external`; card xh0zmsz''s no-row refusal), after the joined watcher+strict merge; then send Extras "no use left" with the main id. Also check cards b6tjsc5 and 8zqs0tx (external refusals as marks; one gate for external viewers): likely obsolete with this removal.'
  timestamp: 2026-12-09T20:08:25.707827+00:00
- actor: claude-code
  id: 01m9fva0nnhp2epwdvpbw69z4c
  text: 'TRIAGE 2026-12-10: READY (step A) — Extras A0 25d493e and Multitool''s step A (4eb8bd06) are on their mains, but our `.external` checks remain on origin/main and watcher/one: ModelsGraph.swift:285, SettingsGraphSchema.swift:434, GraphQLTunnel.swift:284, ConnectionTable.swift:81/270/330/425 (closed-connection part is ^xh0zmsz on watcher/one). Step C stays BLOCKED ON Extras step B ^7z1abeh (Extras main still has `GraphQLViewer.Trust.external`, GraphQLViewer.swift:14).'
  timestamp: 2026-12-10T11:27:07.957972+00:00
- actor: claude-code
  id: 01m9n742z5yzzkg06m94grz4ap
  text: 'obsolete: user decision 2026-12-12 (no redundant security; rule event per call). Landed on main 27163f5a (lane defense): ConnectionTrust, userDeviceTokens, the bearer token split, the external branch and folder check of the tunnel, and their tests are removed.'
  timestamp: 2026-12-12T13:29:48.773561+00:00
position_column: done
position_ordinal: ffffffffffa580
title: Remove the "external client" concept (step A now-after-push, step C with Extras step B)
---
USER DECISION (2026-12-08): the "external client" concept GOES ("that's a nonsense concept, and a nonsense rule"). One kind of connection: a valid token has full access; no token has none. No alias, no migration. Do it AFTER the step 3 push.

STEP A (breaks none; do after the step-3 push): remove each check of `.external` and its tests in our code: the settings read refusal (`SettingsGraph`/`SettingsGraphSchema`), "an external connection cannot take a session", the tunnel case (`GraphQLTunnel.requireVisibleFolder` external branch, `gateViewer` kanban exception), the models endpoint checks (`ModelsGraph`). Tests: ConnectionTrustTests, SettingsExternalViewerTests, GraphQLTunnelTests, ModelsGraphProfileCatalogTests, ModelsGraphProfileFileTests, SessionAccessSourceTests, SessionSettingsStoreTests, MarketplaceRegistryMountTests, ConnectionActorTests. When A is done, tell Extras (foundationmodelsextras-4c) "no use left" of `GraphQLViewer.Trust.external`, `EXTERNAL_CLIENT_READ_ONLY`, `EXTERNAL_CLIENT_NOT_ALLOWED` by name.

STEP C (with Extras step B): remove the token split: `userDeviceTokens` and `ConnectionTrust` in `ConnectionTable`, `RoutedACPAgent`, `ComposedAgent`, the tunnel, `acp-agent/AgentComposition.swift`, and test support (`CredentialTransport`, `StubComposition`, `StubProfileFixtures`). Tell testudoapp-a4 the API change (`userDeviceTokens:` goes from compose).

Note: the words "external" in Import/ and Search/ (external sessions of other agents) are a different concept and stay.

Affects TS1/TS4/TS9 (the gate viewer per group and `checkFolder` no longer need the external case). #security #step-3-followup