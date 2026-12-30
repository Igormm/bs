#!/usr/bin/env bs
# shellcheck shell=bash
# tests/e2e/testtuiptye2e.sh — E2E tests for the TUI layer via a real pty
# tests/e2e/testtuiptye2e.sh — E2E-тесты TUI-слоя через настоящий pty
#
# Description:
#   Прогоняет examples/tui_showcase.sh в pty (util-linux script(1)),
#   подаёт сырые клавиши и проверяет финальный экран (дамп между
#   маркерами) и журнал событий колбэков. Харнесс: tests/tui_pty.sh.
#   Тесты пропускаются, если script(1)/timeout(1) недоступны.
#
# @author BS TUI E2E Test Suite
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

readonly SHOWCASE_APP="${BS_PROJECT_ROOT}/examples/tui_showcase.sh"

WORK_DIR=""

setup_workdir() {
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bs-tui-e2e.XXXXXX")"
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
# Запустить showcase с сырыми клавишами $1; rc приложения — в $? .
# Run the showcase with raw keys $1; the app rc lands in $?.
run_case() {
    local -r keys="$1" out="${2}"
    printf '%s' "${keys}" > "${WORK_DIR}/keys"
    export BS_TUI_SHOWCASE_LOG="${WORK_DIR}/events.log"
    local rc=0
    tui_pty::run "${SHOWCASE_APP}" "${WORK_DIR}/keys" 24 80 15 "${out}" || rc=$?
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
# Проверка: строка дампа с номером $2 содержит подстроку $3.
# Check: dump line number $2 contains the substring $3.
assert_row_contains() {
    local -r dump="$1" row="$2" needle="$3" name="$4"
    local ok=false
    awk -F'|' -v r="${row}" -v n="${needle}" \
        '$1 + 0 == r && index($0, n) { found = 1 } END { exit found ? 0 : 1 }' \
        <<< "${dump}" && ok=true
    testframework::assert_true "${ok}" "${name}"
}

# Загрузка, дамп, выход по q.
# Boot, dump, quit via q.
test_boot_and_dump() {
    local out="${WORK_DIR}/boot.out" rc=0
    run_case "q" "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "boot: app exits on q (rc 0)"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_dump_contains "${dump}" "Окно А" "boot: dump has window A title"
    assert_dump_contains "${dump}" "Окно Б" "boot: dump has window B title"
    assert_dump_contains "${dump}" "TAB - фокус" "boot: dump has statusbar"
    assert_dump_contains "${dump}" "hook: showcase" "boot: dump has draw-hook line"
    assert_dump_absent "${dump}" "╔" "boot: no focused window yet (no double frame)"
    return 0
}

# TAB ставит фокус на первое окно (двойная рамка).
# TAB focuses the first window (double frame).
test_tab_focus_window() {
    local out="${WORK_DIR}/tab.out" rc=0
    run_case $'\tq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "tab: app exits on q"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_row_contains "${dump}" 2 "╔" "tab: window A (row 2) got the focus frame"
    assert_dump_contains "${dump}" "Окно А" "tab: window A still drawn"
    return 0
}

# Из фокуса кнопки ok стрелка вверх (prev) возвращает фокус на winB.
# From the ok-button focus, Up (prev) moves focus back to winB.
test_prev_focus_from_button() {
    local out="${WORK_DIR}/prev.out" rc=0
    run_case $'\t\t\t\x1b[Aq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "prev: app exits on q"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_row_contains "${dump}" 12 "╔" "prev: window B (row 12) is focused"
    assert_row_contains "${dump}" 2 "Окно А" "prev: window A drawn without focus frame"
    return 0
}

# ENTER на кнопке ok: колбэк пишет в журнал и открывает модалку;
# второй ENTER закрывает модалку (колбэк закрытия пишет в журнал).
# ENTER on the ok button: the callback logs and opens a modal;
# a second ENTER closes it (the close callback logs too).
test_enter_button_modal() {
    local out="${WORK_DIR}/modal.out" rc=0
    run_case $'\t\t\t\n\nq' "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "modal: app exits on q"

    local log="${WORK_DIR}/events.log"
    testframework::assert_file_exists "${log}" "modal: event log exists"

    local ok=false
    grep -qxF "ok-pressed" "${log}" && ok=true
    testframework::assert_true "${ok}" "modal: ok button callback fired"

    ok=false
    grep -qxF "modal-closed" "${log}" && ok=true
    testframework::assert_true "${ok}" "modal: close callback fired"

    local dump
    dump="$(tui_pty::dump "${out}")"
    assert_dump_absent "${dump}" "Готово" "modal: modal is closed in the final screen"
    return 0
}

# Приложение получает Ctrl-D (0x04) — терминальный сигнал EOF: tui::key_read
# отображает его в TUI_KEY="EOF", tui::app::run выходит из цикла штатно,
# приложение завершается с rc 0. Ctrl-D подаётся явно в файле клавиш: EOT-байт,
# который script(1) досылает при закрытии pipe, может потеряться, пока
# приложение ещё грузится, и тогда timeout убивал его (rc 124).
# The app receives Ctrl-D (0x04) — the terminal EOF signal: tui::key_read maps
# it to TUI_KEY="EOF", tui::app::run leaves the loop cleanly and the app exits
# with rc 0. Ctrl-D is fed explicitly in the keys file: the EOT byte that
# script(1) sends when the pipe closes can be lost while the app is still
# booting, and then timeout killed it (rc 124).
test_idle_app_exits_on_eof() {
    local out="${WORK_DIR}/idle.out" rc=0
    printf '\004' > "${WORK_DIR}/keys"
    export BS_TUI_SHOWCASE_LOG="${WORK_DIR}/events.log"
    tui_pty::run "${SHOWCASE_APP}" "${WORK_DIR}/keys" 24 80 10 "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "idle app: clean exit on stdin EOF (rc 0)"
    return 0
}

main() {
    testframework::init
    setup_workdir

    if ! tui_pty::available; then
        testframework::skip "tui e2e (pty)" "script(1) or timeout(1) not available"
        testframework::summary
        return 0
    fi

    testframework::section "E2E TUI via pty / E2E TUI через pty"

    test_boot_and_dump
    test_tab_focus_window
    test_prev_focus_from_button
    test_enter_button_modal
    test_idle_app_exits_on_eof

    testframework::summary
}

main "$@"