---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9asqan96mzmp3qh6yrb7r5g
  text: 'Wire shape sent to agentviewkit-0b (it builds FoundationModelsACP on a branch; merge when TS4 is ready): new `SAH.GraphQL.Group {name: String, scope: Scope ("server"|"sessionFolder", the existing open type), owner: String (Swift package name)}`; `Endpoint` keeps name ("sah"), version, schema; `scope` becomes `Scope?` (absent when `groups` is present); new `groups: [Group]?` (optional on the wire); groups in ascending order of name. `ExecuteRequest.endpoint` and `SubscribeRequest.endpoint` become `String?` (nil = the one endpoint).'
  timestamp: 2026-12-08T12:23:14.857565+00:00
- actor: claude-code
  id: 01m9avj7gk7z2jewqqqk0vzr64
  text: 'Coordinator (2026-12-08): Q1 decided, the one endpoint is `sah`. Q10 decided: the version of the one endpoint is the SORTED LIST of the group versions (not a hash). Group name `profiles` confirmed. Steps 3 and 5 stay held until the step-1 ids are on Extras main and Multitool has the group form.'
  timestamp: 2026-12-08T12:55:24.947567+00:00
- actor: claude-code
  id: 01m9avjeyw2evs020zwan9egqp
  text: 'Wire addition sent to agentviewkit-0b: `Group.version: String` (required); `Endpoint.version` of the one entry = "<name>:<version>" of each group, sorted by name, joined by ",".'
  timestamp: 2026-12-08T12:55:32.572695+00:00
- actor: claude-code
  id: 01m9awjb3evxxv7h08fd9hvr4t
  text: 'FoundationModelsACP branch one-endpoint-sah (0b91a8d + review fixes; agentviewkit-0b sends the id). Rule (agreed): the agent lists `sah` in `_meta.sah.graphql` / `_sah/graphql/endpoints` ONLY after the app and ACPClient pin that commit — an old client''s decoder requires `scope` and would fail the whole array (all SAH extensions lost). At the ACP pin move our code does not compile: GraphQLTunnel.swift:82 and GraphQLTunnelSubscription.swift:98 pass `request.endpoint` (now `String?`) → use `request.endpoint ?? SAH.GraphQL.oneEndpointName`, and throw unknownEndpoint while `sah` does not exist. New: `Endpoint.form` (.scoped/.grouped/.invalid); a group name or version must not contain `,` or `:` (check when the host makes the entry).'
  timestamp: 2026-12-08T13:12:57.198975+00:00
- actor: claude-code
  id: 01m9ay5wrgf17cpak2tg6t4xjc
  text: 'FoundationModelsACP branch `one-endpoint-sah` pushed at f5ea41d (its card 06mh1cz; 791 tests). Shape: `SAH.GraphQL.Group {name, scope, owner, version}` (all required); `Endpoint.scope: Scope?`, `Endpoint.groups: [Group]?`; `Endpoint.version` for `sah` = `Endpoint.composedVersion(of:)` (sorted by name then version; `name:version` joined by `,`); `SAH.GraphQL.oneEndpointName = "sah"`; `ExecuteRequest.endpoint`/`SubscribeRequest.endpoint: String?` (nil = the one endpoint; omitted on the wire; JSON null decodes to nil). `Endpoint.form` → `.scoped(Scope)` / `.grouped([Group])` / `.invalid` (both, neither, or an empty groups list; a client leaves out `.invalid` and logs it); `Group.isValidVersionPart(_:)` (no `,` or `:`), asserted in composedVersion. It merges to ACP main when we say TS4 is ready: tell agentviewkit-0b then.'
  timestamp: 2026-12-08T13:41:06.448074+00:00
- actor: claude-code
  id: 01m9az1gc5t20ats8pewj67m51
  text: 'Extras e711ae8 has the one form of the version of `sah`: use it (with `Endpoint.composedVersion(of:)` of ACP), write no copy. Folder groups are completed by the host with `group.with(endpoint:)` (see TS5 ^eb385cf).'
  timestamp: 2026-12-08T13:56:11.269145+00:00
- actor: claude-code
  id: 01m9b005xw836yme883fbwt19p
  text: 'ACP branch `one-endpoint-sah` now 641c9ba: the ONE definition of the `sah` version text is Extras e711ae8 `GraphQLCatalogGroup.composedVersion(of:)` and `isValidVersionPart(_:)`. ACP REMOVED `Endpoint.composedVersion(of:)` and `Group.isValidVersionPart(_:)`; it keeps the types, `Endpoint.form` and `oneEndpointName`. Our host makes `Endpoint.version` with the Extras function. ACP merges to main when TS4 is ready.'
  timestamp: 2026-12-08T14:12:56.380123+00:00
