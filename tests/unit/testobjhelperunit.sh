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

test_stdin_io_errors() {
    local rc=0
    "$OBJ" add < "${T}" > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "3" "$rc" "directory stdin is an I/O error"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "stdin error emits no partial stdout"
    testframework::assert_command "grep -Fq 'stdin read error' '${T}/err'" "stdin error is diagnosed"
}

test_stdout_io_error() {
    local rc=0
    [[ -e /dev/full ]] || {
        testframework::skip "stdout write-error regression" "/dev/full is unavailable"
        return 0
    }
    "$OBJ" --version > /dev/full 2> "${T}/err" || rc=$?
    testframework::assert_equal "3" "$rc" "--version reports stdout write failure"
    testframework::assert_command "grep -Fq 'stdout write error' '${T}/err'" "stdout error is diagnosed"
    rc=0
    printf 'OBJ1\n1\n1 2\n' | "$OBJ" add > /dev/full 2> "${T}/err" || rc=$?
    testframework::assert_equal "3" "$rc" "batch reports stdout write failure"
}

test_partial_stdin_read_errors() {
    local cc="" candidate limit rc
    for candidate in cc gcc clang; do
        if command -v "${candidate}" >/dev/null 2>&1; then cc="${candidate}"; break; fi
    done
    [[ -n "${cc}" ]] || {
        testframework::skip "partial stdin read-error injection" "no C compiler for LD_PRELOAD probe"
        return 0
    }
    cat > "${T}/read_error.c" <<'EOF'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

int fgetc(FILE *stream) {
    static int (*next_fgetc)(FILE *);
    static size_t used;
    const char *text;
    size_t limit;
    if (!next_fgetc) next_fgetc = (int (*)(FILE *))dlsym(RTLD_NEXT, "fgetc");
    if (stream != stdin || !(text = getenv("OBJ_READ_LIMIT"))) return next_fgetc(stream);
    limit = (size_t)strtoul(text, NULL, 10);
    if (used >= limit) {
        stream->_flags |= _IO_ERR_SEEN;
        errno = EIO;
        return EOF;
    }
    used++;
    return next_fgetc(stream);
}
EOF
    if ! "${cc}" -shared -fPIC -o "${T}/read_error.so" "${T}/read_error.c" -ldl 2>"${T}/shim.err"; then
        cat "${T}/shim.err" >&2
        testframework::skip "partial stdin read-error injection" "platform cannot build the LD_PRELOAD shim"
        return 0
    fi
    for limit in 2 6 10 7; do
        case "$limit" in
            2) printf 'OB' > "${T}/partial.in" ;;
            6) printf 'OBJ1\n1' > "${T}/partial.in" ;;
            10) printf 'OBJ1\n1\n1 2' > "${T}/partial.in" ;;
            7) printf 'OBJ1\n0\n' > "${T}/partial.in" ;;
        esac
        rc=0
        OBJ_READ_LIMIT="${limit}" LD_PRELOAD="${T}/read_error.so" \
            "$OBJ" add < "${T}/partial.in" > "${T}/out" 2> "${T}/err" || rc=$?
        testframework::assert_equal "3" "$rc" "read error after ${limit} bytes propagates through parsing"
        testframework::assert_command "[[ ! -s '${T}/out' ]]" "read error after ${limit} bytes emits no stdout"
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

BUILD_RC=0
BUILD_BACKEND=""
BUILD_ERR=""
BUILD_NO_COMPILER=0

build_helper_for_tests() {
    BUILD_RC=0
    BUILD_BACKEND=""
    BUILD_ERR="${T}/builder.stderr"
    BUILD_NO_COMPILER=0
    BUILD_BACKEND="$(sh "${BUILD}" --check 2>"${BUILD_ERR}")" || BUILD_RC=$?
    cat "${BUILD_ERR}" >&2
    if grep -q '^NO_COMPILER:' "${BUILD_ERR}"; then BUILD_NO_COMPILER=1; fi
    return "${BUILD_RC}"
}

make_fake_cc() {
    local dir="$1"
    if [[ -z "${FAKE_CC_OUTPUT_LOG:-}" ]]; then
        export FAKE_CC_OUTPUT_LOG="${T}/fake-cc.outputs"
        : > "${FAKE_CC_OUTPUT_LOG}"
    fi
    mkdir -p "${dir}"
    cat > "${dir}/cc" <<'EOF'
#!/bin/sh
if [ "${1-}" = --version ]; then
    printf 'fake cc 1\n%s\n' "${FAKE_CC_SECOND_VERSION:-stable}"
    exit 0
fi
out=''
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) shift; out=$1 ;;
    esac
    shift
done
[ -n "$out" ] || exit 2
printf '#!/bin/sh\nprintf "fake obj\\n"\n' > "$out"
printf '%s\n' "$out" >> "${FAKE_CC_OUTPUT_LOG:?}"
if [ "${FAKE_CC_FAIL_COMPILE:-0}" = 1 ]; then
    printf 'fake compiler failure\n' >&2
    exit 1
fi
exit 0
EOF
    chmod +x "${dir}/cc"
}

