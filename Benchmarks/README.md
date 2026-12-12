# Benchmarks

This package holds the measurements of FoundationModelsACPAgent. A measurement
is slow, so it is not a unit test.

## What it measures

`TranscriptSearchBenchmarks` measures the transcript search index (D207) with a
realistic history: 1,000 sessions of 10 turns each. It gives these numbers:

- The time of the first build of the catalog, and of the save.
- The time of a search, for four queries. Each query runs 10 times. The report
  gives the median and the maximum.
- The time of a turn update (4 new chunks, with the embed).
- The time of the load of the stored catalog, the time of the first search
  after it, and the number of texts that the load embedded.

The measurement loads no model. Its embedder is a fake that takes a fixed time
for each text (200 microseconds), as a small real model does.

`DescriptorCountBenchmarks` counts the open file descriptors of each part of
the agent: the base of the agent, one session, one stdio MCP server, one
running shell command, one code index, and one folder watch. Each step reads
the descriptor table of the test process with `proc_pidinfo` and
`PROC_PIDLISTFDS` (the table that `lsof -p` reads) before and after the part
starts, and logs the change by kind (vnode, pipe, socket, kqueue).

Each step first waits for the completion signal of its part, for example the
return of `session/new` or the await of `shutdown()`. Then a poll waits for the
work that goes on after that signal. The poll reads the table every 100 ms. It
stops when the count stays the same for 10 reads (one second). It also stops
after 600 reads (60 seconds). A count that did not stay the same gets the mark
`NOT SETTLED` in the report. Do not use a count with that mark. `SettlePolicy`
in `DescriptorCensus.swift` gives the reason for each value.

Run it alone, because a census counts each descriptor of the process:

```sh
swift test --package-path Benchmarks --filter DescriptorCountMeasurementTests
```

Each line of its report starts with `DescriptorCountMeasurement`.

## How to run it

Run the command from the root of the repository:

```sh
swift test --package-path Benchmarks
```

Before the first run, and after each resolve, run `Scripts/check-pin-drift.sh`
from the root. It fails when this package pins a package of the root at a
revision that is not the root revision. `Scripts/check-pin-drift.sh --align`
corrects those pins; then resolve this package and run the check again. Run
these commands in a checkout whose folder has the name
`FoundationModelsACPAgent`: this package cannot resolve in a folder with a
different name (see the Documentation section of the root README).

To keep the build of this package apart from the build of the root package,
give it its own scratch path:

```sh
swift test --package-path Benchmarks --scratch-path Benchmarks/.build
```

The measurement writes its report with a `Logger` (swift-log) to the standard
error of the test run. Each line of the transcript search report starts with
`TranscriptSearchMeasurement`.

## How it stays out of the unit tests and the CI

- The root `Package.swift` does not name this package. Thus `swift test` at
  the root does not build or run it.
- The CI workflow (`.github/workflows/ci.yml`) does not name this package.
  Thus the CI does not build or run it. A measurement runs only on demand.
- No environment variable selects the measurement. The package path selects
  it.
- This package reaches the root package with `.package(path: "..")`. The
  family rule "no path dependency" is for the root manifest only.
