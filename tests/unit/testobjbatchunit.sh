#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testobjbatchunit.sh — object::batch_add: shell/native backends, safe fallback, atomic validation, overflow, nested watchers
# tests/unit/testobjbatchunit.sh — object::batch_add: shell/нативный backend, безопасный фолбэк, атомарная проверка, переполнение, вложенные наблюдатели

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

export BS_SILENT=1
export BS_HOME="${BS_PROJECT_ROOT}"
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"

load "core/object"

T=""
OBJ_BUILD_RC=0
OBJ_BUILD_BACKEND=""
OBJ_BUILD_ERR=""
OBJ_BUILD_NO_COMPILER=0

build_obj_backend() {
    OBJ_BUILD_RC=0
    OBJ_BUILD_BACKEND=""
    OBJ_BUILD_ERR="${T}/obj-builder.stderr"
    OBJ_BUILD_NO_COMPILER=0
    OBJ_BUILD_BACKEND="$(sh "${BS_PROJECT_ROOT}/scripts/build_obj_helper.sh" 2>"${OBJ_BUILD_ERR}")" || OBJ_BUILD_RC=$?
    cat "${OBJ_BUILD_ERR}" >&2
    if grep -q '^NO_COMPILER:' "${OBJ_BUILD_ERR}"; then OBJ_BUILD_NO_COMPILER=1; fi
    return "${OBJ_BUILD_RC}"
}

require_obj_backend() {
    local label="$1"
    if build_obj_backend; then return 0; fi
    if [[ "${OBJ_BUILD_NO_COMPILER}" == 1 ]]; then
        testframework::skip "$label" "NO_COMPILER: no C compiler / нет компилятора"
    else
        testframework::assert_equal "0" "${OBJ_BUILD_RC}" "$label: helper build succeeds or reports NO_COMPILER"
    fi
    return 1
}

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

duplicate_shell_watch() {
    duplicate_shell_watches=$((duplicate_shell_watches + 1))
}

test_batch_rejects_duplicate_ids_atomically() {
    unset BS_OBJ_BACKEND
    duplicate_shell_watches=0
    object::class batch_duplicate
    object::field batch_duplicate n 1
    object::watch batch_duplicate n duplicate_shell_watch
    object::new_to a batch_duplicate
    local rc=0
    object::batch_add n 1 "$a" "$a" 2>/dev/null || rc=$?
    testframework::assert_equal "2" "$rc" "duplicate IDs are rejected"
    testframework::assert_equal "1" "$(object::get "$a" n)" "duplicate batch leaves the value unchanged"
    testframework::assert_equal "0" "$duplicate_shell_watches" "duplicate batch fires no watcher transition"
}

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

# Наблюдатель вкладывает один batch_add, когда внешняя запись даёт значение 2.
# Одноразовый guard гарантирует ровно один вложенный вызов. Внешняя дельта 2.
# The watcher nests one batch_add when the outer write produces value 2; a one-shot
# guard guarantees exactly one nested call. Outer delta 2.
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

# Вложенный batch с отрицательной дельтой проверяет, что вычитание не портит
# модульную глубину __bs_obj_d (иначе вложенность ломается в strict mode).
# A nested batch with a negative delta proves subtraction does not clobber the
# module-wide depth __bs_obj_d (otherwise nesting breaks under strict mode).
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

# Наблюдатель пишет ID:НОВОЕ; порядок строк — порядок применения, значения — новые.
# The watcher logs ID:NEW; line order is the apply order, values are the new ones.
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

# Наблюдатель игнорирует провал вложенного batch: внешний не должен наследовать
# его ненулевой статус, если все внешние значения применены.
# The watcher ignores a failing nested batch: the outer must not inherit its
# non-zero status when every outer value was applied.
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

test_native_batch_matches_shell() {
    local backend
    require_obj_backend "native obj batch" || return 0
    backend="${OBJ_BUILD_BACKEND}"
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

    local native_result shell_result
    native_result="$(object::get "$a" n):$(object::get "$b" n)"
    unset BS_OBJ_BACKEND
    object::class native_batch_shell
    object::field native_batch_shell n 0
    object::new_to shell_a native_batch_shell n=10
    object::new_to shell_b native_batch_shell n=-10
    object::batch_add n 9223372036854775797 "$shell_a"
    object::batch_add n -9223372036854775798 "$shell_b"
    shell_result="$(object::get "$shell_a" n):$(object::get "$shell_b" n)"
    testframework::assert_equal "$shell_result" "$native_result" "native and shell results match"
}

# Фейковый backend — shell-скрипт, компилятор не нужен / The fake backend is a
# shell script; no C compiler is required.
test_native_failure_falls_back() {
    local bad rc=0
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
    unset BS_OBJ_BACKEND
}

