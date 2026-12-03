# obj — portable native batch accelerator for BS objects

Date: 2026-11-27  
Status: proposed  
Tier: `core/object.sh` remains `@shell posix`; `libexec/obj.c` is optional C99.

## 1. Situation

BS objects are process-local shell records built on `core/data.sh` maps. A
microbenchmark that creates 100 objects and performs one increment per object
takes about 7.6 seconds inside the BS object API, versus about 0.134 ms for a
Python class. The gap comes from shell map access, validation, dispatch and
command substitution; it cannot be closed by shell micro-optimisation alone.

The user approved a portable first version named `obj`. The public API remains
`object::*`; `obj` is only an optional accelerator.

## 2. Goal and success criteria

Add an optional, stateless C helper that performs naturally batched work while
the shell object model remains authoritative.

Version 1 is successful when:

1. `object::batch_add` produces exactly the same field values, statuses and
   watcher side effects as a shell loop.
2. The helper is optional: no compiler, missing binary or helper failure falls
   back to the shell implementation.
3. Objects, callbacks, contracts, private/readonly rules, inheritance,
   delegation and process/subshell lifetime remain unchanged.
4. Integer records round-trip exactly at signed 64-bit boundaries; arbitrary
   field values are not transferred by the version 1 protocol.
5. A differential benchmark compares shell and native paths for 100 and 10 000
   objects and reports the crossover honestly. Version 1 does **not** claim
   Python parity for scalar `object::get/set/call`.
6. The full validation cycle and compiler-less tests pass.

## 3. Architecture decision

### Chosen: stateless executable with a batch protocol

```text
core/object.sh ── validates and owns objects ──► shell maps / callbacks
      │
      └── optional one-shot batch ──► libexec/obj.c ──► result batch
```

Properties:

- no persistent daemon;
- no FIFO, socket, `coproc` or dynamic file descriptors;
- no native copy of `objLive`, `objI*` or `objC*`;
- no helper process per scalar `get/set/call`;
- one helper process per explicit batch;
- shell retries the whole pure batch after helper failure.

This preserves the documented rule that objects belong to one shell process and
that mutations inside `$(...)` stay in the subshell.

### Rejected for version 1

- **Persistent FIFO/socket helper:** lifecycle, reentrancy and subshell isolation
  are not safely solvable in portable POSIX shell.
- **Transparent scalar executable backend:** it adds `fork/exec` to operations
  that are currently in-process and is expected to regress performance.
- **Bash loadable builtin:** fastest scalar route, but Bash-only, depends on
  Bash internals and requires separate infrastructure. It is a future stage,
  not part of this portable version.
- **Native callbacks:** `init`, methods, properties, watchers and `destroy` stay
  shell functions in version 1.

## 4. Repository integration points

Known integration points:

- object API and aliases: `core/object.sh:266-1110`;
- process-local registry and callbacks: `core/object.sh:27-257`;
- scalar get/set/call paths: `core/object.sh:719-962`;
- existing optional C precedent: `libexec/bs-store.c`,
  `scripts/build_store_helper.sh`, `core/store.sh:61-185`;
- loader sources only `.sh`; C in `libexec/` is outside shell tier scanning;
- installer/updater currently omit `libexec/` and `scripts/`;
- compiler-less tests use `testframework::skip`, for example
  `tests/unit/teststoreportableunit.sh:85-117`;
- no object benchmark exists in `tests/perf/`.

## 5. Public shell API

Existing `object::*` API is unchanged. Version 1 adds one explicit batch API and
one backend query:

```sh
object::batch_add FIELD DELTA ID...
object::backend
```

### `object::batch_add FIELD DELTA ID...`

- `FIELD` must be a declared, readable and writable plain instance field in
  every target object's class chain. Private, readonly and property fields are
  rejected before any update.
- `DELTA` and every current field value must be signed decimal integers.
- Each object receives `old_value + DELTA` exactly once.
- Updates are applied through `object::set`, preserving watcher order and
  readonly/property/private semantics.
