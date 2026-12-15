---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9ejj1wtcyyf5xcs05mk26xw
  text: 'Investigation: lost person notices = rules (78b50e1) and marketplaces (04b35ae); agents/skills/kanban/mcpServers/settings never had one. Our agent NEVER made a session notice from the old `notice` field (only raw tool-call output). Plan: direct `graphql`: a PostToolUse visitor beside RuleGateHook (RoutedACPAgent.swift:866) filtering ToolCatalog.graphQLToolName reads `extensions.notice`; runCode `tools.graphql`: Multitool `graphQLData(of:)` (MultiTool+GraphQLBinding.swift:53-61) drops extensions → needs a Multitool seam. Emit: post `SessionUpdate.notice` live (AgentSideConnection.post) and record it (generalize ModelChangeNoticeRecord, SessionHistory.swift:970-994; EntryUpdates drops notices). Test: composed session, model disables a rule → live notice + replayed notice.'
  timestamp: 2026-12-09T23:34:59.738328+00:00
- actor: claude-code
  id: 01m9ejkt0x32tc9jp8sgj8a23s
  text: 'Extras API proposal: /tmp/sah-shared/extras-person-notice-api.md (PersonNotice{text,noun,itemID,kind,groupPath}, ResolverNotices.noteModelChange(viewer:), extensions.notice, PersonNotice.notices(inResponse:)). Our reply: shape fits; asked for a host sink on ToolContext/MountSite (PersonNoticeSink, like ToolCallReportSink) so a notice of a `tools.graphql` call in a snippet reaches the host past the snippet''s own return value; then one session sink handles every door.'
  timestamp: 2026-12-09T23:35:57.213422+00:00
- actor: claude-code
  id: 01m9ek82g4z29c4sewt51ac9a1
  text: 'Extras main 9cbb447: `protocol PersonNoticeSink: Sendable { func post(_ notice: PersonNotice) }`, given per session at `MountSite(..., personNoticeSink:)` (a child site keeps it); `ResolverNotices.noteModelChange` posts each model change to `ToolContext.current?.personNoticeSink` once through every door (direct graphql, tools.graphql in a snippet, a child run): no hook needed. `extensions.notice` stays in the response. groupPath is nil at the sink. OUR WORK: a per-session sink that posts `SessionUpdate.notice` live and records it (generalized ModelChangeNoticeRecord); pass it where the session''s MountSite is made: Router makes the root MountSite (RoutedSessionActor / RoutedLLM) → Router needs a `personNoticeSink:` pass-through from the host (check; ask Router if missing). Waits also for Rules/Marketplaces resolvers to call noteModelChange.'
  timestamp: 2026-12-09T23:47:01.252494+00:00
- actor: claude-code
  id: 01m9ek8w246qxrc070cj8qk0x6
  text: 'Router card ^65zcdf3: `SessionConfiguration` gets a REQUIRED `personNoticeSink: (any PersonNoticeSink)?` (nil for a session with no person), to the root MountSite of every session (new, fork, restore); child sites keep it. Folded into Router''s host break ^ebteqkp (required inlineSettleGrace and correctiveRetryCap), so our `SessionConfiguration(` calls change ONE time at the Extras window. Router sends the head and our call sites.'
  timestamp: 2026-12-09T23:47:27.428674+00:00
- actor: claude-code
  id: 01m9ekj11ngecwh56vjwrz4q65
  text: 'Rules main ee09ef8 (on Extras 9cbb447) makes the notice: extensions.notice + post to ToolContext.current?.personNoticeSink; noun "rule", itemID the full rule id, kinds added, changed, turnedOff, turnedOn, movedToTrash, putBack, deletedForGood; none for a person''s own change. Rules main 6e6469b: a model reads `checks` again (36bead3 reverted). Pin Rules at the newest main (>= 6e6469b) at the move; our side waits for Router ^65zcdf3.'
  timestamp: 2026-12-09T23:52:27.445943+00:00
