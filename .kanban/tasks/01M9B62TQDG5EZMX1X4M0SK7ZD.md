---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b7qzgr5t9wqhyt6akt6kdm
  text: 'Skills facts (2026-12-08): worse than one lex per load: the check runs on EACH read of the findings; each rebuild (also the first build) reads a fingerprint before and after, each reading `skillContents()` and `catalogDiagnostics`, so each rebuild lexes every body ~4 times, and each `show skill`, endpoint list or change feed lexes every body again. Skills'' fix (no cache): the render findings become part of the catalog generation, made once at build; a rebuild keeps the findings of each skill whose SKILL.md text, frontmatter and layer did not change; plus a body with no `{{`, `{%` or `{#` returns at once with no lex. A second registry over the same files still lexes once: our shared registry removes that. Skills measures and sends its id. Coordinator: until both fixes land, a full run uses `--num-workers 10` (30 processors / 3 slots); report its wall time.'
  timestamp: 2026-12-08T16:28:16.280638+00:00
position_column: todo
position_ordinal: dc80
title: One shared skills registry for the builtin and user layers (full run time; session start)
---
MEASURED (2026-12-08): the full run went from 988 s (full-m1) to 1776–1892 s after the step-3 pin move. `sample` of the test process (23 cores, 50 threads): most CPU in `SkillsRegistry` → `RenderPipeline.checkBodySyntax` → `StencilPass.checkSyntax` → Extras `TemplateEngine.checkSyntax` → Stencil `Template.init(templateString:)` → `Lexer.tokenize` → `Scanner.scanForTokenStart`, then the Swift runtime generic metadata cache lock (`StableAddressConcurrentReadableHashMap::getOrInsert`): all threads fight for one lock. Cause: Skills 3dd464c (2026-12-06) checks the syntax of each body at each load, and `ToolCatalog.makeSkillsSource` (ToolCatalog.swift ~1121/1127) makes a new `SkillsRegistry` for EACH session. It is a product fault too: each new session of a person pays that load.

DECISION (coordinator, 2026-12-08): ONE shared skills registry for the builtin and the user layers (they do not change for each session), held by the agent like the one rule registry; a per-session layer only for the project and the agent. Keep the watch: a change of a user skill file rebuilds the shared registry once.

DONE WHEN: a measured before and after (the time of the full run and of one session start, same machine load stated); a test that a second session does not lex a builtin skill again (a seam that counts the syntax checks, or the registry identity); the slash commands, the `skills` tool, the agent runs and `skills:` preload still see the right layers per session. Skills fixes its side too (no second lex of an unchanged body), at a later pin move. FIRST card after lane H merges. #performance #skills