test_native_backend_is_invoked() {
    local backend wrapper
    require_obj_backend "native obj invocation" || return 0
    backend="${OBJ_BUILD_BACKEND}"
    wrapper="${T}/obj-wrapper"
    : > "${T}/obj.calls"
    : > "${T}/obj.commands"
    printf '#!/bin/sh\nprintf "%%s\\n" "${1-}" >> "%s"\nif [ "$1" = add ]; then printf "called\\n" >> "%s"; fi\nexec "%s" "$@"\n' \
        "${T}/obj.commands" "${T}/obj.calls" "$backend" > "$wrapper"
    chmod +x "$wrapper"
    export BS_OBJ_BACKEND="$wrapper"
    object::class native_invocation
    object::field native_invocation n 1
    object::new_to a native_invocation
    object::batch_add n 1 "$a"
    testframework::assert_equal "1" "$(wc -l < "${T}/obj.calls")" "native helper invoked exactly once"
    testframework::assert_equal "add" "$(cat "${T}/obj.commands")" "native batch has no version handshake"
    testframework::assert_equal "2" "$(object::get "$a" n)" "native helper result applied"
    unset BS_OBJ_BACKEND
}

duplicate_native_watch() {
    duplicate_native_watches=$((duplicate_native_watches + 1))
}

test_native_duplicate_ids_rejected_before_compute() {
    local backend wrapper rc=0
    require_obj_backend "native duplicate-ID rejection" || return 0
    backend="${OBJ_BUILD_BACKEND}"
    wrapper="${T}/duplicate-obj-wrapper"
    : > "${T}/duplicate.calls"
    : > "${T}/duplicate.computes"
    printf '#!/bin/sh\nprintf "called\\n" >> "%s"\nexec "%s" "$@"\n' \
        "${T}/duplicate.calls" "$backend" > "$wrapper"
    chmod +x "$wrapper"
    export BS_OBJ_BACKEND="$wrapper"
    (
        original="$(declare -f bs_obj__batch_compute_shell)"
        original="${original/bs_obj__batch_compute_shell/bs_obj__batch_compute_shell_original}"
        eval "$original"
        # Вызывается косвенно через object::batch_add / Invoked indirectly through object::batch_add
        # shellcheck disable=SC2329
        bs_obj__batch_compute_shell() {
            printf 'called\n' >> "${T}/duplicate.computes"
            bs_obj__batch_compute_shell_original
        }
        duplicate_native_watches=0
        object::class native_duplicate
        object::field native_duplicate n 1
        object::watch native_duplicate n duplicate_native_watch
        object::new_to a native_duplicate
        object::batch_add n 1 "$a" "$a" 2>/dev/null || rc=$?
        printf '%s|%s|%s\n' "$rc" "$(object::get "$a" n)" "$duplicate_native_watches" \
            > "${T}/duplicate.result"
    )
    testframework::assert_equal "2|1|0" "$(<"${T}/duplicate.result")" \
        "native duplicate batch is rejected before computation or application"
    testframework::assert_command "[[ ! -s '${T}/duplicate.calls' ]]" "duplicate batch never invokes the helper"
    testframework::assert_command "[[ ! -s '${T}/duplicate.computes' ]]" "duplicate batch never invokes shell computation"
    unset BS_OBJ_BACKEND
}

native_fallback_watch() {
    printf '%s:%s\n' "$1" "$4" >> "$native_fallback_log"
}

