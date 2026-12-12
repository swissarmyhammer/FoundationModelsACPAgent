---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9hbntqyk3jy2cfaf4b3tt88
  text: 'Multitool app id, reviewed: unknownfacts-app d8bf0a02 (its Package.resolved is tracked). Next app lane, on top of the corrected security/app-overlap head: (1) pin d8bf0a02; (2) tool.checkingContentReads on the sessions tool (this card); (3) wrap the tunnel''s passGate field check with SecretArgumentPaths.redaction(of: .string(work.argumentsJSON)) and deny when hidesText and a rule needs the text (card ^jnmg5gs); the app line''s redaction hides more than main''s. Also in d8bf0a02: a session whose snapshots are not available is refused.'
  timestamp: 2026-12-11T01:32:26.750337+00:00
- actor: claude-code
  id: 01m9hc1tv5m76h4q4xx0cwfm5h
  text: 'For main''s next Multitool pin move: main 539c286a removes public MCPServer.ElicitationHandler and the elicitationHandler: argument of MCPServer.init (we do not pass it). Update the two doc comments that name it, Tools/MCPComposition.swift near lines 55 and 642. A question no run can answer now gets cancel "no run can answer the question".'
  timestamp: 2026-12-11T01:39:00.069053+00:00
- actor: claude-code
  id: 01m9hcs1z6h9180s88zf0aafya
  text: Multitool reviewed app id is now unknownfacts-app ebbe1cd8 (replaces d8bf0a02; one small snapshots fix; same redaction API). Use ebbe1cd8.
  timestamp: 2026-12-11T01:51:41.030351+00:00
- actor: wballard
  id: 01m9hg8fzztzxbw8z7ff1r170p
  text: 'Multitool main 4652db8a (secret redaction), behaviour change for main''s next pin: a field check of a caller that is not userDevice REFUSES (SECRET_VALUE_REFUSED) when redaction changes its arguments, so a model call to a secret-taking group is refused if its arguments only mention the name (ENV_SECRET, X-Header-Secret); for non-built-in tools, prose like ''env secret'' sets hidesText true (deny it). Check our SecretRedaction tests at that pin.'
  timestamp: 2026-12-11T02:52:32.639578+00:00
- actor: wballard
  id: 01m9hjg6a7gy50qtj7stx7weqc
  text: 'Multitool ids now: app unknownfacts-app cbfc92e1, main ac9ac4ea (with the parse limits). Host changes needed: a sessions call with no id now carries the caller''s id; a full id is upper case; a short id or slug arrives as sessionReference with NO id (a rule limited to one session must select a check with no session id); many more reads are asked (fork needs read session + read message; show/list need read session), so tests that count checks change. Our passGate already refuses overlapping fields. Start after the trap commit on security/app-depth.'
  timestamp: 2026-12-11T03:31:42.023473+00:00
- actor: wballard
  id: 01m9hjy91wm6sch7nsa4e4s1nh
  text: 'Newest reviewed Multitool app id: unknownfacts-app a8e7c6c8 (nested-document crash fixed there too). Use it instead of cbfc92e1.'
  timestamp: 2026-12-11T03:39:23.580910+00:00
- actor: wballard
  id: 01m9hkp2m4cw54a6mtqa1j0xyt
  text: Multitool main becae53c has the crash fix (depth 30, value depth 10, 15,000 tokens, DOCUMENT_LIMIT), no signature change. For main's next pin move, with 4652db8a's redaction change and 539c286a's ElicitationHandler removal.
  timestamp: 2026-12-11T03:52:23.428853+00:00
- actor: wballard
  id: 01m9hq0efhpwqhqx2nnse6yhrk
  text: 'App line: security/app-pin5 575800fc, pushed. Direct calls of read session, export session, search sessions and read inbox are refused by a read message deny rule. Filtered remote run: 2023 tests in 292 suites passed, 1 known issue. Pins Multitool a8e7c6c8 (the reviewed fixed app id is still to come), Rules 9abc5d5. NOT done: watcher/one line.'
  timestamp: 2026-12-11T04:50:28.977580+00:00
