# obj Native Batch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an optional portable C99 batch accelerator named `obj` while keeping `object::*` shell-authoritative and preserving all existing object semantics.

**Architecture:** `core/object.sh` validates objects and fields, gathers integer values, and optionally sends one text batch to `libexec/obj.c`. The helper returns all results before shell applies updates through `object::set`. Missing or failing helpers fall back to the same shell computation. No persistent helper, scalar fork/exec, callbacks in C, FIFO, socket or runtime compilation.

**Tech Stack:** POSIX shell, Bash 4.2+/zsh aliases, C99/libc, existing BS testframework, optional `cc`/`gcc`/`clang`.

**Spec:** `docs/superpowers/specs/2026-11-27-obj-native-batch-design.md`

## Global Constraints

- Public API remains `object::*`; native helper name is `obj`.
- `core/object.sh` remains `@shell posix`: no `local`, arrays, `[[ ]]`, Bash-only `((...))` commands, process substitution or shell-specific variables. New signed 64-bit arithmetic uses decimal strings, not full-width shell arithmetic expansion.
- Existing 33 object functions and aliases remain backward compatible.
- Objects remain process-local; subshell mutations remain isolated.
- All callbacks, contracts, inheritance, delegation, properties, watchers and lifetime stay in shell.
- `object::batch_add FIELD DELTA ID...` accepts plain integer fields only; private, readonly and property fields are rejected before any update.
- Helper protocol is text `OBJ1`, record count, then `value delta` lines; output is one decimal result per line.
- Input limit: 16 MiB and 1 000 000 records; signed 64-bit addition must reject overflow.
- Backend is opt-in through absolute executable `BS_OBJ_BACKEND`; no auto-build and no per-scalar-call helper.
- Native stdout is bounded by an optional POSIX `head -c` filter before command-substitution capture; missing/failing filter falls back to shell.
- No compiler means deterministic shell fallback and an explicit test skip for native-only checks.
- No packaging changes in this plan; installed copies use externally supplied `BS_OBJ_BACKEND`.
- Run syntax, ShellCheck, docs-code and full tests before release.

## Review Focus

- Malformed/truncated/oversized helper input must produce no partial stdout and status 2.
- Signed 64-bit boundaries and overflow must match between C and shell fallback.
- A bad object/field/value anywhere in a batch must leave every object unchanged.
- Missing, relative, non-executable, crashing or protocol-mismatched helpers must fall back safely.
- Nested watcher callbacks and strict mode must not clobber batch scratch arrays.

---

### Task 1: C `obj add` protocol and cached builder

**Files:**
- Create: `libexec/obj.c`
- Create: `scripts/build_obj_helper.sh`
- Create: `tests/unit/testobjhelperunit.sh`

**Interfaces:**
- Consumes: stdin text protocol `OBJ1\n<count>\n<value> <delta>\n...`.
- Produces: stdout decimal results, one per line; exit 0/2/3.
- Produces: `obj --version` prints `obj 1`.
- Produces: builder prints absolute cached binary path, or exits 1 without compiler.

- [ ] **Step 1: Write failing C protocol tests**

Create `tests/unit/testobjhelperunit.sh` with a `T` temp dir, builder lookup, and these literal cases:

```bash
run_obj() {
    local input="$1" rc=0
    printf '%s' "$input" | "$OBJ" add > "${T}/out" 2> "${T}/err" || rc=$?
    printf '%s' "$rc"
}

test_version() {
    testframework::assert_equal "obj 1" "$("$OBJ" --version)" "protocol version"
}

test_add() {
    local rc out
    rc="$(run_obj $'OBJ1\n3\n1 2\n-5 3\n0 0\n')"
    out="$(<"${T}/out")"
    testframework::assert_equal "0" "$rc" "valid batch status"
    testframework::assert_equal $'3\n-2\n0' "$out" "ordered results"
    testframework::assert_command "[[ ! -s '${T}/err' ]]" "clean stderr"
}

test_rejections() {
    local input rc
    for input in \
        $'OBJ2\n0\n' \
        $'OBJ1\nx\n' \
        $'OBJ1\n2\n1 2\n' \
        $'OBJ1\n1\n1 2 3\n' \
        $'OBJ1\n1\n9223372036854775807 1\n' \
        $'OBJ1\n1\n-9223372036854775808 -1\n' \
        $'OBJ1\n1000001\n'
    do
        rc="$(run_obj "$input")"
        testframework::assert_equal "2" "$rc" "invalid batch rejected"
        testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout"
    done
}
```

The test `main` builds with `sh scripts/build_obj_helper.sh --check`, calls
`testframework::skip` when no path is returned, then runs the cases.

- [ ] **Step 2: Run tests and verify RED**

Run: `./bs run tests/unit/testobjhelperunit.sh`

Expected: FAIL because `libexec/obj.c` and the builder do not exist.

- [ ] **Step 3: Implement `libexec/obj.c`**

Use this complete parsing/addition core:

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#define PROTO_VERSION 1
#define MAX_RECORDS 1000000u
#define LINE_MAX 128

static int parse_i64(const char *s, int64_t *out) {
    const unsigned char *p = (const unsigned char *)s;
    int negative = 0;
    uint64_t value = 0;
    uint64_t limit;
    if (*p == '+' || *p == '-') {
        negative = (*p == '-');
        p++;
    }
    if (*p < '0' || *p > '9') return 2;
    limit = negative ? (uint64_t)INT64_MAX + 1u : (uint64_t)INT64_MAX;
    while (*p) {
        unsigned digit;
        if (*p < '0' || *p > '9') return 2;
        digit = (unsigned)(*p - '0');
        if (value > (limit - digit) / 10u) return 2;
        value = value * 10u + digit;
        p++;
    }
    if (negative) {
        *out = (value == (uint64_t)INT64_MAX + 1u)
             ? INT64_MIN : -(int64_t)value;
    } else {
        *out = (int64_t)value;
    }
    return 0;
}

