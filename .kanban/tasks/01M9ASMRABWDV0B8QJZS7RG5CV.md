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
position_column: todo
position_ordinal: cd80
title: 'TS4: the tunnel addresses the one endpoint (host part of step 5)'
---
Part of ^xbwvetq. Needs step 2 (Multitool host endpoint, composer, pre-pass) and the release of step 5; design in TS1. `GraphQLTunnel`: route to the one endpoint; `endpoint` optional; one entry in `_sah/graphql/endpoints` and `_meta.sah.graphql`; remove `serverEndpointOfTheSessions` ("any live session"); `requireVisibleFolder` becomes the host hook `checkFolder(group:session:viewer:)`; `passGate`/`gateViewer` per group with `groupPath`; subscriptions. Coded errors stay. Tests: GraphQLTunnelTests, the ACP extension tests, the goldens of the endpoint list. Tell testudoapp-a4 the new address. #tool-surface