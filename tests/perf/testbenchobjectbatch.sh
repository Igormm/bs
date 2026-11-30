#!/usr/bin/env bs
# shellcheck shell=bash
# tests/perf/testbenchobjectbatch.sh — trust and input-bound regressions for bench-object-batch.sh
# tests/perf/testbenchobjectbatch.sh — регрессии доверия и границ входа bench-object-batch.sh

set -euo pipefail

TEST_SCRIPT_DIR="$(bs::script_dir)"
BS_PROJECT_ROOT="$(cd -- "${TEST_SCRIPT_DIR}/../.." && pwd)"
readonly TEST_SCRIPT_DIR BS_PROJECT_ROOT
readonly BENCH="${BS_PROJECT_ROOT}/tests/perf/bench-object-batch.sh"
readonly OBJ_SRC="${BS_PROJECT_ROOT}/libexec/obj.c"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

T=""
FAKE_CACHE=""
FAKE_HELPER=""
FAKE_CALLS=""
FAKE_RC=0

run_bench() {
    local rc=0
    env CC=false "${BS_PROJECT_ROOT}/bs" run "${BENCH}" "$@" > "${T}/out" 2> "${T}/err" || rc=$?
    printf '%s' "${rc}"
}

assert_rejected() {
    local label="$1" rc
    shift
    rc="$(run_bench "$@")"
    testframework::assert_equal "2" "${rc}" "${label}: rejected with E_INVALID"
    testframework::assert_command "! grep -q '^mode=' '${T}/out'" "${label}: no timing row"
}

make_path_bin() {
    local dest="$1" mode="$2" cmd path
    mkdir -p "${dest}"
    for cmd in bash sh readlink realpath dirname basename uname sed grep env mktemp date \
                chmod cat rm awk cksum mkdir mv cp sort find wc cut tr od tee cmp diff \
                timeout du stat ln id ps sleep head cc gcc clang false git; do
        case "${mode}:${cmd}" in
            no-head:head|no-compiler:cc|no-compiler:gcc|no-compiler:clang) continue ;;
        esac
        path="$(PATH=/usr/bin:/bin type -P "${cmd}" 2>/dev/null || true)"
        [[ -z "${path}" ]] || ln -sf "${path}" "${dest}/${cmd}"
    done
}

run_restricted_path() {
    local mode="$1" rc=0
    shift
    make_path_bin "${T}/${mode}-bin" "${mode}"
    /usr/bin/env -i HOME="${T}/home" PATH="${T}/${mode}-bin" \
        /bin/bash "${BS_PROJECT_ROOT}/bs" run "${BENCH}" "$@" \
        > "${T}/out" 2> "${T}/err" || rc=$?
    printf '%s' "${rc}"
}

# Тело fake-хелпера намеренно содержит литеральные $-подстановки для дочернего /bin/sh. /
# The fake-helper body intentionally contains literal $-expansions for its child /bin/sh.
# shellcheck disable=SC2016
setup_fake_helper() {
    local mode="$1" body src_sum cc_version
    FAKE_CACHE="${T}/cache-${mode}"
    FAKE_CALLS="${T}/${mode}.calls"
    mkdir -p "${FAKE_CACHE}"
    IFS=' ' read -r src_sum _ < <(cksum "${OBJ_SRC}")
    IFS=' ' read -r cc_version _ < <(printf '' | cksum)
    FAKE_HELPER="${FAKE_CACHE}/obj-1-${src_sum}-false-${cc_version}"
    case "${mode}" in
        success)
            body='printf "%s\n" "${1-}" >> "$BENCH_TEST_HELPER_CALLS"
cat >/dev/null
printf "3\n3\n"
exit 0'
            ;;
        failure)
            body='printf "%s\n" "${1-}" >> "$BENCH_TEST_HELPER_CALLS"
cat >/dev/null
printf "fake helper failure\n" >&2
exit 9'
            ;;
        mismatch)
            body='printf "%s\n" "${1-}" >> "$BENCH_TEST_HELPER_CALLS"
cat >/dev/null
printf "4\n4\n"
exit 0'
            ;;
        malformed)
            body='printf "%s\n" "${1-}" >> "$BENCH_TEST_HELPER_CALLS"
cat >/dev/null
printf "not-an-integer\n"
exit 0'
            ;;
        short)
            body='printf "%s\n" "${1-}" >> "$BENCH_TEST_HELPER_CALLS"
cat >/dev/null
printf "3\n"
exit 0'
            ;;
        no_newline)
            body='printf "%s\n" "${1-}" >> "$BENCH_TEST_HELPER_CALLS"