test_builder_no_compiler() {
    local sh_bin rc=0
    sh_bin="$(command -v sh)"
    mkdir -p "${T}/empty-bin"
    env -i PATH="${T}/empty-bin" HOME="${T}/home" CC=/nonexistent \
        "${sh_bin}" "${BUILD}" > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "1" "$rc" "compiler discovery failure status"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "compiler discovery failure prints no path"
    testframework::assert_command "grep -q '^NO_COMPILER:' '${T}/err'" "only compiler discovery uses NO_COMPILER"
    testframework::assert_command "! grep -q '^BUILD_FAILED:' '${T}/err'" "no-compiler is not a build failure"
}

test_builder_explicit_cc_failure() {
    local rc=0
    env CC=false BS_CACHE_DIR="${T}/false-cache" \
        sh "${BUILD}" > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "1" "$rc" "explicit failing CC is a build failure"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "failing CC prints no binary path"
    testframework::assert_command "grep -q '^BUILD_FAILED:' '${T}/err'" "failing CC uses BUILD_FAILED"
    testframework::assert_command "! grep -q '^NO_COMPILER:' '${T}/err'" "failing CC is not a no-compiler skip"
}

test_builder_argument_failure() {
    local rc=0
    sh "${BUILD}" --unknown > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "2" "$rc" "unknown builder argument status"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "argument failure prints no path"
    testframework::assert_command "grep -q '^BUILD_FAILED:' '${T}/err'" "argument failure uses BUILD_FAILED"
}

test_builder_relative_cache_rejected() {
    local cc rc=0 out
    make_fake_cc "${T}/relative-cc"
    cc="${T}/relative-cc/cc"
    out="$(cd "${T}" && CC="${cc}" BS_CACHE_DIR=relative-cache sh "${BUILD}" 2>"${T}/err")" || rc=$?
    testframework::assert_equal "1" "$rc" "relative cache directory is rejected"
    testframework::assert_equal "" "${out}" "relative cache failure prints no path"
    testframework::assert_command "grep -q '^BUILD_FAILED:' '${T}/err'" "relative cache uses BUILD_FAILED"
    testframework::assert_command "grep -Fq 'absolute' '${T}/err'" "relative cache diagnostic explains the requirement"
}

test_builder_cache_failure() {
    local rc=0
    : > "${T}/cache-file"
    env CC=false BS_CACHE_DIR="${T}/cache-file" \
        sh "${BUILD}" > "${T}/out" 2> "${T}/err" || rc=$?
    testframework::assert_equal "1" "$rc" "cache creation failure status"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "cache failure prints no path"
    testframework::assert_command "grep -q '^BUILD_FAILED:' '${T}/err'" "cache failure uses BUILD_FAILED"
}

test_builder_cache_key_uses_full_version() {
    local cache cc first second rc=0
    cache="${T}/version-cache"
    make_fake_cc "${T}/version-cc"
    cc="${T}/version-cc/cc"
    first="$(CC="${cc}" BS_CACHE_DIR="${cache}" FAKE_CC_SECOND_VERSION=alpha \
        sh "${BUILD}" 2>"${T}/err")" || rc=$?
    testframework::assert_equal "0" "$rc" "first fake-compiler build succeeds"
    rc=0
    second="$(CC="${cc}" BS_CACHE_DIR="${cache}" FAKE_CC_SECOND_VERSION=beta \
        sh "${BUILD}" 2>"${T}/err")" || rc=$?
    testframework::assert_equal "0" "$rc" "second fake-compiler build succeeds"
    testframework::assert_false "[[ '${first}' == '${second}' ]]" "complete compiler version changes the cache key"
}

test_builder_cache_key_uses_compiler_path() {
    local cache first second rc=0
    cache="${T}/path-cache"
    make_fake_cc "${T}/compiler-a"
    make_fake_cc "${T}/compiler-b"
    first="$(CC="${T}/compiler-a/cc" BS_CACHE_DIR="${cache}" \
        sh "${BUILD}" 2>"${T}/err")" || rc=$?
    testframework::assert_equal "0" "$rc" "first compiler-path build succeeds"
    rc=0
    second="$(CC="${T}/compiler-b/cc" BS_CACHE_DIR="${cache}" \
        sh "${BUILD}" 2>"${T}/err")" || rc=$?
    testframework::assert_equal "0" "$rc" "second compiler-path build succeeds"
    testframework::assert_false "[[ '${first}' == '${second}' ]]" "resolved compiler path changes the cache key"
}

test_builder_private_staging_and_mode() {
    local cache cc out logged stage rc=0
    cache="${T}/staging-cache"
    make_fake_cc "${T}/staging-cc"
    cc="${T}/staging-cc/cc"
    export FAKE_CC_OUTPUT_LOG="${T}/staging.outputs"
    : > "${FAKE_CC_OUTPUT_LOG}"
    out="$(CC="${cc}" BS_CACHE_DIR="${cache}" sh "${BUILD}" 2>"${T}/err")" || rc=$?
    testframework::assert_equal "0" "$rc" "staged fake-compiler build succeeds"
    logged="$(<"${FAKE_CC_OUTPUT_LOG}")"
    stage="${logged%/*}"
    testframework::assert_command "[[ '${stage}' == '${cache}'/.obj-build.* ]]" "compiler writes inside a private mktemp directory"
    testframework::assert_false "[[ -d '${stage}' ]]" "successful build removes its staging directory"
    testframework::assert_equal "700" "$(stat -c '%a' "$out")" "installed helper mode is 0700"
}

