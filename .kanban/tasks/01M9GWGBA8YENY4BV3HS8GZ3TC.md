---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gy2wfew5ktz5yd2hkspgpb
  text: |-
    ### implement — changed
    - evidence: commit b5951625 on lane/secret-redact (pushed, head cf17d192). Agent/SecretArgumentRedaction.swift, RuleGateHook.swift, RuleGateWork.swift, GraphQLTunnel.swift, Tools/ToolCatalog.swift, ARCHITECTURE.md; tests RuleGateUnreadableCallTests.swift (new), RuleGateTests.swift, SecretArgumentRedactionTests.swift.
    - decision (from the coordinator): the rule gate fails closed. A call whose whole arguments became the redaction mark is refused with SECRET_FIELD_UNREADABLE and a correction, at all three ways in, when the session has a deny rule. No raw text goes to the judge, a hook, a log or a notice.
    - interpretation to confirm: "has a deny rule" = an active rule of the user, agent or project layer, OR a layer that cannot be read. The locked built-in rules do not count, because each session has them (with them, "no deny rule" could never be true). So with only built-in rules such a call still runs, and the judge sees only the mark.
    - a rule edit gets no exception: a rule mutation whose text names a secret field in an unreadable form is refused too.
    - red first: the 4 refusal tests failed (the push ran); the 3 control tests passed.
    - run: --filter 'SecretArgumentRedactionTests|RuleGate|ModelsGraphProfile|TunnelRuleJudge|aRollbackOfTheACPSession' : 122 tests in 10 suites passed.
    - next: /review
  timestamp: 2026-12-10T21:34:54.446886+00:00
- actor: wballard
  id: 01m9n25ncz1csqgnm3b9080wew
  text: A call whose text was replaced by the redaction mark is refused with SECRET_FIELD_UNREADABLE, always. Commits b5951625 and 44cfc312; tests RuleGateUnreadableCallTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:17.535357+00:00
position_column: done
position_ordinal: ffffffffe080
title: A call that only NAMES headerSecrets or envSecrets reaches the rule gate as a blank mark, so a deny rule cannot read it
---
Found in lane S of ^ydpf5mm by reading (no test yet). `SecretArgumentPaths.redact` fails closed: when a text names `headerSecrets`/`envSecrets` as a word and is neither JSON nor a GraphQL document (a runCode snippet, a shell command), the WHOLE arguments become `[secret value removed]` (Multitool 93c440b4, SecretArgumentPaths.swift `SecretValueRedaction.init`, ModelSecretValueCheck.swift:133).
The rule gate then reads the mark in place of the call. So a model can hide a call from a hint or a hard check with one word, for example a command `git push origin main # headerSecrets`.
- Inside a snippet this is Multitool's own redaction of `InnerCall.argumentsJSON` (it happens with no change of ours).
- For a model's top-level call, the same happens in `RuleGateHook` through `SecretArgumentRedaction` (D100 d).
DECISION NEEDED. Choices: (a) the gate denies a call whose redaction failed closed (a snippet that only mentions the word is then refused); (b) the gate treats such a call as unresolved, so no hint drops a rule and the judge sees each rule; (c) Multitool redacts only the values it can find and keeps the rest of the text. #security