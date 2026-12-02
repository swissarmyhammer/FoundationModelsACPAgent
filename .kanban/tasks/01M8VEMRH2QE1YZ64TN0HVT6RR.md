---
assignees:
- claude-code
depends_on:
- 01M8VDKGZ3BQRYFS8NA0DRQPGB
position_column: todo
position_ordinal: '80'
title: The scripted backend sends a usage_update (stub context use for Testudo D228)
---
Request from the Testudo coordinator. It blocks a Testudo UI test of the context use (D228).

## Problem
The stub model sends no `usage_update`. `PromptTally.usageUpdate` needs `PromptContextUsage.windowTokens`. Only the `.generationCall` event of `RoutedSessionActor` (FoundationModelsRouter) sets it. `ScriptedSessionBackend` (Sources/FoundationModelsACPAgent/Configuration/ScriptedSessionBackend.swift) never sends that event.

## Do
- Make the scripted backend send a `.generationCall` with a context fill for each turn: a fixed, plausible window and fill.
- When the breakdown card (01M8VDKGZ3BQRYFS8NA0DRQPGB) is done, make sure the stub turn also sends the breakdown.

## Tests
- A scripted turn sends a `usage_update` with `size` and `used`.
- A scripted turn sends the breakdown, and its parts add up to `used`.

## Done
Push when `swift test` is green. Send the sha to the Testudo coordinator.
#d228 #scripted #feature