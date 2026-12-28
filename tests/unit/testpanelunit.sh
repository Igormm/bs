#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testpanelunit.sh — Unit tests for lib/tui/panel focusable panels
# tests/unit/testpanelunit.sh — Модульные тесты фокусируемых панелей lib/tui/panel

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

load "lib/tui/panel"

declare -g TEST_CONTENT_FRAME=""

# @private
# Колбэк контента: запоминает фрейм и рисует текст во внутреннем углу.
# Content callback: records the frame and draws text at the inner corner.
test_panel_content_cb() {
    local -r frame="${1}"
    TEST_CONTENT_FRAME="${frame}"
    local r c w h
    IFS=' ' read -r r c w h <<< "${frame}"
    tui::put "${r}" "${c}" "hello"
}

# @description Детерминированная тема и рамка по умолчанию для тестов draw.
# Deterministic theme and default border for draw tests.
test_panel_setup_draw() {
    tui::panel::__reset
    tui::theme::reset
    tui::theme::set border normal bold magenta
    tui::theme::set border focus bold red
    tui::theme::set label bold yellow
    TUI_COLS=60
    TUI_LINES=8
    tui::border::set
    tui::buf::clear
}

test_panel_define() {
    tui::panel::__reset
    tui::panel::define w1 "T" 3 4 30 10
    testframework::assert_true '-n "${TUI_PANELS[w1]:-}"' "panel registered"
    testframework::assert_equal $'T\t3\t4\t30\t10\t' "${TUI_PANELS[w1]}" "panel data stored"
    testframework::assert_equal "w1" "${TUI_PANEL_ORDER[0]}" "panel in focus order"

    # значения по умолчанию: 2 2 40 10 / defaults
    tui::panel::define w2
    testframework::assert_equal $'\t2\t2\t40\t10\t' "${TUI_PANELS[w2]}" "panel defaults stored"
    testframework::assert_equal "w2" "${TUI_PANEL_ORDER[1]}" "second panel appended"
}

test_panel_define_duplicate() {
    tui::panel::__reset
    tui::panel::define w1 "T" 3 4 30 10
    tui::panel::define w2 "U" 1 1 10 5
    tui::panel::define w1 "T2" 5 6 7 8
    testframework::assert_equal "2" "${#TUI_PANEL_ORDER[@]}" "redefine does not duplicate the order"
    testframework::assert_equal "w1" "${TUI_PANEL_ORDER[0]}" "order position kept (w1 first)"
    testframework::assert_equal "w2" "${TUI_PANEL_ORDER[1]}" "order position kept (w2 second)"
    testframework::assert_equal $'T2\t5\t6\t7\t8\t' "${TUI_PANELS[w1]}" "redefine overwrites data"
}

test_panel_unknown_ids_warn() {
    tui::panel::__reset
    local err
    err="$(tui::panel::content ghost test_panel_content_cb 2>&1)"
    testframework::assert_true '"${err}" == *"unknown panel"*' "content with unknown panel warns"
    err="$(tui::panel::focus ghost 2>&1)"
    testframework::assert_true '"${err}" == *"unknown panel"*' "focus with unknown panel warns"
}

test_panel_focus_navigation() {
    tui::panel::__reset
    tui::panel::define a
    tui::panel::define b
    tui::panel::define c

    # без фокуса next — первая, prev — последняя / no focus: next first, prev last
    tui::panel::next
    testframework::assert_equal "a" "${TUI_PANEL_FOCUS}" "next with empty focus picks the first panel"
    tui::panel::prev
    testframework::assert_equal "c" "${TUI_PANEL_FOCUS}" "prev with empty focus picks the last panel"

    # цикл вперёд с переносом / forward cycle with wrap
    tui::panel::focus a
    tui::panel::next
    testframework::assert_equal "b" "${TUI_PANEL_FOCUS}" "next moves to the second panel"
    tui::panel::next
    tui::panel::next
    testframework::assert_equal "a" "${TUI_PANEL_FOCUS}" "next wraps around to the first panel"

    # цикл назад с переносом / backward cycle with wrap
    tui::panel::prev
    testframework::assert_equal "c" "${TUI_PANEL_FOCUS}" "prev wraps around to the last panel"

    # без панелей — no-op / no panels: no-op
    tui::panel::__reset
    tui::panel::next
    tui::panel::prev
    testframework::assert_equal "" "${TUI_PANEL_FOCUS}" "next/prev with no panels keep focus empty"
}

