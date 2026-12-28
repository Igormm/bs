#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testjournalunit.sh — Unit tests for lib/util/journal
# tests/unit/testjournalunit.sh — Модульные тесты журнала действий lib/util/journal

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

load "lib/util/journal"

# Условия assert_true вычисляются как [[ ... ]] в текущем скоупе, поэтому
# в них остаются ${var}-ссылки; литеральные кавычки/бэкшэши экранируются
# так, как их увидит eval (\" и \\).
# assert_true conditions are evaluated as [[ ... ]] in the current scope, so
# they keep ${var} references; literal quotes/backslashes are escaped the way
# eval will see them (\" and \\).

# @description Fresh isolated state per test: temp dir, XDG_STATE_HOME set,
#   BS_JOURNAL_DIR unset.
# @description Свежее изолированное окружение на тест: temp-каталог,
#   XDG_STATE_HOME задан, BS_JOURNAL_DIR снят.
journal_test_setup() {
    JOURNAL_TEST_TMP="$(mktemp -d)"
    export XDG_STATE_HOME="${JOURNAL_TEST_TMP}/state"
    unset BS_JOURNAL_DIR || true
}

journal_test_teardown() {
    rm -rf "${JOURNAL_TEST_TMP}"
    JOURNAL_TEST_TMP=""
}

# @description Run a command that may fail and print its rc (set -e safe).
# @description Запустить команду, которая может упасть, и напечатать её rc
#   (без срабатывания set -e).
journal_test_rc() {
    local rc=0
    "$@" || rc=$?
    printf '%s\n' "${rc}"
}

test_path_default() {
    journal_test_setup
    testframework::assert_equal "${XDG_STATE_HOME}/bs/journal" \
        "$(journal::dir)" "dir follows XDG_STATE_HOME"
    testframework::assert_equal "${XDG_STATE_HOME}/bs/journal/deploy.jsonl" \
        "$(journal::path deploy)" "path is <dir>/<tool>.jsonl"
    journal_test_teardown
}

test_path_override() {
    journal_test_setup
    export BS_JOURNAL_DIR="${JOURNAL_TEST_TMP}/jdir"
    testframework::assert_equal "${JOURNAL_TEST_TMP}/jdir" \
        "$(journal::dir)" "BS_JOURNAL_DIR overrides the directory"
    testframework::assert_equal "${JOURNAL_TEST_TMP}/jdir/tool.jsonl" \
        "$(journal::path tool)" "override applies to path"
    journal_test_teardown
}

test_path_invalid_tool() {
    journal_test_setup
    local bad
    for bad in "" "bad tool" "../evil" "-lead" "tool/name"; do
        testframework::assert_equal "2" \
            "$(journal_test_rc journal::path "${bad}")" \
            "path rejects tool \"${bad}\""
    done
    journal_test_teardown
}

test_default_dir_no_xdg() {
    journal_test_setup
    unset XDG_STATE_HOME || true
    export HOME="${JOURNAL_TEST_TMP}/home"
    testframework::assert_equal "${HOME}/.local/state/bs/journal" \
        "$(journal::dir)" "dir falls back to HOME/.local/state"
    journal_test_teardown
}

test_log_basic() {
    journal_test_setup
    testframework::assert_equal "0" \
        "$(journal_test_rc journal::log deploy start srv01 "v2.1.0" 0)" \
        "log succeeds"
    local file="${XDG_STATE_HOME}/bs/journal/deploy.jsonl"
    testframework::assert_file_exists "${file}" "log creates the journal file"

    local line
    line="$(head -n 1 "${file}")"
    testframework::assert_true '${line} == {*}' "line is a JSON object"
    testframework::assert_true '${line} == *\"ts\":\"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z\"*' \
        "line has a UTC ts"
    testframework::assert_true '${line} == *\"tool\":\"deploy\"*' \
        "line has tool"
    testframework::assert_true '${line} == *\"action\":\"start\"*' \
        "line has action"
    testframework::assert_true '${line} == *\"target\":\"srv01\"*' \
        "line has target"
    testframework::assert_true '${line} == *\"detail\":\"v2.1.0\"*' \
        "line has detail"
    testframework::assert_true '${line} == *\"rc\":0}' "line ends with rc:0"

    # NDJSON: файл заканчивается переводом строки
    # NDJSON: the file ends with a newline
    testframework::assert_true '-z "$(tail -c 1 "${file}")"' \
        "file ends with a newline"
    journal_test_teardown
}

