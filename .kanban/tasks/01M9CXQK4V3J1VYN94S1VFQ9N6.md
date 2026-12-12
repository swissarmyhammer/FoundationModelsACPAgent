---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9cxr185wbkf4xzdxtvpyden
  text: 'DECIDED (b): Skills showed the user''s ONE-MOUNT rule (TestudoApp features/catalog-contract.md, "How a tool is offered to a model": an operation with the tool exposure is a direct tool call, a runCode function and a searchTools entry; no package or host selects otherwise). So `use skill` stays a snippet verb, and OUR protection must also cover a skill loaded inside runCode: match the `use skill` operation of an inner call (`InnerCall.operation`) and protect the snippet''s result that holds the skill text, as a top-level `skills` call is. Done in lane z45pcx5. Test: a snippet that calls `tools.skills.use(...)` keeps the skill text through a compaction.'
  timestamp: 2026-12-09T08:12:01.157774+00:00
position_column: done
position_ordinal: ffffffffa780
title: A skill loaded inside runCode gets no compaction protection
---
Found in lane z45pcx5 (2026-12-09): with the `skills` operation tool mounted, every skills operation states no exposure, so `use skill` is also a runCode verb (`tools.skills.use(...)`). `SkillOutputProtection` matches only a top-level `skills` call, so a skill that a snippet loads is NOT protected from compaction.
Options: (a) Skills declares `use skill` as tool-only (a snippet has no use for skill instructions; they are for the model's context); (b) our protection also matches the `use skill` operation inside runCode (`InnerCall.operation`), and protects the snippet's result.
REC: (a), the exposure is the package's declaration, and a skill's text belongs in the model's context as its own tool result; asked of Skills. Then a test here: `tools.skills.use` is not a runCode verb, and a top-level `use skill` result stays protected. #tool-surface