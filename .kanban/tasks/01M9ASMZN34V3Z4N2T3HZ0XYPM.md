---
assignees:
- claude-code
position_column: todo
position_ordinal: d080
title: 'TS7: remove the old direct tools of the host (models, settings, kanban) at step 5'
---
Part of ^xbwvetq. Needs the release of step 5 and Multitool's generated noun tools (step 2). Remove `ModelsTool` as a model tool (its endpoint stays as the delegate of the `profiles` group), `SettingsTool` (`query settings`), and `KanbanOperationTool` / `run kanban` with `KanbanOperationTool.sessionToolFactory` (the app's factory: tell testudoapp-a4). `ToolCatalog.makeStandaloneTools`, `endpointToolNames` as model tools and the late `rules` append go (card ^3q2q8t8). `alwaysOnToolNames` becomes the 3 doors. The tool-list goldens and the instruction texts that name these tools change. #tool-surface