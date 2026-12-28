#!/usr/bin/env bs
# shellcheck shell=bash
# tests/e2e/testwidgetsptye2e.sh — E2E tests for the 0.34 widgets via a real pty
# tests/e2e/testwidgetsptye2e.sh — E2E-тесты виджетов 0.34 через настоящий pty
#
# Description:
#   Прогоняет examples/widgets_showcase.sh в pty (util-linux script(1)),
#   подаёт сырые клавиши и проверяет финальный экран (дамп между
#   маркерами) и журнал событий колбэков: таблица, табы, форма, picker,
#   палитра команд (Ctrl-P). Харнесс: tests/tui_pty.sh.
#   Тесты пропускаются, если script(1)/timeout(1) недоступны.
#
# @author BS TUI Widgets E2E Test Suite
# @since 2026-12-28
# @version 1.0.0

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

# shellcheck source=tests/tui_pty.sh
source "${BS_PROJECT_ROOT}/tests/tui_pty.sh"

readonly WIDGETS_APP="${BS_PROJECT_ROOT}/examples/widgets_showcase.sh"

WORK_DIR=""

setup_workdir() {
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bs-tui-widgets-e2e.XXXXXX")"
    return 0
}

cleanup_workdir() {
    if [[ -n "${WORK_DIR}" && -d "${WORK_DIR}" ]]; then
        rm -rf -- "${WORK_DIR}"
    fi
    return 0
}
trap cleanup_workdir EXIT

# @private
# Запустить витрину с сырыми клавишами $1; rc приложения — в $?.
# Run the widgets showcase with raw keys $1; the app rc lands in $?.
run_case() {
    local -r keys="$1" out="${2}"
    printf '%s' "${keys}" > "${WORK_DIR}/keys"
    # Журнал свежий на каждый прогон / the log is fresh for every run
    rm -f -- "${WORK_DIR}/events.log"
    export BS_TUI_WIDGETS_LOG="${WORK_DIR}/events.log"
    local rc=0
    tui_pty::run "${WIDGETS_APP}" "${WORK_DIR}/keys" 24 80 15 "${out}" || rc=$?
    return "${rc}"
}

# @private
# Проверка: дамп содержит подстроку (буквально).
# Check: the dump contains the literal substring.
assert_dump_contains() {
    local -r dump="$1" needle="$2" name="$3"
    local ok=false
    grep -qF -- "${needle}" <<< "${dump}" && ok=true
    testframework::assert_true "${ok}" "${name}"
}

# @private
# Проверка: дамп НЕ содержит подстроку (буквально).
# Check: the dump does NOT contain the literal substring.
assert_dump_absent() {
    local -r dump="$1" needle="$2" name="$3"
    local ok=true
    grep -qF -- "${needle}" <<< "${dump}" && ok=false
    testframework::assert_true "${ok}" "${name}"
}

# @private
# Проверка: журнал содержит точную строку $2.
# Check: the event log contains the exact line $2.
assert_log_line() {
    local -r log="$1" line="$2" name="$3"
    local ok=false
    grep -qxF -- "${line}" "${log}" && ok=true
    testframework::assert_true "${ok}" "${name}"
}

# Загрузка, дамп, выход по q: все виджеты на экране.
# Boot, dump, quit via q: all widgets on screen.
test_boot_and_dump() {
    local out="${WORK_DIR}/boot.out" rc=0
    run_case "q" "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "boot: app exits on q (rc 0)"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_dump_contains "${dump}" "Виджеты" "boot: dump has window title"
    assert_dump_contains "${dump}" "Файлы" "boot: dump has first tab label"
    assert_dump_contains "${dump}" "Правка" "boot: dump has second tab label"
    assert_dump_contains "${dump}" "имя" "boot: dump has table column head"
    assert_dump_contains "${dump}" "etc" "boot: dump has first table row"
    assert_dump_contains "${dump}" "[ Форма ]" "boot: dump has form button"
    assert_dump_contains "${dump}" "[ Picker ]" "boot: dump has picker button"
    assert_dump_contains "${dump}" "Ctrl-P" "boot: dump has statusbar hint"
    return 0
}

# Таблица под фокусом: ENTER выбирает строку etc, DOWN+ENTER — var.
# Table has focus: ENTER selects row etc, DOWN+ENTER selects var.
test_table_enter_selects_rows() {
    local out="${WORK_DIR}/table.out" rc=0
    run_case $'\n\x1b[B\nq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "table: app exits on q"

    local log="${WORK_DIR}/events.log"
    testframework::assert_file_exists "${log}" "table: event log exists"
    assert_log_line "${log}" "table:etc:4K" "table: ENTER selected row etc"
    assert_log_line "${log}" "table:var:8M" "table: DOWN+ENTER selected row var"
    return 0
}

