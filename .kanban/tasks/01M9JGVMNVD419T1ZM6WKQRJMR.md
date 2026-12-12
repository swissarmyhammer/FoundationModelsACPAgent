---
comments:
- actor: wballard
  id: 01m9jmvc31mv07mwr5z3qvbsx3
  text: 'Rules ready: main 70c3757957a5af76e16328b799e5c2879f6ebe80. BREAKING: RuleJudge(model:budget:) -> init(decider: @escaping @Sendable (DecisionState) -> DecisionSession, maximumStateTokens: Int, budget: ModelTextBudget? = nil, instructions:). In AgentRules.makeRuleChecker: RuleJudge(decider: { profile.decision.makeSession(state: $0) }, maximumStateTokens: 32_000) — source of 32,000: h2o-lightning state limit, llama-cpp-swift LlamaCppDecision/engine/decision-text.cpp:9 (longer state is cut silently). Pass budget only with the decision model''s OWN tokenizer, else none. judgeModel parameter (LanguageModel) is unused then. Also: RuleChecker.embedder (was ranker); candidates(for:in:) sync; RULE_DENIED extensions.probabilities; text says ''the Decision model''. Measured by Rules: 0.219 s a check (flash 1.23 s), golden set 26/26. DO AFTER step 5 is on main.'
  timestamp: 2026-12-11T13:31:59.969195+00:00
- actor: wballard
  id: 01m9k2x00r2ys34nd02zm48x0b
  text: 'REVIEW of lane/pins2 3e85fc71 (judge on the decision slot): gate fails closed everywhere except ONE fail-open: the cap 32,000 is fixed; a decision model whose own DeciderPromptFormat.maximumStateTokens (decider_config.json) is LOWER cuts the state silently and the judge says no. Default (32,768) is safe; only a custom lower cap is. Cannot be read today: DecisionCapabilities has no state cap, RoutedDecider has none. Asked Router (public RoutedDecider.maximumStateTokens, card ^nt8mw8j: report a cut as an error) and Rules (check the cap itself; proposal: DecisionCapabilities.maximumStateTokens in the Decision package). The Rules pin forces the judge swap (new API). Interim: document the limit; add the check when the cap is readable.'
  timestamp: 2026-12-11T17:37:33.208760+00:00
- actor: wballard
  id: 01m9k4t24saaksjwk881cgbmp0
  text: 'Rules main with DecisionStateLimit: 2790a2880d9ce9bd6de7cf484dc19775b9d2319e (764 tests). Wait for Router''s RoutedDecider.maximumStateTokens id, then pin both and merge lane/pins2.'
  timestamp: 2026-12-11T18:10:54.233182+00:00
- actor: wballard
  id: 01m9k9dexmd489s2fq8pags8vv
  text: 'MERGED: main 4ed57c35 (full run 4238 tests, 13 known issues; review MERGE). Rule judge on the decision slot, limit from RoutedDecider.maximumStateTokens (Router 4011bc5e), Rules 2790a288. Pins: /tmp/sah-shared/acpagent-main-4ed57c35-Package.resolved.'
  timestamp: 2026-12-11T19:31:24.212799+00:00
- actor: wballard
  id: 01m9n276fmgq7k3v2vgsqnavr4
  text: The rule judge asks the Decision model slot, one question per rule; its state limit comes from the model (RoutedDecider.maximumStateTokens). Commits 92341ff9 and 4ed57c35; tests RuleJudgeStateLimitTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:07.796678+00:00
position_column: done
position_ordinal: fffffffff280
title: 'Rule judge: use the profile''s decision slot (probability per rule), not a generated answer on flash'
---
The user (via swissarmyhammer-4e, 2026-12-11): 'we should be using the decision model to see if each rule fails -- this should be much faster'. Rules writes the design (FoundationModelsDecision probability(of:) for each candidate rule on the profile's decision slot). Our part comes after: AgentRules.makeRuleChecker gives the judge the decision slot in place of RoutedSelectionModel(profile:) on flash. Wait for Rules' signature; then move the pin and fix. After the app GO: pin moves to the merged mains (Rules c35114e0, Agents 5d18bf5d, CodeContext 42e62730; breaks in /tmp/sah-shared/DECISIONS.md).