static int add_i64(int64_t a, int64_t b, int64_t *out) {
    if ((b > 0 && a > INT64_MAX - b) ||
        (b < 0 && a < INT64_MIN - b)) return 2;
    *out = a + b;
    return 0;
}

static int parse_count(const char *s, unsigned *out) {
    unsigned value = 0;
    const unsigned char *p = (const unsigned char *)s;
    if (!*p) return 2;
    while (*p) {
        if (*p < '0' || *p > '9') return 2;
        if (value > (MAX_RECORDS - (unsigned)(*p - '0')) / 10u) return 2;
        value = value * 10u + (unsigned)(*p - '0');
        p++;
    }
    *out = value;
    return 0;
}
```

`main` must:

1. Print `obj 1` for exactly `--version`.
2. Accept exactly `add`; otherwise print usage to stderr and return 2.
3. Read `OBJ1` and count with `fgets(LINE_MAX)`; reject missing newline only when the line fills the buffer.
4. Allocate `count * sizeof(int64_t)`; count 0 performs no allocation.
5. For each record, split exactly two whitespace-delimited tokens into buffers of at most 127 bytes, reject a third token, parse both, and check addition overflow.
6. Store every result; print nothing until all records validate.
7. Write results with `printf("%lld\n", (long long)results[i])`; any stdout write error returns 3.
8. Free memory and return 0.

- [ ] **Step 4: Implement `scripts/build_obj_helper.sh`**

Copy the structure of `scripts/build_store_helper.sh` with these exact differences:

```sh
src="${script_dir}/../libexec/obj.c"
protocol=1
cache=${BS_CACHE_DIR:-"${XDG_CACHE_HOME:-"$HOME/.cache"}/bs"}
cc_version=$("$CC" --version 2>/dev/null | head -n 1 | cksum | awk '{print $1}')
sum=$(cksum "$src" | awk '{print $1}')
out="${cache}/obj-${protocol}-${sum}-${CC##*/}-${cc_version}"
```

Compile with:

```sh
"$CC" -std=c99 -O2 -Wall -Wextra -o "$tmp" "$src"
```

Keep `umask 077`, temporary output + `mv`, `--check`, and explicit no-compiler exit 1.

- [ ] **Step 5: Run helper tests and verify GREEN**

Run: `./bs run tests/unit/testobjhelperunit.sh`

Expected: version, valid batch and all rejection cases pass.

- [ ] **Step 6: Commit**

```bash
git add libexec/obj.c scripts/build_obj_helper.sh tests/unit/testobjhelperunit.sh
git commit -m "feat(object): add portable obj batch helper"
```

---

### Task 2: Shell fallback and `object::batch_add`

**Files:**
- Modify: `core/object.sh`
- Create: `tests/unit/testobjbatchunit.sh`
- Modify: `tests/unit/testobjectportableunit.sh`
- Modify: `tests/unit/testobjectunit.sh`

**Interfaces:**
- Consumes: existing `bs_obj_alive`, `bs_obj__lookup`, `bs_map_get_to`, `bs_arr_*`, `bs_obj_set`.
- Produces: `bs_obj_backend`, `bs_obj_batch_add`, aliases `object::backend`, `object::batch_add`.
- Produces: private integer validators/normalizers used by Task 3.

- [ ] **Step 1: Write failing shell fallback tests**

Add to `testobjbatchunit.sh`:

```bash
test_backend_shell() {
    unset BS_OBJ_BACKEND
    testframework::assert_equal "shell" "$(object::backend)" "default backend"
    BS_OBJ_BACKEND="relative/obj"
    testframework::assert_equal "shell" "$(object::backend)" "relative backend rejected"
    BS_OBJ_BACKEND="$T"
    testframework::assert_equal "shell" "$(object::backend)" "directory is not an executable backend"
    BS_OBJ_BACKEND="${T}/missing-obj"
    testframework::assert_equal "shell" "$(object::backend)" "missing backend rejected"
    : > "${T}/not-executable-obj"
    BS_OBJ_BACKEND="${T}/not-executable-obj"
    testframework::assert_equal "shell" "$(object::backend)" "non-executable backend rejected"
    unset BS_OBJ_BACKEND
}

test_batch_add_shell() {
    object::class batch_counter
    object::field batch_counter count 0
    object::new_to a batch_counter count=10
    object::new_to b batch_counter count=-2
    object::batch_add count 5 "$a" "$b"
    testframework::assert_equal "15" "$(object::get "$a" count)" "first result"
    testframework::assert_equal "3" "$(object::get "$b" count)" "negative result"
    object::batch_add count 99
    testframework::assert_equal "15" "$(object::get "$a" count)" "empty batch is no-op"
}

test_batch_atomic_validation() {
    object::class batch_atomic
    object::field batch_atomic n 1
    object::new_to a batch_atomic
    object::new_to b batch_atomic
    local rc=0
    object::batch_add n 1 "$a" dead 2>/dev/null || rc=$?
    testframework::assert_equal "1" "$rc" "dead object status"
    testframework::assert_equal "1" "$(object::get "$a" n)" "no partial update"
    rc=0; object::batch_add missing 1 "$a" 2>/dev/null || rc=$?
    testframework::assert_equal "1" "$rc" "unknown field status"
    testframework::assert_equal "1" "$(object::get "$a" n)" "unknown field leaves value unchanged"
}
```

Add rejection and atomicity cases required by the Global Constraints:

```bash
rules_get() { printf '0\n'; }
rules_set() { object::raw_set "$1" computed "$2"; }

