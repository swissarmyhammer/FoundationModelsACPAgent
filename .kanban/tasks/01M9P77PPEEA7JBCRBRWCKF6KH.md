---
comments:
- actor: claude-code
  id: 01m9qhgkkevs88h9bya4qn8qvm
  text: 'Landed on main 2c874eed. One helper TerminalOutputFiles.engine/factory (Extras ToolOutputFile, folder terminal-output in the ProcessThrowawayFolder of the process; the next process removes the folder of an ended process; the engine deletes a file when its last copy goes). All 14 engine sites use it. Tests (TerminalOutputFilesTests): 50 MiB output is in a file with all bytes and fileURL nil in memory mode; failing factory shows outputFailure; closed session leaves no file (after the search index applied the change, which holds a copy until then). Green with EntryUpdatesTests, SessionHistoryTests, SessionLifecycleTests, SessionForkHandlerTests, TerminalStreamTests.'
  timestamp: 2026-12-13T11:09:53.646685+00:00
position_column: done
position_ordinal: ffffffffffc580
title: 'Our SessionMergeEngine keeps terminal output in memory: pass terminalOutputFile'
---
ACP main has SessionMergeEngine init(terminalOutputFile:), nil keeps the output in memory. Every engine that the agent builds uses the default nil: SessionHistory, SessionRootLaunch, SessionBuild, SessionResumeReplay, RecordedHistoryMerge, SessionForkLaunch, PromptToolCalls, EntryUpdates. Pass a private output file (Extras ToolOutputFile) so the memory of the agent does not grow with the size of terminal output. The earlier note that this is an ACP change was wrong. Measure before and after with one large terminal output; no sleep in tests.