- Empty `ID...` is a successful no-op.
- Duplicate IDs are rejected atomically with status 2; a batch never silently
  collapses repeated occurrences or emits duplicate watcher transitions.
- A bad field, non-integer value, dead object or forbidden write returns the
  same status as the corresponding scalar operation and performs no partial
  batch update.
- The native path computes all results first; the shell applies them only after
  the complete batch succeeds.

The no-partial-update rule makes retry after helper failure safe.

### `object::backend`

- Prints `obj` when an absolute regular executable backend is configured.
- Prints `shell` otherwise.
- Returns 0 in both cases; this is a path-capability query, not a health probe,
  and it does not execute the backend.

Configuration:

```sh
BS_OBJ_BACKEND=/absolute/path/to/obj
```

An unset, relative, non-executable or missing backend is treated as unavailable.
Relative paths are rejected so behaviour does not depend on cwd. A configured
executable that fails at batch time is also treated as unavailable for that
batch, without changing the path-capability query result.

## 6. Native helper

Source: `libexec/obj.c`  
Builder: `scripts/build_obj_helper.sh`  
Binary name: `obj`

The helper is C99, uses only libc/POSIX, and has no third-party dependencies.

### Commands

```text
obj --version
obj add < input.batch > output.batch
```

`add` uses a versioned text protocol. Integers contain only an optional sign
and decimal digits, so records are unambiguous line by line:

```text
OBJ1
<record-count>
<value> <delta>
<value> <delta>
...
```

The output contains one decimal `i64` result per input record in the same order.
Every result line is newline-terminated and no other stdout bytes are allowed.
Identifiers stay in shell; the helper never sees object IDs, class names or
callbacks. The shell integration preserves output framing across command
substitution, rejects missing/extra terminators, and never evaluates helper
output as shell code. Before capture, an optional POSIX `head -c` filter bounds
the stream to `record_count * 21 + 64` bytes; a missing filter or truncated
sentinel falls back to shell. The semantic payload limit remains
`record_count * 21`.

### Protocol requirements

- explicit protocol version in `--version` and batch header;
- maximum input batch 16 MiB and maximum 1 000 000 records;
- reject truncated records, overflow, trailing bytes and unsupported versions;
- stdin/stdout I/O failures return 3, including `ferror(stdin)` after partial
  reads and stdout write failure during `--version`;
- no shell code is generated or evaluated;
- diagnostics go to stderr; stdout is data only;
- exit codes: 0 success, 2 invalid input/usage, 3 I/O/internal failure.

### Build script

Follow `build_store_helper.sh`, with a stronger cache key:

- source content + protocol version + compiler identity/version + flags;
- `CC`, otherwise `cc/gcc/clang`;
- cache under an absolute `BS_CACHE_DIR` or
  `${XDG_CACHE_HOME:-$HOME/.cache}/bs`; relative cache roots are rejected;
- builder diagnostics use machine-distinguishable `NO_COMPILER` and
  `BUILD_FAILED` prefixes; only `NO_COMPILER` is a skippable condition;
- C99 `-O2 -Wall -Wextra`, temp output + atomic `mv`, mode 0700;
- `--check` forces rebuild;
- no compiler prints an explicit message and returns 1.

The normal runtime never auto-compiles.

## 7. Packaging

Version 1 supports checkout use and externally supplied `BS_OBJ_BACKEND`.
Installed copies do not gain automatic native support in this change.

Adding `libexec/` and `scripts/build_obj_helper.sh` to installer/updater/rollback
is a separate packaging story. The spec for that story must verify installed,
updated and rolled-back copies before native support is advertised there.

## 8. Fallback and error policy

- Missing/unset/non-executable backend or missing optional stream filter:
  `object::batch_add` uses a shell loop.
- Protocol/version mismatch, helper crash or malformed output: discard the
  native result and run the shell loop.
- Helper stderr is always suppressed: the backend is an optional implementation
  detail, and callers receive the scalar API's normal status and diagnostics.
