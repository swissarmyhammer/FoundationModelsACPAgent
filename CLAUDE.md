# Running the tests

Run every full `swift test` of this package, local or remote, with
`SWT_SWIFT_ERROR_BACKTRACING_ENABLED=0` in the environment of the command:

    SWT_SWIFT_ERROR_BACKTRACING_ENABLED=0 swift test

Swift Testing hooks `swift_willThrow` and captures a backtrace for every thrown
error under one process-wide lock. The decode paths of the package throw on
valid input (a YAML scalar probe throws per type it tries), and with many
harnesses at once the lock convoys: an exclusive run measured 1000 s and
timed-out tests with the hook, 121 s and green without it
(`acp-full19`/`acp-full21`, 2026-12-15). The variable must be set when the
process starts; test code cannot set it.

A remote run forwards `SWT_*` from the caller, so put it before
`/tmp/sah-build-remote` the same way.

`SWT_FD_PROBE=1` prints a `fdprobe` line every half second: descriptors by type
beside the live FolderWatch routes and the held harness slots.

# Running SWE-bench

The `swebench` skill (`.claude/skills/swebench/SKILL.md`) runs and watches a
bench, and `swebench-score` scores it. `bench/README.md` has the harness
basics. The notes below are the setup rules on top of those.

**A default run has no `--agent-config`.** The harness starts the agent in a
fresh temp dir, so with no `--agent-config` the only layers are the user
layer (`~/.config/acp-agent/`) and the code defaults. Each tool group is on,
the skills marketplace is `https://github.com/swissarmyhammer/skills.git`,
and `tools.codeContext.semanticSearch` is `true`. Many old
`bench/*.config.yaml` files set `semanticSearch: false` and pin a
`profile:`, so do not copy one of them for a default run. A config file is
only for a run that tests a change from the defaults: state each key that
differs and why in the file's top comment.

**The default model.** When no layer sets `profile:`, the agent takes the
first profile of `defaultProfiles: [large, medium, small]` (the skills repo,
`MARKETPLACE.md`) whose memory fit says it fits this Mac, else the last one
(`SettingsProfileMarketplaces.fallbackName`). The profiles are
`../skills/profiles/*.yaml`: all Qwen4-35B-A3B with built-in MTP and
`kvBits: 8` (large affine8, medium oQ4e, small oQ3e). On a 96 GB Mac this is
`large`. Before a launch, check that the user layer `config.yaml` has no
`profile:` and that `~/.config/acp-agent/profiles/` holds no profile with
the name of a default profile.

**Cluster is off by default** (`ClusterConfiguration.enabled = false`). It is
on only when the user layer has `cluster: enabled: true`. Check the user
layer before a launch: a section left from a cluster bench makes a
"default" run a cluster run.

**Before a launch:**
- `swift package update` after new commits of sibling packages, then
  `swift build -c release`. The harness takes `.build/release/acp-agent`
  first.
- No other `swebench_run.py` or `acp-agent acp` process may run; one agent
  uses the GPU.
- Take the shared GPU lock: wait until
  `/private/tmp/claude-501/-Users-wballard-github-swissarmyhammer-mlx-swift-lm/49a08566-0602-419c-8d53-fb325aafef7c/scratchpad/bench.lock`
  is gone, then `mkdir -p` it. `rmdir` it when the run ends, stops or
  crashes.
- Use `--timeout 9000` and a new NAME for each run (the harness appends to
  `bench/preds.NAME.jsonl`).
- Put `PIP_CONSTRAINT=$PWD/bench/pip-constraints.txt` in the environment of
  the harness (`PIP_CONSTRAINT=... uv run bench/swebench_run.py ...`). The
  path must be absolute: pip runs in the clone, and a relative path gives
  `Could not open requirements file`. Without it
  the django env install builds pylibmc 1.7 from source, fails on the missing
  `libmemcached/memcached.h`, and the instance ends `NO ENVIRONMENT`.
- Launch detached with `nohup` (the skill has the command), then watch the
  log with a Monitor and do the deep scan
  (`.claude/skills/swebench/scripts/scan.py --name NAME`).
