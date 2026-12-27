# The expected outputs

What the tests in QEMU must give, gzipped, a file for each. **Nobody writes these by hand:** they are frozen from a run that was right.

| Files | From | What is in them |
|---|---|---|
| `test-NAME.gz` | the in-kernel test NAME ([`tests/lua/`](../lua/README.md)) | one line, a hash of the data that it freezes; or, as `config`'s, the data as text. A test that only checks has no file |
| `NAME-CATEGORY.gz` (`midi-1-menu`, `boot-default` ...) | the suites `tests/run-*.sh` | the trace lines of a run: what the synth was told, what the display showed |
| `ini2lua-*.gz` | the host test `ini2lua` | the old ini files converted |

- **A difference is evidence.** Explain every line of it before accepting it with `FREEZE=1`: how, and what goes wrong, is in
  [`tests/README.md`](../README.md#results) and [`notes/agents.md`](../../notes/agents.md#tests-that-mislead) (Tests that mislead). A hash says only that something changed; `HASH_TRACE=1` logs each value.
- The first ones were the C++ code's own output, before Lua took its place. So they also say what may not change.
- They are binary: line ends must not be converted (`gzip -t` tells).
- Freezing a suite writes its other files again too: look at `git status` after.
