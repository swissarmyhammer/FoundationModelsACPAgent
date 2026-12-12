---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9c6k4anyvw206kxrr19kvdc
  text: 'Rules card ^27sbd0r (estimate ~1 h to main): when a GraphQL field has a viewer (a person or a client) and the basis is checkFailed, the denial is the PERSON text: "Your change (updateRule, item user:no-push) did not save. The safety check of the rules needs the judge model, and the judge model is not loaded. Load the judge model in Settings, then try again." Judge failed: "... and the judge model failed. Try again. If it fails again, check the judge model in Settings." A model call (no viewer) keeps today''s text. New `extensions.basis` (e.g. "checkFailed") so the app can show a Settings button. At its pin: a test through our tunnel that a person''s edit with no judge model gets the person text and `extensions.basis = checkFailed`; a model''s call keeps the model text.'
  timestamp: 2026-12-09T01:27:23.221772+00:00
- actor: claude-code
  id: 01m9fvafpv1q2q3x3bf1q9trpt
  text: 'TRIAGE 2026-12-10: DONE — on origin/main c57700ff (^hc9q8th, ^rb9pb1x) with Rules 0565d0f/7eda8b9 (^27sbd0r): TunnelRuleJudgeTests `aPersonsEditWithAFailedCheckGetsThePersonText` and `aPersonsEditWithAFailedCheckHasTheBasisCheckFailed`; CatalogGroupCompositionTests `aModelsChangeWithAFailedCheckKeepsTheModelText`.'
  timestamp: 2026-12-10T11:27:23.355539+00:00
position_column: done
position_ordinal: ffffffffbf80
title: 'A failed rule check that a PERSON meets: the text says in plain words that the check could not run, and what to do'
---
Coordinator (2026-12-08): when a rule check FAILS for a person's mutation (no judge, a judge error), the text that the person reads must say in plain words that the check could not run and what to do, not "Try again" alone. TODAY (Rules `Check/DenialMessage.swift:17–23`, `checkFailed(errorType:candidates:)`): no judge → "No judge model is available to check the rules." + "Rule <id> may apply: <sentence>" lines + "The action did not run."; a judge error → "The rule check failed." + the same lines + "The action did not run. Try again." The text is written for a MODEL (an agent). For a PERSON it should say, for example: the rules could not be checked because the judge model (the flash slot of the profile) is not loaded or failed; the edit did not save; what to do: load or fix the profile's flash model in Settings → Models, or turn off the rule that may apply. The text is Rules' (DenialMessage); our part: pass whether the caller is a person (the tunnel path) so Rules can choose the person form, or show our own text in the tunnel's error. Ask Rules (foundationmodelsrules-d0) which side owns it; a test for each form. #security #ux