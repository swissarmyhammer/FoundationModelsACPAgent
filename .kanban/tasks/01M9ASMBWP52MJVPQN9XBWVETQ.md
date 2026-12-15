---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9azaenan0va98y5jsaq61xp
  text: 'Extras main 5d50858 (design part 4, coordinator decision): `GraphQLCatalogGroup.form` is `.catalog` or `.graph`. `profiles` and `settings` are `.catalog`: they give the standard fields of their columns; a missing one is a stated exception with its reason. A `.graph` group (code, git, environment, filesView, spotlight) requires none. In each form a field with a standard name has the standard meaning. The code value comes with Extras card ^4n9qmey (default `.catalog`). Applies to TS2 ^6c6gtmb and TS3 ^n4dje4q.'
  timestamp: 2026-12-08T14:01:04.426964+00:00
- actor: claude-code
  id: 01m9b2qcy6djwyvgs1heyybq3t
  text: 'Extras main cd1567f: a3b8168 `GraphQLCatalogGroup.form`/`hasChanges`, rule 7 accepts a mutation with no argument, `GraphQLEndpointConformance.problems(…, hasChanges:)`; 3161337 `OperationTool.hasModelOperations` (a host does not list a tool where it is false — relevant to TS7: our models/settings tools have no model operations after step 3); the group check, toolGuidance/mapLine and generated descriptions (18f6320, 9ae2f52). Inputs for TS2/TS3 (released after lane H merges, additive part).'
  timestamp: 2026-12-08T15:00:34.374993+00:00
- actor: claude-code
  id: 01m9ba3ka63y4c6gyytm5e82zk
  text: 'Unified search of the app (Spotlight sections), ACCEPTED by the coordinator (registry, 2026-12-08). Our PART 2: each standard `search` field that we give (searchProfiles, the settings `search`, and the transcripts if we give one) returns a page with `rows: [SearchRow!]!` (one per item, same order) and `total: Int!`, from the registry helper `SearchHit.row(noun:)` and the page total. `SearchRow { id, noun, title, snippet, matchedKeys }` is ONE shared type of Extras (part 1). Multitool serves the one root field `search(query!, first, nouns, after): SearchResult { sections, unknownKeys }` (one section per noun, fixed order, no score, "more" with that noun''s `after`). Waits for the registry and Extras ids. Applies to TS2 ^6c6gtmb and TS3 ^n4dje4q.'
  timestamp: 2026-12-08T17:09:34.150700+00:00
- actor: claude-code
  id: 01m9fvax9s9k2zs9yqb25myk25
  text: 'TRIAGE 2026-12-10: BLOCKED ON its sub-cards — this is the umbrella of the #tool-surface work. Step 4 (each operation states its exposure) is on main (01881b34, 74f4ccee ^5ja8jya); still open: TS2 ^6c6gtmb, TS3 ^n4dje4q, TS4-TS10 and ^3q2q8t8 (step 5, which waits for the coordinator''s go). Close it when they are done.'
  timestamp: 2026-12-10T11:27:37.273577+00:00
- actor: wballard
  id: 01m9p624c5kzv2xmnepg5wzv1f
  text: 'toolmount lane: started on worktree lane/toolmount from main 0d0b2a5d'
  timestamp: 2026-12-12T22:30:30.533128+00:00
- actor: wballard
  id: 01m9p79bgd7qc5vjhtbpb5886q
  text: 'toolmount lane: parent of hz0xypm, 3q2q8t8, zrqfmah; see their comments. Landed ecb81d66: models tool removed, settings verb removed (group only). Open: the 3 doors (waits on Multitool generated noun tools), host tools (decision), SettingsTool type (help texts + session semantics).'
  timestamp: 2026-12-12T22:51:55.789616+00:00
- actor: wballard
  id: 01m9qjwx8gxqtwabqj13ssh14b
  text: 'Landed 4c9aeb30 (one mount, see ^3q2q8t8) and 67967a10 earlier. The parent stays open for the other #tool-surface sub-cards (hz0xypm in progress in lane mount2).'
  timestamp: 2026-12-13T11:34:05.328454+00:00
- actor: wballard
  id: 01m9qprdx3b6qgd63s0e3hzde3
  text: 'pins12: agents part of 3q2q8t8 landed (37091bb5). Umbrella stays open: TS2..TS10, zrqfmah, hz0xypm and the rest of 3q2q8t8 are not done.'
  timestamp: 2026-12-13T12:41:32.835920+00:00
- actor: wballard
  id: 01m9qpsma9815029ag5m817hp1
  text: 'Closed by the lead 2026-12-13: all parts hold on main (37091bb5): the session takes its tools whole from Multitool''s one mount (the 3 doors, then the direct tools: ask, skills, code, sessions, mcpServers; agents as a direct-only tool through withDirectOnlyTool); the hand list and standalone tools are gone; registerHostTools is the documented test-only seam (zrqfmah, decided: only tests call it); code stays a direct tool by the coordinator''s decision (CodeContext declares 3 of its 25 operations .both, the recorded design). Known limit: after a grant the model still reads the unrestricted agents description, because Multitool keeps the first registration''s description; the replacement tool refuses agents outside the grant at call time.'
  timestamp: 2026-12-13T12:42:12.169416+00:00
position_column: done
position_ordinal: ffffffffffcc80
title: The tool surface of 2026-12-08 (ACPAgent part)
---
The user's decision (2026-12-08). Sources: TestudoApp `features/catalog-contract.md` main 1e06c3fd ("How a tool is offered to a model"); Extras `docs/SHARED-SURFACES.md` main 035050d ("The unified namespace"; part 9 = the order of the move: 1 Extras additive, 2 Multitool composer + `graphql` + generated noun tools, 3 each package gives its group (HELD), 4 Extras drops the old check (HELD), 5 the host and the app move to the one endpoint (HELD)).

Our operations and their mark by this decision (all GraphQL only; we have NO tool operation in the decided table):
- models: list profiles, show profile, list models, list diagnostics, add profile, edit profile, remove profile → GraphQL only (group `profiles`).
- settings: query settings → goes (the `settings` group; a model uses `graphql`).
- kanban (our `FoundationModelsACPAgentKanban` target): run kanban → goes (group `kanban`, owner Kanban).

The work is in the sub-tasks tagged #tool-surface. Each names the step or the id that it needs. Card 3q2q8t8 (one mount, three doors) is part of step 5.

#tool-surface