test_batch_rejects_unsupported_fields() {
    object::class batch_rules
    object::field batch_rules n 1
    object::field batch_rules secret s
    object::private batch_rules secret
    object::field batch_rules fixed 1
    object::readonly batch_rules fixed
    object::field batch_rules computed 0
    object::property batch_rules computed rules_get rules_set
    object::new_to a batch_rules
    local rc=0
    object::batch_add secret 1 "$a" 2>/dev/null || rc=$?
    testframework::assert_equal "3" "$rc" "private field rejected"
    rc=0; object::batch_add fixed 1 "$a" 2>/dev/null || rc=$?
    testframework::assert_equal "3" "$rc" "readonly field rejected"
    rc=0; object::batch_add computed 1 "$a" 2>/dev/null || rc=$?
    testframework::assert_equal "3" "$rc" "property field rejected"
    testframework::assert_equal "1" "$(object::get "$a" n)" "plain field unchanged"
}

test_batch_rejects_bad_numbers_atomically() {
    object::class batch_numbers
    object::field batch_numbers n 0
    object::new_to a batch_numbers n=9223372036854775807
    object::new_to b batch_numbers n=not-an-integer
    local rc=0
    object::batch_add n 1 "$a" 2>/dev/null || rc=$?
    testframework::assert_equal "2" "$rc" "positive overflow rejected"
    testframework::assert_equal "9223372036854775807" "$(object::get "$a" n)" "overflow leaves value unchanged"
    rc=0; object::batch_add n 9223372036854775808 "$a" 2>/dev/null || rc=$?
    testframework::assert_equal "2" "$rc" "out-of-range delta rejected"
    rc=0; object::batch_add n 1 "$b" 2>/dev/null || rc=$?
    testframework::assert_equal "2" "$rc" "non-integer field rejected"
    rc=0; object::batch_add n 1 "$a" "$b" 2>/dev/null || rc=$?
    testframework::assert_equal "2" "$rc" "bad later record rejects whole batch"
    testframework::assert_equal "9223372036854775807" "$(object::get "$a" n)" "bad later record causes no partial update"
    object::new_to c batch_numbers n=-9223372036854775808
    rc=0; object::batch_add n -1 "$c" 2>/dev/null || rc=$?
    testframework::assert_equal "2" "$rc" "negative overflow rejected"
}
```

Add a nested-watcher regression for depth-safe apply loops:

```bash
batch_nested_watch() {
    if [[ "$4" == 2 && "${batch_nested_fired:-0}" == 0 ]]; then
        batch_nested_fired=1
        object::batch_add n 10 "$1"
    fi
}

test_batch_nested_watcher() {
    batch_nested_fired=0
    object::class batch_nested
    object::field batch_nested n 0
    object::watch batch_nested n batch_nested_watch
    object::new_to a batch_nested
    object::new_to b batch_nested
    object::batch_add n 2 "$a" "$b"
    testframework::assert_equal "12" "$(object::get "$a" n)" "nested watcher batch completes"
    testframework::assert_equal "2" "$(object::get "$b" n)" "outer batch loop index survives nested call"
}
```

The outer delta is 2 so the first watcher sees value 2. The one-shot guard
ensures exactly one nested batch; otherwise the second outer write would also
trigger `+10`.

Add a negative-zero canonicalization regression:

```bash
batch_nested_mixed_watch() {
    if [[ "$4" == 2 && "${batch_nested_mixed_fired:-0}" == 0 ]]; then
        batch_nested_mixed_fired=1
        object::batch_add n -3 "$1"
    fi
}

test_batch_nested_mixed_sign() {
    batch_nested_mixed_fired=0
    object::class batch_nested_mixed
    object::field batch_nested_mixed n 0
    object::watch batch_nested_mixed n batch_nested_mixed_watch
    object::new_to a batch_nested_mixed
    object::new_to b batch_nested_mixed
    local rc=0
    object::batch_add n 2 "$a" "$b" || rc=$?
    testframework::assert_equal "0" "$rc" "mixed-sign nested batch succeeds under strict mode"
    testframework::assert_equal "-1" "$(object::get "$a" n)" "mixed-sign nested value applied"
    testframework::assert_equal "2" "$(object::get "$b" n)" "outer loop survives mixed-sign nested call"
    testframework::assert_equal "0" "$__bs_obj_d" "subtraction preserves callback depth"
}

batch_order_watch() {
    printf '%s:%s\n' "$1" "$4" >> "${T}/watcher-order"
}

test_batch_watcher_order() {
    object::class batch_watch_order
    object::field batch_watch_order n 0
    object::watch batch_watch_order n batch_order_watch
    object::new_to a batch_watch_order n=1
    object::new_to b batch_watch_order n=2
    : > "${T}/watcher-order"
    object::batch_add n 3 "$a" "$b"
    testframework::assert_equal "${a}:4
${b}:5" "$(cat "${T}/watcher-order")" "watcher order and new values"
    testframework::assert_equal "4" "$(object::get "$a" n)" "first watched value"
    testframework::assert_equal "5" "$(object::get "$b" n)" "second watched value"
}

test_batch_negative_zero() {
    object::class batch_negzero
    object::field batch_negzero n 0
    object::new_to a batch_negzero n=-0
    object::batch_add n -0 "$a"
    testframework::assert_equal "0" "$(object::get "$a" n)" "-0 field plus -0 delta stores signless 0"
    object::new_to b batch_negzero n=-0
    object::batch_add n 0 "$b"
    testframework::assert_equal "0" "$(object::get "$b" n)" "-0 field plus 0 delta stores signless 0"
}

batch_nested_fail_watch() {
    object::batch_add n 1 dead 2>/dev/null || :
}

test_batch_nested_watcher_failure() {
    object::class batch_nested_fail
    object::field batch_nested_fail n 0
    object::watch batch_nested_fail n batch_nested_fail_watch
    object::new_to a batch_nested_fail
    object::new_to b batch_nested_fail
    local rc=0
    object::batch_add n 1 "$a" "$b" || rc=$?
    testframework::assert_equal "0" "$rc" "ignored nested failure does not fail outer batch"
    testframework::assert_equal "1" "$(object::get "$a" n)" "outer first value survives nested failure"
    testframework::assert_equal "1" "$(object::get "$b" n)" "outer second value survives nested failure"
}

