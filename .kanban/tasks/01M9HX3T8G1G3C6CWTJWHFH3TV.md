---
comments:
- actor: wballard
  id: 01m9n2j5gs80qp0kcxg3z2ffqt
  text: main pins Extras c2d9f075, which contains the gate security fix c4841c74. Our groups give executableSchema, the field checks read fieldArgumentsJSON and rootArgumentsJSON, and the host pre-checks stay as defence in depth. Commits 7fc77ca7 and earlier; tests GateExecutableSchemaTests. Closed by the board sweep of 2026-12-12.
  timestamp: 2026-12-12T12:10:07.257628+00:00
position_column: done
position_ordinal: ffffffffff80
title: 'main: take the Extras gate security fix c4841c74 (breaking: executableSchema)'
---
Extras main c4841c74f6c8e00ff0702f2f72e2e51da632e935 has the gate security fix. BREAKING: a gate built from SDL alone refuses addProfile/updateProfile and updateSetting without value: give executableSchema. Details: /tmp/sah-shared/extras-gate-fix-c4841c7.md. After the step 5 window (it needs Rules and Multitool adapted to the combined head: fieldArgumentsJSON/rootArgumentsJSON). Then reconsider which of our host-side pre-checks stay.