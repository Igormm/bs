#!/usr/bin/env bs
# shellcheck shell=bash
# examples/widgets_showcase.sh — витрина виджетов 0.34 для e2e-тестов
# examples/widgets_showcase.sh — showcase of the 0.34 widgets for e2e tests
#
# Description:
#   Приложение собирает виджеты 0.34.0: таблицу (старт-фокус на ней),
#   полосу вкладок, кнопки-открывашки picker'а и формы, палитру команд
#   (Ctrl-P). Колбэки пишут события в файл ${BS_TUI_WIDGETS_LOG}, а после
#   выхода печатают финальный экран между маркерами __TUI_DUMP__/
#   __TUI_DUMP_END__ — их вытаскивает pty-хрнесс (tests/tui_pty.sh)
#   в e2e-тестах (tests/e2e/testwidgetsptye2e.sh).
#
# @author BS TUI Widgets Showcase
# @since 2026-12-28
# @version 1.0.0

load "lib/tui/app"

# @description Записать событие в лог витрины (no-op без переменной).
# @description Record an event into the showcase log (no-op without the variable).
# @param $1 event name / имя события
widgets_showcase::log() {
    is::empty "${BS_TUI_WIDGETS_LOG:-}" && return 0
    printf '%s\n' "${1}" >> "${BS_TUI_WIDGETS_LOG}"
    return 0
}

# @description Печать финального экрана между маркерами для харнесса.
# @description Print the final screen between markers for the harness.
widgets_showcase::dump() {
    local -i i
    printf '__TUI_DUMP__\n'
    # Массив строк разрежённый; идём до TUI_LINES, как render.
    # The row array is sparse; walk to TUI_LINES like render does.
    for (( i=0; i<TUI_LINES; i++ )); do
        printf '%2d|%s\n' "$(( i + 1 ))" "${TUI_ROW_TEXT[i]:-}"
    done
    printf '__TUI_DUMP_END__\n'
    return 0
}

# @description Колбэк строки таблицы: имя и размер в лог.
# @description Table row callback: name and size into the log.
widgets_showcase::table_cb() {
    widgets_showcase::log "table:$1:$2"
    return 0
}

# @description Колбэк вкладки: метка активной вкладки в лог.
# @description Tab callback: the active tab label into the log.
widgets_showcase::tabs_cb() {
    widgets_showcase::log "tabs:$1"
    return 0
}

# @description Открыть форму по кнопке «Форма».
# @description Open the form from the «Form» button.
widgets_showcase::open_form_cb() {
    tui::app::form "Новая задача" widgets_showcase::form_submit \
        widgets_showcase::form_cancel "text:name:Имя"
    return 0
}

# @description Submit формы: пары name=value в лог.
# @description Form submit: name=value pairs into the log.
widgets_showcase::form_submit() {
    local -x IFS=' '
    widgets_showcase::log "form:$*"
    return 0
}

# @description Отмена формы: событие в лог.
# @description Form cancel: the event into the log.
widgets_showcase::form_cancel() {
    widgets_showcase::log "form-cancel"
    return 0
}

# @description Открыть picker по кнопке «Picker».
# @description Open the picker from the «Picker» button.
widgets_showcase::open_picker_cb() {
    tui::app::picker_modal "Выберите" widgets_showcase::picker_submit \
        widgets_showcase::picker_cancel alpha beta gamma
    return 0
}

# @description Подтверждение picker'а: выбранные значения в лог.
# @description Picker confirm: the selected values into the log.
widgets_showcase::picker_submit() {
    # IFS в окружении bs run может не содержать пробела — склейка $* через
    # локальный IFS / the bs run environment IFS may lack a space; join via
    # a local IFS
    local -x IFS=' '
    widgets_showcase::log "picker:$*"
    return 0
}

# @description Отмена picker'а: событие в лог.
# @description Picker cancel: the event into the log.
widgets_showcase::picker_cancel() {
    widgets_showcase::log "picker-cancel"
    return 0
}

# @description Команды палитры: имя команды в лог.
# @description Palette commands: the command name into the log.
widgets_showcase::palette_hello() {
    widgets_showcase::log "palette:$1"
    return 0
}

widgets_showcase::main() {
    tui::app::window wmain "Виджеты" 2 2 72 20
    tui::app::tabs ts 3 4 "Файлы" "Правка"
    tui::app::table t1 "Файлы" 5 4 60 8 имя размер
    tui::app::table::add t1 etc 4K
    tui::app::table::add t1 var 8M
    tui::app::button wmain formbtn "Форма" 14 2
    tui::app::button wmain pickerbtn "Picker" 14 16
    tui::app::statusbar "TAB - фокус, ENTER - выбрать, Ctrl-P - палитра, q - выход"

    tui::app::on t1 widgets_showcase::table_cb
    tui::app::on ts widgets_showcase::tabs_cb
    tui::app::on formbtn widgets_showcase::open_form_cb
    tui::app::on pickerbtn widgets_showcase::open_picker_cb

    tui::app::palette::add hello "Сказать привет" widgets_showcase::palette_hello
    tui::app::palette::add build "Собрать проект" widgets_showcase::palette_hello

    # Таблица под фокусом сразу: ENTER/стрелки работают без Tab-цикла
    # The table has focus right away: ENTER/arrows work without the Tab cycle
    tui::app::focus t1

    tui::app::run
    widgets_showcase::dump
    exit 0
}

if bs::is_main "$0"; then
    widgets_showcase::main
fi
