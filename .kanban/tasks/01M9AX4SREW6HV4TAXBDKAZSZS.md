---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffff8780
title: 'Status bar: drop the `minimal` bar preset; an unknown bar preset name falls back to the default'
---
User decision (2026-12-08, D228 c, via agentviewkit-0b): the STATUS BAR preset `minimal` goes (the gauge always shows its center percent). AgentViewKit: `StatusBars.builtin` = only `default`; a `statusbar` setting that names `minimal` or any unknown preset NAME gets the default bar, with no error.

Our part:
- `Configuration/StatusLineConfiguration.swift:61` `barPresets = ["default", "minimal"]` → only `default`.
- Do NOT refuse an unknown bar preset name: accept it (the kit falls back to the default). Check the settings schema text and the validation of `statusbar`.
- `StatusBarSettingTests.swift:20,54,62` write "minimal": change them (a test that an unknown/`minimal` name is accepted and gives the default).
- The HEADER (`statusline`) presets default/minimal/full do NOT change, and an unknown header name is still an error.
Needs the AgentViewKit commit (agentviewkit-0b sends it) only if our code reads `StatusBars.builtin`; else it can go now. #settings