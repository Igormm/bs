#!/usr/bin/env bs
# shellcheck shell=bash
# examples/tui_showcase.sh — витрина TUI-слоя для e2e-тестов
# examples/tui_showcase.sh — showcase of the TUI layer for e2e tests
#
# Description:
#   Приложение собирает виджеты 0.33.0: окна (с фокусом), кнопки,
#   статус-строку, draw-хук и модалку сообщения. Колбэки пишут события
#   в файл ${BS_TUI_SHOWCASE_LOG}, а после выхода печатают финальный
#   экран между маркерами __TUI_DUMP__/__TUI_DUMP_END__ — их вытаскивает
#   pty-хрнесс (tests/tui_pty.sh) в e2e-тестах (tests/e2e/).
#
# @author BS TUI Showcase
# @since 2026-12-28
# @version 1.0.0

load "lib/tui/app"

# @description Записать событие в лог showcase-приложения (no-op без переменной).
# @description Record an event into the showcase app log (no-op without the variable).
# @param $1 event name / имя события
tui_showcase::log() {
    is::empty "${BS_TUI_SHOWCASE_LOG:-}" && return 0
    printf '%s\n' "${1}" >> "${BS_TUI_SHOWCASE_LOG}"
    return 0
}

# @description Draw-hook: строка контента ниже окон.
# @description Draw-хук: строка контента ниже окон.
tui_showcase::hook() {
    tui::put 21 2 "hook: showcase"
    return 0
}

# @description Печать финального экрана между маркерами для харнесса.
#   Буферы TUI_ROW_* живы до конца процесса, поэтому дамп печатается
#   после tui::app::run.
# @description Print the final screen between markers for the harness.
#   The TUI_ROW_* buffers live until process exit, so the dump runs
#   after tui::app::run.
tui_showcase::dump() {
    local -i i
    printf '__TUI_DUMP__\n'
    # Массив строк разрежённый (неотрисованные индексы отсутствуют), а
    # ${#arr[@]} у разрежённого — число элементов, а не граница; идём до
    # TUI_LINES, как render. Точка входа под strict — подстраховка :- .
    # The row array is sparse (never-drawn indices are absent) and
    # ${#arr[@]} counts elements, not the upper bound; walk to TUI_LINES
    # like render does. The entry point runs under strict — :- guard.
    for (( i=0; i<TUI_LINES; i++ )); do
        printf '%2d|%s\n' "$(( i + 1 ))" "${TUI_ROW_TEXT[i]:-}"
    done
    printf '__TUI_DUMP_END__\n'
    return 0
}

# @description Колбэк кнопки OK: событие в лог + модалка сообщения.
#   (tui::app::on исполняет колбэк как команду — только имя функции.)
# @description OK-button callback: log the event and open a message modal.
#   (tui::app::on runs the callback as a command — a function name only.)
tui_showcase::ok_cb() {
    tui_showcase::log "ok-pressed"
    tui::app::message_modal "Готово" "Кнопка нажата" "tui_showcase::modal_closed"
    return 0
}

# @description Колбэк закрытия модалки: пишет событие в лог.
# @description Modal close callback: records the event into the log.
tui_showcase::modal_closed() {
    tui_showcase::log "modal-closed"
    return 0
}

tui_showcase::main() {
    tui::app::window winA "Окно А" 2 2 38 8
    tui::app::window winB "Окно Б" 12 2 38 8
    tui::app::button winA ok "OK" 2 2
    tui::app::button winA cancel "Отмена" 2 14
    tui::app::statusbar "TAB - фокус, ENTER - нажать, q - выход"
    tui::app::draw_hook tui_showcase::hook
    tui::app::on ok tui_showcase::ok_cb

    tui::app::run
    tui_showcase::dump
    exit 0
}

if bs::is_main "$0"; then
    tui_showcase::main
fi