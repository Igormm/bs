#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testobjhelperunit.sh — the OBJ1 batch-add protocol of the optional C helper libexec/obj.c
# tests/unit/testobjhelperunit.sh — протокол пакетного сложения OBJ1 опционального C-хелпера libexec/obj.c
#
# The helper is OPTIONAL: without a C compiler the builder exits 1 and the protocol
# cases are skipped — the shell object model never needs the helper to work.
# Хелпер ОПЦИОНАЛЕН: без C-компилятора сборщик завершается с 1, и проверки протокола
# пропускаются — объектная модель shell работает и без хелпера.

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
readonly SRC="${BS_PROJECT_ROOT}/libexec/obj.c"
readonly BUILD="${BS_PROJECT_ROOT}/scripts/build_obj_helper.sh"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

T=""
OBJ=""

eq() { testframework::assert_equal "$1" "$2" "$3" || true; }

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

test_input_limit() {
    local rc=0 size
    # 140000 записей × 127-байтовые строки ≈ 17,0 МиБ > бюджета 16 МиБ; каждая запись
    # сама по себе корректна («0» + 124 нулевые цифры), отказ возможен только по размеру.
    # Строка целиком помещается в fgets-буфер: 126 символов + \n = 127 байт.
    # 140000 records × 127-byte lines ≈ 17.0 MiB > the 16 MiB budget; every record is
    # individually valid ("0" + 124 zero digits), so only the size limit can reject.
    # A full line fits the fgets buffer: 126 chars + \n = 127 bytes.
    { printf 'OBJ1\n140000\n'; awk 'BEGIN{z=sprintf("%0124d",0); for(i=0;i<140000;i++) print "0 " z}'; } > "${T}/big.in"
    size="$(wc -c < "${T}/big.in")"
    testframework::assert_command "[[ ${size} -gt 16777216 ]]" "oversized input really exceeds 16 MiB"
    "$OBJ" add < "${T}/big.in" > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "input over 16 MiB rejected"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on oversized input"
    rm -f "${T}/big.in"
}

test_large_valid_batch() {
    local rc=0
    # Граничная проверка: большой, но допустимый пакет (< 16 МиБ) проходит целиком.
    # Boundary guard: a large but allowed batch (< 16 MiB) passes as a whole.
    { printf 'OBJ1\n100000\n'; awk 'BEGIN{for(i=0;i<100000;i++) print "0 0"}'; } > "${T}/large.in"
    "$OBJ" add < "${T}/large.in" > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "0" "$rc" "large batch under the limit accepted"
    testframework::assert_equal "100000" "$(wc -l < "${T}/out")" "one result per record"
    testframework::assert_equal "" "$(tr -d '0\n' < "${T}/out")" "every result is zero"
    rm -f "${T}/large.in"
}

test_trailing_input() {
    local input rc
    for input in \
        $'OBJ1\n1\n1 2\n3\n' \
        $'OBJ1\n1\n1 2\n\n' \
        $'OBJ1\n1\n1 2\nx' \
        $'OBJ1\n1\n1 2\n ' \
        $'OBJ1\n0\n1 2\n'
    do
        rc="$(run_obj "$input")"
        testframework::assert_equal "2" "$rc" "trailing input rejected"
        testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on trailing input"
    done
}

test_nul_bytes() {
    local rc size
    # NUL нельзя хранить в переменной bash — printf '\000' пишет его прямо в stdin.
    # A NUL cannot live in a bash variable — printf '\000' writes it straight to stdin.
    rc=0
    printf 'OBJ1\000X\n1\n1 2\n' | "$OBJ" add > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "NUL in header rejected"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on NUL header"
    rc=0
    printf 'OBJ1\n1\000\n1 2\n' | "$OBJ" add > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "NUL in count rejected"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on NUL count"
    rc=0
    printf 'OBJ1\n1\n1 2\0XYZ' | "$OBJ" add > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "NUL inside the final record rejected"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on NUL record"
    rc=0
    printf 'OBJ1\n1\n1 2\0\n' | "$OBJ" add > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "NUL mid-record with newline rejected"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on NUL mid-record"
    rc=0
    printf 'OBJ1\n1\n1 2\n\0' | "$OBJ" add > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "trailing NUL after the batch rejected"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on trailing NUL"
    # Раздутый NUL-байтами вход > 16 МиБ: 140000 × 127 байт = 17 780 012 с заголовком;
    # каждый NUL невидим для strlen, но обязан считаться бюджетом и отвергаться.
    # NUL-inflated input > 16 MiB: 140000 × 127 bytes = 17,780,012 with the header;
    # every NUL is invisible to strlen but must count against the budget and reject.
    { printf 'OBJ1\n140000\n'; awk 'BEGIN{z=sprintf("%0122d",0); for(i=0;i<140000;i++) print "0 0X" z}'; } | tr 'X' '\000' > "${T}/nul.in"
    size="$(wc -c < "${T}/nul.in")"
    testframework::assert_command "[[ ${size} -gt 16777216 ]]" "NUL-inflated input really exceeds 16 MiB"
    rc=0
    "$OBJ" add < "${T}/nul.in" > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "NUL-inflated oversized input rejected"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "no partial stdout on NUL-inflated input"
    rm -f "${T}/nul.in"
}

test_builder_no_compiler() {
    local out sh_bin
    sh_bin="$(command -v sh)"
    out="$(env -i PATH= CC=/nonexistent "${sh_bin}" "${BUILD}" 2>&1 || true)"
    eq "1" "$(printf '%s\n' "${out}" | grep -c 'no C compiler')" "the build script reports no compiler honestly"
}

main() {
    T="$(mktemp -d)"
    print_header "obj helper protocol / Протокол obj-хелпера"
    testframework::section "Artifacts / Артефакты"
    testframework::assert_file_exists "${SRC}" "libexec/obj.c exists" || true
    testframework::assert_file_exists "${BUILD}" "builder script exists" || true
    OBJ="$(sh "${BUILD}" --check 2>/dev/null || true)"
    if [[ -z "${OBJ}" || ! -x "${OBJ}" ]]; then
        testframework::skip "the OBJ1 protocol cases" "no C compiler (cc/gcc/clang) or the helper did not build"
    else
        testframework::assert_command "[[ '${OBJ}' = /* ]]" "builder prints an absolute path" || true
        testframework::section "Version / Версия"; test_version || true
        testframework::section "Valid batch / Корректный пакет"; test_add || true
        testframework::section "Rejections / Отказы"; test_rejections || true
        testframework::section "Input limit / Лимит входа"; test_input_limit || true
        testframework::section "Large valid batch / Большой корректный пакет"; test_large_valid_batch || true
        testframework::section "Trailing input / Хвостовые байты"; test_trailing_input || true
        testframework::section "NUL bytes / NUL-байты"; test_nul_bytes || true
    fi
    testframework::section "Builder fallback / Фолбэк сборщика"; test_builder_no_compiler
    rm -rf "${T:?}"
    testframework::summary
}

main "$@"