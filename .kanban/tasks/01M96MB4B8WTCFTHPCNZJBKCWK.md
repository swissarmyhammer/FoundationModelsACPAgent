---
position_column: todo
position_ordinal: 8d80
title: Transcript search filters inside the registry search
---
## Context

Decision of the user (2026-12-06): the query syntax of a search and the fields `name`, `description` and `tags` are general concepts. They belong in FoundationModelsMetadataRegistry, not in the code of one noun. Today only the session search has a query syntax: Multitool parses it (`Capabilities/Sessions/SessionSearchQueryParser.swift`, `SessionSearchQuery.swift`), and ACPAgent filters the matches after the ranking (`Search/TranscriptSearchFilter.swift`). The registry has only `search(intent:limit:)` and reads each item as one opaque text (`SearchableMetadata.renderBlock()`). Skills, agents, rules and kanban tasks give the raw text to it.

The contract is the section "The search" of `TestudoApp/features/catalog-contract.md`. Read it before you start.

General rules: no caller breaks; `search(intent:limit:)` and an item with no declared field work as before. Make each test deterministic. Write file content in ASD-STE100 Simplified Technical English.

## What

- A chunk item declares `date` and the facets `session`, `kind` (`user`, `agent`, `message`, `tool`, `plan`, `thought`) and `author`. A session item declares `name` (the title), `description` (the recap), `tags` and the facets `agent` and `folder`. An external item declares `name` and the facets `folder`, `branch` and `source`.
- `Search/TranscriptSearchFilter.swift` no longer applies the dates, the kinds, the phrases and the exclusions after the ranking. The search gives them to `search(query:limit:filter:)`. What a viewer can see, and the archive state, stay a caller filter here.
- The over-read logic of `TranscriptSearchSessionCollector` goes away where the registry now fills the page.
- The answer of a search is the same as before for the cases of the tests.

## Tests

- The existing transcript search tests.
- A catalog where most matches do not pass a date filter still gives a full page.

Do this after FoundationModelsMetadataRegistry has pushed its tasks Search 1 to Search 3; the coordinator sends the commit id. #search-consistency