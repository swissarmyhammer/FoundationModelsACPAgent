---
assignees:
- claude-code
position_column: todo
position_ordinal: a180
title: The model transcript of an imported session leaves nothing out with no mark
---
## Why
`Import/ImportedTranscript.swift` keeps only text and image blocks. A diff, a terminal, an audio block, a resource link and an embedded resource are left out with no mark. The case is real for a diff: D209 (c) says that the reader gives a `diff` content for an edit tool of the source. Today the model reads "Tool Edit …: completed" with no word about what changed. The rule (coordinator, 2026-12-06): nothing is left out with no mark.

## When
After step 3 (^zjbkcwk). It does not stop the moves.

## Work
- [ ] First read the two readers of `ACPImport` in FoundationModelsACP, at the pin of that time. Write on this card which of these blocks they can give. Write code only for those.
- [ ] A `diff` of a tool call is in the text of that tool call: the path and a unified form. It is inside the same 4 KB cut of D209 (h), with the same mark.
- [ ] A terminal content gives its output text if the update has it, with the same cut.
- [ ] An audio block, a resource link and an embedded resource give one line, as the image does: `[audio: <type>]`, `[resource: <uri>]`. The text of an embedded text resource is a user or agent text, so it is not cut.
- [ ] Check if a reader gives tool output in `ToolCallUpdate.content`. `addToolCall` reads only the title and the status of an update.
- [ ] A test with a golden for each block that a reader can give.
- [ ] Thoughts stay out of the transcript (D209, Q83).
- [ ] The full `swift test` is green.