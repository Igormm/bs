#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testobjbatchunit.sh — object::batch_add shell fallback: backend selection, atomic validation, overflow, nested watchers
# tests/unit/testobjbatchunit.sh — object::batch_add (shell): выбор backend, атомарная проверка, переполнение, вложенные наблюдатели

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

export BS_SILENT=1
export BS_HOME="${BS_PROJECT_ROOT}"
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"

load "core/object"

T=""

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
    testframework::section "Unsupported fields / Неподдерживаемые поля"; test_batch_rejects_unsupported_fields
    testframework::section "Bad numbers / Плохие числа"; test_batch_rejects_bad_numbers_atomically
    testframework::section "Nested watcher / Вложенный наблюдатель"; test_batch_nested_watcher
    testframework::section "Nested watcher failure / Провал вложенного наблюдателя"; test_batch_nested_watcher_failure
    testframework::section "Nested mixed sign / Вложенный разные знаки"; test_batch_nested_mixed_sign
    testframework::section "Watcher order / Порядок наблюдателей"; test_batch_watcher_order
    testframework::section "Negative zero / Отрицательный ноль"; test_batch_negative_zero
    testframework::section "Integer helper bad input / Плохой вход целого помощника"; test_integer_helper_rejects_bad_input
    rm -rf "${T:?}"
    testframework::summary
}

main "$@"