test_integer_helper_rejects_bad_input() {
    local bad rc
    for bad in '' abc 1x ++1 --1 + -; do
        rc=0
        bs_obj__add_i64 "$bad" 0 2>/dev/null || rc=$?
        testframework::assert_equal "2" "$rc" "invalid integer operand rejected: $bad"
    done
}
```

Call `test_batch_nested_watcher` from `testobjbatchunit.sh` `main`.

Add a portable fallback probe to `testobjectportableunit.sh` for every shell:

```sh
bs_obj_class batch_portable
bs_obj_field batch_portable n 0
bs_obj_new_to a batch_portable n=7
bs_obj_new_to b batch_portable n=-3
bs_obj_batch_add n 4 "$a" "$b"
printf "%s|%s|%s" "$(bs_obj_get "$a" n)" "$(bs_obj_get "$b" n)" "$(bs_obj_backend)"
```

Expected literal: `11|1|shell`.

Add a mixed-sign depth-integrity probe for every shell:

```sh
bs_obj_class batch_mixed
bs_obj_field batch_mixed n 0
bs_obj_new_to a batch_mixed n=10
bs_obj_new_to b batch_mixed n=0
bs_obj_batch_add n -3 "$a" "$b"
printf "%s|%s|%s" "$(bs_obj_get "$a" n)" "$(bs_obj_get "$b" n)" "$__bs_obj_d"
```

Expected literal: `7|-3|0`. This catches subtraction helpers that reuse the
module-wide callback depth counter.

Add alias assertions to `testobjectunit.sh`:

```bash
testframework::assert_command 'declare -f object::batch_add >/dev/null' "batch_add alias exists"
testframework::assert_command 'declare -f object::backend >/dev/null' "backend alias exists"
```

Call `test_backend_shell`, `test_batch_add_shell`, `test_batch_atomic_validation`,
`test_batch_rejects_unsupported_fields`,
`test_batch_rejects_bad_numbers_atomically`, `test_batch_nested_watcher`,
`test_batch_nested_watcher_failure`, `test_batch_nested_mixed_sign`,
`test_batch_watcher_order`, `test_batch_negative_zero` and
`test_integer_helper_rejects_bad_input` from the test `main`.

- [ ] **Step 2: Run tests and verify RED**

Run: `./bs run tests/unit/testobjbatchunit.sh`

Expected: FAIL because `object::batch_add` and `object::backend` do not exist.

- [ ] **Step 3: Implement POSIX integer helpers**

Full-width shell arithmetic is not portable across the POSIX tier: mksh may use
32-bit arithmetic, ksh93 may use floating point, and zsh/bash-family shells can
wrap, saturate or truncate 19-digit literals. Implement the helpers as decimal
string operations; only single-digit/counting arithmetic may use `$((...))`.

Add before the public API section:

```sh
bs_obj__is_int() {
    __bs_obj_int=${1-}
    case $__bs_obj_int in ''|*[!0-9+-]*) return 1 ;; esac
    case $__bs_obj_int in
        -*|+*) __bs_obj_digits=${__bs_obj_int#?} ;;
        *) __bs_obj_digits=$__bs_obj_int ;;
    esac
    case $__bs_obj_digits in ''|*[!0-9]*) return 1 ;; esac
    return 0
}

