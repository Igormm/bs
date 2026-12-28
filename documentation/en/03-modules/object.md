[↑ Documentation index](../README.md)

# core/object

A portable object model with classes, instance fields, methods, properties, watchers,
inheritance, contracts and explicit lifetime management. Source:
[core/object.sh](../../../core/object.sh).

## Loading and shells

`core/object` is a POSIX-tier kernel module loaded on demand; it is not part of the
auto-loaded kernel:

```bash
#!/usr/bin/env bs
# shellcheck shell=bash

load "core/object"
```

The real function names are `bs_obj_*`. In bash and zsh, `object::*` names are aliases
for those functions. The examples below use the aliases and therefore target bash or zsh.

## Model and lifetime

Declare a class and its fields, create instances with `object::new_to`, and read or write
plain fields with `object::get` and `object::set`:

```bash
#!/usr/bin/env bs
# shellcheck shell=bash

load "core/object"

object::class counter
object::field counter count 0
# counter_id присваивает object::new_to через bs_var_set, ShellCheck этого не видит /
# counter_id is assigned by object::new_to via bs_var_set, which ShellCheck cannot follow
# shellcheck disable=SC2154
object::new_to counter_id counter
object::batch_add count 5 "$counter_id"
printf '%s\n' "$(object::get "$counter_id" count)"
object::destroy "$counter_id"
```

- An instance method is a plain shell function that receives the object ID first; call it
  with `object::call ID METHOD ARGS...`. Type methods receive the class name through
  `object::type_call`.
- Properties, change watchers, readonly fields, conventional private fields, inheritance,
  contracts, type fields/constants and delegation use the same `object::*` API. Private
  fields are an API rule, not a security boundary: shell variables remain visible inside
  the creating process.
- Objects belong to the shell process that created them. IDs do not cross processes and
  are not reused. `id=$(object::new ...)` loses the object in the command-substitution
  subshell; use `object::new_to ID CLASS [FIELD=VALUE ...]` when the object must survive.
- The creator destroys an instance with `object::destroy ID`. Entry points should call
  `object::destroy_all` on exit; `bs_cleanup_add object::destroy_all` registers that cleanup
  where the cleanup stack is available.

