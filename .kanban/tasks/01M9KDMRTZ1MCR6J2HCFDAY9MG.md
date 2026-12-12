---
comments:
- actor: wballard
  id: 01m9ke9fhpvpr254jk2w5rx62v
  text: 'Router app backport step (2): backport/at2bn8f-on-85cebf4a head 16f49b4f6adf90088665ed2480fc816e101d1497 (stack: 4f745b1f tests, 977d01d6 deadlock fix, 16f49b4f PreToolUse fix; events carry the raw JSON of the body''s own arguments; a hooked call with no content is refused). Needs Extras gate-and-arguments-app 39c8b1e47e05651f2f249fd63deb3f590af19521 (gate fix + GraphQLArguments content; without it every GraphQL call under the gate is refused). Router full run on our app-line pins with only Extras changed: 3996+65+19, 0 failed; independent review: no bypass. Note: Extras gate-defaults-app 7786a2f (card text) and gate-and-arguments-app 39c8b1e4 are two different Extras app branches: ask Extras which ONE the next app head takes (they must combine).'
  timestamp: 2026-12-11T20:56:36.662550+00:00
- actor: wballard
  id: 01m9ke9s2rsx6g1k55e2rwt86x
  text: 'ONE Extras id for the next app head: gate-and-arguments-app 39c8b1e47e05651f2f249fd63deb3f590af19521 (contains gate-defaults-app 7786a2f plus GraphQLArguments content). A later id replaces it when its next gate commits pass review (no API change).'
  timestamp: 2026-12-11T20:56:46.424058+00:00
- actor: wballard
  id: 01m9kes0j5j5mhr3weyt6x3r59
  text: 'Rules app line: security-subject-fix-app 713fa06c4cbdf2d73deb3e7d75dfa533a358e713 (on a8ebfb11) NEEDS Extras 39c8b1e4 (721 tests): pin both together. Still to come for the next app head: Multitool app id on Extras 39c8b1e4 (ask Multitool), Kanban rewrite-gate-app 1b915804 on it (check).'
  timestamp: 2026-12-11T21:05:05.605936+00:00
- actor: wballard
  id: 01m9kpykhashf7ejgwjhdc3j5j
  text: 'GO sent: security/app-gate2 a26cddbe (review SHIP; full run 1 flaky failure fixed after). Pins /tmp/sah-shared/acpagent-app-gate2-Package.resolved. Done unless a new finding.'
  timestamp: 2026-12-11T23:27:57.482126+00:00
- actor: wballard
  id: 01m9n2j7mg2w81ac4trjmcxvw6
  text: 'The next app head is built, reviewed (SHIP) and sent: security/app-gate2 a26cddbe, pins /tmp/sah-shared/acpagent-app-gate2-Package.resolved (Extras 39c8b1e4, Multitool f15be0cb, Router 16f49b4f, Rules 713fa06c, Kanban 048f3e2b). The app line gets no new work under the rule of 2026-12-12. Closed by the board sweep of 2026-12-12.'
  timestamp: 2026-12-12T12:10:09.424671+00:00
position_column: done
position_ordinal: ffffffffff8180
title: 'Next app head: Extras gate-defaults-app 7786a2f + Multitool 5fd249a2 + Kanban rewrite-gate-app 1b915804 + Router backport'
---
Extras gate-defaults-app 7786a2f81b14a37e7d368b73f8c264683ad1eed2 (from 96d8a91c). Porting list from Extras: (1) GraphQLFieldWork.argumentsJSON removed: read fieldArgumentsJSON AND rootArgumentsJSON (both required in init; a rule on a nested field reads both) -> our RuleFileFieldCheck, SecretFreeRuleCheck, RuleGateWork on the app line; Rules app line and Multitool app line must be adapted too. (2) GraphQLRootFields.select(...rules:) async throws. (3) each endpoint DECLARES nameRules. (4) executableSchema = api.schema.schema else addProfile/updateProfile/updateSetting without value refused. (5) GraphQLDocumentRefusal, cannotCheckCode, nested coordinate. (6) documents past ceilings refused; duplicate operation/fragment names refused; the gate denies a document it cannot read. (7) a blocking rule belongs in a GraphQLFieldCheck, not a hook. Also Multitool app 5fd249a2 ({a}{a} crash), Kanban rewrite-gate-app 1b915804 (cancel), Router backport (id to come). Order: after main has the last hole closed. Defence in depth for the shipped app; our pre-checks already cover the crash.