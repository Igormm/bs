#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testpagerunit.sh — Unit tests for lib/util/pager.sh
# tests/unit/testpagerunit.sh — Модульные тесты lib/util/pager.sh

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
export BS_ROOT="${BS_PROJECT_ROOT}"
export BS_HOME="${BS_PROJECT_ROOT}"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"

load "lib/util/pager"

test_pager_pick_pager_wins() {
    PAGER_RESOLVED=""
    PAGER="cat"
    pager::pick
    testframework::assert_equal "cat" "${PAGER_RESOLVED}" "PAGER env is honoured"
}

test_pager_pick_fallback_less() {
    PAGER_RESOLVED=""
    PAGER=""
    pager::pick
    testframework::assert_equal "less" "${PAGER_RESOLVED}" "less is the fallback when PAGER is unset"
}

test_pager_pick_skips_missing() {
    PAGER_RESOLVED=""
    PAGER="/no/such/binary"
    pager::pick
    testframework::assert_equal "less" "${PAGER_RESOLVED}" "missing user choice is skipped, less kicks in"
}

test_pager_pick_exit_code_when_found() {
    PAGER_RESOLVED=""
    PAGER=""
    pager::pick
    testframework::assert_equal "0" "$?" "rc is 0 when something is found"
}

main() {
    print_header "pager.sh Unit Tests / Модульные тесты pager.sh"

    testframework::init

    testframework::section "pager::pick / Подбор пейджера"
    test_pager_pick_pager_wins
    test_pager_pick_fallback_less
    test_pager_pick_skips_missing
    test_pager_pick_exit_code_when_found

    testframework::summary
}

main "$@"
