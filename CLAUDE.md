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