# Табы: TAB ставит фокус на полосу (маркер ▌), RIGHT и цифра 1 меняют
# вкладку (колбэк), ENTER повторно зовёт колбэк с активной меткой.
# Tabs: TAB focuses the strip (▌ marker), RIGHT and digit 1 switch tabs
# (callback), ENTER re-fires the callback with the active label.
test_tabs_switch_and_refire() {
    local out="${WORK_DIR}/tabs.out" rc=0
    run_case $'\t\x1b[C1\nq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "tabs: app exits on q"

    local log="${WORK_DIR}/events.log"
    assert_log_line "${log}" "tabs:Правка" "tabs: RIGHT switched to Правка"
    assert_log_line "${log}" "tabs:Файлы" "tabs: digit 1 jumped to Файлы"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_dump_contains "${dump}" "▌" "tabs: focus marker drawn on the strip"
    return 0
}

# Форма: TAB TAB ставит фокус на кнопку, ENTER открывает модалку,
# ввод уходит в поле, ENTER сабмитит пару name=value.
# Form: TAB TAB focuses the button, ENTER opens the modal, typing goes
# into the field, ENTER submits the name=value pair.
test_form_open_and_submit() {
    local out="${WORK_DIR}/form.out" rc=0
    run_case $'\t\t\nJo\nq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "form: app exits on q"

    local log="${WORK_DIR}/events.log"
    assert_log_line "${log}" "form:name=Jo" "form: submit received name=Jo"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_dump_absent "${dump}" "Новая задача" "form: modal closed in final screen"
    return 0
}

# Picker: TAB TAB TAB ставит фокус на кнопку, ENTER открывает модалку,
# SPACE+DOWN+SPACE отмечают две строки, ENTER подтверждает их в порядке
# объявления.
# Picker: TAB TAB TAB focuses the button, ENTER opens the modal,
# SPACE+DOWN+SPACE mark two rows, ENTER confirms them in declaration order.
test_picker_open_and_confirm() {
    local out="${WORK_DIR}/picker.out" rc=0
    run_case $'\t\t\t\n \x1b[B \nq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "picker: app exits on q"

    local log="${WORK_DIR}/events.log"
    assert_log_line "${log}" "picker:alpha beta" "picker: confirmed alpha beta"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_dump_absent "${dump}" "Выберите" "picker: modal closed in final screen"
    return 0
}

# Палитра: Ctrl-P открывает модалку, фильтр «bui» оставляет build,
# ENTER выполняет команду (имя в журнале), модалка закрыта.
# Palette: Ctrl-P opens the modal, filter «bui» keeps build,
# ENTER runs the command (name in the log), the modal is closed.
test_palette_filter_and_run() {
    local out="${WORK_DIR}/palette.out" rc=0
    run_case $'\x10bui\nq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "palette: app exits on q"

    local log="${WORK_DIR}/events.log"
    assert_log_line "${log}" "palette:build" "palette: build command ran"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_dump_absent "${dump}" "Commands" "palette: modal closed in final screen"
    return 0
}

# Полный сценарий: таблица → табы → форма → picker → палитра → выход.
# Full scenario: table → tabs → form → picker → palette → quit.
test_full_widget_scenario() {
    local out="${WORK_DIR}/full.out" rc=0
    run_case $'\n\x1b[B\n\t\x1b[C1\n\t\nJo\n\t\n \x1b[B \n\x10bui\nq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "full: app exits on q"

    local log="${WORK_DIR}/events.log"
    local -a expected=(
        "table:etc:4K"
        "table:var:8M"
        "tabs:Правка"
        "tabs:Файлы"
        "tabs:Файлы"
        "form:name=Jo"
        "picker:alpha beta"
        "palette:build"
    )
    local -a got=()
    local line
    while IFS= read -r line; do
        got+=("${line}")
    done < "${log}"
    testframework::assert_equal "${#expected[@]}" "${#got[@]}" "full: log has all events"

    local -i i
    local match
    for (( i = 0; i < ${#expected[@]}; i++ )); do
        match=false
        [[ "${i}" -lt "${#got[@]}" && "${got[${i}]}" == "${expected[${i}]}" ]] && match=true
        testframework::assert_true "${match}" "full: event $(( i + 1 )) is «${expected[${i}]}»"
    done
    return 0
}

main() {
    testframework::init
    setup_workdir

    if ! tui_pty::available; then
        testframework::skip "tui widgets e2e (pty)" "script(1) or timeout(1) not available"
        testframework::summary
        return 0
    fi

    testframework::section "E2E TUI widgets via pty / E2E TUI-виджеты через pty"

    test_boot_and_dump
    test_table_enter_selects_rows
    test_tabs_switch_and_refire
    test_form_open_and_submit
    test_picker_open_and_confirm
    test_palette_filter_and_run
    test_full_widget_scenario

    testframework::summary
}

main "$@"