# Каждый сценарий отказа идёт в отдельной подоболочке: monkey-patch.shell-вычислителя
# и его восстановление не нужны — подоболочка изолирует подмену детерминированно.
# Each failure scenario runs in its own subshell: the shell-computation monkey-patch
# needs no restoration — the subshell isolates it deterministically.
test_native_failure_classes_fall_back_once() {
    local native_case native_body native_backend native_result subrc
    local rc id value writes computes stderr
    object::class native_failure_class
    object::field native_failure_class n 4
    object::watch native_failure_class n native_fallback_watch

    for native_case in nonzero protocol malformed no_newline blank extra oversized out_of_range; do
        case "$native_case" in
            nonzero) native_body="printf 'helper diagnostic\\n' >&2; exit 9" ;;
            protocol) native_body="printf 'obj 99\\n'" ;;
            malformed) native_body="printf 'not-an-integer\\n'" ;;
            no_newline) native_body="printf '7'" ;;
            blank) native_body="printf '7\\n\\n'" ;;
            extra) native_body="printf '7\\n8\\n'" ;;
            oversized) native_body="printf '1234567890123456789012\\n'" ;;
            out_of_range) native_body="printf '9223372036854775808\\n'" ;;
        esac
        native_backend="${T}/native-${native_case}"
        printf '#!/bin/sh\n%s\n' "$native_body" > "$native_backend"
        chmod +x "$native_backend"
        native_result="${T}/native-${native_case}.result"
        subrc=0
        (
            BS_OBJ_BACKEND="$native_backend"
            native_fallback_log="${T}/native-${native_case}.writes"
            native_fallback_compute_log="${T}/native-${native_case}.computes"
            : > "$native_fallback_log"
            : > "$native_fallback_compute_log"
            # Пометить настоящий shell-вычислитель, чтобы одинаковый правильный
            # результат не скрыл ошибочно принятый плохой кадр.
            # Mark the real shell computation so a matching value cannot hide a
            # malformed frame that was wrongly accepted.
            original="$(declare -f bs_obj__batch_compute_shell)"
            original="${original/bs_obj__batch_compute_shell/bs_obj__batch_compute_shell_original}"
            eval "$original"
            bs_obj__batch_compute_shell() {
                printf 'called\n' >> "$native_fallback_compute_log"
                bs_obj__batch_compute_shell_original
            }
            object::new_to a native_failure_class
            rc=0
            object::batch_add n 3 "$a" 2> "${T}/native-${native_case}.stderr" || rc=$?
            printf '%s|%s|%s|%s|%s|%s\n' "$rc" "$a" "$(object::get "$a" n)" \
                "$(cat "$native_fallback_log")" "$(cat "$native_fallback_compute_log")" \
                "$(cat "${T}/native-${native_case}.stderr")" > "$native_result"
        ) || subrc=$?
        testframework::assert_equal "0" "$subrc" "$native_case scenario completes"
        IFS='|' read -r rc id value writes computes stderr < "$native_result"
        testframework::assert_equal "0" "$rc" "$native_case falls back with shell status"
        testframework::assert_equal "7" "$value" "$native_case fallback result"
        testframework::assert_equal "called" "$computes" "$native_case recomputes through shell"
        testframework::assert_equal "${id}:7" "$writes" "$native_case applies exactly once"
        testframework::assert_equal "" "$stderr" "$native_case helper stderr is suppressed"
    done
}

# Регрессия: stdout helper'а — данные, а не код. Фейковый backend печатает
# литерал $(touch MARKER); маркер не должен появиться, фолбэк применяет shell-значение.
# Regression: helper stdout is data, not code. The fake backend prints the literal
# $(touch MARKER); the marker must not appear and fallback applies the shell value.
test_native_stdout_is_not_executed() {
    local backend marker rc=0
    backend="${T}/inject-obj"
    marker="${T}/inject-marker"
    printf '#!/bin/sh\nprintf '\''%%s\\n'\'' '\''$(touch %s)'\''\n' "$marker" > "$backend"
    chmod +x "$backend"
    export BS_OBJ_BACKEND="$backend"
    object::class native_injection
    object::field native_injection n 4
    object::new_to a native_injection
    object::batch_add n 3 "$a" || rc=$?
    testframework::assert_equal "0" "$rc" "injection helper falls back with shell status"
    testframework::assert_equal "7" "$(object::get "$a" n)" "injection fallback result"
    testframework::assert_false "[ -e '${marker}' ]" "helper stdout is never executed"
    unset BS_OBJ_BACKEND
}

# Регрессия: Bash-helper экспортирует SHELLOPTS, печатает мусор и падает;
# errexit вызывающей оболочки должен остаться включённым.
# Regression: a Bash helper exports SHELLOPTS, prints garbage and fails; the
# caller's errexit must stay enabled.
test_native_shellopts_cannot_disable_errexit() {
    local backend rc=0 errexit_state=off
    backend="${T}/shellopts-obj"
    printf '#!/usr/bin/env bash\nexport SHELLOPTS\nprintf "not-an-integer\\n"\nexit 9\n' > "$backend"
    chmod +x "$backend"
    export BS_OBJ_BACKEND="$backend"
    object::class native_shellopts
    object::field native_shellopts n 4
    object::new_to a native_shellopts
    object::batch_add n 3 "$a" || rc=$?
    testframework::assert_equal "0" "$rc" "SHELLOPTS helper falls back with shell status"
    testframework::assert_equal "7" "$(object::get "$a" n)" "SHELLOPTS fallback result"
    case "$-" in *e*) errexit_state=on ;; esac
    testframework::assert_equal "on" "$errexit_state" "caller errexit remains enabled"
    unset BS_OBJ_BACKEND
}