cat >/dev/null
printf "3\n3"
exit 0'
            ;;
        extra)
            body='printf "%s\n" "${1-}" >> "$BENCH_TEST_HELPER_CALLS"
cat >/dev/null
printf "3\n3\n3\n"
exit 0'
            ;;
    esac
    printf '#!/bin/sh\n%s\n' "${body}" > "${FAKE_HELPER}"
    chmod +x "${FAKE_HELPER}"
    : > "${FAKE_CALLS}"
}

run_fake_obj() {
    local mode="$1" count="$2" iterations="$3"
    FAKE_RC=0
    setup_fake_helper "${mode}"
    env CC=false BS_CACHE_DIR="${FAKE_CACHE}" BENCH_TEST_HELPER_CALLS="${FAKE_CALLS}" \
        "${BS_PROJECT_ROOT}/bs" run "${BENCH}" obj "${count}" "${iterations}" \
        > "${T}/out" 2> "${T}/err" || FAKE_RC=$?
}

test_empty_overflowing_and_extra_arguments() {
    testframework::section "Empty, overflow and extra args / Пустые, переполнение и лишние аргументы"
    assert_rejected "explicit empty COUNT" obj "" 1
    assert_rejected "explicit empty ITERATIONS" obj 1 ""
    assert_rejected "overflowing COUNT" obj 18446744073709551616 1
    assert_rejected "overflowing ITERATIONS" obj 1 999999999999999999999999999999
    assert_rejected "extra argument" obj 1 1 extra
}

test_canonical_bounds() {
    testframework::section "Canonical bounds / Канонические границы"
    assert_rejected "COUNT above bound" obj 1000001 1
    assert_rejected "ITERATIONS above bound" obj 1 1000001
    assert_rejected "leading zero COUNT" obj 01 1
    assert_rejected "zero COUNT" obj 0 1
    assert_rejected "negative ITERATIONS" obj 1 -1
}

test_protocol_math_and_limits() {
    local rc probe_rc=0
    testframework::section "Protocol math / Арифметика протокола"
    # Load definitions without the final main invocation / Загрузить определения без финального main
    # shellcheck disable=SC1090
    ( source <(sed '$d' "${BENCH}") ) >/dev/null 2>&1 || probe_rc=$?
    testframework::assert_equal "0" "${probe_rc}" "benchmark definitions load without executing main"
    (( probe_rc == 0 )) || return 0
    # shellcheck disable=SC1090
    source <(sed '$d' "${BENCH}")
    testframework::assert_equal "609" "$(bench_object_batch::protocol_input_bytes 100 100)" \
        "100x100 protocol byte count"
    testframework::assert_equal "40011" "$(bench_object_batch::protocol_input_bytes 10000 1)" \
        "10000x1 protocol byte count"
    testframework::assert_equal "10000013" "$(bench_object_batch::protocol_input_bytes 1000000 1000000)" \
        "maximum bounded protocol byte count"
    rc=0; bench_object_batch::check_protocol_bytes 16777216 || rc=$?
    testframework::assert_equal "0" "${rc}" "16 MiB protocol boundary accepted"
    rc=0; bench_object_batch::check_protocol_bytes 16777217 || rc=$?
    testframework::assert_equal "2" "${rc}" "protocol byte overflow rejected"
    rc=0; bench_object_batch::check_operations 9223372036854775807 || rc=$?
    testframework::assert_equal "0" "${rc}" "INT64_MAX operations accepted"
    rc=0; bench_object_batch::check_operations 9223372036854775808 || rc=$?
    testframework::assert_equal "2" "${rc}" "unrepresentable operations rejected"
    rc=0; bench_object_batch::check_checksum 6 6 || rc=$?
    testframework::assert_equal "0" "${rc}" "matching checksum accepted"
    rc=0; bench_object_batch::check_checksum 6 8 || rc=$?
    testframework::assert_equal "2" "${rc}" "checksum mismatch rejected"
}

test_maximum_inputs_reach_compiler_discovery() {
    local rc
    testframework::section "Maximum valid inputs / Максимальные корректные входы"
    rc="$(run_restricted_path no-compiler obj 1000000 1000000)"
    testframework::assert_equal "0" "${rc}" "bounded maximum inputs are accepted before compiler discovery"
    testframework::assert_command "grep -Fq 'build_obj_helper: no C compiler' '${T}/err'" \
        "real no-compiler diagnostic is preserved"
    testframework::assert_command "grep -Fq 'SKIP: no C compiler; native benchmark unavailable' '${T}/err'" \
        "compiler discovery failure is a successful skip"
}