- actor: wballard
  id: 01m9hq6zj8yac8zg9023s8ah68
  text: 'Review of security/app-pin5 575800fc: DO NOT SHIP, two hangs. (1) Multitool a8e7c6c8 SecretArgumentPaths.swift:549 still decodes Map twice per level (~180-byte string argument hangs, also with no rules): needs the new Multitool id (sent to Multitool with PackageResponse.swift:81 and FilesGraphMutations.swift:355). (2) OURS: JSONTextCheck.swift:70-77 copies the key set on every insert (quadratic). In the pin swap: replace JSONTextCheck by Multitool''s public check; if ours stays, pop-insert-push with a counted red test. No finding on the shell workaround removal, the sessionReference path, duplicate keys or the one-pass decoder.'
  timestamp: 2026-12-11T04:54:03.080070+00:00
- actor: wballard
  id: 01m9hy5s40fzz1ntmdcf42bb3f
  text: 'Multitool main 21d3c96c / app unknownfacts-app 42e7c38e (not the GO): a file edit shows content only to a caller that may read the file; add share needs read message. HOST: if we give the files tool directly, call FilesTool.checkingContentReads(with:) as for sessions, or it asks nothing. Do it with the GO pin.'
  timestamp: 2026-12-11T06:55:43.744683+00:00
- actor: wballard
  id: 01m9hy7vfde565s1gfrn0d5fxa
  text: 'Multitool: its Builder constructs no FilesTool for us; the file verbs of runCode ask our inner-call check themselves. We construct no FilesTool, so checkingContentReads is not needed.'
  timestamp: 2026-12-11T06:56:51.693224+00:00
- actor: wballard
  id: 01m9jezqc9dbj6b9wc4j90rc56
  text: '2026-12-11 ~06:00: sonnet agents hit the weekly limit (resets Dec 15). Lead continues. security/app-gate-open: ec114cbc pushed (decoy operation, no-session schema, raw-newline depth). In the worktree FoundationModelsACPAgent-apppin (uncommitted until green): Agent/CoercedValues.swift (INTEGER_FOR_ID, SINGLE_VALUE_FOR_LIST, VARIABLE_IN_CUSTOM_SCALAR), GateCoercedValueTests, Multitool pin d9c72594. NEXT: green filtered run, commit, push, review of the new diff, one full run (normal slot, width 4), GO.'
  timestamp: 2026-12-11T11:49:31.145223+00:00
- actor: wballard
  id: 01m9jk6xmbke2qpms41bhynny1
  text: 'GO 2026-12-11 07:03: app head security/app-gate-open 66b57dfa, pins /tmp/sah-shared/acpagent-app-GO-66b57dfa-Package.resolved, sent to TestudoApp and the coordinator. Full run 3975 tests (3 known + 1 m3u1 file-event failure that passes on m5u1). Still open for main: port (card 883ff9j).'
  timestamp: 2026-12-11T13:03:21.227918+00:00
- actor: wballard
  id: 01m9n23nxvct5z5p2n63sv12xs
  text: 'A read message deny rule refuses a direct call of the sessions tool (ff6dd4f1): makeSessionsTool gives the tool its content-read check. Tests: SessionsToolRuleTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:02:12.539739+00:00
position_column: done
position_ordinal: ffffffffd080
title: A read-message deny rule covers direct calls of the sessions tool
---
## What
Multitool: a `read message` deny rule now also covers the sessions TOOL (read session, export session, search sessions, read inbox). Snippet calls need nothing. DIRECT calls are NOT checked until the host gives the tool its check where it makes it (`makeSessionsTool`): `tool.checkingContentReads(with: RuleGateWork.innerCallCheck(gate:lookup:))`.

Ids: main b718f52c; app line `unknownfacts-app` 27dfb8e0 (reviewed once, follow-up fixes not re-reviewed). Needs that pin move on each line.

## Acceptance Criteria
- [ ] With a `read message` deny rule, a direct call of each of the four operations is refused with the rule id
- [ ] With no rule, the four operations answer as before
- [ ] Done on watcher/one and on the app line

## Tests
- [ ] A test for each of the four operations, direct call, red before the change
- [ ] Update tests that count inner checks of those operations