bs_obj__decimal() {
    __bs_obj_dec=${1-}
    __bs_obj_sign=''
    case $__bs_obj_dec in
        -*) __bs_obj_sign=-; __bs_obj_dec=${__bs_obj_dec#-} ;;
        +*) __bs_obj_dec=${__bs_obj_dec#+} ;;
    esac
    while [ -n "$__bs_obj_dec" ] && [ "${__bs_obj_dec#0}" != "$__bs_obj_dec" ]; do
        __bs_obj_dec=${__bs_obj_dec#0}
    done
    [ -n "$__bs_obj_dec" ] || __bs_obj_dec=0
    # Ноль не имеет знака / Zero has no sign
    if [ "$__bs_obj_dec" = 0 ]; then __bs_obj_sign=''; fi
    __bs_obj_dec=${__bs_obj_sign}${__bs_obj_dec}
}
```

Add magnitude compare/reverse/add/sub helpers, an explicit signed-64-bit range
check against `9223372036854775807` / `-9223372036854775808`, and the private
checked-addition contract `bs_obj__add_i64 A B`: validate both operands with
`bs_obj__is_int`, canonicalize and range-check them, add/subtract decimal
magnitudes, then canonicalize and range-check the result. New helper scratch must
use unique names and must never reuse the module-wide callback depth
`__bs_obj_d` (for example, per-digit subtraction uses `__bs_obj_md`, not
`__bs_obj_d`). On success it returns 0 with the canonical result in
`__bs_obj_sum`; on invalid input, an out-of-range operand or overflow it returns
2. Callers may consume `__bs_obj_sum` only after status 0. Task 3 uses the same
helper to canonicalize and range-check native results.

- [ ] **Step 4: Implement backend query and batch fallback**

Implement `bs_obj_backend` exactly as:

```sh
bs_obj_backend() {
    case ${BS_OBJ_BACKEND:-} in
        /*) if [ -f "$BS_OBJ_BACKEND" ] && [ -x "$BS_OBJ_BACKEND" ]; then printf 'obj\n'; return 0; fi ;;
    esac
    printf 'shell\n'
}
```

Implement `bs_obj__batch_compute_shell` as the only shell arithmetic phase; it
uses the caller's depth-keyed arrays and returns 2 on overflow without applying
anything:

```sh
bs_obj__batch_compute_shell() {
    bs_arr_clear "$__bs_obj_out"
    __bs_obj_i=0
    while [ "$__bs_obj_i" -lt "$__bs_obj_bn" ]; do
        bs_data_get_at "$__bs_obj_vals" "$__bs_obj_i"
        bs_obj__add_i64 "$__bs_dat_cur" "$__bs_obj_delta" || return 2
        bs_arr_push "$__bs_obj_out" "$__bs_obj_sum"
        __bs_obj_i=$((__bs_obj_i + 1))
    done
    return 0
}
```

Implement `bs_obj_batch_add` with this complete POSIX data flow:

```sh
bs_obj_batch_add() {
    [ $# -ge 2 ] || return 2
    __bs_obj_field=$1
    __bs_obj_delta=$2
    shift 2
    bs_obj__name "$__bs_obj_field" || return 2
    bs_obj__is_int "$__bs_obj_delta" || return 2
    bs_obj__decimal "$__bs_obj_delta"; __bs_obj_delta=$__bs_obj_dec
    bs_obj__add_i64 "$__bs_obj_delta" 0 || return 2
    [ $# -gt 0 ] || return 0

    __bs_obj_d=$((__bs_obj_d + 1))
    __bs_obj_ids="objB${__bs_obj_d}Ids"
    __bs_obj_vals="objB${__bs_obj_d}Vals"
    __bs_obj_out="objB${__bs_obj_d}Out"
    bs_arr_new "$__bs_obj_ids"
    bs_arr_new "$__bs_obj_vals"
    bs_arr_new "$__bs_obj_out"
    __bs_obj_failed=0

    for __bs_obj_id in "$@"; do
        bs_obj_alive "$__bs_obj_id" || { __bs_obj_failed=1; break; }
        bs_map_get_to "objI${__bs_obj_id#o}" class __bs_obj_bc || { __bs_obj_failed=1; break; }
        if bs_obj__lookup "$__bs_obj_bc" pr "$__bs_obj_field" ||
           bs_obj__lookup "$__bs_obj_bc" ro "$__bs_obj_field" ||
           bs_obj__lookup "$__bs_obj_bc" p "$__bs_obj_field"; then
            __bs_obj_failed=3; break
        fi
        bs_obj__lookup "$__bs_obj_bc" f "$__bs_obj_field" || { __bs_obj_failed=1; break; }
        bs_map_get_to "objI${__bs_obj_id#o}" "$__bs_obj_field" __bs_obj_bv || { __bs_obj_failed=1; break; }
        bs_obj__is_int "$__bs_obj_bv" || { __bs_obj_failed=2; break; }
        bs_obj__decimal "$__bs_obj_bv"; __bs_obj_value=$__bs_obj_dec
        bs_obj__add_i64 "$__bs_obj_value" 0 || { __bs_obj_failed=2; break; }
        bs_arr_push "$__bs_obj_ids" "$__bs_obj_id"
        bs_arr_push "$__bs_obj_vals" "$__bs_obj_value"
    done

    if [ "$__bs_obj_failed" -eq 0 ]; then
        bs_data_len_of "$__bs_obj_ids"; __bs_obj_bn=$__bs_dat_n
        bs_obj__batch_compute_shell || __bs_obj_failed=$?
    fi

    if [ "$__bs_obj_failed" -eq 0 ]; then
        __bs_obj_i=0
        while [ "$__bs_obj_i" -lt "$__bs_obj_bn" ]; do
            bs_data_get_at "$__bs_obj_ids" "$__bs_obj_i"; __bs_obj_apply_id=$__bs_dat_cur
            bs_data_get_at "$__bs_obj_out" "$__bs_obj_i"; __bs_obj_apply_value=$__bs_dat_cur
            # Watchers are user code and may recursively call bs_obj_batch_add.
            # Save/restore the entire outer context by depth, not only the index.
            eval "__bs_obj_bai_${__bs_obj_d}=\${__bs_obj_i}"
            eval "__bs_obj_baid_${__bs_obj_d}=\${__bs_obj_ids}"
            eval "__bs_obj_bav_${__bs_obj_d}=\${__bs_obj_vals}"
            eval "__bs_obj_bao_${__bs_obj_d}=\${__bs_obj_out}"
            eval "__bs_obj_ban_${__bs_obj_d}=\${__bs_obj_bn}"
            eval "__bs_obj_baf_${__bs_obj_d}=\${__bs_obj_field}"
            eval "__bs_obj_bad_${__bs_obj_d}=\${__bs_obj_delta}"
            eval "__bs_obj_bafail_${__bs_obj_d}=\${__bs_obj_failed}"
            if bs_obj_set "$__bs_obj_apply_id" "$__bs_obj_field" "$__bs_obj_apply_value"; then
                __bs_obj_barc=0
            else
                __bs_obj_barc=$?
            fi
            eval "__bs_obj_i=\${__bs_obj_bai_${__bs_obj_d}}"
            eval "__bs_obj_ids=\${__bs_obj_baid_${__bs_obj_d}}"
            eval "__bs_obj_vals=\${__bs_obj_bav_${__bs_obj_d}}"
            eval "__bs_obj_out=\${__bs_obj_bao_${__bs_obj_d}}"
            eval "__bs_obj_bn=\${__bs_obj_ban_${__bs_obj_d}}"
            eval "__bs_obj_field=\${__bs_obj_baf_${__bs_obj_d}}"
            eval "__bs_obj_delta=\${__bs_obj_bad_${__bs_obj_d}}"
            eval "__bs_obj_failed=\${__bs_obj_bafail_${__bs_obj_d}}"
            if [ "$__bs_obj_barc" -ne 0 ]; then
                __bs_obj_failed=$__bs_obj_barc
                break
            fi
            __bs_obj_i=$((__bs_obj_i + 1))
        done
    fi

    bs_arr_clear "$__bs_obj_ids"
    bs_arr_clear "$__bs_obj_vals"
    bs_arr_clear "$__bs_obj_out"
    __bs_obj_d=$((__bs_obj_d - 1))
    return "$__bs_obj_failed"
}
```

Use `bs_data_len_of`, `bs_data_get_at`, `bs_arr_push`, and `bs_arr_clear`; do not introduce shell arrays or namerefs.

- [ ] **Step 5: Add aliases**

Add at the bottom of `core/object.sh`:

```sh
bs_shell_alias bs_obj_backend object::backend
bs_shell_alias bs_obj_batch_add object::batch_add
```

- [ ] **Step 6: Run shell tests and verify GREEN**

Run:

```bash
./bs run tests/unit/testobjbatchunit.sh
./bs run tests/unit/testobjectportableunit.sh
./bs run tests/unit/testobjectunit.sh
```

Expected: fallback works in every installed shell; aliases work in bash/zsh.

- [ ] **Step 7: Commit**

```bash
git add core/object.sh tests/unit/testobjbatchunit.sh tests/unit/testobjectportableunit.sh tests/unit/testobjectunit.sh
git commit -m "feat(object): add portable batch_add shell fallback"
```

---

### Task 3: Optional native execution and safe fallback

**Files:**
- Modify: `core/object.sh`
- Modify: `tests/unit/testobjbatchunit.sh`

**Interfaces:**
- Consumes: Task 1 `obj add`; Task 2 validated ID/value arrays.
- Produces: native results in `objB<d>Out`; unchanged public API.

- [ ] **Step 1: Write failing native integration tests**

Extend `testobjbatchunit.sh`:

```bash
test_native_batch_matches_shell() {
    local backend
    backend="$(sh scripts/build_obj_helper.sh)" || {
        testframework::skip "native obj batch" "no C compiler / нет компилятора"
        return 0
    }
    export BS_OBJ_BACKEND="$backend"
    object::class native_batch
    object::field native_batch n 0
    object::new_to a native_batch n=10
    object::new_to b native_batch n=-10
    object::batch_add n 9223372036854775797 "$a"
    object::batch_add n -9223372036854775798 "$b"
    testframework::assert_equal "9223372036854775807" "$(object::get "$a" n)" "native max boundary"
    testframework::assert_equal "-9223372036854775808" "$(object::get "$b" n)" "native min boundary"
    testframework::assert_equal "obj" "$(object::backend)" "native backend selected"
}

test_native_failure_falls_back() {
    local backend bad rc=0
    backend="$(sh scripts/build_obj_helper.sh)" || {
        testframework::skip "native obj fallback" "no C compiler / нет компилятора"
        return 0
    }
    bad="${T}/bad-obj"
    printf '#!/bin/sh\nexit 9\n' > "$bad"
    chmod +x "$bad"
    export BS_OBJ_BACKEND="$bad"
    object::class fallback_batch
    object::field fallback_batch n 4
    object::new_to a fallback_batch
    object::batch_add n 3 "$a" || rc=$?
    testframework::assert_equal "0" "$rc" "helper failure is hidden by fallback"
    testframework::assert_equal "7" "$(object::get "$a" n)" "fallback result"
    export BS_OBJ_BACKEND="$backend"
}
```

Add an invocation-marker test so RED proves the native path is actually used;
boundary values alone also pass through the shell fallback:

```bash
test_native_backend_is_invoked() {
    local backend wrapper
    backend="$(sh scripts/build_obj_helper.sh)" || {
        testframework::skip "native obj invocation" "no C compiler / нет компилятора"
        return 0
    }
    wrapper="${T}/obj-wrapper"
    : > "${T}/obj.calls"
    printf '#!/bin/sh\nif [ "$1" = add ]; then printf "called\\n" >> "%s"; fi\nexec "%s" "$@"\n' \
        "${T}/obj.calls" "$backend" > "$wrapper"
    chmod +x "$wrapper"
    export BS_OBJ_BACKEND="$wrapper"
    object::class native_invocation
    object::field native_invocation n 1
    object::new_to a native_invocation
    object::batch_add n 1 "$a"
    testframework::assert_equal "1" "$(wc -l < "${T}/obj.calls")" "native helper invoked exactly once"
    testframework::assert_equal "2" "$(object::get "$a" n)" "native helper result applied"
}
```

Add fallback tests for all native failure classes:

- a helper that exits non-zero (`exit 9`);
- a helper that prints `obj 99` (protocol/version mismatch);
- a helper that prints `not-an-integer`;
- a helper that prints the right value without a final newline;
- a helper that prints an extra result line or otherwise oversized output;
- a helper that prints an out-of-range decimal result.

Each case must apply the shell-computed value exactly once and return the normal
shell status. With the real helper, also assert that native overflow returns 2
and leaves the object unchanged.

The invocation-marker wrapper must count only `add` invocations. Version 1 does
**not** perform a separate runtime `--version` handshake: the one-shot `add`
process receives the versioned `OBJ1` header, preserving one helper process per
explicit batch. `obj --version` remains an explicit command covered by Task 1.

Call all native tests from `testobjbatchunit.sh` `main`. Tests that use only
shell-script fake backends must run without a compiler. Only tests that execute
the real C helper build it first and call `testframework::skip` with a bilingual
reason when no compiler is available; none may return silently.

Add compiler-independent regressions where a fake helper prints
`$(touch <marker>)` and where a Bash helper exports `SHELLOPTS`, prints malformed
output and exits non-zero. The marker must not be created, fallback must apply
the shell value, and caller `errexit` must remain enabled.

- [ ] **Step 2: Run tests and verify RED**

Run: `./bs run tests/unit/testobjbatchunit.sh`

Expected: the invocation-marker test fails because Task 2 never executes the
backend. Boundary-only assertions may pass through shell fallback, which is why
the marker test is mandatory.

- [ ] **Step 3: Implement native result path**

After Task 2 validation, set `__bs_obj_bn` from the ID array. Add a private
`bs_obj__batch_compute_native` that fills the caller's `objB<d>Out` and returns 0
only for a completely valid native result; return 1 for every unavailable,
non-zero, malformed, wrong-count or out-of-range result. Update the module
`@tier` comment to state that core object operations use builtins and the native
path has optional `obj`/POSIX `head` probes; neither is a runtime requirement.
`bs_obj_batch_add` uses the native computation only when `bs_obj_backend`
prints `obj`, otherwise it calls `bs_obj__batch_compute_shell`. If the native
computation returns non-zero, clear or overwrite partial output by running the
Task 2 shell computation before any apply-phase write.

The native helper receives exactly one `OBJ1` batch:

```text
OBJ1
<record-count>
<value> <delta>
...
```

Do not invoke `--version` at runtime. The helper's `add` command validates the
versioned header; one explicit batch means one helper process.

Command substitution strips trailing newlines, so a naïve
`result=$(helper)` capture cannot distinguish valid output from missing or extra
line terminators. Preserve framing with an unambiguous sentinel appended by a
wrapper immediately after the helper, encode the helper status in that sentinel,
and remove exactly the sentinel and its one separator newline. Capture a
non-zero helper status in an `if/else` so strict mode cannot abort before the
fallback decision. Pipe the combined helper+sentinel stream through optional
POSIX `head -c $((record_count * 21 + 64))` before command substitution; if
`head` is missing, fails, or cuts off the sentinel, fall back. Then require the
captured helper output to end in a newline, remove exactly that one final
newline for parsing, reject any remaining blank line, and enforce the semantic
payload cap `record_count * 21`. The sentinel text must contain a non-decimal
marker so it cannot collide with a valid result line. Do not use `eval` on
helper output.

After framing validation:

1. Parse lines with `bs_arr_from_lines "$__bs_obj_out" "$__bs_obj_result"`.
2. Require result count equal to `__bs_obj_bn`; blank or extra lines fail.
3. Validate every result with `bs_obj__is_int`, normalize it with
   `bs_obj__decimal`, and prove the signed-64-bit range with
   `bs_obj__add_i64 "$result" 0`; replace the slot with canonical `__bs_obj_sum`.
4. On any mismatch, return non-zero so the caller runs the Task 2 shell
   computation. No result is applied before the complete batch validates.

Helper stderr is always suppressed: it is an optional implementation detail,
while callers receive the scalar API's normal diagnostics. Helper stdout is
data only and is never evaluated as shell code.

- [ ] **Step 4: Run native and fallback tests and verify GREEN**

Run: `./bs run tests/unit/testobjbatchunit.sh`

Expected: the marker records exactly one `add` invocation; native and shell
checksums match; boundary, overflow, crash, protocol mismatch, malformed output,
missing newline, extra-line, oversized-output and out-of-range-result cases
pass. Fake-helper failure/injection/shell-option tests also pass in a genuine
compiler-less restricted PATH.

- [ ] **Step 5: Run portability regression**

Run:

```bash
./bs run tests/unit/testobjectportableunit.sh
./bs run tests/unit/testobjectunit.sh
```

Expected: no existing object behavior changes.

- [ ] **Step 6: Commit**

```bash
git add core/object.sh tests/unit/testobjbatchunit.sh
git commit -m "perf(object): execute validated batches through obj"
```

---

### Task 4: Benchmark, documentation and release

**Files:**
- Create: `tests/perf/bench-object-batch.sh`
- Create: `documentation/en/03-modules/object.md`
- Create: `documentation/ru/03-modules/object.md`
- Modify: `CHANGELOG.md`
- Modify: version/docs fixtures through `bs-version-bump`

**Interfaces:**
- Consumes: completed `object::batch_add`, `obj --version`, builder.
- Produces: reproducible benchmark and bilingual user documentation.

- [ ] **Step 1: Add benchmark**

Create `tests/perf/bench-object-batch.sh` with modes `shell` and `obj`:

```bash
#!/usr/bin/env bs
# shellcheck shell=bash
# tests/perf/bench-object-batch.sh — scalar shell loop versus native object batch /
#   скалярный shell-цикл против нативного пакета объектов

set -euo pipefail
load "core/object"

mode=${1:-}
case "$mode" in
    shell|obj) shift ;;
    *) printf 'Usage: bench-object-batch.sh shell|obj [COUNT] [ITERATIONS]\n' >&2; exit 2 ;;
esac
count=${1:-100}
iterations=${2:-100}
[[ "$count" =~ ^[1-9][0-9]*$ && "$iterations" =~ ^[1-9][0-9]*$ ]] || {
    printf 'COUNT and ITERATIONS must be positive integers\n' >&2
    exit 2
}
if [[ "$mode" == obj ]]; then
    backend="$(sh scripts/build_obj_helper.sh)" || {
        printf 'SKIP: no C compiler; native benchmark unavailable\n' >&2
        exit 0
    }
    export BS_OBJ_BACKEND="$backend"
else
    unset BS_OBJ_BACKEND
fi
object::class bench_counter
object::field bench_counter count 0
ids=()
for ((i=0; i<count; i++)); do
    object::new_to id bench_counter
    ids+=("$id")
done
start=$(date +%s%N)
if [[ "$mode" == obj ]]; then
    object::batch_add count "$iterations" "${ids[@]}"
else
    for ((r=0; r<iterations; r++)); do
        for id in "${ids[@]}"; do
            value="$(object::get "$id" count)"
            object::set "$id" count "$((value + 1))"
        done
    done
fi
end=$(date +%s%N)
checksum=0
for id in "${ids[@]}"; do
    value="$(object::get "$id" count)"
    checksum=$((checksum + value))
done
printf 'mode=%s objects=%s operations=%s internal_ms=%s checksum=%s\n' \
    "$mode" "$count" "$((count * iterations))" "$(( (end-start)/1000000 ))" "$checksum"
```

The script must reject non-positive/non-integer arguments, build `obj` only in
`obj` mode, and print a clear skip when no compiler exists.

- [ ] **Step 2: Run benchmark and record real numbers**

Run both modes for 100 objects with 100 scalar increments/batch delta, and for
10 000 objects with 1 scalar increment/batch delta:

```bash
./bs run tests/perf/bench-object-batch.sh shell 100 100
./bs run tests/perf/bench-object-batch.sh obj 100 100
./bs run tests/perf/bench-object-batch.sh shell 10000 1
./bs run tests/perf/bench-object-batch.sh obj 10000 1
```

Run each command five times, collect `internal_ms`, and report the median plus
the absolute per-run numbers in the release notes. Every shell/native pair must
have an identical checksum. Helper startup is inside the native `internal_ms`
measurement; object construction and checksum calculation are outside it. Do not
claim scalar Python parity.

- [ ] **Step 3: Write bilingual documentation**

`documentation/en/03-modules/object.md` and the Russian twin must cover:

- existing object model loading and lifetime;
- `object::batch_add FIELD DELTA ID...`;
- plain integer field restrictions and statuses;
- `object::backend`;
- `BS_OBJ_BACKEND` and `scripts/build_obj_helper.sh`;
- shell fallback and no-partial-validation behavior;
- protocol/record/overflow limits;
- explicit statement that scalar `get/set/call` remain shell-speed;
- future Bash builtin is out of scope.

- [ ] **Step 4: Bump version and update CHANGELOG**

This is a user-visible feature/performance change, therefore minor:

```bash
bash .agents/skills/bs-version-bump/scripts/version.sh bump 0.29.0 --codename obj
```

Insert a new CHANGELOG heading `## [0.29.0] - 2026-11-27 "obj"` above
`0.28.1`. Update the en/ru architecture/core-api version numbers,
`tests/unit/testbsnobashunit.sh`, and mtest codename fixtures. Then add:

```markdown
### Added
- feat(object): optional portable `obj` C99 batch accelerator and `object::batch_add` for plain integer fields, with shell fallback and lossless status semantics.
```

- [ ] **Step 5: Full verification**

Run in order:

```bash
bash tests/validatesyntax.sh
bash tests/validateshellcheck.sh
bash tests/validatedocscode.sh
bash tests/runalltests.sh
bash .agents/skills/bs-version-bump/scripts/version.sh check
```

Also run the helper and batch tests in a restricted PATH with no compiler to
verify native-only checks skip while shell fallback checks still pass. Treat an
explicit failing `CC` as `BUILD_FAILED`, not as compiler absence.

- [ ] **Step 6: Commit**

```bash
git add tests/perf/bench-object-batch.sh documentation/en/03-modules/object.md documentation/ru/03-modules/object.md CHANGELOG.md core/version.sh documentation/en/02-core-concepts/architecture.md documentation/ru/02-core-concepts/architecture.md documentation/en/04-api-reference/core-api.md documentation/ru/04-api-reference/core-api.md tests/unit/testbsnobashunit.sh mtest/t_const_version.sh mtest/t_nu.nu
git commit -m "chore(release): 0.29.0 \"obj\"; portable object batches"
```

#### Task 4 review corrections

The benchmark must also satisfy these trust and validation corrections:

- Default COUNT/ITERATIONS only when arguments are unset (`${1-100}`,
  `${2-100}`); explicitly empty values are invalid. Reject extra arguments.
- Bound COUNT to 1 000 000 and ITERATIONS to 1 000 000 using canonical decimal
  validation before arithmetic. Compute and bound the exact protocol input size:
  `5 + digits(COUNT) + 1 + COUNT * (digits(ITERATIONS) + 3)` bytes, maximum
  16 MiB. Ensure COUNT × ITERATIONS is representable and equals the checksum.
- In `obj` mode, require `head -c`, wrap the real helper with an invocation
  marker, exit-status file and captured stdout. Validate exactly COUNT newline-
  terminated result lines, each equal to ITERATIONS, and helper status 0 after
  the timed batch. If native execution/output is not proven, do not emit an
  `obj` timing row; skip/fail clearly instead.
- Preserve builder stderr. Only actual compiler-discovery failure is a
  successful no-compiler skip; cache/compile failures return nonzero with the
  real diagnostic.
- Add benchmark tests for empty/overflowing/extra arguments, protocol limits,
  expected-checksum mismatch, missing `head`, helper failure and successful
  native marker/status. Update EN/RU docs and CHANGELOG method text to describe
  native-proof and input bounds.

#### Whole-branch review corrections

- Reject duplicate object IDs atomically with status 2 before computation/apply;
  add shell/native watcher-order regressions.
- Benchmark native proof must also instrument `bs_obj__batch_compute_shell` with
  a fallback marker and require that marker to be absent. Add a positive native
  test proving shell computation was not called.
- Builder emits `NO_COMPILER` only for compiler discovery failure and
  `BUILD_FAILED` for compile/cache/argument failures. Tests preserve stderr and
  skip only on `NO_COMPILER`; use a restricted compiler-less PATH for the skip
  case and treat `CC=false` as build failure.
- C reader returns 3 on `ferror(stdin)` after header/count/record/trailing reads;
  `--version` checks stdout errors. Add directory-stdin and partial-read-error
  regressions where feasible.
- Strip all leading zeroes in one POSIX parameter-expansion operation; add a
  large-leading-zero bounded-time regression.
- Reject relative `BS_CACHE_DIR` explicitly; use private `mktemp` staging for
  builds and include resolved compiler path/full version in the cache key.
- Narrow the atomicity DocBlock to validation/computation errors; normal
  `object::set` semantics apply once application starts.

## Completion gate

The feature is complete only when Tasks 1–4 are committed, the benchmark has
identical shell/native checksums, the full suite is green, and a fresh reviewer
confirms there are no Critical or Important findings.
