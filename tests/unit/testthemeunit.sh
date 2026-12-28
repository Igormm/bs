#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testthemeunit.sh — Unit tests for the tui theme registry
# tests/unit/testthemeunit.sh — Модульные тесты реестра тем TUI

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
export BS_ROOT="${BS_PROJECT_ROOT}"
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

load "lib/tui/tui"

test_theme_defaults_match_legacy_styles() {
    # Дефолты темы посимвольно совпадают со стилями, которые были зашиты
    # в виджеты до появления темы (tui::list, tui::menu, tui::confirm, app).
    # Theme defaults match the previously hardcoded widget styles.
    testframework::assert_equal "$(tui::style bold reverse cyan)" "$(tui::theme::get sel)" \
        "sel slot defaults to 'bold reverse cyan' (tui::list)"
    testframework::assert_equal "$(tui::style reverse)" "$(tui::theme::get menu_sel)" \
        "menu_sel slot defaults to 'reverse' (tui::menu)"
    testframework::assert_equal "$(tui::style bold magenta)" "$(tui::theme::get menu)" \
        "menu slot defaults to 'bold magenta' (tui::menu box)"
    testframework::assert_equal "$(tui::style bold magenta)" "$(tui::theme::get border)" \
        "border slot defaults to 'bold magenta' (app windows)"
    testframework::assert_equal "$(tui::style bold cyan)" "$(tui::theme::get modal)" \
        "modal slot defaults to 'bold cyan' (tui::confirm)"
    testframework::assert_equal "$(tui::style reverse)" "$(tui::theme::get cursor)" \
        "cursor slot defaults to 'reverse' (tui::input)"
    testframework::assert_equal "$(tui::style reverse green)" "$(tui::theme::get ok sel)" \
        "ok/sel defaults to 'reverse green' (confirm Yes)"
    testframework::assert_equal "$(tui::style reverse red)" "$(tui::theme::get err sel)" \
        "err/sel defaults to 'reverse red' (confirm No)"
    testframework::assert_equal "$(tui::style bold reverse cyan)" "$(tui::theme::get button focus)" \
        "button/focus defaults to 'bold reverse cyan' (app buttons)"
}

test_theme_set_and_get() {
    tui::theme::set accent bold orange
    testframework::assert_equal "$(tui::style bold orange)" "$(tui::theme::get accent)" \
        "set/get round-trip (state defaults to normal)"

    tui::theme::set border focus bold yellow
    testframework::assert_equal "$(tui::style bold yellow)" "$(tui::theme::get border focus)" \
        "set with explicit state"
    testframework::assert_equal "$(tui::style bold magenta)" "$(tui::theme::get border)" \
        "other states untouched by a state-specific set"

    tui::theme::reset
}

test_theme_state_fallback() {
    # Неизвестное состояние падает обратно на slot,normal.
    # Unknown state falls back to slot,normal.
    testframework::assert_equal "$(tui::theme::get border)" "$(tui::theme::get border bogus)" \
        "unknown state falls back to normal"
    tui::theme::set warn bold red
    testframework::assert_equal "$(tui::theme::get warn disabled)" "$(tui::theme::get warn)" \
        "missing state falls back to normal"
    tui::theme::reset
}

test_theme_out_is_fork_free_and_cached() {
    local st
    tui::theme::out st sel
    testframework::assert_equal "$(tui::theme::get sel)" "${st}" \
        "tui::theme::out matches tui::theme::get"

    # Кеш живёт в TUI_STYLES; смена темы инкрементирует epoch и
    # инвалидирует ключи. / The cache lives in TUI_STYLES; a theme change
    # bumps the epoch and invalidates the keys.
    local epoch_before="${TUI_THEME_EPOCH}"
    tui::theme::out st sel
    testframework::assert_equal "${epoch_before}" "${TUI_THEME_EPOCH}" \
        "tui::theme::out does not bump the epoch"

    tui::theme::set sel bold reverse red
    local bumped=1
    (( TUI_THEME_EPOCH > epoch_before )) || bumped=0
    testframework::assert_equal "1" "${bumped}" \
        "tui::theme::set bumps the epoch"
    tui::theme::out st sel
    testframework::assert_equal "$(tui::style bold reverse red)" "${st}" \
        "cached value invalidated after a theme change"

    tui::theme::reset
}

test_theme_light_preset() {
    tui::theme::use light
    testframework::assert_equal "$(tui::style bold reverse blue)" "$(tui::theme::get sel)" \
        "light preset overrides sel"
    tui::theme::use default
    testframework::assert_equal "$(tui::style bold reverse cyan)" "$(tui::theme::get sel)" \
        "use default restores the framework theme"

    local rc=0
    tui::theme::use nosuch || rc=$?
    testframework::assert_equal "1" "${rc}" "unknown preset returns 1"
}

test_theme_reset_restores_all() {
    tui::theme::set sel bold reverse red
    tui::theme::set border focus blink
    tui::theme::reset
    testframework::assert_equal "$(tui::style bold reverse cyan)" "$(tui::theme::get sel)" \
        "reset restores sel"
    testframework::assert_equal "$(tui::style bold cyan)" "$(tui::theme::get border focus)" \
        "reset restores border/focus"
}

main() {
    testframework::section "Theme / Тема"
    test_theme_defaults_match_legacy_styles
    test_theme_set_and_get
    test_theme_state_fallback
    test_theme_out_is_fork_free_and_cached
    test_theme_light_preset
    test_theme_reset_restores_all

    testframework::summary
}

main "$@"
