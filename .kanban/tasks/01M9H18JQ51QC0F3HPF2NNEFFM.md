---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9h1951wnhj2ae0mx79zg73p
  text: 'Router: main fix ^at2bn8f; app backport ^0rrjw1e on branch backport/at2bn8f-on-85cebf4a, from the app''s pin 85cebf4af760496d9a70f7f0bc417f2e5b7c0530 (only that fix; raw JSON, as that pin has no argumentsView). The full head follows after its full run.'
  timestamp: 2026-12-10T22:30:45.564395+00:00
- actor: claude-code
  id: 01m9h28cn3bnxeznttvjygjv05
  text: 'Router''s fix refuses a hooked call whose arguments give no JSON content, and Extras'' GraphQLArguments cannot give it: with our rule gate set, EVERY GraphQLTool call (graphql, settings) would be refused. Decided: backport AFTER Extras adds ConvertibleToGeneratedContent, with an Extras backport from the app''s 96d8a91c; no form that refuses every GraphQL call merges anywhere. The fourth app pin waits; the hole stays open until then.'
  timestamp: 2026-12-10T22:47:49.155255+00:00
- actor: claude-code
  id: 01m9h29gq4gpd9qng1n1xazkff
  text: 'Extras will give: GraphQLArguments ConvertibleToGeneratedContent on main; app branch graphql-arguments-app (from 96d8a91c); and a combined head with the coordinator''s gate backport (gate-defaults-app). The combined head breaks Rules 922e24b (RuleGateFieldCheck.swift:27,44,55,132) and Multitool a0a61dba (NestedFieldProof.swift:138), which read GraphQLFieldWork.argumentsJSON. Recommended to the coordinator: arguments-only for the fourth pin, combined as the fifth. Waiting for its decision. Router main 495352ea waits on Extras main.'
  timestamp: 2026-12-10T22:48:26.084390+00:00
position_column: todo
position_ordinal: ffb280
title: 'Pin Router''s fix: a tool hook can see another concurrent call''s arguments (app line and joined branch)'
---
Found by the third review of security/app-fix3, CONFIRMED by Router (its card at2bn8f). Router gives PreToolUse the arguments of the first unclaimed transcript call with the same tool name, while the body runs its own arguments. When the SDK runs two calls of one tool concurrently, our rule gate can approve call A's arguments for call B's body: a denied call runs. #security
Router fixes main (tool events carry the body's arguments; the claim matches on arguments; refuse when the arguments give no content), and is asked for a backport from the app's pin 85cebf4a.
Work: pin the backport on the app line (a fourth app pin, after app-fix3), and Router main on watcher/one (with card znrqqn1). A test: two concurrent calls of one tool, one denied by a rule: only the allowed one runs.