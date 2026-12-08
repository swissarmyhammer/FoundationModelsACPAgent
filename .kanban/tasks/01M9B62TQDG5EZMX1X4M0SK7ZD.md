---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b7qzgr5t9wqhyt6akt6kdm
  text: 'Skills facts (2026-12-08): worse than one lex per load: the check runs on EACH read of the findings; each rebuild (also the first build) reads a fingerprint before and after, each reading `skillContents()` and `catalogDiagnostics`, so each rebuild lexes every body ~4 times, and each `show skill`, endpoint list or change feed lexes every body again. Skills'' fix (no cache): the render findings become part of the catalog generation, made once at build; a rebuild keeps the findings of each skill whose SKILL.md text, frontmatter and layer did not change; plus a body with no `{{`, `{%` or `{#` returns at once with no lex. A second registry over the same files still lexes once: our shared registry removes that. Skills measures and sends its id. Coordinator: until both fixes land, a full run uses `--num-workers 10` (30 processors / 3 slots); report its wall time.'
  timestamp: 2026-12-08T16:28:16.280638+00:00
- actor: claude-code
  id: 01m9b8w8ama7n13gfc9kmggzg3
  text: 'BLOCKED on a Skills API (lane H, ec09ea88): `SkillsRegistry.with(templateContext:)` gives only a view of the SAME layers; there is no way to put per-session project/agent layers over a shared base. Asked Skills for `SkillsRegistry(base:layers:marketplaces:templateContext:)` (keeps the parsed builtin+user skills and findings of `base`, adds the project and agent layers, rebuilds when `base` reloads; no cache: reads the generation of `base`) and the ETA of its lex fix. A per-working-directory shared registry works today but does not help the tests (each uses its own folder). Proposal to the coordinator: take Skills'' lex fix in lane H, then the capped full run and the merge; the shared base after the Skills API.'
  timestamp: 2026-12-08T16:48:04.948191+00:00
- actor: claude-code
  id: 01m9b9wka8rse7g6cq45d0fmb4
  text: 'Skills lex fix on main 1a8c47b (no new Extras pin). Measured on the second Mac: 5 registries over 300 skills (30 with a tag), each build + reload + read of contents and diagnostics: 17.97 s before, 9.66 s after; Skills full suite 1147 passed. Left: ~1.9 s per registry of 300 skills (discovery, YAML parse, the rest of the build). Skills makes the `SkillsRegistry(base:layers:marketplaces:templateContext:)` card if our per-session cost still shows after our run: measure one session start with Skills 1a8c47b, then tell Skills.'
  timestamp: 2026-12-08T17:05:44.776393+00:00
- actor: claude-code
  id: 01m9bbw2p9amsdy0knpcg885zq
  text: 'Skills main 9078863 (aff7d4a on top of 1a8c47b; 1148 tests): the FULL fix of the rebuild fault: load and check OUTSIDE the lock; watch and marketplace rebuilds on a private serial queue, not the cooperative pool; requests during a rebuild coalesce into one more rebuild; a new registry checks no template at its build (the first fingerprint waits for its first rebuild). Lane H takes it. After lane H: measure one session start; tell Skills if the per-session cost (discovery + YAML, ~1.9 s per 300 skills) still shows, for the base-registry API.'
  timestamp: 2026-12-08T17:40:24.905326+00:00
position_column: todo
position_ordinal: dc80
title: One shared skills registry for the builtin and user layers (full run time; session start)
---
MEASURED (2026-12-08): the full run went from 988 s (full-m1) to 1776–1892 s after the step-3 pin move. `sample` of the test process (23 cores, 50 threads): most CPU in `SkillsRegistry` → `RenderPipeline.checkBodySyntax` → `StencilPass.checkSyntax` → Extras `TemplateEngine.checkSyntax` → Stencil `Template.init(templateString:)` → `Lexer.tokenize` → `Scanner.scanForTokenStart`, then the Swift runtime generic metadata cache lock (`StableAddressConcurrentReadableHashMap::getOrInsert`): all threads fight for one lock. Cause: Skills 3dd464c (2026-12-06) checks the syntax of each body at each load, and `ToolCatalog.makeSkillsSource` (ToolCatalog.swift ~1121/1127) makes a new `SkillsRegistry` for EACH session. It is a product fault too: each new session of a person pays that load.

DECISION (coordinator, 2026-12-08): ONE shared skills registry for the builtin and the user layers (they do not change for each session), held by the agent like the one rule registry; a per-session layer only for the project and the agent. Keep the watch: a change of a user skill file rebuilds the shared registry once.

DONE WHEN: a measured before and after (the time of the full run and of one session start, same machine load stated); a test that a second session does not lex a builtin skill again (a seam that counts the syntax checks, or the registry identity); the slash commands, the `skills` tool, the agent runs and `skills:` preload still see the right layers per session. Skills fixes its side too (no second lex of an unchanged body), at a later pin move. FIRST card after lane H merges. #performance #skills