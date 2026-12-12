---
comments:
- actor: wballard
  id: 01m9ht7q57cscg4d43ha62j03j
  text: 'Also for main: SettingsGraph and ModelsGraph must declare nameRules equal to the rules they run with (found by Kanban; on the app line the gate rewrote differently from what ran). Check whether main still has a name rewrite at its pins.'
  timestamp: 2026-12-11T05:46:52.967771+00:00
- actor: wballard
  id: 01m9htrxgp5bprp1zkj840mjnn
  text: 'Rules main 22ed91e42d8b596b749bf4874eaf329f82e94905: exact UTF-8 byte compare of caller text (a CRLF or a combining mark hid a shell command from the hard check). Take it on main. step5 line: 32a07e136c187e646d26838441da7120c2bc60cb.'
  timestamp: 2026-12-11T05:56:16.534475+00:00
- actor: wballard
  id: 01m9jtzr3pjmtanhtp66y5whap
  text: 'main = d180b2b5 (step 5) does NOT have the app line''s host-side security fixes (66b57dfa and 69bc10f5: gate-cannot-read refusals, coercion refusals, document limits updates, folder path resolution and more). NEXT TASK: port them to main before anything ships from main.'
  timestamp: 2026-12-11T15:19:14.806786+00:00
- actor: wballard
  id: 01m9jzmpytv97ccv88jpg97sc9
  text: 'Port pushed: lane/port-security 4299f3cd (606 security tests, 31 known issues). OPEN until the next pins: shell through a link (Rules 1b744bfb), removeFolder of a parent (Multitool eab85495 declaringTouchedPaths). Also found: Multitool composed endpoint validates before refusing duplicates (ask Multitool); a model graphql document over a limit gets a message about a secret field (fix the text). Full run and review in progress.'
  timestamp: 2026-12-11T16:40:36.058781+00:00
- actor: wballard
  id: 01m9k142pq29cm7jxwn6chbhnq
  text: 'MERGED: main 4299f3cd (full run 4225 tests, 41 known issues). Same pins as d180b2b5. OPEN on main until the pin move: shell through a link (Rules), removeFolder of a parent (Multitool declaringTouchedPaths). Move pins when Agents, Marketplaces, Rules, Skills pass executableSchema.'
  timestamp: 2026-12-11T17:06:28.183849+00:00
- actor: claude-code
  id: 01m9kak67kgsz6w4thhtyczha6
  text: 'lane/pins4: the full pin set (Extras c2d9f075 and the mains) does NOT build: Agents 8deffee6 (Graph/SchemaOnlyCatalogGroup.swift) and Rules 2790a288 (Graph/RulesGraphGroup.swift) call SchemaOnlyGraphQLEndpoint with no executableSchema:. Multitool 878d68fc and newer need the new Extras. Multitool 5c87d5f8 (last before that) has declaringTouchedPaths and builds on the old Extras 2c23d200; with it the removal-of-parent test passes with no known issue. Pins file: scratchpad/Package.resolved.pins4.'
  timestamp: 2026-12-11T19:52:00.499560+00:00
- actor: wballard
  id: 01m9kaks7w0k93qqkx5792j31m
  text: 'lane/pins4 944865c2: with Multitool 5c87d5f8 (the last before it needs Extras c2d9f075) removeFolder of a parent is DENIED (known issue removed). NOT merged: 5c87d5f8 failed its second Multitool review (a change-denied file trashed through a variable default; a fragment-cycle crash). Waiting for Agents and Rules to pass executableSchema, then take Extras c2d9f075 + the newest reviewed Multitool (scratchpad/Package.resolved.pins4-fullset-unbuildable has the full set; E-pins4-fullset-source.patch our part).'
  timestamp: 2026-12-11T19:52:19.964206+00:00
- actor: wballard
  id: 01m9kejt8b6rq371maynykfhpg
  text: 'MERGED: main 7fc77ca7 (full run 4238 tests, 9 known issues; review MERGE). removeFolder of a parent of a protected folder is DENIED on the model tool, tools.graphql and the tunnel (Multitool 6ac8c8e9 + Extras c2d9f075). Pins: /tmp/sah-shared/acpagent-main-7fc77ca7-Package.resolved. No open hole known on main. Next: app head fday9mg (defence in depth).'
  timestamp: 2026-12-11T21:01:42.539449+00:00
- actor: wballard
  id: 01m9n2463p07cnmja9qjcm3249
  text: 'The app line''s security fixes are ported to main (4299f3cd) and the pins moved (7fc77ca7): full runs green, no open hole known. Closed by the board sweep of 2026-12-12.'
  timestamp: 2026-12-12T12:02:29.110507+00:00
position_column: done
position_ordinal: ffffffffd580
title: 'main: take Multitool aac779db and port the app line''s JSON fixes'
---
After the app head (security/app-pin5) ships. main fb19fe6b does not yet have: the one-pass Map decode at 4 sites, the duplicate-key and zero-byte refusal, the fail-closed audit fixes, the sessions tool content-read check (^76zvw0j; check what watcher/one already did), secret redaction in passGate where main differs. Multitool main aac779db has public JSONTextCheck / JSONTextRefusal / Map.decodingJSON (same as app a1f323a2) and the crash limits; it also changes: ElicitationHandler removed (539c286a), SECRET_VALUE_REFUSED for non-userDevice (4652db8a), CONFLICTING_PARAMETER (c0054a0e), removeFile/removeFolder delete fact (ac03238c), read-message rule on the sessions tool (b718f52c). Take Rules main with the shell-facts fix (bda54a1 or newer) and remove our workaround. Port commits from security/app-pin5.