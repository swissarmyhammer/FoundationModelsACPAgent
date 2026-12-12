---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv7s03fqxswzzq75nmbpj9
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 8d9dc4be "the git and kanban groups are always on (^zrrkt8x)" is on origin/watcher/one only. The main merge 01881b34 names ^zrrkt8x in its message but does not contain the commit: origin/main still has GitToolOptions/KanbanToolOptions at ToolSectionCodec.swift:524/553. TestudoApp has not yet been told a main commit.'
  timestamp: 2026-12-10T11:25:54.563761+00:00
- actor: wballard
  id: 01m9n23sqpzh7zp5v3x7rxj6bn
  text: The git and kanban groups are always on; tools.git.enabled and tools.kanban.enabled are removed and old keys load with a warning (8d9dc4be). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:02:16.438774+00:00
position_column: done
position_ordinal: ffffffffd180
title: 'The git and kanban groups are always on: remove tools.git.enabled and tools.kanban.enabled'
---
The user's decision (2026-12-09, "As proposed", through TestudoApp): `tools.git.enabled` and `tools.kanban.enabled` GO: the `git` and `kanban` groups are always available to the model (changes are gated by the rules).
WORK: mount the git group always (ToolCatalog.swift ~:850, and the group map ~:1248) and the kanban operation tool always (Sources/FoundationModelsACPAgentKanban/KanbanOperationTool.swift ~:124, ToolCatalog ~:1249); no reader of `tools.git.enabled` / `tools.kanban.enabled` stays (settings schema, defaults, docs, README). A config.yaml that still has the two keys must NOT fail: state what our contract does for an unknown key (ignore it with a doctor note, or accept and ignore) and test it. STAY: `tools.web` (enabled + apiKeys), `tools.environment.enabled`, `tools.codeContext.autoInstall` and `semanticSearch`. Tests: a session with the old keys set to false still has git and kanban; the settings list no longer offers the two keys. Tell TestudoApp the commit. NOTE: this is not a migration of stored data (old keys are only ignored); if removing them from a person's file is wanted, ask first. #settings #tool-surface