test_missing_head_skips() {
    local rc
    testframework::section "Missing head / Нет head"
    rc="$(run_restricted_path no-head obj 1 1)"
    testframework::assert_equal "0" "${rc}" "missing head is a clear environmental skip"
    testframework::assert_command "grep -Fq 'SKIP: native benchmark requires POSIX head -c' '${T}/err'" \
        "missing-head reason is explicit"
    testframework::assert_command "! grep -q '^mode=obj ' '${T}/out'" "no unproven obj row"
}

test_successful_native_proof() {
    local rc
    testframework::section "Native proof / Доказательство нативного запуска"
    run_fake_obj success 2 3
    rc=${FAKE_RC}
    testframework::assert_equal "0" "${rc}" "proven native batch succeeds"
    testframework::assert_command "grep -Eq '^mode=obj objects=2 operations=6 internal_ms=[0-9]+ checksum=6$' '${T}/out'" \
        "native row has exact operations and checksum"
    testframework::assert_equal "add" "$(<"${FAKE_CALLS}")" "real helper receives exactly one add call"
}

test_helper_failure_has_no_obj_row() {
    local rc
    testframework::section "Helper failure / Отказ хелпера"
    run_fake_obj failure 2 3
    rc=${FAKE_RC}
    testframework::assert_equal "1" "${rc}" "helper failure fails the benchmark"
    testframework::assert_command "grep -Fq 'obj helper failed with status 9' '${T}/err'" \
        "wrapper exit status is reported"
    testframework::assert_command "! grep -q '^mode=obj ' '${T}/out'" "failed helper emits no obj timing row"
    testframework::assert_equal "add" "$(<"${FAKE_CALLS}")" "failed helper was invoked exactly once"
}

test_status_zero_malformed_stdout_has_no_row() {
    local mode rc
    testframework::section "Status-0 malformed stdout / Неверный stdout при статусе 0"
    for mode in malformed mismatch short no_newline extra; do
        run_fake_obj "${mode}" 2 3
        rc=${FAKE_RC}
        testframework::assert_equal "1" "${rc}" "${mode}: status-0 malformed output fails the benchmark"
        testframework::assert_command "grep -Fq 'native stdout proof failed' '${T}/err'" \
            "${mode}: captured stdout validation is reported"
        testframework::assert_command "! grep -q '^mode=obj ' '${T}/out'" \
            "${mode}: malformed stdout emits no obj timing row"
        testframework::assert_equal "add" "$(<"${FAKE_CALLS}")" \
            "${mode}: helper was invoked exactly once"
    done
}

test_builder_failure_preserves_stderr() {
    local rc=0
    testframework::section "Builder failure / Ошибка сборщика"
    : > "${T}/cache-file"
    env CC=false BS_CACHE_DIR="${T}/cache-file" \
        "${BS_PROJECT_ROOT}/bs" run "${BENCH}" obj 1 1 \
        > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "1" "${rc}" "cache failure is not misreported as no compiler"
    testframework::assert_command "grep -Fq 'build_obj_helper: cannot create' '${T}/err'" \
        "builder diagnostic is preserved"
    testframework::assert_command "grep -Fq 'obj helper build failed' '${T}/err'" \
        "build failure is explicit"
    testframework::assert_command "! grep -q '^mode=obj ' '${T}/out'" "build failure emits no obj row"
}

test_shell_checksum_contract() {
    local rc
    testframework::section "Shell checksum / Контрольная сумма shell"
    rc="$(run_bench shell 3 2)"
    testframework::assert_equal "0" "${rc}" "small shell benchmark succeeds"
    testframework::assert_command "grep -Eq '^mode=shell objects=3 operations=6 internal_ms=[0-9]+ checksum=6$' '${T}/out'" \
        "shell row proves COUNT times ITERATIONS checksum"
}

main() {
    T="$(mktemp -d)"
    trap 'rm -rf "${T:?}"' EXIT
    print_header "Object Batch Benchmark Regressions / Регрессии бенчмарка пакетов объектов"
    test_empty_overflowing_and_extra_arguments || true
    test_canonical_bounds || true
    test_protocol_math_and_limits || true
    test_maximum_inputs_reach_compiler_discovery || true
    test_missing_head_skips || true
    test_successful_native_proof || true
    test_helper_failure_has_no_obj_row || true
    test_status_zero_malformed_stdout_has_no_row || true
    test_builder_failure_preserves_stderr || true
    test_shell_checksum_contract || true
    testframework::summary
}

main "$@"
