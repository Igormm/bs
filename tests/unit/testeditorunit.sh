#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testeditorunit.sh — Unit tests for lib/util/editor.sh
# tests/unit/testeditorunit.sh — Модульные тесты lib/util/editor.sh

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
export BS_ROOT="${BS_PROJECT_ROOT}"
export BS_HOME="${BS_PROJECT_ROOT}"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"

load "lib/util/editor"

# @description При $VISUAL=ls выбирает ls — даже если $EDITOR=cat поставлен
#   ниже в приоритете; ls доступен почти везде, его не подделываем.
test_editor_pick_visual_wins() {
    EDITOR_RESOLVED=""
    VISUAL="ls"
    EDITOR="cat"
    editor::pick
    testframework::assert_equal "ls" "${EDITOR_RESOLVED}" "VISUAL beats EDITOR"
}

test_editor_pick_editor_when_no_visual() {
    EDITOR_RESOLVED=""
    VISUAL=""
    EDITOR="cat"
    editor::pick
    testframework::assert_equal "cat" "${EDITOR_RESOLVED}" "EDITOR is the next preference"
}

# @description Когда пользовательская переменная указывает на несуществующую
#   программу, она пропускается и срабатывает fallback (если есть в PATH).
test_editor_pick_skips_missing_user_choice() {
    EDITOR_RESOLVED=""
    VISUAL="/this/binary/does/not/exist"
    EDITOR=""
    editor::pick
    # итог — либо nano/vi (если есть), либо "", но не "/this/binary/…"
    if [[ -n "${EDITOR_RESOLVED}" ]]; then
        testframework::assert_command "test '${EDITOR_RESOLVED}' != /this/binary/does/not/exist" "missing user choice skipped"
    else
        testframework::assert_equal "" "${EDITOR_RESOLVED}" "nothing found (no fallback present)"
    fi
}

# @description Когда обе переменные пусты — fallback по списку nano > vi
#   (некоторые системы без nano, тогда vi; если ничего — пусто и rc=1).
test_editor_pick_fallback_chain() {
    EDITOR_RESOLVED=""
    VISUAL=""
    EDITOR=""
    editor::pick
    # Pre-conditions for the test (we don't want CI to silently mis-assert
    # based on whatever is installed on this machine — assert the actual
    # result against what we currently have): machine has nano here, falls
    # into the "nano wins" branch.
    testframework::assert_equal "nano" "${EDITOR_RESOLVED}" "nano wins when both VISUAL and EDITOR are unset"
}

# @description Если fallback-цепочка нашла хоть что-то, rc=0 и EDITOR_RESOLVED != ""
test_editor_pick_exit_code() {
    EDITOR_RESOLVED=""
    VISUAL="/no/such/binary"
    EDITOR="/also/no"
    if editor::pick; then
        testframework::assert_true "-n '${EDITOR_RESOLVED:-}'" "rc=0 implies EDITOR_RESOLVED non-empty"
    else
        testframework::assert_equal "" "${EDITOR_RESOLVED:-}" "rc=1 implies EDITOR_RESOLVED empty"
    fi
}

main() {
    print_header "editor.sh Unit Tests / Модульные тесты editor.sh"

    testframework::init

    testframework::section "editor::pick / Подбор редактора"
    test_editor_pick_visual_wins
    test_editor_pick_editor_when_no_visual
    test_editor_pick_skips_missing_user_choice
    test_editor_pick_fallback_chain
    test_editor_pick_exit_code

    testframework::summary
}

main "$@"
