---
assignees:
- claude-code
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