The complete class-authoring rules are in
[code-style-guide §13](../code-style-guide.md#13-classes-and-objects-coreobjectsh).
Runnable examples: `example_core/counter.sh` and `example_core/shapes.sh`.

## Batch addition

```bash
object::batch_add FIELD DELTA ID...
```

Adds the same integer `DELTA` to a plain integer `FIELD` on every listed object, in ID
order. The field may be inherited, but it must exist on every object's class.

Accepted values:

- `DELTA` and every current field value must be decimal signed 64-bit integers. An optional
  leading `+` or `-` and leading zeroes are accepted; results are stored in canonical form
  (`+1`, `001` and `-0` become `1`, `1` and `0`).
- The field must be an ordinary instance field. Private, readonly and computed property
  fields are rejected.
- Every ID must name a live object and must be unique within the batch. A duplicate ID is
  rejected with status `2` before computation or application. An empty ID list is a successful
  no-op after `FIELD` syntax and `DELTA` have been validated; with no IDs there is no class in
  which to look up field existence.

The operation has three phases: validate **all** records, compute **all** results, then
apply the results through `object::set`. A bad later ID, field or value therefore causes no
write to earlier objects. Once application starts, normal `object::set` behavior applies,
including change watchers in input order and nested changes; already applied writes are not
rolled back if a later application step fails.

### Status codes

| Status | Meaning |
|---|---|
| `0` | Success, including a valid empty ID list. |
| `1` | No such live object or no such field. |
| `2` | Bad argument/name, duplicate ID, non-integer operand, out-of-range value or signed 64-bit overflow. |
| `3` | Private, readonly or property field. |

Validation and arithmetic failures happen before the first write, so they leave every
object unchanged. This atomicity does not extend to failures after application begins.

## Backend and build

`object::backend` prints the selected batch-addition backend:

```bash
object::backend
```

It prints `obj` only when `BS_OBJ_BACKEND` is an **absolute** path to a regular executable
file. Otherwise it prints `shell`; a relative path, directory, missing file or
non-executable file is not a native backend.

The optional C99 helper is built by:

```bash
sh scripts/build_obj_helper.sh
```

The builder uses `CC` when it names an available command; otherwise it tries `cc`, `gcc`
or `clang`. `BS_CACHE_DIR` must be an absolute path. The cache key includes the protocol and
source checksums, the resolved compiler path, and a checksum of the compiler's complete
`--version` output. Builds use a private `mktemp` directory inside the cache, install the
helper with mode `0700`, and remove staging on success or failure. The builder prints only
the absolute binary path on stdout.

`sh scripts/build_obj_helper.sh --check` forces a rebuild. No compiler is needed at
runtime. Builder diagnostics start with `NO_COMPILER` only when compiler discovery finds no
compiler, or `BUILD_FAILED` for argument, cache, compiler-version and compile failures.
Tests and the benchmark preserve that stderr and skip only on `NO_COMPILER`; `CC=false` is a
build failure, not a no-compiler skip.

Enable the helper only after a successful build:

```bash
if backend="$(sh scripts/build_obj_helper.sh)"; then
    export BS_OBJ_BACKEND="${backend}"
else
    unset BS_OBJ_BACKEND
fi
object::backend
```

Use the path printed by the builder rather than constructing a relative or guessed cache
path.

## Fallback and safety

The shell layer owns schema lookup, validation, status mapping and object writes. The
native backend replaces only the arithmetic phase and receives one `obj add` process per
batch; it holds no object state and needs no runtime version handshake.

Any helper failure, malformed frame, wrong result count, non-integer result or out-of-range
result triggers a complete shell recomputation **before the first object write**. Helper
stderr is suppressed. If POSIX `head -c` is unavailable, the native path is skipped.
Helper output is bounded to `21 × records + 64` bytes before capture, so a broken helper
cannot make the shell buffer an unlimited stream.

## Protocol and limits

`obj --version` prints `obj 1`. The runtime protocol on stdin is:

```text
OBJ1
<count>
<value> <delta>
... exactly <count> record lines ...
```

| Item | Helper limit or rule |
|---|---|
| Integer range | Signed 64-bit: `-9223372036854775808` through `9223372036854775807`. |
| Record count | `0` through `1000000`. |
| Total stdin | At most `16 MiB`; every consumed byte counts. |
| Line size | At most 126 content bytes plus newline (128-byte buffer). |
| Records | Exactly two whitespace-separated integer tokens per declared record. |
| Trailing input | Any byte after the last declared record rejects the whole batch. |
| NUL bytes | Rejected. |
| Overflow | Rejected with helper status `2`. |
| stdin errors | Clean EOF is distinct from `ferror(stdin)`; a directory or partial-line read error returns `3`, including during trailing-input parsing. |
| stdout errors | Result writes and `obj --version` return `3` when stdout cannot be written. |
| Helper statuses | `0` success, `2` usage/protocol/overflow error, `3` I/O or allocation error. |

These are helper-protocol limits. Exceeding or violating them makes the native attempt fall
back to the shell implementation; it does not change `object::batch_add`'s public status
contract. The shell still enforces the signed 64-bit range and returns `2` on overflow
without applying the batch.

## Performance and scope

The reproducible benchmark compares a scalar shell `get`/`set` loop with one native batch:

```bash
./bs run tests/perf/bench-object-batch.sh shell 100 100
./bs run tests/perf/bench-object-batch.sh obj 100 100
./bs run tests/perf/bench-object-batch.sh shell 10000 1
./bs run tests/perf/bench-object-batch.sh obj 10000 1
```

Each invocation prints `mode`, object count, operation count, `internal_ms` and `checksum`.
`COUNT` and `ITERATIONS` default only when absent; explicit empty values, non-canonical
numbers, values above `1000000` and extra arguments are rejected. The exact protocol input
size is `5 + digits(COUNT) + 1 + COUNT * (digits(ITERATIONS) + 3)` bytes and must not exceed
16 MiB. `COUNT * ITERATIONS` must be representable and equal the final checksum.

Object construction and checksum calculation are outside the timed region. The native
wrapper captures helper stdout to a file and forwards it unchanged with `cat`; that capture
and forwarding, wrapper/helper startup, and marker/status writes are inside the timed region.
An `obj` row also requires POSIX `head -c`, exactly one `add` call, helper status `0`,
exactly `COUNT` newline-terminated stdout lines that each equal `ITERATIONS`, and no marker
from the instrumented shell-computation function. The marker check proves that a valid
helper invocation was not silently replaced by shell recomputation. Stdout and fallback
proof validation is outside the timed region. Missing `head` is a clear skip; helper failure,
malformed stdout, checksum mismatch, shell fallback or unproven native execution is a nonzero
failure with no `obj` timing row. Only an actual `NO_COMPILER` diagnostic is a successful
no-compiler skip.
Five-run measurements and medians are recorded in the
[0.29.0 release notes](../../../CHANGELOG.md#0290---2026-11-27-obj).

Only `object::batch_add` arithmetic is accelerated. Scalar `object::get`, `object::set` and
`object::call` remain shell-speed. This benchmark does not claim parity with scalar Python
or any other runtime. A future Bash builtin for object access is out of scope for this
release.

## See also

- [Shell portability: the object model](../08-development/shell-portability.md#the-object-model-coreobjectsh)
- [Core API reference](../04-api-reference/core-api.md)
- `tests/unit/testobjbatchunit.sh` and `tests/unit/testobjhelperunit.sh`
- `tests/perf/testbenchobjectbatch.sh`