- The runtime batch path does not invoke `--version`; the versioned `OBJ1`
  header is validated by the single `add` process, preserving one helper process
  per explicit batch. `--version` remains an explicit diagnostic/test command.
- Backend discovery happens per batch and is cached only as a path string; no
  object state is cached.
- Strict mode and traps remain owned by the entry point/core shell layer.

## 9. Security

- integer parsing rejects signs other than a single leading `-`/`+`, whitespace,
  exponents and trailing junk;
- leading-zero normalization strips the whole prefix in one operation and is
  linear in accepted input size;
- overflow is checked before addition;
- input/output sizes and record counts are bounded; native stdout is capped by
  an optional POSIX stream filter before command-substitution buffering;
- no `eval`, generated shell, dynamic sourcing or helper-provided identifiers;
- temporary files, if needed by tests/builds, use `mktemp` and are cleaned;
- the helper is never invoked with untrusted class/method names in version 1.

## 10. Testing

### Shell/native differential tests

New `tests/unit/testobjbatchunit.sh` covers:

1. shell fallback with unset, relative, missing and non-executable backend;
2. one batch and many objects;
3. positive, negative and zero deltas;
4. watcher call order and values;
5. empty batch;
6. dead object, unknown field, private/readonly field and non-integer value;
7. no partial update on a failed record;
8. helper malformed output, missing/extra line terminators, wrong result count,
   out-of-range result, crash and protocol mismatch fallback;
9. nested callbacks and strict mode;
10. backend query output.

Portable tests run the shell fallback in bash, zsh, dash, ash, ksh and mksh.
Tests that use only shell-script fake backends run without a compiler, including
malformed output, injection-shaped output, exported `SHELLOPTS`, framing and
fallback assertions. Genuine compiler-less runs use a restricted PATH with no
`cc`/`gcc`/`clang`; only builder `NO_COMPILER` skips native tests. An explicit
failing `CC` (including `CC=false`) is a `BUILD_FAILED` error, not a skip.

### C protocol tests

- version handshake;
- empty input;
- one and many records;
- `INT64_MIN/MAX` boundary rejection where addition overflows;
- truncated records;
- trailing bytes;
- oversized record count/input;
- clean stdout/stderr separation.

### Performance

Extend `tests/perf/` with an object batch benchmark:

- 100 and 10 000 objects;
- scalar shell loop versus native `object::batch_add`;
- helper startup included;
- an `obj` row is emitted only after an invocation marker, helper status, exact
  stdout validation and a no-shell-fallback marker prove native computation;
  missing `head`, helper failure, malformed status-0 output or any shell fallback
  skips/fails the native row instead of mislabeling it;
- COUNT is bounded by 1 000 000 records and exact protocol input bytes by 16 MiB;
  COUNT/ITERATIONS are bounded canonical decimals and their product/checksum must
  be representable and equal to the expected operation count;
- report median and absolute numbers, not only ratios;
- compare the same checksum;
- no timing assertion in the correctness suite.

Integration into `bs_obj_get/set/call` is forbidden unless a separate benchmark
shows a measurable win.

## 11. Documentation

- bilingual module DocBlocks and a new
  `documentation/{en,ru}/03-modules/object.md` section for `obj`;
- explain that scalar objects remain shell-speed and batch operations are the
  native boundary;
- document build, configuration, fallback and protocol limits;
- CHANGELOG entry under `feat(core)` or `perf(core)` at release.

## 12. Non-goals

- Python/C-like scalar `object::get/set/call`;
- persistent native object registry;
- arbitrary shell callback execution in C;
- automatic compilation at runtime;
- network/socket/FIFO transport;
- replacing `core/data.sh` or changing existing object semantics;
- installed-copy packaging in version 1;
- Bash loadable builtins.

## 13. Future stage

If scalar Bash acceleration is still required, evaluate a separate
`obj.bash.so` loadable builtin over map primitives. It must:

- be opt-in and Bash-only;
- leave zsh and all POSIX shells on the existing implementation;
- preserve all existing tests and aliases;
- have its own ABI/version matrix and benchmark;
- never be a runtime requirement.