test_builder_failure_cleans_staging() {
    local cache cc rc=0
    cache="${T}/failure-cache"
    make_fake_cc "${T}/failure-cc"
    cc="${T}/failure-cc/cc"
    export FAKE_CC_OUTPUT_LOG="${T}/failure.outputs" FAKE_CC_FAIL_COMPILE=1
    : > "${FAKE_CC_OUTPUT_LOG}"
    CC="${cc}" BS_CACHE_DIR="${cache}" sh "${BUILD}" > "${T}/out" 2> "${T}/err" || rc=$?
    unset FAKE_CC_FAIL_COMPILE
    testframework::assert_equal "1" "$rc" "fake compiler failure is propagated"
    testframework::assert_command "grep -q '^BUILD_FAILED:' '${T}/err'" "compiler failure uses BUILD_FAILED"
    testframework::assert_command "[[ ! -s '${T}/out' ]]" "compiler failure prints no path"
    testframework::assert_equal "" "$(find "${cache}" -maxdepth 1 -type d -name '.obj-build.*' -print)" \
        "failed build leaves no staging directory"
}

test_builder_failure_is_not_skip() {
    local rc=0
    CC=false build_helper_for_tests || rc=$?
    cat "${BUILD_ERR}" >&2
    testframework::assert_equal "1" "$rc" "test builder classifies explicit CC failure"
    testframework::assert_equal "0" "$BUILD_NO_COMPILER" "test builder does not classify CC=false as skippable"
    testframework::assert_equal "" "$BUILD_BACKEND" "failed test build has no backend path"
    testframework::assert_command "grep -q '^BUILD_FAILED:' '${BUILD_ERR}'" "test builder preserves machine-readable stderr"
}

main() {
    T="$(mktemp -d)"
    print_header "obj helper protocol / Протокол obj-хелпера"
    testframework::section "Artifacts / Артефакты"
    testframework::assert_file_exists "${SRC}" "libexec/obj.c exists" || true
    testframework::assert_file_exists "${BUILD}" "builder script exists" || true
    if build_helper_for_tests; then
        OBJ="${BUILD_BACKEND}"
    elif [[ "${BUILD_NO_COMPILER}" == 1 ]]; then
        testframework::skip "the OBJ1 protocol cases" "NO_COMPILER: no C compiler (cc/gcc/clang)"
        OBJ=""
    else
        testframework::assert_equal "0" "${BUILD_RC}" "helper build succeeds or reports NO_COMPILER"
        OBJ=""
    fi
    if [[ -z "${OBJ}" || ! -x "${OBJ}" ]]; then
        :
    else
        testframework::assert_command "[[ '${OBJ}' = /* ]]" "builder prints an absolute path" || true
        testframework::section "Version / Версия"; test_version || true
        testframework::section "Valid batch / Корректный пакет"; test_add || true
        testframework::section "Rejections / Отказы"; test_rejections || true
        testframework::section "Input limit / Лимит входа"; test_input_limit || true
        testframework::section "Large valid batch / Большой корректный пакет"; test_large_valid_batch || true
        testframework::section "Trailing input / Хвостовые байты"; test_trailing_input || true
        testframework::section "stdin I/O errors / Ошибки чтения stdin"; test_stdin_io_errors || true
        testframework::section "Partial stdin errors / Ошибки после частичной строки"; test_partial_stdin_read_errors || true
        testframework::section "stdout I/O error / Ошибка записи stdout"; test_stdout_io_error || true
        testframework::section "NUL bytes / NUL-байты"; test_nul_bytes || true
    fi
    testframework::section "Builder classification / Классификация сборщика"; test_builder_no_compiler || true
    testframework::section "Builder explicit CC / Явный CC"; test_builder_explicit_cc_failure || true
    testframework::section "Builder arguments / Аргументы сборщика"; test_builder_argument_failure || true
    testframework::section "Builder relative cache / Относительный кэш"; test_builder_relative_cache_rejected || true
    testframework::section "Builder cache failure / Ошибка кэша"; test_builder_cache_failure || true
    testframework::section "Builder version key / Ключ версии компилятора"; test_builder_cache_key_uses_full_version || true
    testframework::section "Builder path key / Ключ пути компилятора"; test_builder_cache_key_uses_compiler_path || true
    testframework::section "Builder private staging / Приватная staging"; test_builder_private_staging_and_mode || true
    testframework::section "Builder staging cleanup / Очистка staging"; test_builder_failure_cleans_staging || true
    testframework::section "Builder test classification / Классификация в тестах"; test_builder_failure_is_not_skip || true
    rm -rf "${T:?}"
    testframework::summary
}

main "$@"