- actor: claude-code
  id: 01m9em2h5x315bjfakg31h2yqr
  text: 'Marketplaces main 0f04fc8: a model''s marketplace change gives extensions.notice (PersonNotice; kinds added, changed, turnedOn, turnedOff, movedToTrash, putBack, deletedForGood, synced; noun "marketplace", itemID the id). Asked whether it also posts to ToolContext.current?.personNoticeSink (needed for a snippet).'
  timestamp: 2026-12-10T00:01:28.253286+00:00
- actor: claude-code
  id: 01m9ema39hd2fg4adj75w37z6r
  text: 'Marketplaces confirmed: resolvers call ResolverNotices.noteModelChange → posts to the sink AND extensions.notice; tested on Marketplaces main 4c46f84 with Extras'' graphql tool on a MountSite(personNoticeSink:): a model''s trash reaches the sink once. Both producers (rules, marketplaces) done; our side waits only for Router ^65zcdf3.'
  timestamp: 2026-12-10T00:05:36.177395+00:00
- actor: claude-code
  id: 01m9enzkah57cd6reyfj51b7xm
  text: 'Multitool main 4b347ac6: a model''s MCP server or session change through GraphQL posts a PersonNotice to the sink (added, turnedOn/Off, changed, movedToTrash, putBack, deletedForGood per emptyTrash item), once, also from a snippet; composed response carries extensions.notice with inGroup(path). Not yet: the sessions and mcpServers TOOL ops (non-graphql) make no notice (Multitool''s next card). Our test should cover a rule, a marketplace and an MCP server change.'
  timestamp: 2026-12-10T00:34:49.297491+00:00
- actor: claude-code
  id: 01m9fv8gpb63rwnc532n4270b0
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — e6d43920 "a person notice shows in the session" and 57d4ae99 "a full session proves ... the person notices of a model" (^59ggexs) are on origin/watcher/one only. The notices of Multitool''s non-graphql sessions/mcpServers tool ops are Multitool''s own card.'
  timestamp: 2026-12-10T11:26:18.827865+00:00
- actor: claude-code
  id: 01m9g1s1e4htnrrh0jh2vva61p
  text: 'Extras main 9b6f914 adds `PersonNotice.Kind.notSaved` ("notSaved"): Agents posts it when the record of an ended call couldn''t be saved (e.g. full disk) — a FAULT for the person, not a model''s change. Our SessionPersonNoticeSink (watcher/one e6d43920) must show it as a fault notice (severity warning/error, not "the agent changed …") and must NOT record it as a model change in any D78 change audit. Test: a notSaved notice is shown as a fault and is not counted as a model change.'
  timestamp: 2026-12-10T13:20:11.716746+00:00
- actor: wballard
  id: 01m9n3thx8a6e1j635hc6pscb2
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:10.664760+00:00
- actor: wballard
  id: 01m9n5q1xgz2hv67emsgncs1ke
  text: 'LANDED on main: 102929f1 (the rest was on main before: e6d43920, 57d4ae99). A PersonNotice of Kind.notSaved is shown as severity warning with _meta kind personFault, and is not kept in the history as a model change. Tests in SessionPersonNoticeSinkTests (severity, _meta, history).'
  timestamp: 2026-12-12T13:05:13.136208+00:00
depends_on:
- 01M9EF2J449RKVJ24SS42V3RRV
position_column: done
position_ordinal: ffffffffff9b80
title: 'D78 regression: a model''s rule change through graphql shows no notice to the person'
---
PRIORITY right after hotfix 2 (^42v3rrv). User decision D78 (TestudoApp/features/decisions.md:84): a model may add, edit and disable a rule with no gate; the control is visibility: each edit and disable shows to the user as a notice in the session, and goes into the audit. Since the rules tool became GraphQL only (Rules 78b50e1, 2026-12-08), a model's rule change goes through `graphql` and no notice is made: a model can turn a deny rule off and the person sees nothing. Rules puts the notice text in `extensions.notice` of the mutation response for a call with no viewer (shape from Rules). OURS: the host shows `extensions.notice` of a model's `graphql` call (direct, and `tools.graphql` inside runCode) to the person in the session, the way the old tool notice was shown, and records it in the history. Test in a composed session: a model disables a rule → the session shows the notice. Also: the other nouns that lost a person notice the same way (investigation running).