test_log_appends_order() {
    journal_test_setup
    journal::log demo act one "" 0
    journal::log demo act two "" 0
    local file="${XDG_STATE_HOME}/bs/journal/demo.jsonl"
    local -a lines=()
    mapfile -t lines < "${file}"
    testframework::assert_equal "2" "${#lines[@]}" "each log appends one line"
    testframework::assert_true '${lines[0]} == *\"one\"*' \
        "first line is the first action"
    testframework::assert_true '${lines[1]} == *\"two\"*' \
        "second line is the second action"
    journal_test_teardown
}

test_log_escaping() {
    journal_test_setup
    # detail: кавычка, бэкшэш, перевод строки, таб / quote, backslash, LF, TAB
    journal::log demo act "" $'a"b\\c\nx\ty' 0
    local file="${XDG_STATE_HOME}/bs/journal/demo.jsonl"
    local -a lines=()
    mapfile -t lines < "${file}"
    testframework::assert_equal "1" "${#lines[@]}" \
        "newline/tab in detail do not split the line"
    # JSON-значение: кавычка → \", бэкшэш → \\, LF/TAB → пробел.
    # JSON value: quote → \", backslash → \\, LF/TAB → space.
    # Сверяем фиксированной строкой (grep -F), без regex- экранирования.
    # Compare with a fixed string (grep -F), no regex escaping.
    local -r expect='a\"b\\c x y'
    local ok=false
    grep -qF -- "${expect}" "${file}" && ok=true
    testframework::assert_true "${ok}" \
        "quote/backslash escaped, LF/TAB became spaces"
    journal_test_teardown
}

test_log_rc() {
    journal_test_setup
    journal::log demo act "" "" 42
    local file="${XDG_STATE_HOME}/bs/journal/demo.jsonl"
    local line
    line="$(head -n 1 "${file}")"
    testframework::assert_true '${line} == *\"rc\":42}' "rc is written"

    testframework::assert_equal "2" \
        "$(journal_test_rc journal::log demo act "" "" abc)" \
        "non-integer rc is rejected"
    local -a lines=()
    mapfile -t lines < "${file}"
    testframework::assert_equal "1" "${#lines[@]}" "rejected rc appends nothing"
    journal_test_teardown
}

test_log_requires_action() {
    journal_test_setup
    testframework::assert_equal "2" \
        "$(journal_test_rc journal::log demo)" "missing action is rejected"
    testframework::assert_equal "2" \
        "$(journal_test_rc journal::log "bad tool" act)" "bad tool is rejected"
    journal_test_teardown
}

test_log_dir_failure() {
    journal_test_setup
    # Каталог внутри обычного файла: mkdir -p обязан провалиться, даже под
    # root. Вызов не роняет процесс — только возвращает код.
    # A directory inside a regular file: mkdir -p must fail, even as root.
    # The call returns a code instead of crashing.
    local afile="${JOURNAL_TEST_TMP}/afile"
    : > "${afile}"
    export BS_JOURNAL_DIR="${afile}/sub"
    testframework::assert_equal "1" \
        "$(journal_test_rc journal::log demo act)" \
        "unwritable journal dir returns E_ERROR"
    journal_test_teardown
}

test_tail() {
    journal_test_setup
    local i
    for i in 1 2 3 4 5; do
        journal::log tailact act${i} "" "" 0
    done
    local -a lines=()
    mapfile -t lines < <(journal::tail tailact 2)
    testframework::assert_equal "2" "${#lines[@]}" "tail -n 2 returns two lines"
    testframework::assert_true '${lines[0]} == *act4*' "tail keeps order (act4)"
    testframework::assert_true '${lines[1]} == *act5*' "tail keeps order (act5)"

    mapfile -t lines < <(journal::tail tailact)
    testframework::assert_equal "5" "${#lines[@]}" "default tail returns all lines"

    mapfile -t lines < <(journal::tail nosuchtool)
    testframework::assert_equal "0" "${#lines[@]}" "missing journal is empty"
    testframework::assert_equal "0" \
        "$(journal_test_rc journal::tail nosuchtool)" "missing journal succeeds"

    testframework::assert_equal "2" \
        "$(journal_test_rc journal::tail "bad tool")" "tail rejects a bad tool"
    journal_test_teardown
}

main() {
    testframework::init "$@"

    testframework::section "Paths / Пути"
    test_path_default
    test_path_override
    test_path_invalid_tool
    test_default_dir_no_xdg

    testframework::section "Logging / Запись"
    test_log_basic
    test_log_appends_order
    test_log_escaping
    test_log_rc
    test_log_requires_action
    test_log_dir_failure

    testframework::section "Tail / Чтение"
    test_tail

    testframework::summary
}

main "$@"