# Регрессия: фейковый helper пытается выдать >21 MiB на один объект. Ограниченный
# захват (head -c) останавливает его по SIGPIPE задолго до конца потока; маркер
# завершения не создаётся, фолбэк применяет shell-значение без буферизации всего вывода.
# Regression: a fake helper tries to emit >21 MiB for one record. The bounded
# capture (head -c) stops it via SIGPIPE long before the stream ends; the completion
# marker is never created and fallback applies the shell value without buffering it all.
test_native_oversized_output_is_bounded() {
    local backend done_marker rc=0
    command -v head >/dev/null 2>&1 || {
        testframework::skip "native obj output bound" "no POSIX head / нет POSIX head"
        return 0
    }
    backend="${T}/flood-obj"
    done_marker="${T}/flood-complete"
    printf '#!/bin/sh\nchunk=$(printf "%%010240d" 0)\ni=0\nwhile [ "$i" -lt 2200 ]; do\nprintf "%%s" "$chunk"\ni=$((i + 1))\ndone\nprintf "done\\n" > "%s"\n' \
        "$done_marker" > "$backend"
    chmod +x "$backend"
    export BS_OBJ_BACKEND="$backend"
    object::class native_flood
    object::field native_flood n 4
    object::new_to a native_flood
    object::batch_add n 3 "$a" || rc=$?
    testframework::assert_equal "0" "$rc" "flood helper falls back with shell status"
    testframework::assert_equal "7" "$(object::get "$a" n)" "flood fallback result"
    testframework::assert_false "[ -e '${done_marker}' ]" "oversized stream is cut before completion"
    unset BS_OBJ_BACKEND
}

test_native_overflow_falls_back() {
    local backend rc=0
    require_obj_backend "native obj overflow" || return 0
    backend="${OBJ_BUILD_BACKEND}"
    export BS_OBJ_BACKEND="$backend"
    object::class native_overflow
    object::field native_overflow n 0
    object::new_to a native_overflow n=9223372036854775807
    object::batch_add n 1 "$a" || rc=$?
    testframework::assert_equal "2" "$rc" "native overflow returns the shell error status"
    testframework::assert_equal "9223372036854775807" "$(object::get "$a" n)" "native overflow leaves object unchanged"
    unset BS_OBJ_BACKEND
}

test_integer_helper_rejects_bad_input() {
    local bad rc
    for bad in '' abc 1x ++1 --1 + -; do
        rc=0
        bs_obj__add_i64 "$bad" 0 2>/dev/null || rc=$?
        testframework::assert_equal "2" "$rc" "invalid integer operand rejected: $bad"
    done
}

main() {
    T="$(mktemp -d)"
    testframework::section "Backend / Backend"; test_backend_shell
    testframework::section "Batch add (shell) / Пакетное сложение (shell)"; test_batch_add_shell
    testframework::section "Atomic validation / Атомарная проверка"; test_batch_atomic_validation
    testframework::section "Duplicate IDs / Повторные ID"; test_batch_rejects_duplicate_ids_atomically
    testframework::section "Unsupported fields / Неподдерживаемые поля"; test_batch_rejects_unsupported_fields
    testframework::section "Bad numbers / Плохие числа"; test_batch_rejects_bad_numbers_atomically
    testframework::section "Nested watcher / Вложенный наблюдатель"; test_batch_nested_watcher
    testframework::section "Nested watcher failure / Провал вложенного наблюдателя"; test_batch_nested_watcher_failure
    testframework::section "Nested mixed sign / Вложенный разные знаки"; test_batch_nested_mixed_sign
    testframework::section "Watcher order / Порядок наблюдателей"; test_batch_watcher_order
    testframework::section "Negative zero / Отрицательный ноль"; test_batch_negative_zero
    testframework::section "Native batch / Нативный batch"; test_native_batch_matches_shell
    testframework::section "Native invocation / Вызов нативного backend"; test_native_backend_is_invoked
    testframework::section "Native duplicate IDs / Повторные ID в native"; test_native_duplicate_ids_rejected_before_compute
    testframework::section "Native failure fallback / Фолбэк при отказе"; test_native_failure_falls_back
    testframework::section "Native failure classes / Классы отказов"; test_native_failure_classes_fall_back_once
    testframework::section "Native stdout injection / Инъекция через stdout"; test_native_stdout_is_not_executed
    testframework::section "Native SHELLOPTS leak / Утечка SHELLOPTS"; test_native_shellopts_cannot_disable_errexit
    testframework::section "Native output bound / Граница вывода"; test_native_oversized_output_is_bounded
    testframework::section "Native overflow / Нативное переполнение"; test_native_overflow_falls_back
    testframework::section "Integer helper bad input / Плохой вход целого помощника"; test_integer_helper_rejects_bad_input
    rm -rf "${T:?}"
    testframework::summary
}

main "$@"