test_panel_state() {
    tui::panel::__reset
    tui::panel::define a
    tui::panel::define b
    tui::panel::focus b
    testframework::assert_equal "focus" "$(tui::panel::state b)" "state of the focused panel"
    testframework::assert_equal "normal" "$(tui::panel::state a)" "state of an unfocused panel"
    testframework::assert_equal "none" "$(tui::panel::state ghost)" "state of an unknown panel"
    testframework::assert_equal "b" "$(tui::panel::state)" "state without args prints the focused id"
    tui::panel::__reset
    testframework::assert_equal "" "$(tui::panel::state)" "state without args is empty with no focus"
}

test_panel_draw() {
    test_panel_setup_draw
    tui::panel::define a "Aa" 1 1 20 5
    tui::panel::define b "Bb" 1 22 20 5
    tui::panel::focus a
    tui::panel::draw

    # фокус: двойная рамка / focus: double border
    testframework::assert_equal "╔" "$(tui::cell 0 0)" "focused panel: double TL"
    testframework::assert_equal "╗" "$(tui::cell 0 19)" "focused panel: double TR"
    testframework::assert_equal "║" "$(tui::cell 1 0)" "focused panel: double side"
    # без фокуса: обычная (rounded) рамка / unfocused: normal (rounded) border
    testframework::assert_equal "╭" "$(tui::cell 0 21)" "unfocused panel: rounded TL"
    testframework::assert_equal "│" "$(tui::cell 1 21)" "unfocused panel: rounded side"

    # лейбл фокуса в стиле темы label, рамка — в стиле border,focus
    # focus label uses the theme label style, the frame the border,focus style
    testframework::assert_equal "A" "$(tui::cell 0 3)" "focused panel: title char"
    testframework::assert_equal "$(tui::theme::get label)" "$(tui::cell_style 0 3)" \
        "focused panel: label gets the theme label style"
    testframework::assert_equal "$(tui::theme::get border focus)" "$(tui::cell_style 0 1)" \
        "focused panel: frame gets the border focus style"

    # лейбл без фокуса наследует стиль рамки / unfocused label inherits the frame style
    testframework::assert_equal "B" "$(tui::cell 0 24)" "unfocused panel: title char"
    testframework::assert_equal "$(tui::theme::get border)" "$(tui::cell_style 0 24)" \
        "unfocused panel: label inherits the box style"

    # глобалы рамки не мутируются / border globals are not mutated
    testframework::assert_equal "╭" "${TUI_BORDER_TL}" "draw does not mutate border globals"
}

test_panel_draw_content() {
    test_panel_setup_draw
    tui::panel::define c "Cc" 1 1 20 6
    tui::panel::content c test_panel_content_cb
    TEST_CONTENT_FRAME=""
    tui::panel::draw

    # внутренний фрейм 1 1 20 6 → «2 2 18 4» / inner frame of 1 1 20 6
    testframework::assert_equal "2 2 18 4" "${TEST_CONTENT_FRAME}" "content callback receives the inner frame"
    # контент дорисован: put 2 2 (1-осн.) → клетка 1 1 (0-осн.)
    # content drawn: put at 2 2 (1-based) → cell 1 1 (0-based)
    testframework::assert_equal "h" "$(tui::cell 1 1)" "content callback drew at the inner origin"
    testframework::assert_equal "e" "$(tui::cell 1 2)" "content continues"

    # панель без колбэка — draw не падает / panel without a callback: draw is safe
    tui::panel::__reset
    tui::buf::clear
    tui::panel::define d "Dd" 1 1 10 4
    tui::panel::draw
    testframework::assert_equal "╭" "$(tui::cell 0 0)" "draw without content callback works"
}

main() {
    testframework::init

    testframework::section "Registration / Регистрация"
    test_panel_define
    test_panel_define_duplicate
    test_panel_unknown_ids_warn

    testframework::section "Focus navigation / Навигация фокуса"
    test_panel_focus_navigation
    test_panel_state

    testframework::section "Draw / Отрисовка"
    test_panel_draw
    test_panel_draw_content

    testframework::summary
}

main "$@"