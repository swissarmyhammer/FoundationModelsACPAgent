---
assignees:
- claude-code
position_column: todo
position_ordinal: c680
title: Remove TranscriptStore.maximumPageSize; every list takes the standard page parameters
---
The user's page rule (2026-12-08): "pagination is a parameter and should be standardized. ten was suggested as a default, not a fixed number so agents can ask for more."

- `TranscriptStore.maximumPageSize = 100` (`Sources/FoundationModelsACPAgent/Transcripts/TranscriptStore.swift:60`) has no named source, and the shared `PageRequest` has no maximum. Remove it. (If a real constraint exists, tell the coordinator its source first.)
- Check each list of the agent: a tool takes `limit`/`cursor`, GraphQL takes `first`/`after`, the default is `ListPaging.defaultSize`.

Goes with step 3 or right after.

#step-3-followup #no-made-up-limits