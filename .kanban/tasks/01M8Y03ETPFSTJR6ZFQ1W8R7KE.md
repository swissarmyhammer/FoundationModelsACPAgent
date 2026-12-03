---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8y2j6v6hw8vsrraqpsrv7f0
  text: |-
    ### implement — changed (part 1)
    - Root cause (Router): the run journal records each run event as a `.toolOutput` event when the run posts it. The first submission records its `.instructions` entry only at its end. `ContextRenderer.context` rendered in seq order, so a restore or a fork started with tool outputs. `replacingLeadingInstructions` then inserted a second instructions entry at index 0, and Qwen refused it.
    - Router fix: `ContextRenderer.context` puts each `.instructions` entry first. It is on Router main f073e992, with 4 render tests that fail before the fix.
    - ACPAgent: `RestoreChatTemplateTests` (live control, restore, fork, Fork from Here). The first prompt runs a background shell run through `runCode`. Each case renders with the real Qwen 3.8, 3.6 and 3.5 templates through Jinja (`ChatTemplateRenderer`, public in the test support product).
    - Evidence: on Router 3d4d6b04 the restore, the fork and the Fork from Here fail with `TemplateException("System message must be at the beginning.")`, roles `tool, tool, tool, system, user, …`. On Router main f073e992 the full `swift test` passed: 3089 tests in 330 suites (1 expected known issue). No source change was necessary for cd165b60.
    - Still to do: restore after a compaction, restore of a sub-agent session, llama.cpp templates, and a template-checking model for the Testudo IntegrationTests.
  timestamp: 2026-12-03T13:47:36.678298+00:00
- actor: claude-code
  id: 01m8yhp3cgh4181qh9cf6qs6m8
  text: |-
    ### implement — changed (part 2, done)
    - e04f5cf: a restore after a real /compact, the restore of a sub-agent chain (root, child, leaf) by a second agent, the llama.cpp renderer (vocab-only Qwen 3.5 GGUF and the Qwen3.5-4B template of llama.cpp), and a control test that each renderer refuses instructions after a tool output.
    - d4ab1c1: `ChatTemplateCheck` and `makeScriptedModelLoader(script:templateCheck:)`. The scripted model renders each pass with the real templates and fails as a real model fails.
    - On Router 3d4d6b04 the restore, the fork, the Fork from Here and the sub-agent cases fail. On e233cb20 all pass. The full `swift test` passed: 3097 tests, 1 expected known issue.
    - Follow-up: Router will remove the duplicated run events of a restore. A separate card adds the check that the live roles are a prefix of the restored roles.
  timestamp: 2026-12-03T18:11:52.848336+00:00
position_column: done
position_ordinal: ffffffd680
title: 'Restore and fork: the model transcript has a system message that is not first (Qwen TemplateException)'
---
## Problem
Testudo (ACPAgent 48604d6, mlx-community/Qwen3.8-27B-8bit). The first prompt fails with `Jinja.TemplateException("System message must be at the beginning.")`:
- in a fork of "Monday Stocks";
- in the original "Monday Stocks" (01M8P5NFGMSC40ZVXSDP5NY2SJ) after an app launch.
The Qwen chat templates raise this error when a system message (an `.instructions` entry) is not the first message.

## Found so far
- With the scripted backend, a fork, a Fork from Here and a close-and-resume each keep one instructions entry, at index 0. The shape of the real recording is thus the trigger.
- Why the tests missed it: no test reads the model transcript of a restored or forked session. The stub backends of the resume tests make no instructions entry. No test renders with a real chat template.

## Plan
1. Find the event shape that gives a second or a late instructions entry (the real recording, from the coordinator).
2. Fix the root cause. Then the model transcript of a restore and of a fork has one instructions entry, at index 0.
3. Integration tests with a template-only model: the real chat templates (Qwen 3.8, Qwen 3.5/3.6, llama.cpp) and the real Jinja renderer, with scripted output and no weights. Cases:
   - restore after a new process;
   - fork;
   - Fork from Here from the middle;
   - restore after a compaction;
   - restore of a sub-agent session.
   Each case has one system message at index 0. Cases 1 and 2 fail before the fix.
4. Give the template-only model as a test-support product for the Testudo IntegrationTests.

#bug #restore #fork