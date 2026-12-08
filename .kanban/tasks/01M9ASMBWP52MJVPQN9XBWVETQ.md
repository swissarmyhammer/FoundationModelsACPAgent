---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9azaenan0va98y5jsaq61xp
  text: 'Extras main 5d50858 (design part 4, coordinator decision): `GraphQLCatalogGroup.form` is `.catalog` or `.graph`. `profiles` and `settings` are `.catalog`: they give the standard fields of their columns; a missing one is a stated exception with its reason. A `.graph` group (code, git, environment, filesView, spotlight) requires none. In each form a field with a standard name has the standard meaning. The code value comes with Extras card ^4n9qmey (default `.catalog`). Applies to TS2 ^6c6gtmb and TS3 ^n4dje4q.'
  timestamp: 2026-12-08T14:01:04.426964+00:00
position_column: todo
position_ordinal: c980
title: The tool surface of 2026-12-08 (ACPAgent part)
---
The user's decision (2026-12-08). Sources: TestudoApp `features/catalog-contract.md` main 1e06c3fd ("How a tool is offered to a model"); Extras `docs/SHARED-SURFACES.md` main 035050d ("The unified namespace"; part 9 = the order of the move: 1 Extras additive, 2 Multitool composer + `graphql` + generated noun tools, 3 each package gives its group (HELD), 4 Extras drops the old check (HELD), 5 the host and the app move to the one endpoint (HELD)).

Our operations and their mark by this decision (all GraphQL only; we have NO tool operation in the decided table):
- models: list profiles, show profile, list models, list diagnostics, add profile, edit profile, remove profile → GraphQL only (group `profiles`).
- settings: query settings → goes (the `settings` group; a model uses `graphql`).
- kanban (our `FoundationModelsACPAgentKanban` target): run kanban → goes (group `kanban`, owner Kanban).

The work is in the sub-tasks tagged #tool-surface. Each names the step or the id that it needs. Card 3q2q8t8 (one mount, three doors) is part of step 5.

#tool-surface