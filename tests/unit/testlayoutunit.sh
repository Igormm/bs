#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testlayoutunit.sh — Unit tests for tui layout math
# tests/unit/testlayoutunit.sh — Модульные тесты геометрии TUI-раскладки

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
export BS_ROOT="${BS_PROJECT_ROOT}"
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

load "lib/tui/layout"

test_clamp() {
    local v
    tui::layout::clamp v 17 0 12
    testframework::assert_equal "12" "${v}" "clamp above max"
    tui::layout::clamp v -5 0 12
    testframework::assert_equal "0" "${v}" "clamp below min"
    tui::layout::clamp v 7 0 12
    testframework::assert_equal "7" "${v}" "clamp within range"
}

test_inner() {
    local v
    tui::layout::inner v "0 0 40 10"
    testframework::assert_equal "1 1 38 8" "${v}" "inner strips one-cell border"
    tui::layout::inner v "3 4 3 2"
    testframework::assert_equal "4 5 1 0" "${v}" "inner of a tiny frame keeps 1 col, floors height"
    tui::layout::inner v "0 0 2 1"
    testframework::assert_equal "1 1 0 0" "${v}" "inner of a degenerate frame floors at zero"
}

test_anchor_positions() {
    local v
    # 80x24 screen, 20x5 box
    tui::layout::anchor v "0 0 80 24" tl 20 5
    testframework::assert_equal "0 0 20 5" "${v}" "anchor tl"
    tui::layout::anchor v "0 0 80 24" tc 20 5
    testframework::assert_equal "0 30 20 5" "${v}" "anchor tc"
    tui::layout::anchor v "0 0 80 24" tr 20 5
    testframework::assert_equal "0 60 20 5" "${v}" "anchor tr"
    tui::layout::anchor v "0 0 80 24" cl 20 5
    testframework::assert_equal "9 0 20 5" "${v}" "anchor cl"
    tui::layout::anchor v "0 0 80 24" cc 20 5
    testframework::assert_equal "9 30 20 5" "${v}" "anchor cc"
    tui::layout::anchor v "0 0 80 24" cr 20 5
    testframework::assert_equal "9 60 20 5" "${v}" "anchor cr"
    tui::layout::anchor v "0 0 80 24" bl 20 5
    testframework::assert_equal "19 0 20 5" "${v}" "anchor bl"
    tui::layout::anchor v "0 0 80 24" bc 20 5
    testframework::assert_equal "19 30 20 5" "${v}" "anchor bc"
    tui::layout::anchor v "0 0 80 24" br 20 5
    testframework::assert_equal "19 60 20 5" "${v}" "anchor br"

    tui::layout::anchor v "0 0 80 24" br 20 5 2
    testframework::assert_equal "17 58 20 5" "${v}" "anchor with margin"

    local rc=0
    tui::layout::anchor v "0 0 80 24" bogus 20 5 || rc=$?
    testframework::assert_equal "1" "${rc}" "unknown position returns 1"
}

test_split() {
    local s
    tui::layout::split s "1:2" 10
    testframework::assert_equal "4 6" "${s}" "1:2 of 10 (floor + remainder to the first)"
    tui::layout::split s "1:1" 5
    testframework::assert_equal "3 2" "${s}" "1:1 of 5 gives remainder to the first"
    tui::layout::split s "1:1" 5 1
    testframework::assert_equal "2 2" "${s}" "1:1 of 5 with gap 1"
    tui::layout::split s "2:1:1" 12
    testframework::assert_equal "6 3 3" "${s}" "2:1:1 of 12"
    tui::layout::split s "1:1" 1
    testframework::assert_equal "1 0" "${s}" "total smaller than parts"
    tui::layout::split s "1:1" 0 5
    testframework::assert_equal "0 0" "${s}" "gap larger than total"
}

test_pane() {
    local v
    # vertical: top pane of 80x24 split 1:2 without gap
    tui::layout::pane v "0 0 80 24" "1:2" 0 0 v
    testframework::assert_equal "0 0 80 8" "${v}" "vpane 0 of 1:2"
    tui::layout::pane v "0 0 80 24" "1:2" 0 1 v
    testframework::assert_equal "8 0 80 16" "${v}" "vpane 1 of 1:2"
    # with gap
    tui::layout::pane v "0 0 80 24" "1:1" 2 0 v
    testframework::assert_equal "0 0 80 11" "${v}" "vpane 0 of 1:1 gap 2"
    tui::layout::pane v "0 0 80 24" "1:1" 2 1 v
    testframework::assert_equal "13 0 80 11" "${v}" "vpane 1 of 1:1 gap 2"
    # horizontal
    tui::layout::pane v "0 0 80 24" "1:3" 0 0 h
    testframework::assert_equal "0 0 20 24" "${v}" "hpane 0 of 1:3"
    tui::layout::pane v "0 0 80 24" "1:3" 0 1 h
    testframework::assert_equal "0 20 60 24" "${v}" "hpane 1 of 1:3"
    # offset parent
    tui::layout::pane v "5 10 40 12" "1:1" 0 1 v
    testframework::assert_equal "11 10 40 6" "${v}" "pane respects parent origin"
    local rc=0
    tui::layout::pane v "0 0 80 24" "1:1" 0 5 v || rc=$?
    testframework::assert_equal "1" "${rc}" "out-of-range pane index returns 1"
}

test_fit() {
    local v
    tui::layout::fit v "20 70 30 10"
    testframework::assert_equal "14 50 30 10" "${v}" "fit caps width and clamps position (80x24)"
    tui::layout::fit v "-3 -2 10 5"
    testframework::assert_equal "0 0 10 5" "${v}" "fit clamps negative origin"
    tui::layout::fit v "8 15 10 5" 10 20
    testframework::assert_equal "5 10 10 5" "${v}" "fit honors explicit screen size"
}

main() {
    testframework::section "Layout / Раскладка"
    test_clamp
    test_inner
    test_anchor_positions
    test_split
    test_pane
    test_fit

    testframework::summary
}

main "$@"