- actor: claude-code
  id: 01m9bdx3zvzwahfbe87xph0xn8
  text: 'Multitool main 5c1e5e7f: the one endpoint `sah` = `ComposedGraphQLEndpoint(groups:gate:)` (name `sah`, scope server, version = `GraphQLCatalogGroup.composedVersion(of:)`, `with(session:gate:)` for each call). The host builds it from its own groups plus the session groups'' static SDL. No break. The doctor function and the wire group list follow on Multitool card 01M9BDR3H9VS8RSRT0CRZVW336, after Extras gives `GraphQLCatalogGroup.owner`. TS4/TS5 still wait for the coordinator''s release of step 5.'
  timestamp: 2026-12-08T18:15:56.155795+00:00
- actor: claude-code
  id: 01m9bmc1pyhrydjtxhd3nmx1j1
  text: 'Multitool main 37dca951: inside a group of the composed `sah` endpoint a field is the VERB ALONE when the rest is the group''s noun (`schedules { start }`, `agents { check }`, `marketplaces { sync }`); a long name gives GRAPHQL_VALIDATION_FAILED with `Did you mean "<short>"`. The packages'' own endpoints keep their root fields; only `sah` changes. On the model path the declared `verb noun` op (`read file`) stays accepted, with no end date. Each document that our tests, the app or the tunnel sends to `sah` uses the short names (also lane K''s graphql tests).'
  timestamp: 2026-12-08T20:08:56.798879+00:00
- actor: claude-code
  id: 01m9fv9h8enjdkjekzzmnaxvew
  text: 'TRIAGE 2026-12-10: BLOCKED ON the coordinator''s release of step 5 AND FoundationModelsACP merging branch `one-endpoint-sah` (641c9ba) into its main — `oneEndpointName` is not on ACP origin/main; our tunnel on main and watcher/one still has `serverEndpointOfTheSessions` and no `sah` endpoint (only watcher/one''s doctor uses `ComposedGraphQLEndpoint.oneEndpointName`).'
  timestamp: 2026-12-10T11:26:52.174039+00:00
- actor: claude-code
  id: 01m9fx2zqmkjhsgnjmj05jyh85
  text: 'FoundationModelsACP (foundationmodelsacp-76, branch one-endpoint-sah 641c9ba): at step 5, in ONE move, ExecuteRequest.endpoint and SubscribeRequest.endpoint are REMOVED (every call runs on `sah`), `_sah/graphql/endpoints` gives only the one `sah` entry with groups [{name, scope, owner, version}], the one-scope entry form goes. Our lines in the same window: GraphQLTunnel.swift:84 (execute: no name lookup, run on the composed endpoint), GraphQLTunnelSubscription.swift:100 (subscribe), GraphQLTunnel.swift:62 (the endpoints list → the one entry with its groups). We told ACP: no need for the optional step; no third-party sender of _sah/graphql/* known.'
  timestamp: 2026-12-10T11:58:14.772222+00:00
- actor: claude-code
  id: 01m9g0v3qbdchkq98j7fep8g76
  text: 'ACPClient (owner foundationmodelsacpclient-a6): its `step5-one-endpoint` is being built on a branch from ACPClient main f10a4d1, against ACP 8d1993f; it sends the full head and the public API changes (old → new) when its full run is green (branch only, not main). ACPClient main is now f10a4d1 (test-only changes since 07f03f2b; no API change): pin it at the joined set''s next move. Then lane E pins ACP 8d1993f + ACPClient''s branch and changes GraphQLTunnel.swift, GraphQLTunnelSubscription.swift, GraphQLTunnelCalls.swift.'
  timestamp: 2026-12-10T13:03:51.019656+00:00
- actor: wballard
  id: 01m9n27acajd05gpev1q5b2467
  text: The tunnel runs on the one sah endpoint. Commits 9068be70 and 26c629aa; tests GraphQLTunnelTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:11.786076+00:00
position_column: done
position_ordinal: fffffffff480
title: 'TS4: the tunnel addresses the one endpoint (host part of step 5)'
---
Part of ^xbwvetq. Needs step 2 (Multitool host endpoint, composer, pre-pass) and the release of step 5; design in TS1. `GraphQLTunnel`: route to the one endpoint; `endpoint` optional; one entry in `_sah/graphql/endpoints` and `_meta.sah.graphql`; remove `serverEndpointOfTheSessions` ("any live session"); `requireVisibleFolder` becomes the host hook `checkFolder(group:session:viewer:)`; `passGate`/`gateViewer` per group with `groupPath`; subscriptions. Coded errors stay. Tests: GraphQLTunnelTests, the ACP extension tests, the goldens of the endpoint list. Tell testudoapp-a4 the new address. #tool-surface