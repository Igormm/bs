#!/usr/bin/env bs
# shellcheck shell=bash
# lib/tui/app.sh — declarative TUI apps: windows, buttons, modals, bindings
# lib/tui/app.sh — декларативные TUI-приложения: окна, кнопки, модалки, биндинги

# @depends lib/tui/tui
# @tier core
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], arithmetic command (( )), array, local/declare flags / needs bash constructs: double-bracket [[ ]], arithmetic command (( )), array, local/declare flags

# Source Guard
bs::guard "LIB_TUI_APP" || return 0

# Dependencies
bs::source_relative "tui.sh"

# High-level app layer on top of lib/tui.
#
# A beginner-friendly way to build small terminal UIs without writing the
# main loop, key dispatch and modal plumbing by hand:
#
#   load "lib/tui/app"
#   main() {
#       tui::app::window main "Hello" 2 2 30 9
#       tui::app::button main greet "Say hello" 3 4
#       tui::app::on greet app::say_hello
#       tui::app::statusbar "Tab — next focus, Enter — press, q — quit"
#       tui::app::run
#   }
#   main "$@"
#
# The app layer provides: windows (titled boxes, focusable), buttons with
# keyboard focus, tables (static rows or a command data source), tab strips,
# global key bindings, message/input/confirm/picker/form modals, a command
# palette (Ctrl-P), a statusbar and the main loop. Explicit bindings always
# win over default keys.
#
# Высокоуровневый слой поверх lib/tui. Позволяет новичкам собирать
# небольшие TUI без ручного цикла, диспатча клавиш и модалок:
# окна (рамки с заголовком, фокусируемые), кнопки с фокусом, таблицы
# (статические строки или источник-команда), полосы вкладок, глобальные
# биндинги клавиш, модалки сообщения/ввода/подтверждения/мультивыбора/формы,
# палитра команд (Ctrl-P), статус-бар и цикл. Явные биндинги всегда
# имеют приоритет над клавишами по умолчанию.
#
# Default keys / Клавиши по умолчанию:
#   TAB/стрелки — следующий/предыдущий фокус: окна и кнопки, циклично
#   ENTER        — нажать кнопку под фокусом (если не забиндено)
#   q            — выйти из приложения (если не забиндено)
#   ESC          — закрыть открытую модалку
#   В таблице под фокусом: UP/DOWN/PGUP/PGDN/HOME/END — курсор по строкам,
#   ENTER — колбэк с ячейками строки, F5 — перезапуск команды-источника
#   In a focused tab strip: LEFT/RIGHT (h/l) — previous/next tab, 1-9 — jump
#     to tab by number, ENTER — callback with the active tab label
#   В полосе вкладок под фокусом: LEFT/RIGHT (h/l) — предыдущая/следующая
#     вкладка, 1-9 — переход к вкладке по номеру, ENTER — колбэк с меткой
#     активной вкладки
#   В форме: TAB/UP/DOWN — следующее/предыдущее поле, пробел — checkbox,
#   LEFT/RIGHT — каретка (текст) или вариант (select), ENTER — отправить,
#   ESC — отмена
#   Ctrl-P       — палитра команд: ввод фильтрует список, PGUP/PGDN/HOME/END
#                  и стрелки ходят по нему, ENTER — выполняет команду под
#                  курсором, ESC — закрывает

# @global TUI_APP_WINDOWS — Tui: window registry (category: state)
# @global TUI_APP_WINDOWS — Tui: реестр окон (категория: state)
declare -gA TUI_APP_WINDOWS=()
# @global TUI_APP_WINDOW_ORDER — Tui: window declaration order (category: state)
# @global TUI_APP_WINDOW_ORDER — Tui: порядок объявления окон (категория: state)
declare -ga TUI_APP_WINDOW_ORDER=()
# @global TUI_APP_BUTTONS — Tui: button registry (category: state)
# @global TUI_APP_BUTTONS — Tui: реестр кнопок (категория: state)
declare -gA TUI_APP_BUTTONS=()
# @global TUI_APP_CALLBACKS — Tui: button press callbacks (category: state)
# @global TUI_APP_CALLBACKS — Tui: колбэки нажатия кнопок (категория: state)
declare -gA TUI_APP_CALLBACKS=()
# @global TUI_APP_BINDINGS — Tui: key -> callback map (category: state)
# @global TUI_APP_BINDINGS — Tui: карта клавиша -> колбэк (категория: state)
declare -gA TUI_APP_BINDINGS=()
# @global TUI_APP_DRAW_HOOKS — Tui: extra draw callbacks (category: state)
# @global TUI_APP_DRAW_HOOKS — Tui: дополнительные draw-колбэки (категория: state)
declare -ga TUI_APP_DRAW_HOOKS=()
# @global TUI_APP_FOCUS_ORDER — Tui: button and tab focus order (category: state)
# @global TUI_APP_FOCUS_ORDER — Tui: порядок фокуса кнопок и вкладок (категория: state)
declare -ga TUI_APP_FOCUS_ORDER=()
# @global TUI_APP_FOCUS — Tui: focused button or window id (category: state)
# @global TUI_APP_FOCUS — Tui: id кнопки или окна под фокусом (категория: state)
declare -g TUI_APP_FOCUS=""
# @global TUI_APP_TABS — Tui: tab strip registry, id → "row\tcol\tlabels"
#   (labels \x1f-joined; the key presence marks a tab strip) (category: state)
# @global TUI_APP_TABS — Tui: реестр полос вкладок, id → «row\tcol\tметки»
#   (метки через \x1f; наличие ключа помечает полосу вкладок) (категория: state)
declare -gA TUI_APP_TABS=()
# @global TUI_APP_TAB_CURSOR — Tui: active tab index per id (category: state)
# @global TUI_APP_TAB_CURSOR — Tui: индекс активной вкладки по id (категория: state)
declare -gA TUI_APP_TAB_CURSOR=()
# @global TUI_APP_STOP — Tui: quit flag (category: state)
# @global TUI_APP_STOP — Tui: флаг выхода (категория: state)
declare -gi TUI_APP_STOP=0
# @global TUI_APP_MODAL — Tui: active modal name (category: state)
# @global TUI_APP_MODAL — Tui: имя активной модалки (категория: state)
declare -g TUI_APP_MODAL=""
# @global TUI_APP_MODAL_TITLE — Tui: modal title (category: state)
# @global TUI_APP_MODAL_TITLE — Tui: заголовок модалки (категория: state)
declare -g TUI_APP_MODAL_TITLE=""
# @global TUI_APP_MODAL_TEXT — Tui: modal message text (category: state)
# @global TUI_APP_MODAL_TEXT — Tui: текст сообщения модалки (категория: state)
declare -g TUI_APP_MODAL_TEXT=""
# @global TUI_APP_MODAL_SUBMIT — Tui: input modal submit callback (category: state)
# @global TUI_APP_MODAL_SUBMIT — Tui: колбэк подтверждения ввода (категория: state)
declare -g TUI_APP_MODAL_SUBMIT=""
# @global TUI_APP_MODAL_CANCEL — Tui: input modal cancel callback (category: state)
# @global TUI_APP_MODAL_CANCEL — Tui: колбэк отмены ввода (категория: state)
declare -g TUI_APP_MODAL_CANCEL=""
# @global TUI_APP_MODAL_YES — Tui: confirm modal yes callback (category: state)
# @global TUI_APP_MODAL_YES — Tui: колбэк «да» подтверждения (категория: state)
declare -g TUI_APP_MODAL_YES=""
# @global TUI_APP_MODAL_CLOSE — Tui: message modal close callback (category: state)
# @global TUI_APP_MODAL_CLOSE — Tui: колбэк закрытия сообщения (категория: state)
declare -g TUI_APP_MODAL_CLOSE=""
# @global TUI_APP_PICKER_ITEMS — Tui: picker items, original order (category: state)
# @global TUI_APP_PICKER_ITEMS — элементы пикера, исходный порядок (категория: state)
declare -ga TUI_APP_PICKER_ITEMS=()
# @global TUI_APP_PICKER_VIEW — Tui: filtered view — original indices matching
#   the filter (category: state)
# @global TUI_APP_PICKER_VIEW — отфильтрованный вид — исходные индексы,
#   подходящие под фильтр (категория: state)
declare -ga TUI_APP_PICKER_VIEW=()
# @global TUI_APP_PICKER_SEL — Tui: selected original indices (category: state)
# @global TUI_APP_PICKER_SEL — выбранные исходные индексы (категория: state)
declare -gA TUI_APP_PICKER_SEL=()
# @global TUI_APP_PICKER_FILTER — Tui: filter substring (category: state)
# @global TUI_APP_PICKER_FILTER — подстрока фильтра (категория: state)
declare -g TUI_APP_PICKER_FILTER=""
# @global TUI_APP_PICKER_FILTER_MODE — Tui: 1 while typing the filter (category: state)
# @global TUI_APP_PICKER_FILTER_MODE — 1 во время набора фильтра (категория: state)
declare -gi TUI_APP_PICKER_FILTER_MODE=0
# @global TUI_APP_PICKER_CURSOR — Tui: cursor row inside the filtered view (category: state)
# @global TUI_APP_PICKER_CURSOR — строка курсора внутри отфильтрованного вида (категория: state)
declare -gi TUI_APP_PICKER_CURSOR=0
# @global TUI_APP_PICKER_SCROLL — Tui: first visible row of the picker view
#   (category: state)
# @global TUI_APP_PICKER_SCROLL — первая видимая строка вида пикера (категория: state)
declare -gi TUI_APP_PICKER_SCROLL=0
# @global TUI_APP_PALETTE_CMDS — Tui: command palette registry, name →
#   "description\x1fcallback" (category: state)
# @global TUI_APP_PALETTE_CMDS — реестр команд палитры, имя →
#   «описание\x1fколбэк» (категория: state)
declare -gA TUI_APP_PALETTE_CMDS=()
# @global TUI_APP_PALETTE_ORDER — Tui: command palette declaration order
#   (category: state)
# @global TUI_APP_PALETTE_ORDER — порядок объявления команд палитры (категория: state)
declare -ga TUI_APP_PALETTE_ORDER=()
# @global TUI_APP_PALETTE_FILTER — Tui: palette filter text (category: state)
# @global TUI_APP_PALETTE_FILTER — текст фильтра палитры (категория: state)
declare -g TUI_APP_PALETTE_FILTER=""
# @global TUI_APP_PALETTE_VIEW — Tui: filtered and ranked command names
#   (category: state)
# @global TUI_APP_PALETTE_VIEW — отфильтрованные и ранжированные имена команд
#   (категория: state)
declare -ga TUI_APP_PALETTE_VIEW=()
# @global TUI_APP_PALETTE_CURSOR — Tui: cursor row inside the palette view
#   (category: state)
# @global TUI_APP_PALETTE_CURSOR — строка курсора внутри вида палитры (категория: state)
declare -gi TUI_APP_PALETTE_CURSOR=0
# @global TUI_APP_PALETTE_SCROLL — Tui: first visible row of the palette view
#   (category: state)
# @global TUI_APP_PALETTE_SCROLL — первая видимая строка вида палитры (категория: state)
declare -gi TUI_APP_PALETTE_SCROLL=0
# @global TUI_APP_FORM_FIELDS — Tui: form field definitions, \x1f-joined
#   entries "type\x1fname\x1flabel\x1fextra" (category: state)
# @global TUI_APP_FORM_FIELDS — Tui: определения полей формы, записи
#   \x1f-joined "type\x1fname\x1flabel\x1fextra" (категория: state)
declare -ga TUI_APP_FORM_FIELDS=()
# @global TUI_APP_FORM_VALUES — Tui: form field values by name; survives
#   close so tui::app::form::value works after submit (category: state)
# @global TUI_APP_FORM_VALUES — Tui: значения полей формы по имени;
#   переживает close, чтобы tui::app::form::value читалось после
#   отправки (категория: state)
declare -gA TUI_APP_FORM_VALUES=()
# @global TUI_APP_FORM_CURSOR — Tui: focused form field index (category: state)
# @global TUI_APP_FORM_CURSOR — Tui: индекс сфокусированного поля формы (категория: state)
declare -gi TUI_APP_FORM_CURSOR=0
# @global TUI_APP_FORM_SCROLL — Tui: first visible form field index (category: state)
# @global TUI_APP_FORM_SCROLL — Tui: индекс первого видимого поля формы (категория: state)
declare -gi TUI_APP_FORM_SCROLL=0
# @global TUI_APP_FORM_ICOL — Tui: caret column inside the focused text value (category: state)
# @global TUI_APP_FORM_ICOL — Tui: колонка каретки внутри значения focused-текстового поля (категория: state)
declare -gi TUI_APP_FORM_ICOL=0
# @global TUI_APP_FORM_VALIDATE — Tui: form validation callback name (category: state)
# @global TUI_APP_FORM_VALIDATE — Tui: имя колбэка валидации формы (категория: state)
declare -g TUI_APP_FORM_VALIDATE=""
# @global TUI_APP_FORM_ERR — Tui: form validation error message shown in the modal (category: state)
# @global TUI_APP_FORM_ERR — Tui: сообщение об ошибке валидации, показывается в модалке (категория: state)
declare -g TUI_APP_FORM_ERR=""
# @global TUI_APP_INPUT — Tui: input modal buffer (category: state)
# @global TUI_APP_INPUT — Tui: буфер ввода модалки (категория: state)
declare -g TUI_APP_INPUT=""
# @global TUI_APP_INPUT_CURSOR — Tui: input modal cursor (category: state)
# @global TUI_APP_INPUT_CURSOR — Tui: курсор ввода модалки (категория: state)
declare -gi TUI_APP_INPUT_CURSOR=0
# @global TUI_APP_CONFIRM_SEL — Tui: confirm modal selection (category: state)
# @global TUI_APP_CONFIRM_SEL — Tui: выбор модалки подтверждения (категория: state)
declare -gi TUI_APP_CONFIRM_SEL=0
# @global TUI_APP_STATUS — Tui: statusbar text (category: state)
# @global TUI_APP_STATUS — Tui: текст статус-бара (категория: state)
declare -g TUI_APP_STATUS=""
# @global TUI_APP_TABLE_HEADS — Tui: table column headers, \x1f-joined per id
#   (empty string = columns not declared; key presence marks a table)
#   (category: state)
# @global TUI_APP_TABLE_HEADS — Tui: заголовки колонок таблицы, \x1f-joined по
#   id (пустая строка = колонки не объявлены; наличие ключа помечает таблицу)
#   (категория: state)
declare -gA TUI_APP_TABLE_HEADS=()
# @global TUI_APP_TABLE_ROWS — Tui: table rows per id, \n-joined, cells
#   \x1f-joined (category: state)
# @global TUI_APP_TABLE_ROWS — Tui: строки таблицы по id, \n-joined, ячейки
#   \x1f-joined (категория: state)
declare -gA TUI_APP_TABLE_ROWS=()
# @global TUI_APP_TABLE_CMD — Tui: table data command argv, \x1e-joined per id
#   (category: state)
# @global TUI_APP_TABLE_CMD — Tui: argv команды-источника таблицы, \x1e-joined
#   по id (категория: state)
declare -gA TUI_APP_TABLE_CMD=()
# @global TUI_APP_TABLE_CURSOR — Tui: table cursor row index per id (category: state)
# @global TUI_APP_TABLE_CURSOR — Tui: индекс строки курсора таблицы по id (категория: state)
declare -gA TUI_APP_TABLE_CURSOR=()
# @global TUI_APP_TABLE_SCROLL — Tui: table first visible row per id (category: state)
# @global TUI_APP_TABLE_SCROLL — Tui: первая видимая строка таблицы по id (категория: state)
declare -gA TUI_APP_TABLE_SCROLL=()
# @private
# @global TUI_APP_TABLE_NROWS — Tui: scratch, row count from __table_dims (category: state)
declare -gi TUI_APP_TABLE_NROWS=0
# @private
# @global TUI_APP_TABLE_NCOLS — Tui: scratch, column count from __table_dims (category: state)
declare -gi TUI_APP_TABLE_NCOLS=0
# @private
# @global TUI_APP_TABLE_VIS — Tui: scratch, visible row count from __table_dims (category: state)
declare -gi TUI_APP_TABLE_VIS=0

# @private
# @description Reset all app state (also before run in tests).
# @description Сбросить всё состояние приложения (и перед run в тестах).
tui::app::__reset() {
    TUI_APP_WINDOWS=()
    TUI_APP_WINDOW_ORDER=()
    TUI_APP_BUTTONS=()
    TUI_APP_CALLBACKS=()
    TUI_APP_BINDINGS=()
    TUI_APP_DRAW_HOOKS=()
    TUI_APP_FOCUS_ORDER=()
    TUI_APP_FOCUS=""
    TUI_APP_STOP=0
    TUI_APP_MODAL=""
    TUI_APP_INPUT=""
    TUI_APP_INPUT_CURSOR=0
    TUI_APP_CONFIRM_SEL=0
    TUI_APP_STATUS=""
    TUI_APP_MODAL_TITLE=""
    TUI_APP_MODAL_TEXT=""
    TUI_APP_MODAL_SUBMIT=""
    TUI_APP_MODAL_CANCEL=""
    TUI_APP_MODAL_YES=""
    TUI_APP_MODAL_CLOSE=""
    TUI_APP_PICKER_ITEMS=()
    TUI_APP_PICKER_VIEW=()
    TUI_APP_PICKER_SEL=()
    TUI_APP_PICKER_FILTER=""
    TUI_APP_PICKER_FILTER_MODE=0
    TUI_APP_PICKER_CURSOR=0
    TUI_APP_PICKER_SCROLL=0
    TUI_APP_PALETTE_CMDS=()
    TUI_APP_PALETTE_ORDER=()
    TUI_APP_PALETTE_FILTER=""
    TUI_APP_PALETTE_VIEW=()
    TUI_APP_PALETTE_CURSOR=0
    TUI_APP_PALETTE_SCROLL=0
    TUI_APP_FORM_FIELDS=()
    TUI_APP_FORM_VALUES=()
    TUI_APP_FORM_CURSOR=0
    TUI_APP_FORM_SCROLL=0
    TUI_APP_FORM_ICOL=0
    TUI_APP_FORM_VALIDATE=""
    TUI_APP_FORM_ERR=""
    TUI_APP_TABLE_HEADS=()
    TUI_APP_TABLE_ROWS=()
    TUI_APP_TABLE_CMD=()
    TUI_APP_TABLE_CURSOR=()
    TUI_APP_TABLE_SCROLL=()
    TUI_APP_TABS=()
    TUI_APP_TAB_CURSOR=()
    TUI_APP_TABLE_NROWS=0
    TUI_APP_TABLE_NCOLS=0
    TUI_APP_TABLE_VIS=0
    return "${E_SUCCESS:-0}"
}

# @description Declare a titled window (box). Windows join the focus order
# @description (before the buttons); redefining an id keeps its position.
# @description Объявить окно (рамку с заголовком). Окна входят в порядок
# @description фокуса (перед кнопками); переопределение id сохраняет позицию.
# @param $1 id, $2 title, $3 row, $4 col, $5 width, $6 height, $7 [style]
tui::app::window() {
    local -r id="${1:?window id required}" title="${2:-}"
    local -r row="${3:-2}" col="${4:-2}" w="${5:-40}" h="${6:-10}" style="${7-}"
    TUI_APP_WINDOWS["${id}"]="${title}"$'\t'"${row}"$'\t'"${col}"$'\t'"${w}"$'\t'"${h}"$'\t'"${style}"
    local -i seen=0
    local wid
    for wid in "${TUI_APP_WINDOW_ORDER[@]}"; do
        [[ "${wid}" == "${id}" ]] && { seen=1; break; }
    done
    (( seen )) || TUI_APP_WINDOW_ORDER+=("${id}")
    return "${E_SUCCESS:-0}"
}

# @description Declare a button inside a window. Row/col are relative to the
# @description window's top-left corner (border excluded); redefining an id
# @description keeps its position in the focus order.
# @description Объявить кнопку внутри окна. row/col — относительно левого
# @description верхнего угла окна (рамка не входит); переопределение id
# @description сохраняет позицию в порядке фокуса.
# @param $1 window id, $2 button id, $3 label, $4 row, $5 col
tui::app::button() {
    local -r win="${1:?window id required}" id="${2:?button id required}"
    local -r label="${3:?label required}" row="${4:-0}" col="${5:-0}"
    if is::empty "${TUI_APP_WINDOWS["${win}"]:-}"; then
        log::warn "tui::app::button: unknown window \"${win}\", declare it with tui::app::window first"
    fi
    TUI_APP_BUTTONS["${id}"]="${win}"$'\t'"${label}"$'\t'"${row}"$'\t'"${col}"
    # Дедупликация: переопределение id не плодит дубликаты в порядке фокуса
    # Dedup: redefining an id does not add duplicates to the focus order
    local -i seen=0
    local bid
    for bid in "${TUI_APP_FOCUS_ORDER[@]}"; do
        [[ "${bid}" == "${id}" ]] && { seen=1; break; }
    done
    (( seen )) || TUI_APP_FOCUS_ORDER+=("${id}")
    return "${E_SUCCESS:-0}"
}

# @description Set the button (or table or tab strip) callback. A table's
#   callback fires on ENTER with the selected row's cells as arguments; a tab
#   strip's callback fires with the active tab label when tabs switch or on
#   ENTER.
# @description Задать колбэк кнопки (или таблицы, или полосы вкладок).
#   Колбэк таблицы срабатывает на ENTER с ячейками выбранной строки
#   аргументами; колбэк полосы вкладок срабатывает меткой активной вкладки
#   при переключении и на ENTER.
# @param $1 button, table or tabs id, $2 callback
tui::app::on() {
    local -r id="${1:?button id required}" cb="${2:?callback required}"
    if is::empty "${TUI_APP_BUTTONS["${id}"]:-}" \
        && [[ ! -v "TUI_APP_TABLE_HEADS[${id}]" ]] \
        && [[ ! -v "TUI_APP_TABS[${id}]" ]]; then
        log::warn "tui::app::on: unknown button, table or tabs \"${id}\", declare it with tui::app::button, tui::app::table or tui::app::tabs first"
    fi
    TUI_APP_CALLBACKS["${id}"]="${cb}"
    return "${E_SUCCESS:-0}"
}

# @description Bind keys (pipe-separated) to a callback with optional args.
# @description Explicit bindings always win over the default keys.
# @description Привязать клавиши (через |) к колбэку с опциональными
# @description аргументами. Явные биндинги всегда приоритетнее клавиш
# @description по умолчанию.
# @param $1 keys e.g. "up|k|ц", $2 callback, $@ [args passed to callback]
tui::app::bind() {
    local -r keys="${1:?keys required}" cb="${2:?callback required}"
    shift 2
    local argstr="${cb}"
    local arg
    for arg in "$@"; do
        if [[ "${arg}" == *$'\x1e'* ]]; then
            log::warn "tui::app::bind: argument contains the record separator, splitting may break"
        fi
        argstr+=$'\x1e'"${arg}"
    done
    local key
    local IFS='|'
    for key in ${keys}; do
        TUI_APP_BINDINGS["${key}"]="${argstr}"
    done
    return "${E_SUCCESS:-0}"
}

# @description Set the initial focus (button, window or tab strip).
# @description Установить начальный фокус (кнопку, окно или полосу вкладок).
# @param $1 button, window or tabs id
tui::app::focus() {
    local -r id="${1:?button or window id required}"
    if is::empty "${TUI_APP_BUTTONS["${id}"]:-}" && is::empty "${TUI_APP_WINDOWS["${id}"]:-}" \
        && [[ ! -v "TUI_APP_TABS[${id}]" ]]; then
        log::warn "tui::app::focus: unknown button, window or tabs \"${id}\", declare it with tui::app::window/tui::app::button/tui::app::tabs first"
    fi
    TUI_APP_FOCUS="${id}"
    return "${E_SUCCESS:-0}"
}

# @description Declare a tab strip (a row of labels) at an absolute screen
#   position. Tab strips join the focus order (after the buttons); redefining
#   an id keeps its position and resets the active tab to the first one.
#   At least one label is required.
# @description Объявить полосу вкладок (строку меток) на абсолютной позиции
#   экрана. Полосы вкладок входят в порядок фокуса (после кнопок);
#   переопределение id сохраняет позицию и сбрасывает активную вкладку на
#   первую. Нужна хотя бы одна метка.
# @param $1 id, $2 row, $3 col, $4.. tab labels
tui::app::tabs() {
    local -r id="${1:?tabs id required}" row="${2:?row required}" col="${3:?col required}"
    shift 3
    if (( $# == 0 )); then
        log::warn "tui::app::tabs: at least one label required"
        return "${E_INVALID:-1}"
    fi
    local labels=""
    local -i i
    for (( i = 1; i <= $#; i++ )); do
        (( i > 1 )) && labels+=$'\x1f'
        labels+="${!i}"
    done
    TUI_APP_TABS["${id}"]="${row}"$'\t'"${col}"$'\t'"${labels}"
    TUI_APP_TAB_CURSOR["${id}"]=0
    # Дедупликация: переопределение id не плодит дубликаты в порядке фокуса
    # Dedup: redefining an id does not add duplicates to the focus order
    local -i seen=0
    local tid
    for tid in "${TUI_APP_FOCUS_ORDER[@]}"; do
        [[ "${tid}" == "${id}" ]] && { seen=1; break; }
    done
    (( seen )) || TUI_APP_FOCUS_ORDER+=("${id}")
    return "${E_SUCCESS:-0}"
}

# @description Print the active tab label of a tab strip.
# @description Напечатать метку активной вкладки полосы вкладок.
# @param $1 tab strip id
# @stdout active tab label
tui::app::tabs::active() {
    local -r id="${1:?tabs id required}"
    if [[ ! -v "TUI_APP_TABS[${id}]" ]]; then
        log::warn "tui::app::tabs::active: unknown tabs \"${id}\", declare it with tui::app::tabs first"
        return "${E_INVALID:-1}"
    fi
    local data="${TUI_APP_TABS[${id}]}"
    local row col labels
    IFS=$'\t' read -r row col labels <<< "${data}"
    local -a tl=()
    IFS=$'\x1f' read -ra tl <<< "${labels}"
    local -i cur="${TUI_APP_TAB_CURSOR[${id}]:-0}"
    (( cur < 0 || cur >= ${#tl[@]} )) && cur=0
    printf '%s' "${tl[cur]}"
    return "${E_SUCCESS:-0}"
}

# @description Set the active tab of a tab strip by its label.
# @description Задать активную вкладку полосы вкладок по её метке.
# @param $1 tab strip id, $2 tab label
tui::app::tabs::set() {
    local -r id="${1:?tabs id required}" label="${2:?tab label required}"
    if [[ ! -v "TUI_APP_TABS[${id}]" ]]; then
        log::warn "tui::app::tabs::set: unknown tabs \"${id}\", declare it with tui::app::tabs first"
        return "${E_INVALID:-1}"
    fi
    local data="${TUI_APP_TABS[${id}]}"
    local row col labels
    IFS=$'\t' read -r row col labels <<< "${data}"
    local -a tl=()
    IFS=$'\x1f' read -ra tl <<< "${labels}"
    local -i i
    for (( i = 0; i < ${#tl[@]}; i++ )); do
        if [[ "${tl[i]}" == "${label}" ]]; then
            TUI_APP_TAB_CURSOR["${id}"]="${i}"
            return "${E_SUCCESS:-0}"
        fi
    done
    log::warn "tui::app::tabs::set: unknown tab \"${label}\" in tabs \"${id}\""
    return "${E_INVALID:-1}"
}

# @description Set the statusbar text.
# @description Задать текст статус-бара.
# @param $1 text
tui::app::statusbar() {
    local -r text="${1:-}"
    TUI_APP_STATUS="${text}"
    return "${E_SUCCESS:-0}"
}

# @description Register an extra draw callback (custom content such as a
# @description list). Called after windows/buttons, before the statusbar.
# @description Зарегистрировать дополнительный draw-колбэк (произвольный
# @description контент, например список). Вызывается после окон/кнопок.
# @param $1 callback
tui::app::draw_hook() {
    local -r cb="${1:?callback required}"
    TUI_APP_DRAW_HOOKS+=("${cb}")
    return "${E_SUCCESS:-0}"
}

# @description Open a message dialog. Enter/Esc/q closes it, then the
# @description optional close callback runs.
# @description Открыть модалку сообщения. Enter/Esc/q закрывают её, затем
# @description выполняется необязательный колбэк закрытия.
# @param $1 title, $2 text, $3 [on close callback]
tui::app::message_modal() {
    local -r title="${1:?title required}" text="${2:-}" close_cb="${3-}"
    TUI_APP_MODAL="message"
    TUI_APP_MODAL_TITLE="${title}"
    TUI_APP_MODAL_TEXT="${text}"
    TUI_APP_MODAL_CLOSE="${close_cb}"
    return "${E_SUCCESS:-0}"
}

# @description Open an input modal. On Enter the submit callback runs with
# @description the text as $1; on Esc the cancel callback (if any) runs.
# @description Открыть модалку ввода. По Enter вызывается колбэк
# @description подтверждения с текстом в $1; по Esc — колбэк отмены.
# @param $1 title, $2 on submit callback, $3 [on cancel callback],
# @param $4 [prefill text]
tui::app::input_modal() {
    local -r title="${1:?title required}" submit="${2:?submit callback required}"
    local -r cancel="${3-}" prefill="${4-}"
    TUI_APP_MODAL="input"
    TUI_APP_MODAL_TITLE="${title}"
    TUI_APP_MODAL_SUBMIT="${submit}"
    TUI_APP_MODAL_CANCEL="${cancel}"
    TUI_APP_INPUT="${prefill}"
    TUI_APP_INPUT_CURSOR=${#prefill}
    return "${E_SUCCESS:-0}"
}

# @description Open a Yes/No confirm modal. Enter/y activates the selected
# @description option, Esc/n cancels, Left/Right/Tab switches the option.
# @description Открыть модалку подтверждения Да/Нет. Enter/y активируют
# @description выбранный вариант, Esc/n отменяют, ←/→/Tab переключают.
# @param $1 title, $2 text, $3 on yes callback, $4 [on cancel callback]
tui::app::confirm_modal() {
    local -r title="${1:?title required}" text="${2:-}"
    local -r yes_cb="${3:?yes callback required}" cancel_cb="${4-}"
    TUI_APP_MODAL="confirm"
    TUI_APP_MODAL_TITLE="${title}"
    TUI_APP_MODAL_TEXT="${text}"
    TUI_APP_MODAL_YES="${yes_cb}"
    TUI_APP_MODAL_CANCEL="${cancel_cb}"
    TUI_APP_CONFIRM_SEL=0
    return "${E_SUCCESS:-0}"
}

# @description Open a multi-select picker modal. Items keep their original
# @description order; the selection is keyed by original index, so it survives
# @description filtering. `/` enters filter mode (case-insensitive substring);
# @description space toggles the item under the cursor; UP/DOWN/PGUP/PGDN/
# @description HOME/END navigate the list (long lists scroll); ENTER submits
# @description (the callback receives the selected values as arguments, in
# @description original order); ESC cancels; in filter mode ESC clears the
# @description filter and stays, BACKSPACE edits it, ENTER leaves the mode;
# @description q/Q/й/Й cancel.
# @description Открыть модалку мультивыбора. Элементы сохраняют исходный порядок;
# @description выбор привязан к исходному индексу и переживает фильтрацию.
# @description `/` включает режим фильтра (подстрока без учёта регистра);
# @description space переключает элемент под курсором; UP/DOWN/PGUP/PGDN/
# @description HOME/END ходят по списку (длинный список прокручивается);
# @description ENTER подтверждает (колбэк получает выбранные значения аргументами
# @description в исходном порядке); ESC отменяет; в режиме фильтра ESC
# @description очищает фильтр и остаётся в пикере, BACKSPACE правит его,
# @description ENTER выходит из режима; отмена также по q/Q/й/Й.
# @param $1 title, $2 submit callback, $3 [cancel callback, only if it names an
# @param existing function], $4.. items
tui::app::picker_modal() {
    local -r title="${1:?picker title required}" submit="${2:?submit callback required}"
    # Третий аргумент — колбэк отмены, только если это имя существующей
    # функции; иначе это первый элемент списка (см. док-блок).
    # The third argument is the cancel callback only when it names an
    # existing function; otherwise it is the first item (see docblock).
    local cancel=""
    if [[ -n "${3-}" ]] && is::function "${3-}"; then
        cancel="$3"
        (( $# > 3 )) && shift 3 || shift $#
    else
        shift 2
    fi
    TUI_APP_PICKER_ITEMS=()
    (($#)) && TUI_APP_PICKER_ITEMS=("$@")
    TUI_APP_MODAL="picker"
    TUI_APP_MODAL_TITLE="${title}"
    TUI_APP_MODAL_SUBMIT="${submit}"
    TUI_APP_MODAL_CANCEL="${cancel}"
    TUI_APP_PICKER_FILTER=""
    TUI_APP_PICKER_FILTER_MODE=0
    TUI_APP_PICKER_CURSOR=0
    TUI_APP_PICKER_SEL=()
    tui::app::__picker_rebuild
    return "${E_SUCCESS:-0}"
}

# @description Open a form modal. Fields are declared as "type:name:label"
# @description or "type:name:label:extra" strings:
# @description   text:name:label[:initial]  — single-line text;
# @description   password:name:label[:init] — text shown as asterisks;
# @description   select:name:label:a,b,c    — choose one of a/b/c (initial = first);
# @description   checkbox:name:label        — toggled with space/LEFT/RIGHT (initial = off).
# @description TAB/BTAB move between fields (UP/DOWN do the same outside a
# @description select); in a text field LEFT/RIGHT move the caret, HOME/END
# @description jump to its ends, BACKSPACE deletes; in a select LEFT/RIGHT/
# @description UP/DOWN cycle options; a checkbox toggles with space or LEFT/
# @description RIGHT. ENTER validates (see
# @description tui::app::form::validate) and submits: the callback receives
# @description name=value pairs in field order; ESC cancels. Field values stay
# @description readable with tui::app::form::value after the modal closes.
# @description Открыть модалку формы. Поля объявляются строками
# @description "type:name:label" или "type:name:label:extra":
# @description   text:name:label[:initial]  — строка в одну строку;
# @description   password:name:label[:init] — текст, отображаемый звёздочками;
# @description   select:name:label:a,b,c    — выбор одного из a/b/c (начальное — первое);
# @description   checkbox:name:label        — переключается пробелом/LEFT/RIGHT (начальное — выкл).
# @description TAB/BTAB переключают поля (UP/DOWN — тоже вне select); в
# @description текстовом поле LEFT/RIGHT двигают каретку, HOME/END — в
# @description начало/конец, BACKSPACE стирает; в select LEFT/RIGHT/UP/DOWN
# @description перебирают варианты; checkbox переключается пробелом или LEFT/
# @description RIGHT. ENTER проверяет (см.
# @description tui::app::form::validate) и отправляет: колбэк получает пары
# @description name=value в порядке полей; ESC отменяет. Значения полей доступны
# @description через tui::app::form::value и после закрытия модалки.
# @param $1 title, $2 submit callback, $3 [cancel callback, only if it names an
# @param existing function], $4.. field specs
tui::app::form() {
    local -r title="${1:?form title required}" submit="${2:?submit callback required}"
    # Третий аргумент — колбэк отмены, только если это имя существующей
    # функции; иначе это первое описание поля (см. док-блок).
    # The third argument is the cancel callback only when it names an
    # existing function; otherwise it is the first field spec (see docblock).
    local cancel=""
    if [[ -n "${3-}" ]] && is::function "${3-}"; then
        cancel="$3"
        if (( $# > 3 )); then shift 3; else shift $#; fi
    else
        shift 2
    fi
    TUI_APP_FORM_FIELDS=()
    TUI_APP_FORM_VALUES=()
    TUI_APP_FORM_ERR=""
    local spec type rest name label extra initial
    while (( $# )); do
        spec="$1"; shift
        type="${spec%%:*}"
        rest="${spec#*:}"
        name="${rest%%:*}"
        rest="${rest#*:}"
        if [[ "${spec}" == *:*:*:* ]]; then
            label="${rest%%:*}"
            extra="${rest#*:}"
        else
            label="${rest}"
            extra=""
        fi
        if [[ -z "${name}" ]]; then
            log::warn "tui::app::form: field \"$spec\" has no name, skipped"
            continue
        fi
        case "${type}" in
            text|password)
                TUI_APP_FORM_VALUES["${name}"]="${extra}"
                ;;
            select)
                local -a opts=()
                IFS=',' read -ra opts <<< "${extra}"
                TUI_APP_FORM_VALUES["${name}"]="${opts[0]:-}"
                ;;
            checkbox)
                TUI_APP_FORM_VALUES["${name}"]="0"
                ;;
            *)
                log::warn "tui::app::form: unknown field type \"${type}\" in \"$spec\", skipped"
                continue
                ;;
        esac
        TUI_APP_FORM_FIELDS+=("${type}"$'\x1f'"${name}"$'\x1f'"${label}"$'\x1f'"${extra}")
    done
    TUI_APP_MODAL="form"
    TUI_APP_MODAL_TITLE="${title}"
    TUI_APP_MODAL_SUBMIT="${submit}"
    TUI_APP_MODAL_CANCEL="${cancel}"
    TUI_APP_FORM_CURSOR=0
    TUI_APP_FORM_SCROLL=0
    TUI_APP_FORM_ICOL=0
    return "${E_SUCCESS:-0}"
}

# @description Read a form field value (works while the form modal is open and
# @description after it closes, until the next tui::app::form call or __reset).
# @description Прочитать значение поля формы (работает, пока модалка открыта,
# @description и после её закрытия, до следующего вызова tui::app::form или
# @description __reset).
# @param $1 field name
tui::app::form::value() {
    local -r name="${1:?field name required}"
    printf '%s' "${TUI_APP_FORM_VALUES["${name}"]-}"
    return "${E_SUCCESS:-0}"
}

# @description Set a form field value by name (use before or while the form is
# @description open; the field must be declared by tui::app::form).
# @description Задать значение поля формы по имени (до открытия или пока форма
# @description открыта; поле должно быть объявлено в tui::app::form).
# @param $1 field name, $2 value
tui::app::form::set() {
    local -r name="${1:?field name required}" value="${2-}"
    local f fname
    local -a fparts=()
    local found=0
    for f in "${TUI_APP_FORM_FIELDS[@]}"; do
        IFS=$'\x1f' read -ra fparts <<< "${f}"
        fname="${fparts[1]:-}"
        if [[ "${fname}" == "${name}" ]]; then
            found=1
            break
        fi
    done
    if (( found == 0 )); then
        log::warn "tui::app::form::set: unknown field \"${name}\", declare it with tui::app::form first"
        return "${E_BAD_ARG:-1}"
    fi
    TUI_APP_FORM_VALUES["${name}"]="${value}"
    return "${E_SUCCESS:-0}"
}

# @description Set the form validation callback. It runs on ENTER with no
# @description arguments; a zero exit status accepts the form, non-zero keeps
# @description it open and shows TUI_APP_FORM_ERR (the callback may set it to a
# @description custom message; default: "validation failed").
# @description Задать колбэк валидации формы. Вызывается на ENTER без
# @description аргументов; нулевой код возврата принимает форму, ненулевой
# @description оставляет форму открытой и показывает TUI_APP_FORM_ERR (колбэк
# @description может задать его в своё сообщение; по умолчанию "validation
# @description failed").
# @param $1 callback name
tui::app::form::validate() {
    TUI_APP_FORM_VALIDATE="${1:?callback required}"
    return "${E_SUCCESS:-0}"
}

# @description Register a command for the command palette (opened with
# @description Ctrl-P or tui::app::palette::open). The callback is invoked
# @description with the command name as its argument when the user confirms
# @description the entry. Redefining a name keeps its position in the list.
# @description Зарегистрировать команду для палитры команд (открывается
# @description Ctrl-P или tui::app::palette::open). Колбэк вызывается с именем
# @description команды аргументом при подтверждении записи. Переопределение
# @description имени сохраняет позицию в списке.
# @param $1 command name, $2 description, $3 callback name
tui::app::palette::add() {
    local -r name="${1:?palette command name required}" desc="${2:-}"
    local -r cb="${3:?palette command callback required}"
    TUI_APP_PALETTE_CMDS["${name}"]="${desc}"$'\x1f'"${cb}"
    # Новое имя добавляется в конец; переопределение сохраняет позицию
    # A new name joins the end; redefining keeps the position
    local -i i
    for (( i = 0; i < ${#TUI_APP_PALETTE_ORDER[@]}; i++ )); do
        [[ "${TUI_APP_PALETTE_ORDER[i]}" == "${name}" ]] && return "${E_SUCCESS:-0}"
    done
    TUI_APP_PALETTE_ORDER+=("${name}")
    return "${E_SUCCESS:-0}"
}

# @description Open the command palette modal. It lists the registered
# @description commands (tui::app::palette::add); typing filters them (case-
# @description insensitive subsequence, commands whose first match comes
# @description earlier rank higher), UP/DOWN/PGUP/PGDN/HOME/END navigate the
# @description list (long lists scroll), ENTER runs the command under the
# @description cursor (its callback receives the command name), ESC closes.
# @description Открыть модалку палитры команд. Показывает зарегистрированные
# @description команды (tui::app::palette::add); ввод фильтрует их
# @description (подпоследовательность без учёта регистра, выше команды с более
# @description ранним первым совпадением), UP/DOWN/PGUP/PGDN/HOME/END ходят по
# @description списку (длинный список прокручивается), ENTER выполняет команду
# @description под курсором (её колбэк получает имя команды аргументом), ESC
# @description закрывает палитру.
# @param $1 [title, default "Commands"]
tui::app::palette::open() {
    TUI_APP_MODAL="palette"
    TUI_APP_MODAL_TITLE="${1:-Commands}"
    TUI_APP_MODAL_SUBMIT=""
    TUI_APP_MODAL_CANCEL=""
    TUI_APP_PALETTE_FILTER=""
    TUI_APP_PALETTE_CURSOR=0
    TUI_APP_PALETTE_SCROLL=0
    tui::app::__palette_rebuild
    return "${E_SUCCESS:-0}"
}

# @description Declare a table widget inside a window. The table creates a
#   window (box + focus), so TAB/ENTER and focus navigation work as usual.
#   Columns are optional arguments; without them the table has a single
#   unnamed column (or headers derived from TSV command output, see
#   tui::app::table::cmd). When the table has focus, UP/DOWN/PGUP/PGDN/
#   HOME/END navigate its rows and ENTER runs the callback with the selected
#   row's cells as arguments; TAB still moves focus. F5 reloads a command-
#   backed table.
# @description Объявить виджет таблицы внутри окна. Таблица создаёт окно
#   (рамку + фокус), поэтому TAB/ENTER и навигация фокуса работают как обычно.
#   Колонки — необязательные аргументы; без них у таблицы одна безымянная
#   колонка (или заголовки из TSV-вывода команды, см. tui::app::table::cmd).
#   Когда фокус на таблице, UP/DOWN/PGUP/PGDN/HOME/END курсорно ходят по
#   строкам, а ENTER вызывает колбэк с ячейками выбранной строки аргументами;
#   TAB по-прежнему переводит фокус. F5 перезапускает таблицу-источник команды.
# @param $1 id, $2 title, $3 row, $4 col, $5 width, $6 height, $7.. column names
tui::app::table() {
    local -r id="${1:?table id required}" title="${2:-}"
    local -r row="${3:-2}" col="${4:-2}" w="${5:-40}" h="${6:-10}"
    tui::app::window "${id}" "${title}" "${row}" "${col}" "${w}" "${h}"
    local heads=""
    if (( $# > 6 )); then
        shift 6
        local -i i
        for (( i = 1; i <= $#; i++ )); do
            (( i > 1 )) && heads+=$'\x1f'
            heads+="${!i}"
        done
    fi
    TUI_APP_TABLE_HEADS["${id}"]="${heads}"
    TUI_APP_TABLE_ROWS["${id}"]=""
    TUI_APP_TABLE_CURSOR["${id}"]=0
    TUI_APP_TABLE_SCROLL["${id}"]=0
    return "${E_SUCCESS:-0}"
}

# @description Append a row to a table. Each cell is a separate argument.
# @description Добавить строку в таблицу. Каждая ячейка — отдельный аргумент.
# @param $1 table id, $2.. cells
tui::app::table::add() {
    local -r id="${1:?table id required}"
    shift
    [[ -v "TUI_APP_TABLE_HEADS[${id}]" ]] || {
        log::warn "tui::app::table::add: unknown table \"${id}\", declare it with tui::app::table first"
        return "${E_INVALID:-1}"
    }
    local -i i
    local joined=""
    for (( i = 1; i <= $#; i++ )); do
        (( i > 1 )) && joined+=$'\x1f'
        joined+="${!i}"
    done
    if [[ -n "${TUI_APP_TABLE_ROWS[${id}]:-}" ]]; then
        TUI_APP_TABLE_ROWS["${id}"]+=$'\n'"${joined}"
    else
        TUI_APP_TABLE_ROWS["${id}"]="${joined}"
    fi
    return "${E_SUCCESS:-0}"
}

# @description Set the table's data command and run it now; its stdout lines
#   become rows. A tab-separated line splits into cells; any other line is a
#   single cell. When no columns were declared and the first line is
#   tab-separated, that line becomes the header row. F5 inside the table
#   re-runs the command. With no command arguments the command is cleared.
# @description Задать команду-источник таблицы и запустить её сразу; строки
#   stdout становятся строками таблицы. Строка с табами разбивается на ячейки;
#   любая другая — одна ячейка. Когда колонки не объявлены и первая строка
#   через табы, она становится строкой заголовков. F5 внутри таблицы
#   перезапускает команду. Без аргументов команды они очищаются.
# @param $1 table id, $2.. command and arguments
tui::app::table::cmd() {
    local -r id="${1:?table id required}"
    shift
    if (( $# == 0 )); then
        TUI_APP_TABLE_CMD["${id}"]=""
        return "${E_SUCCESS:-0}"
    fi
    local -i i
    local joined=""
    for (( i = 1; i <= $#; i++ )); do
        (( i > 1 )) && joined+=$'\x1e'
        joined+="${!i}"
    done
    TUI_APP_TABLE_CMD["${id}"]="${joined}"
    tui::app::__table_run "${id}"
    return "${E_SUCCESS:-0}"
}

# @description Close the active modal.
# @description Закрыть активную модалку.
tui::app::close_modal() {
    TUI_APP_MODAL=""
    TUI_APP_INPUT=""
    TUI_APP_INPUT_CURSOR=0
    TUI_APP_CONFIRM_SEL=0
    TUI_APP_PICKER_ITEMS=()
    TUI_APP_PICKER_VIEW=()
    TUI_APP_PICKER_SEL=()
    TUI_APP_PICKER_FILTER=""
    TUI_APP_PICKER_FILTER_MODE=0
    TUI_APP_PICKER_CURSOR=0
    TUI_APP_PICKER_SCROLL=0
    TUI_APP_PALETTE_FILTER=""
    TUI_APP_PALETTE_VIEW=()
    TUI_APP_PALETTE_CURSOR=0
    TUI_APP_PALETTE_SCROLL=0
    TUI_APP_FORM_ERR=""
    return "${E_SUCCESS:-0}"
}

# @description Request the app loop to stop (call from a callback).
# @description Попросить цикл приложения остановиться (вызов из колбэка).
tui::app::quit() {
    TUI_APP_STOP=1
    return "${E_SUCCESS:-0}"
}

# @private
# @description Draw all windows, buttons, statusbar and the active modal.
# @description Нарисовать окна, кнопки, статус-бар и активную модалку.
tui::app::__draw() {
    local wid data title row col w h style box_style label_style variant
    # Порядок объявления — детерминированная отрисовка (перекрывающиеся окна)
    # Declaration order — deterministic drawing (overlapping windows)
    for wid in "${TUI_APP_WINDOW_ORDER[@]}"; do
        data="${TUI_APP_WINDOWS["${wid}"]:-}"
        is::empty "${data}" && continue
        IFS=$'\t' read -r title row col w h style <<< "${data}"
        # Сброс перед каждой итерацией: локалы объявления функции не
        # обнуляются циклом / Reset per iteration: function-scope locals
        # do not clear themselves between loop passes
        box_style="${style}" label_style="" variant=""
        if [[ "${wid}" == "${TUI_APP_FOCUS}" ]]; then
            # Фокус: двойная рамка + лейбл в стиле темы label
            # Focus: double frame + label in the theme label style
            is::empty "${box_style}" && tui::theme::out box_style border focus
            tui::theme::out label_style label
            variant="double"
        elif is::empty "${box_style}"; then
            tui::theme::out box_style border
        fi
        if is::not_empty "${variant}"; then
            tui::box "${row}" "${col}" "${w}" "${h}" "${title}" "${box_style}" \
                "" "${label_style}" "${variant}"
        else
            tui::box "${row}" "${col}" "${w}" "${h}" "${title}" "${box_style}"
        fi
        # Содержимое таблицы рисуется поверх рамки окна
        # Table contents draw over the window frame
        if [[ -v "TUI_APP_TABLE_HEADS[${wid}]" ]]; then
            tui::app::__draw_table "${wid}"
        fi
    done

    local id bdata win label brow bcol
    for id in "${TUI_APP_FOCUS_ORDER[@]}"; do
        bdata="${TUI_APP_BUTTONS["${id}"]:-}"
        is::empty "${bdata}" && continue
        IFS=$'\t' read -r win label brow bcol <<< "${bdata}"
        data="${TUI_APP_WINDOWS["${win}"]:-}"
        is::empty "${data}" && continue
        IFS=$'\t' read -r title row col w h style <<< "${data}"
        local abs_r=$(( row + brow )) abs_c=$(( col + bcol ))
        local st
        if [[ "${id}" == "${TUI_APP_FOCUS}" ]]; then
            tui::theme::out st button focus
        else
            tui::theme::out st button
        fi
        tui::put "${abs_r}" "${abs_c}" "[ ${label} ]" "${st}"
    done

    # Полосы вкладок — поверх всего, в порядке объявления
    # Tab strips draw on top, in declaration order
    local tid
    for tid in "${TUI_APP_FOCUS_ORDER[@]}"; do
        [[ -v "TUI_APP_TABS[${tid}]" ]] && tui::app::__draw_tabs "${tid}"
    done
    return 0
}

# @private
# @description Draw the active modal.
# @description Нарисовать активную модалку.
tui::app::__draw_modal() {
    local -i w=56 h=7
    local st
    tui::theme::out st modal
    case "${TUI_APP_MODAL}" in
        message)
            tui::center "${w}" "${h}"
            tui::box "${TUI_CENTER_Y}" "${TUI_CENTER_X}" "${w}" "${h}" \
                "${TUI_APP_MODAL_TITLE}" "${st}"
            tui::put $(( TUI_CENTER_Y + 2 )) $(( TUI_CENTER_X + 2 )) \
                "${TUI_APP_MODAL_TEXT:0:$(( w - 4 ))}"
            tui::put $(( TUI_CENTER_Y + 4 )) $(( TUI_CENTER_X + w / 2 - 3 )) \
                "[ OK ]" "$(tui::theme::get ok sel)"
            ;;
        input)
            tui::center "${w}" 5
            tui::box "${TUI_CENTER_Y}" "${TUI_CENTER_X}" "${w}" 5 \
                "${TUI_APP_MODAL_TITLE}" "${st}"
            tui::put $(( TUI_CENTER_Y + 2 )) $(( TUI_CENTER_X + 2 )) "▸"
            tui::input $(( TUI_CENTER_Y + 2 )) $(( TUI_CENTER_X + 4 )) $(( w - 6 )) \
                "${TUI_APP_INPUT}" "${TUI_APP_INPUT_CURSOR}"
            ;;
        confirm)
            tui::confirm "${TUI_APP_MODAL_TITLE}" "${TUI_APP_MODAL_TEXT}" \
                "${TUI_APP_CONFIRM_SEL}"
            ;;
        picker)
            # Height: top border + filter line + one row per visible item +
            #   bottom border, clamped to the screen. Rows outside the scroll
            #   window are skipped.
            # Высота: верхняя рамка + строка фильтра + по строке на видимый
            #   элемент + нижняя рамка, с зажимом по экрану. Строки вне окна
            #   прокрутки пропускаются.
            local -i i r ph vis scroll
            local mark text rst
            ph=$(( ${#TUI_APP_PICKER_VIEW[@]} + 4 ))
            (( ph > TUI_LINES - 2 )) && ph=$(( TUI_LINES - 2 ))
            vis=$(( ph - 4 ))
            (( vis < 0 )) && vis=0
            scroll="${TUI_APP_PICKER_SCROLL}"
            (( scroll < 0 )) && scroll=0
            tui::center "${w}" "${ph}"
            tui::box "${TUI_CENTER_Y}" "${TUI_CENTER_X}" "${w}" "${ph}" \
                "${TUI_APP_MODAL_TITLE}" "${st}"
            if (( TUI_APP_PICKER_FILTER_MODE )); then
                tui::put $(( TUI_CENTER_Y + 2 )) $(( TUI_CENTER_X + 2 )) \
                    "/ ${TUI_APP_PICKER_FILTER}▏"
            elif is::not_empty "${TUI_APP_PICKER_FILTER}"; then
                tui::put $(( TUI_CENTER_Y + 2 )) $(( TUI_CENTER_X + 2 )) \
                    "/ ${TUI_APP_PICKER_FILTER}" "$(tui::theme::get accent)"
            fi
            for (( i = scroll; i < ${#TUI_APP_PICKER_VIEW[@]}; i++ )); do
                (( i - scroll >= vis )) && break
                r=$(( TUI_CENTER_Y + 3 + i - scroll ))
                if (( i == TUI_APP_PICKER_CURSOR )); then
                    rst="$(tui::theme::get sel)"
                else
                    rst=""
                fi
                text="${TUI_APP_PICKER_ITEMS[${TUI_APP_PICKER_VIEW[${i}]}]}"
                text="${text:0:$(( w - 8 ))}"
                if [[ -n "${TUI_APP_PICKER_SEL[${TUI_APP_PICKER_VIEW[${i}]}]:-}" ]]; then
                    mark="[x] "
                else
                    mark="[ ] "
                fi
                tui::put "${r}" $(( TUI_CENTER_X + 3 )) "${mark}${text}" "${rst}"
            done
            ;;
        palette)
            # Высота: как у пикера — верхняя рамка + строка фильтра + по
            #   строке на видимую команду + нижняя рамка, с зажимом по экрану.
            # Высота палитры: как у пикера.
            # Height: like the picker — top border + filter line + one row
            #   per visible command + bottom border, clamped to the screen.
            local -i i r ph vis scroll
            local name desc line rst mark
            ph=$(( ${#TUI_APP_PALETTE_VIEW[@]} + 4 ))
            (( ph > TUI_LINES - 2 )) && ph=$(( TUI_LINES - 2 ))
            vis=$(( ph - 4 ))
            (( vis < 0 )) && vis=0
            scroll="${TUI_APP_PALETTE_SCROLL}"
            (( scroll < 0 )) && scroll=0
            tui::center "${w}" "${ph}"
            tui::box "${TUI_CENTER_Y}" "${TUI_CENTER_X}" "${w}" "${ph}" \
                "${TUI_APP_MODAL_TITLE}" "${st}"
            # Строка фильтра видна всегда: ввод сразу фильтрует список
            # The filter line is always visible: typing filters at once
            tui::put $(( TUI_CENTER_Y + 2 )) $(( TUI_CENTER_X + 2 )) \
                "/ ${TUI_APP_PALETTE_FILTER}▏"
            for (( i = scroll; i < ${#TUI_APP_PALETTE_VIEW[@]}; i++ )); do
                (( i - scroll >= vis )) && break
                r=$(( TUI_CENTER_Y + 3 + i - scroll ))
                name="${TUI_APP_PALETTE_VIEW[${i}]}"
                desc="${TUI_APP_PALETTE_CMDS[${name}]:-}"
                desc="${desc%%$'\x1f'*}"
                if (( i == TUI_APP_PALETTE_CURSOR )); then
                    rst="$(tui::theme::get sel)"
                    mark="▸ "
                else
                    rst=""
                    mark="  "
                fi
                line="${name}"
                is::not_empty "${desc}" && line="${name} — ${desc}"
                line="${mark}${line}"
                line="${line:0:$(( w - 6 ))}"
                tui::put "${r}" $(( TUI_CENTER_X + 3 )) "${line}" "${rst}"
            done
            ;;
        form)
            # Height: top border + a spacer row + one row per visible field +
            #   optional error row + bottom border, clamped like the picker
            #   (fh <= TUI_LINES - 2 so the statusbar stays visible).
            # Высота: верхняя рамка + строка-отступ + по строке на видимое
            #   поле + строка ошибки (опционально) + нижняя рамка, с зажимом
            #   как у picker'а (fh <= TUI_LINES - 2, статус-бар виден).
            local -i i r fh vis err_row=0
            local ftype fname flabel fextra line rst mark
            local -a fp=()
            [[ -n "${TUI_APP_FORM_ERR}" ]] && err_row=1
            vis=$(( TUI_LINES - 6 ))
            (( vis < 1 )) && vis=1
            (( ${#TUI_APP_FORM_FIELDS[@]} < vis )) && vis=${#TUI_APP_FORM_FIELDS[@]}
            fh=$(( vis + 3 + err_row ))
            if (( fh > TUI_LINES - 2 )); then
                vis=$(( TUI_LINES - 5 - err_row ))
                (( vis < 1 )) && vis=1
                fh=$(( vis + 3 + err_row ))
            fi
            # Прокрутка к сфокусированному полю / Scroll to the focused field
            if (( TUI_APP_FORM_CURSOR < TUI_APP_FORM_SCROLL )); then
                TUI_APP_FORM_SCROLL="${TUI_APP_FORM_CURSOR}"
            elif (( TUI_APP_FORM_CURSOR >= TUI_APP_FORM_SCROLL + vis )); then
                TUI_APP_FORM_SCROLL=$(( TUI_APP_FORM_CURSOR - vis + 1 ))
            fi
            (( TUI_APP_FORM_SCROLL < 0 )) && TUI_APP_FORM_SCROLL=0
            tui::center 56 "${fh}"
            tui::box "${TUI_CENTER_Y}" "${TUI_CENTER_X}" 56 "${fh}" \
                "${TUI_APP_MODAL_TITLE}" "${st}"
            for (( i = TUI_APP_FORM_SCROLL; i < ${#TUI_APP_FORM_FIELDS[@]}; i++ )); do
                (( i - TUI_APP_FORM_SCROLL >= vis )) && break
                r=$(( TUI_CENTER_Y + 2 + i - TUI_APP_FORM_SCROLL ))
                IFS=$'\x1f' read -ra fp <<< "${TUI_APP_FORM_FIELDS[${i}]}"
                ftype="${fp[0]:-text}" fname="${fp[1]:-}" \
                    flabel="${fp[2]:-}" fextra="${fp[3]:-}"
                line="${TUI_APP_FORM_VALUES[${fname}]:-}"
                case "${ftype}" in
                    password)
                        line="$(printf '%*s' "${#line}" '' | tr ' ' '*')"
                        ;;
                    select)
                        line="◂ ${line} ▸"
                        ;;
                    checkbox)
                        if [[ "${TUI_APP_FORM_VALUES[${fname}]:-}" == "1" ]]; then
                            line="[x] ${flabel}"
                        else
                            line="[ ] ${flabel}"
                        fi
                        ;;
                    *)
                        line="${flabel}: ${line}"
                        ;;
                esac
                if (( i == TUI_APP_FORM_CURSOR )); then
                    rst="$(tui::theme::get sel)"
                    mark="▸ "
                else
                    rst=""
                    mark="  "
                fi
                tui::put "${r}" $(( TUI_CENTER_X + 2 )) \
                    "${mark}${line:0:52}" "${rst}"
            done
            if (( err_row )); then
                tui::put $(( TUI_CENTER_Y + fh - 2 )) $(( TUI_CENTER_X + 2 )) \
                    "${TUI_APP_FORM_ERR:0:52}" "$(tui::theme::get err)"
            fi
            ;;
    esac
    return 0
}

# @private
# @description Move focus to the next/previous focusable element: windows in
# @description declaration order, then buttons and tab strips in the shared
# @description focus order (cyclic). With no focus yet (or a vanished focus):
# @description next picks the first element, prev the last.
# @description Переместить фокус на следующий/предыдущий фокусируемый элемент:
# @description окна в порядке объявления, затем кнопки и полосы вкладок в
# @description общем порядке фокуса (циклично). Без фокуса
# @description (или если фокус исчез): next — первый элемент, prev — последний.
# @param $1 direction: next|prev
tui::app::__focus_move() {
    local -r dir="${1:-next}"
    local -i nw=${#TUI_APP_WINDOW_ORDER[@]} nb=${#TUI_APP_FOCUS_ORDER[@]}
    local -i n=$(( nw + nb ))
    (( n == 0 )) && return 0
    local -i cur=-1 i
    if is::not_empty "${TUI_APP_FOCUS}"; then
        for (( i = 0; i < nw; i++ )); do
            [[ "${TUI_APP_WINDOW_ORDER[${i}]}" == "${TUI_APP_FOCUS}" ]] && { cur="${i}"; break; }
        done
        if (( cur < 0 )); then
            for (( i = 0; i < nb; i++ )); do
                [[ "${TUI_APP_FOCUS_ORDER[${i}]}" == "${TUI_APP_FOCUS}" ]] && { cur=$(( nw + i )); break; }
            done
        fi
    fi
    if (( cur < 0 )); then
        if [[ "${dir}" == "prev" ]]; then cur=$(( n - 1 )); else cur=0; fi
    elif [[ "${dir}" == "prev" ]]; then
        cur=$(( (cur + n - 1) % n ))
    else
        cur=$(( (cur + 1) % n ))
    fi
    if (( cur < nw )); then
        TUI_APP_FOCUS="${TUI_APP_WINDOW_ORDER[${cur}]}"
    else
        TUI_APP_FOCUS="${TUI_APP_FOCUS_ORDER[cur - nw]}"
    fi
    return 0
}

# @private
# @description Handle one key in the input modal.
# @description Обработать одну клавишу в модалке ввода.
tui::app::__key_input() {
    case "${TUI_KEY}" in
        ENTER)
            local text="${TUI_APP_INPUT}"
            tui::app::close_modal
            "${TUI_APP_MODAL_SUBMIT}" "${text}"
            ;;
        ESC)
            tui::app::close_modal
            is::not_empty "${TUI_APP_MODAL_CANCEL}" && "${TUI_APP_MODAL_CANCEL}"
            ;;
        BACKSPACE)
            if (( TUI_APP_INPUT_CURSOR > 0 )); then
                TUI_APP_INPUT="${TUI_APP_INPUT:0:${TUI_APP_INPUT_CURSOR}-1}${TUI_APP_INPUT:${TUI_APP_INPUT_CURSOR}}"
                TUI_APP_INPUT_CURSOR=$(( TUI_APP_INPUT_CURSOR - 1 ))
            fi
            ;;
        LEFT)
            if (( TUI_APP_INPUT_CURSOR > 0 )); then
                TUI_APP_INPUT_CURSOR=$(( TUI_APP_INPUT_CURSOR - 1 ))
            fi
            ;;
        RIGHT)
            if (( TUI_APP_INPUT_CURSOR < ${#TUI_APP_INPUT} )); then
                TUI_APP_INPUT_CURSOR=$(( TUI_APP_INPUT_CURSOR + 1 ))
            fi
            ;;
        *)
            case "${TUI_KEY}" in
                ENTER|ESC|BACKSPACE|LEFT|RIGHT|UP|DOWN|TAB|UNKNOWN) return 0 ;;
            esac
            # Только печатаемые символы; управляющие (Ctrl-…) игнорируются
            # Printable characters only; control chars (Ctrl-…) are ignored
            [[ "${TUI_KEY}" == [[:print:]] ]] || return 0
            TUI_APP_INPUT="${TUI_APP_INPUT:0:${TUI_APP_INPUT_CURSOR}}${TUI_KEY}${TUI_APP_INPUT:${TUI_APP_INPUT_CURSOR}}"
            TUI_APP_INPUT_CURSOR=$(( TUI_APP_INPUT_CURSOR + 1 ))
            ;;
    esac
    return 0
}

# @private
# @description Rebuild the picker view: original indices whose item matches
# @description the filter as a case-insensitive substring (empty filter keeps
# @description everything). Clamps the cursor and scroll into the new view.
# @description Перестроить вид пикера: исходные индексы, у которых элемент
# @description содержит фильтр как подстроку без учёта регистра (пустой фильтр
# @description оставляет всё). Курсор и прокрутка зажимаются в новый вид.
tui::app::__picker_rebuild() {
    TUI_APP_PICKER_VIEW=()
    local -i i
    local text
    local -l fl="${TUI_APP_PICKER_FILTER}"
    for (( i = 0; i < ${#TUI_APP_PICKER_ITEMS[@]}; i++ )); do
        text="${TUI_APP_PICKER_ITEMS[${i}]}"
        local -l low="${text}"
        if [[ -z "${fl}" || "${low}" == *"${fl}"* ]]; then
            TUI_APP_PICKER_VIEW+=("${i}")
        fi
    done
    local -i n=${#TUI_APP_PICKER_VIEW[@]}
    if (( n == 0 )); then
        TUI_APP_PICKER_CURSOR=0
    elif (( TUI_APP_PICKER_CURSOR >= n )); then
        TUI_APP_PICKER_CURSOR=$(( n - 1 ))
    fi
    # Прокрутка не глубине списка / Scroll never deeper than the list
    local -i maxvis=$(( TUI_LINES - 6 ))
    (( maxvis < 1 )) && maxvis=1
    local -i maxscroll=$(( n - maxvis ))
    (( maxscroll < 0 )) && maxscroll=0
    (( TUI_APP_PICKER_SCROLL < 0 )) && TUI_APP_PICKER_SCROLL=0
    (( TUI_APP_PICKER_SCROLL > maxscroll )) && TUI_APP_PICKER_SCROLL=${maxscroll}
    return 0
}

# @private
# @description Handle one key in the picker modal.
# @description Обработать одну клавишу в модалке пикера.
tui::app::__key_picker() {
    # Режим фильтра: всё печатаемое идёт в фильтр
    # Filter mode: all printable keys go into the filter
    if (( TUI_APP_PICKER_FILTER_MODE )); then
        case "${TUI_KEY}" in
            BACKSPACE)
                TUI_APP_PICKER_FILTER="${TUI_APP_PICKER_FILTER%?}"
                tui::app::__picker_rebuild
                ;;
            ENTER)
                TUI_APP_PICKER_FILTER_MODE=0
                ;;
            ESC)
                TUI_APP_PICKER_FILTER=""
                TUI_APP_PICKER_FILTER_MODE=0
                tui::app::__picker_rebuild
                ;;
            UP|DOWN|LEFT|RIGHT|TAB|BTAB) return 0 ;;
            *)
                # Только печатаемые символы; управляющие (Ctrl-…) игнорируются
                # Printable characters only; control chars (Ctrl-…) are ignored
                [[ "${TUI_KEY}" == [[:print:]] ]] || return 0
                TUI_APP_PICKER_FILTER+="${TUI_KEY}"
                tui::app::__picker_rebuild
                ;;
        esac
        return 0
    fi
    case "${TUI_KEY}" in
        UP)
            (( TUI_APP_PICKER_CURSOR > 0 )) && \
                TUI_APP_PICKER_CURSOR=$(( TUI_APP_PICKER_CURSOR - 1 ))
            ;;
        DOWN)
            (( TUI_APP_PICKER_CURSOR + 1 < ${#TUI_APP_PICKER_VIEW[@]} )) && \
                TUI_APP_PICKER_CURSOR=$(( TUI_APP_PICKER_CURSOR + 1 ))
            ;;
        PGUP|PGDN|HOME|END)
            local -i n=${#TUI_APP_PICKER_VIEW[@]}
            local -i vis=$(( TUI_LINES - 6 ))
            (( vis < 1 )) && vis=1
            (( n < vis )) && vis=${n}
            case "${TUI_KEY}" in
                PGUP) TUI_APP_PICKER_CURSOR=$(( TUI_APP_PICKER_CURSOR - vis )) ;;
                PGDN) TUI_APP_PICKER_CURSOR=$(( TUI_APP_PICKER_CURSOR + vis )) ;;
                HOME) TUI_APP_PICKER_CURSOR=0 ;;
                END)  TUI_APP_PICKER_CURSOR=$(( n - 1 )) ;;
            esac
            (( TUI_APP_PICKER_CURSOR < 0 )) && TUI_APP_PICKER_CURSOR=0
            (( TUI_APP_PICKER_CURSOR >= n )) && TUI_APP_PICKER_CURSOR=$(( n - 1 ))
            ;;
        ' ')
            local -i idx=-1
            (( ${#TUI_APP_PICKER_VIEW[@]} > 0 )) && \
                idx="${TUI_APP_PICKER_VIEW[${TUI_APP_PICKER_CURSOR}]}"
            (( idx < 0 )) && return 0
            if [[ -n "${TUI_APP_PICKER_SEL[${idx}]:-}" ]]; then
                unset "TUI_APP_PICKER_SEL[${idx}]"
            else
                TUI_APP_PICKER_SEL[${idx}]=1
            fi
            ;;
        '/')
            TUI_APP_PICKER_FILTER_MODE=1
            ;;
        ENTER)
            # Значения фиксируются до сброса состояния
            # Values are captured before the state reset
            local -a sel_vals=()
            local -i i
            for (( i = 0; i < ${#TUI_APP_PICKER_ITEMS[@]}; i++ )); do
                [[ -n "${TUI_APP_PICKER_SEL[${i}]:-}" ]] && \
                    sel_vals+=("${TUI_APP_PICKER_ITEMS[${i}]}")
            done
            tui::app::close_modal
            "${TUI_APP_MODAL_SUBMIT}" ${sel_vals[@]+"${sel_vals[@]}"}
            ;;
        ESC|q|Q|й|Й)
            tui::app::close_modal
            is::not_empty "${TUI_APP_MODAL_CANCEL}" && "${TUI_APP_MODAL_CANCEL}"
            ;;
    esac
    # Прокрутка следует за курсором / Scroll follows the cursor
    local -i vn=${#TUI_APP_PICKER_VIEW[@]}
    local -i vvis=$(( TUI_LINES - 6 ))
    (( vvis < 1 )) && vvis=1
    (( vn < vvis )) && vvis=${vn}
    if (( TUI_APP_PICKER_CURSOR < TUI_APP_PICKER_SCROLL )); then
        TUI_APP_PICKER_SCROLL="${TUI_APP_PICKER_CURSOR}"
    elif (( TUI_APP_PICKER_CURSOR >= TUI_APP_PICKER_SCROLL + vvis )); then
        TUI_APP_PICKER_SCROLL=$(( TUI_APP_PICKER_CURSOR - vvis + 1 ))
    fi
    return 0
}

# @private
# @description Check whether the filter is a case-insensitive subsequence of
# @description the name; on success sets REPLY to the 0-based index of the
# @description first matched character (the ranking key: earlier is better),
# @description otherwise REPLY=-1. An empty filter matches at rank 0.
# @description Проверить, является ли фильтр подпоследовательностью имени без
# @description учёта регистра; при успехе кладёт в REPLY 0-основанный индекс
# @description первого совпавшего символа (ключ ранжирования: раньше — выше),
# @description иначе REPLY=-1. Пустой фильтр совпадает с рангом 0.
# @param $1 command name, $2 filter text; result in REPLY
tui::app::__palette_match() {
    local -r name_l="${1,,}" filt_l="${2,,}"
    if is::empty "${filt_l}"; then
        REPLY=0
        return 0
    fi
    local -i fi=0 i first=-1
    for (( i = 0; i < ${#name_l} && fi < ${#filt_l}; i++ )); do
        if [[ "${name_l:i:1}" == "${filt_l:fi:1}" ]]; then
            (( first < 0 )) && first=$i
            # fi=$(( fi + 1 )), а не (( fi++ )): пост-инкремент из нуля даёт
            # статус 1 и под errexit убивает оболочку
            fi=$(( fi + 1 ))
        fi
    done
    if (( fi == ${#filt_l} )); then
        REPLY=$first
    else
        REPLY=-1
    fi
    return 0
}

# @private
# @description Rebuild the palette view: with an empty filter it is the full
# @description registry in declaration order; otherwise the commands whose
# @description name contains the filter as a case-insensitive subsequence,
# @description ranked by the position of their first match (ties keep the
# @description declaration order). Resets the cursor and the scroll.
# @description Перестроить вид палитры: при пустом фильтре — весь реестр в
# @description порядке объявления; иначе команды, имя которых содержит фильтр
# @description как подпоследовательность без учёта регистра, отсортированные
# @description по позиции первого совпадения (при равенстве сохраняется
# @description порядок объявления). Сбрасывает курсор и прокрутку.
tui::app::__palette_rebuild() {
    TUI_APP_PALETTE_VIEW=()
    TUI_APP_PALETTE_CURSOR=0
    TUI_APP_PALETTE_SCROLL=0
    local name
    if is::empty "${TUI_APP_PALETTE_FILTER}"; then
        if (( ${#TUI_APP_PALETTE_ORDER[@]} > 0 )); then
            TUI_APP_PALETTE_VIEW=("${TUI_APP_PALETTE_ORDER[@]}")
        fi
        return 0
    fi
    # Кандидаты «ранг\x1fимя», затем устойчивая сортировка вставками по
    # рангу: одинаковые ранги сохраняют порядок объявления
    # Candidates "rank\x1fname", then a stable insertion sort by rank: equal
    # ranks keep the declaration order
    local -a cand=() sorted=()
    for name in ${TUI_APP_PALETTE_ORDER[@]+"${TUI_APP_PALETTE_ORDER[@]}"}; do
        tui::app::__palette_match "${name}" "${TUI_APP_PALETTE_FILTER}"
        (( REPLY >= 0 )) && cand+=("${REPLY}"$'\x1f'"${name}")
    done
    local -i i j rank jrank
    for (( i = 0; i < ${#cand[@]}; i++ )); do
        rank="${cand[i]%%$'\x1f'*}"
        j=${#sorted[@]}
        while (( j > 0 )); do
            jrank="${sorted[j-1]%%$'\x1f'*}"
            (( jrank <= rank )) && break
            sorted[j]="${sorted[j-1]}"
            j=$(( j - 1 ))
        done
        sorted[j]="${cand[i]}"
    done
    for (( i = 0; i < ${#sorted[@]}; i++ )); do
        TUI_APP_PALETTE_VIEW+=("${sorted[i]#*$'\x1f'}")
    done
    return 0
}

# @private
# @description Handle one key in the command palette modal: printable keys
# @description extend the filter (BACKSPACE deletes one character), UP/DOWN/
# @description PGUP/PGDN/HOME/END navigate the ranked view, ENTER runs the
# @description command under the cursor (its callback receives the command
# @description name), ESC closes the palette.
# @description Обработать одну клавишу в модалке палитры: печатаемые клавиши
# @description дополняют фильтр (BACKSPACE удаляет один символ), UP/DOWN/
# @description PGUP/PGDN/HOME/END ходят по ранжированному виду, ENTER
# @description выполняет команду под курсором (её колбэк получает имя команды
# @description аргументом), ESC закрывает палитру.
tui::app::__key_palette() {
    local -i n=${#TUI_APP_PALETTE_VIEW[@]}
    local -i vis=$(( TUI_LINES - 6 ))
    (( vis < 1 )) && vis=1
    (( n < vis )) && vis=${n}
    case "${TUI_KEY}" in
        BACKSPACE)
            TUI_APP_PALETTE_FILTER="${TUI_APP_PALETTE_FILTER%?}"
            tui::app::__palette_rebuild
            ;;
        UP)
            (( TUI_APP_PALETTE_CURSOR > 0 )) && \
                TUI_APP_PALETTE_CURSOR=$(( TUI_APP_PALETTE_CURSOR - 1 ))
            ;;
        DOWN)
            (( n > 0 && TUI_APP_PALETTE_CURSOR + 1 < n )) && \
                TUI_APP_PALETTE_CURSOR=$(( TUI_APP_PALETTE_CURSOR + 1 ))
            ;;
        PGUP|PGDN|HOME|END)
            if (( n == 0 )); then
                TUI_APP_PALETTE_CURSOR=0
            else
                case "${TUI_KEY}" in
                    PGUP) TUI_APP_PALETTE_CURSOR=$(( TUI_APP_PALETTE_CURSOR - vis )) ;;
                    PGDN) TUI_APP_PALETTE_CURSOR=$(( TUI_APP_PALETTE_CURSOR + vis )) ;;
                    HOME) TUI_APP_PALETTE_CURSOR=0 ;;
                    END)  TUI_APP_PALETTE_CURSOR=$(( n - 1 )) ;;
                esac
                (( TUI_APP_PALETTE_CURSOR < 0 )) && TUI_APP_PALETTE_CURSOR=0
                (( TUI_APP_PALETTE_CURSOR >= n )) && \
                    TUI_APP_PALETTE_CURSOR=$(( n - 1 ))
            fi
            ;;
        ENTER)
            (( n == 0 )) && return 0
            # Имя и колбэк фиксируются до сброса состояния
            # Name and callback are captured before the state reset
            local -r name="${TUI_APP_PALETTE_VIEW[${TUI_APP_PALETTE_CURSOR}]}"
            local -r cdata="${TUI_APP_PALETTE_CMDS[${name}]:-}"
            local -r cb="${cdata#*$'\x1f'}"
            tui::app::close_modal
            is::not_empty "${cb}" && "${cb}" "${name}"
            ;;
        ESC)
            tui::app::close_modal
            ;;
        *)
            # Только печатаемые символы идут в фильтр; управляющие
            # (Ctrl-…) игнорируются
            # Printable characters only; control chars (Ctrl-…) are ignored
            [[ "${TUI_KEY}" == [[:print:]] ]] || return 0
            TUI_APP_PALETTE_FILTER+="${TUI_KEY}"
            tui::app::__palette_rebuild
            ;;
    esac
    # Прокрутка следует за курсором / Scroll follows the cursor
    if (( n == 0 )); then
        TUI_APP_PALETTE_SCROLL=0
    elif (( TUI_APP_PALETTE_CURSOR < TUI_APP_PALETTE_SCROLL )); then
        TUI_APP_PALETTE_SCROLL="${TUI_APP_PALETTE_CURSOR}"
    elif (( TUI_APP_PALETTE_CURSOR >= TUI_APP_PALETTE_SCROLL + vis )); then
        TUI_APP_PALETTE_SCROLL=$(( TUI_APP_PALETTE_CURSOR - vis + 1 ))
    fi
    return 0
}

# @private
# @description Key handling for the form modal: TAB/BTAB/UP/DOWN move between
#   fields (wrapping); select fields cycle options with UP/DOWN/LEFT/RIGHT;
#   checkboxes toggle with space (LEFT sets off, RIGHT sets on); text and
#   password fields insert printable keys at the caret, BACKSPACE deletes,
#   LEFT/RIGHT/HOME/END move the caret. ENTER validates and submits
#   name=value pairs, ESC cancels. Any field edit clears the error message.
# @description Обработка клавиш модалки формы: TAB/BTAB/UP/DOWN переключают
#   поля (по кругу); select перебирает варианты UP/DOWN/LEFT/RIGHT; checkbox
#   переключается пробелом (LEFT снимает, RIGHT ставит); текстовые поля и
#   password вводят печатаемые клавиши в позицию каретки, BACKSPACE удаляет,
#   LEFT/RIGHT/HOME/END двигают каретку. ENTER проверяет и отправляет пары
#   name=value, ESC отменяет. Любое редактирование поля очищает ошибку.
tui::app::__key_form() {
    local -i n=${#TUI_APP_FORM_FIELDS[@]}
    if (( n == 0 )); then
        tui::app::close_modal
        return 0
    fi
    local -a fp=()
    IFS=$'\x1f' read -ra fp <<< "${TUI_APP_FORM_FIELDS[${TUI_APP_FORM_CURSOR}]}"
    local ftype="${fp[0]:-text}" fname="${fp[1]:-}" fextra="${fp[3]:-}"
    local val="${TUI_APP_FORM_VALUES[${fname}]:-}"

    case "${TUI_KEY}" in
        TAB)
            TUI_APP_FORM_CURSOR=$(( (TUI_APP_FORM_CURSOR + 1) % n ))
            TUI_APP_FORM_ICOL=0
            TUI_APP_FORM_ERR=""
            ;;
        BTAB)
            TUI_APP_FORM_CURSOR=$(( (TUI_APP_FORM_CURSOR + n - 1) % n ))
            TUI_APP_FORM_ICOL=0
            TUI_APP_FORM_ERR=""
            ;;
        UP|DOWN)
            if [[ "${ftype}" == "select" ]]; then
                local -a opts=()
                IFS=',' read -ra opts <<< "${fextra}"
                if (( ${#opts[@]} > 0 )); then
                    local -i oi=0 i
                    for (( i = 0; i < ${#opts[@]}; i++ )); do
                        [[ "${opts[i]}" == "${val}" ]] && oi="${i}"
                    done
                    if [[ "${TUI_KEY}" == "UP" ]]; then
                        oi=$(( (oi + ${#opts[@]} - 1) % ${#opts[@]} ))
                    else
                        oi=$(( (oi + 1) % ${#opts[@]} ))
                    fi
                    TUI_APP_FORM_VALUES["${fname}"]="${opts[oi]}"
                fi
            elif [[ "${TUI_KEY}" == "UP" ]]; then
                TUI_APP_FORM_CURSOR=$(( (TUI_APP_FORM_CURSOR + n - 1) % n ))
                TUI_APP_FORM_ICOL=0
            else
                TUI_APP_FORM_CURSOR=$(( (TUI_APP_FORM_CURSOR + 1) % n ))
                TUI_APP_FORM_ICOL=0
            fi
            TUI_APP_FORM_ERR=""
            ;;
        LEFT|RIGHT)
            if [[ "${ftype}" == "select" ]]; then
                local -a opts=()
                IFS=',' read -ra opts <<< "${fextra}"
                if (( ${#opts[@]} > 0 )); then
                    local -i oi=0 i
                    for (( i = 0; i < ${#opts[@]}; i++ )); do
                        [[ "${opts[i]}" == "${val}" ]] && oi="${i}"
                    done
                    if [[ "${TUI_KEY}" == "LEFT" ]]; then
                        oi=$(( (oi + ${#opts[@]} - 1) % ${#opts[@]} ))
                    else
                        oi=$(( (oi + 1) % ${#opts[@]} ))
                    fi
                    TUI_APP_FORM_VALUES["${fname}"]="${opts[oi]}"
                fi
            elif [[ "${ftype}" == "checkbox" ]]; then
                if [[ "${TUI_KEY}" == "LEFT" ]]; then
                    TUI_APP_FORM_VALUES["${fname}"]="0"
                else
                    TUI_APP_FORM_VALUES["${fname}"]="1"
                fi
            else
                if [[ "${TUI_KEY}" == "LEFT" ]]; then
                    (( TUI_APP_FORM_ICOL > 0 )) && TUI_APP_FORM_ICOL=$(( TUI_APP_FORM_ICOL - 1 ))
                elif (( TUI_APP_FORM_ICOL < ${#val} )); then
                    TUI_APP_FORM_ICOL=$(( TUI_APP_FORM_ICOL + 1 ))
                fi
            fi
            TUI_APP_FORM_ERR=""
            ;;
        HOME)
            TUI_APP_FORM_ICOL=0
            TUI_APP_FORM_ERR=""
            ;;
        END)
            TUI_APP_FORM_ICOL=${#val}
            TUI_APP_FORM_ERR=""
            ;;
        ' ')
            if [[ "${ftype}" == "checkbox" ]]; then
                if [[ "${val}" == "1" ]]; then
                    TUI_APP_FORM_VALUES["${fname}"]="0"
                else
                    TUI_APP_FORM_VALUES["${fname}"]="1"
                fi
            else
                val="${val:0:TUI_APP_FORM_ICOL} ${val:TUI_APP_FORM_ICOL}"
                TUI_APP_FORM_VALUES["${fname}"]="${val}"
                TUI_APP_FORM_ICOL=$(( TUI_APP_FORM_ICOL + 1 ))
            fi
            TUI_APP_FORM_ERR=""
            ;;
        BACKSPACE)
            if [[ "${ftype}" == "text" || "${ftype}" == "password" ]] \
                && (( TUI_APP_FORM_ICOL > 0 )); then
                val="${val:0:TUI_APP_FORM_ICOL-1}${val:TUI_APP_FORM_ICOL}"
                TUI_APP_FORM_VALUES["${fname}"]="${val}"
                TUI_APP_FORM_ICOL=$(( TUI_APP_FORM_ICOL - 1 ))
            fi
            TUI_APP_FORM_ERR=""
            ;;
        ENTER)
            TUI_APP_FORM_ERR=""
            if is::not_empty "${TUI_APP_FORM_VALIDATE}"; then
                if ! "${TUI_APP_FORM_VALIDATE}"; then
                    [[ -z "${TUI_APP_FORM_ERR}" ]] && TUI_APP_FORM_ERR="validation failed"
                    return 0
                fi
            fi
            local -a pairs=()
            local f
            for f in "${TUI_APP_FORM_FIELDS[@]}"; do
                IFS=$'\x1f' read -ra fp <<< "${f}"
                pairs+=("${fp[1]:-}=${TUI_APP_FORM_VALUES[${fp[1]:-}]:-}")
            done
            tui::app::close_modal
            "${TUI_APP_MODAL_SUBMIT}" ${pairs[@]+"${pairs[@]}"}
            ;;
        ESC)
            tui::app::close_modal
            is::not_empty "${TUI_APP_MODAL_CANCEL}" && "${TUI_APP_MODAL_CANCEL}"
            ;;
        *)
            # Печатаемый символ — в текст или пароль; управляющие (Ctrl-…)
            # игнорируются
            # Printable character — into a text or password field; control
            # chars (Ctrl-…) are ignored
            if [[ "${ftype}" == "text" || "${ftype}" == "password" ]] \
                && [[ "${TUI_KEY}" == [[:print:]] ]]; then
                val="${val:0:TUI_APP_FORM_ICOL}${TUI_KEY}${val:TUI_APP_FORM_ICOL}"
                TUI_APP_FORM_VALUES["${fname}"]="${val}"
                TUI_APP_FORM_ICOL=$(( TUI_APP_FORM_ICOL + 1 ))
                TUI_APP_FORM_ERR=""
            fi
            ;;
    esac
    return 0
}

# @private
# @description Run the table's data command and store its stdout as rows.
#   Tab-separated lines split into cells; other lines are single-cell rows.
#   With no declared columns and a tab-separated first line, that line
#   becomes the header row. Resets the cursor and scroll.
# @description Запустить команду-источник таблицы и записать её stdout в
#   строки. Строки с табами разбиваются на ячейки; остальные — одноячейочные.
#   Без объявленных колонок и таб-содержащей первой строки она становится
#   заголовками. Сбрасывает курсор и скролл.
tui::app::__table_run() {
    local -r id="${1:?}"
    local -r cdata="${TUI_APP_TABLE_CMD[${id}]:-}"
    [[ -z "${cdata}" ]] && return 0
    local -a argv=()
    IFS=$'\x1e' read -ra argv <<< "${cdata}"
    local out
    out="$("${argv[@]}")"
    local -a lines=()
    [[ -n "${out}" ]] && mapfile -t lines <<< "${out}"
    TUI_APP_TABLE_ROWS["${id}"]=""
    TUI_APP_TABLE_CURSOR["${id}"]=0
    TUI_APP_TABLE_SCROLL["${id}"]=0
    local -i i=0
    # Автозаголовки: колонок нет, первая строка через табы
    # Auto headers: no columns declared, first line is tab-separated
    if [[ -z "${TUI_APP_TABLE_HEADS[${id}]:-}" ]] && (( ${#lines[@]} > 0 )) \
        && [[ "${lines[0]}" == *$'\t'* ]]; then
        local -a hcells=()
        IFS=$'\t' read -ra hcells <<< "${lines[0]}"
        local -i j
        local joined=""
        for (( j = 0; j < ${#hcells[@]}; j++ )); do
            (( j > 0 )) && joined+=$'\x1f'
            joined+="${hcells[j]}"
        done
        TUI_APP_TABLE_HEADS["${id}"]="${joined}"
        i=1
    fi
    local -i line_i
    for (( line_i = i; line_i < ${#lines[@]}; line_i++ )); do
        local line="${lines[line_i]}"
        local row="${line}"
        if [[ "${line}" == *$'\t'* ]]; then
            local -a cells=()
            IFS=$'\t' read -ra cells <<< "${line}"
            local -i j
            row=""
            for (( j = 0; j < ${#cells[@]}; j++ )); do
                (( j > 0 )) && row+=$'\x1f'
                row+="${cells[j]}"
            done
        fi
        if [[ -n "${TUI_APP_TABLE_ROWS[${id}]:-}" ]]; then
            TUI_APP_TABLE_ROWS["${id}"]+=$'\n'"${row}"
        else
            TUI_APP_TABLE_ROWS["${id}"]="${row}"
        fi
    done
    return 0
}

# @private
# @description Compute table geometry into the scratch globals
#   TUI_APP_TABLE_NROWS / TUI_APP_TABLE_NCOLS / TUI_APP_TABLE_VIS.
# @description Посчитать геометрию таблицы в черновые глобалы
#   TUI_APP_TABLE_NROWS / TUI_APP_TABLE_NCOLS / TUI_APP_TABLE_VIS.
tui::app::__table_dims() {
    local -r id="${1:?}"
    local rows="${TUI_APP_TABLE_ROWS[${id}]:-}"
    TUI_APP_TABLE_NROWS=0
    if [[ -n "${rows}" ]]; then
        local -a rl=()
        mapfile -t rl <<< "${rows}"
        TUI_APP_TABLE_NROWS=${#rl[@]}
    fi
    local heads="${TUI_APP_TABLE_HEADS[${id}]:-}"
    TUI_APP_TABLE_NCOLS=0
    if [[ -n "${heads}" ]]; then
        local -a hl=()
        IFS=$'\x1f' read -ra hl <<< "${heads}"
        TUI_APP_TABLE_NCOLS=${#hl[@]}
    fi
    local -i h=10
    local wdata="${TUI_APP_WINDOWS[${id}]:-}"
    if [[ -n "${wdata}" ]]; then
        local -a wf=()
        IFS=$'\t' read -ra wf <<< "${wdata}"
        (( ${#wf[@]} >= 5 )) && h="${wf[4]}"
    fi
    TUI_APP_TABLE_VIS=$(( h - 3 ))
    (( TUI_APP_TABLE_VIS < 0 )) && TUI_APP_TABLE_VIS=0
    return 0
}

# @private
# @description Handle one key when a table has focus (UP/DOWN/PGUP/PGDN/
#   HOME/END navigation, F5 reload, ENTER submits the selected row's cells
#   to the callback).
# @description Обработать одну клавишу, когда фокус на таблице
#   (навигация UP/DOWN/PGUP/PGDN/HOME/END, F5 перезапуск, ENTER отправляет
#   ячейки выбранной строки в колбэк).
tui::app::__key_table() {
    local -r key="${1:?}" id="${TUI_APP_FOCUS:-}"
    [[ -z "${id}" ]] && return 0
    [[ -v "TUI_APP_TABLE_HEADS[${id}]" ]] || return 0
    tui::app::__table_dims "${id}"
    local -i n=${TUI_APP_TABLE_NROWS} vis=${TUI_APP_TABLE_VIS}
    local -i cur="${TUI_APP_TABLE_CURSOR[${id}]:-0}"
    local -i scr="${TUI_APP_TABLE_SCROLL[${id}]:-0}"
    case "${key}" in
        UP)
            (( cur > 0 )) && cur=$(( cur - 1 ))
            (( cur < scr )) && scr="${cur}"
            ;;
        DOWN)
            (( cur + 1 < n )) && cur=$(( cur + 1 ))
            (( vis > 0 && cur >= scr + vis )) && scr=$(( cur - vis + 1 ))
            ;;
        PGUP)
            cur=$(( cur - vis ))
            (( cur < 0 )) && cur=0
            scr="${cur}"
            ;;
        PGDN)
            cur=$(( cur + vis ))
            (( cur > n - 1 )) && cur=$(( n - 1 ))
            (( cur < 0 )) && cur=0
            scr=$(( cur - vis + 1 ))
            (( scr < 0 )) && scr=0
            ;;
        HOME)
            cur=0
            scr=0
            ;;
        END)
            cur=$(( n - 1 ))
            (( cur < 0 )) && cur=0
            scr=$(( n - vis ))
            (( scr < 0 )) && scr=0
            ;;
        F5)
            tui::app::__table_run "${id}"
            return 0
            ;;
        ENTER)
            local cb="${TUI_APP_CALLBACKS[${id}]:-}"
            is::not_empty "${cb}" || return 0
            if (( cur < 0 || cur >= n )); then
                "${cb}"
                return 0
            fi
            local -a rlines=() cells=()
            local rowdata="${TUI_APP_TABLE_ROWS[${id}]:-}"
            [[ -n "${rowdata}" ]] && mapfile -t rlines <<< "${rowdata}"
            (( cur < ${#rlines[@]} )) && IFS=$'\x1f' read -ra cells <<< "${rlines[cur]}"
            "${cb}" ${cells[@]+"${cells[@]}"}
            ;;
    esac
    TUI_APP_TABLE_CURSOR["${id}"]="${cur}"
    TUI_APP_TABLE_SCROLL["${id}"]="${scr}"
    return 0
}

# @private
# @description Draw one table's contents inside its window box: header row
#   in the theme label style, data rows with the cursor row in the sel
#   style, columns sized to content (widest shrunk to fit) and scrolled.
# @description Отрисовать содержимое таблицы внутри её рамки: строку
#   заголовков в стиле темы label, строки данных с курсорной строкой в стиле
#   sel, колонки по содержимому (самая широкая ужимается под ширину), со
#   скроллом.
tui::app::__draw_table() {
    local -r id="${1:?}"
    [[ -v "TUI_APP_TABLE_HEADS[${id}]" ]] || return 0
    local wdata="${TUI_APP_WINDOWS[${id}]:-}"
    [[ -n "${wdata}" ]] || return 0
    local -a wf=()
    IFS=$'\t' read -ra wf <<< "${wdata}"
    (( ${#wf[@]} < 5 )) && return 0
    local -i row="${wf[1]}" col="${wf[2]}" w="${wf[3]}"
    tui::app::__table_dims "${id}"
    local -i ncols=${TUI_APP_TABLE_NCOLS} nrows=${TUI_APP_TABLE_NROWS} vis=${TUI_APP_TABLE_VIS}
    (( ncols == 0 || vis == 0 || w < 3 )) && return 0
    local -a heads=() rlines=() flat=() widths=()
    IFS=$'\x1f' read -ra heads <<< "${TUI_APP_TABLE_HEADS[${id}]}"
    local -i i j
    [[ -n "${TUI_APP_TABLE_ROWS[${id}]:-}" ]] && mapfile -t rlines <<< "${TUI_APP_TABLE_ROWS[${id}]}"
    # Ширины колонок: максимум по заголовку и ячейкам, потом ужимаем самую
    # широкую, пока сумма не влезет (учитывая разделители-пробелы)
    # Column widths: max over header and cells, then shrink the widest until
    # the sum fits (separator spaces included)
    for (( j = 0; j < ncols; j++ )); do
        widths[j]=${#heads[j]}
    done
    for (( i = 0; i < ${#rlines[@]}; i++ )); do
        local -a cells=()
        IFS=$'\x1f' read -ra cells <<< "${rlines[i]}"
        for (( j = 0; j < ncols; j++ )); do
            local cell="${cells[j]:-}"
            flat[i * ncols + j]="${cell}"
            (( ${#cell} > widths[j] )) && widths[j]=${#cell}
        done
    done
    local -i total=0 avail=$(( w - 2 - ncols + 1 ))
    (( avail < ncols )) && avail=${ncols}
    for (( j = 0; j < ncols; j++ )); do total=$(( total + widths[j] )); done
    while (( total > avail )); do
        local -i wi=-1 wmax=0
        for (( j = 0; j < ncols; j++ )); do
            (( widths[j] > wmax )) && { wmax=${widths[j]}; wi=${j}; }
        done
        (( wi < 0 || wmax <= 4 )) && break
        widths[wi]=$(( widths[wi] - 1 ))
        total=$(( total - 1 ))
    done
    # Заголовки / Headers
    local st text x
    tui::theme::out st label
    x=$(( col + 1 ))
    for (( j = 0; j < ncols; j++ )); do
        text="${heads[j]:0:widths[j]}"
        tui::put $(( row + 1 )) "${x}" "${text}" "${st}"
        x=$(( x + widths[j] + 1 ))
    done
    # Данные / Data
    local rst
    tui::theme::out rst sel
    local -i cur="${TUI_APP_TABLE_CURSOR[${id}]:-0}"
    local -i scr="${TUI_APP_TABLE_SCROLL[${id}]:-0}"
    (( scr < 0 )) && scr=0
    local -i last=$(( scr + vis ))
    (( last > nrows )) && last=${nrows}
    for (( i = scr; i < last; i++ )); do
        x=$(( col + 1 ))
        if (( i == cur )); then
            st="${rst}"
        else
            st=""
        fi
        for (( j = 0; j < ncols; j++ )); do
            text="${flat[i * ncols + j]:-}"
            tui::put $(( row + 2 + i - scr )) "${x}" "${text:0:widths[j]}" "${st}"
            x=$(( x + widths[j] + 1 ))
        done
    done
    return 0
}

# @private
# @description Handle one key in a focused tab strip: LEFT/h and RIGHT/l move
#   the active tab (clamped at the ends; the callback fires only when it
#   changes), digits 1-9 jump to a tab by number, ENTER re-fires the callback
#   with the active tab label.
# @description Обработать одну клавишу в полосе вкладок под фокусом: LEFT/h и
#   RIGHT/l двигают активную вкладку (зажим по краям; колбэк срабатывает
#   только при смене), цифры 1-9 прыгают к вкладке по номеру, ENTER повторно
#   вызывает колбэк с меткой активной вкладки.
# @param $1 key (same names as TUI_KEY)
tui::app::__key_tabs() {
    local -r key="${1:?}"
    local -r id="${TUI_APP_FOCUS}"
    local data="${TUI_APP_TABS[${id}]:-}"
    [[ -n "${data}" ]] || return 0
    local row col labels
    IFS=$'\t' read -r row col labels <<< "${data}"
    local -a tl=()
    IFS=$'\x1f' read -ra tl <<< "${labels}"
    (( ${#tl[@]} == 0 )) && return 0
    local -i cur="${TUI_APP_TAB_CURSOR[${id}]:-0}"
    local -i new="${cur}"
    case "${key}" in
        LEFT|h) new=$(( cur - 1 )) ;;
        RIGHT|l) new=$(( cur + 1 )) ;;
        ENTER) new="${cur}" ;;
        [1-9])
            if (( 10#${key} > ${#tl[@]} )); then return 0; fi
            new=$(( 10#${key} - 1 ))
            ;;
        *) return 0 ;;
    esac
    (( new < 0 )) && new=0
    (( new >= ${#tl[@]} )) && new=$(( ${#tl[@]} - 1 ))
    if (( new == cur )); then
        # На краях и на повторном ENTER метка не меняется — колбэк при
        # LEFT/RIGHT не нужен; ENTER всегда зовёт колбэк.
        # At the ends and on repeated ENTER the label is unchanged — the
        # callback is not needed for LEFT/RIGHT; ENTER always calls it.
        if [[ "${key}" != "ENTER" ]]; then
            return 0
        fi
    else
        TUI_APP_TAB_CURSOR["${id}"]="${new}"
    fi
    local cb="${TUI_APP_CALLBACKS[${id}]:-}"
    is::not_empty "${cb}" && "${cb}" "${tl[new]}"
    return 0
}

# @private
# @description Draw one tab strip: labels separated by "│" in the dim style,
#   the active tab in the sel style; when the strip has focus a "▌" marker in
#   the accent style overwrites the leading space of the first label.
# @description Нарисовать одну полосу вкладок: метки через «│» в стиле dim,
#   активная вкладка в стиле sel; когда полоса под фокусом, маркер «▌» в
#   стиле accent перекрывает начальный пробел первой метки.
# @param $1 tab strip id
tui::app::__draw_tabs() {
    local -r id="${1:?}"
    local data="${TUI_APP_TABS[${id}]:-}"
    [[ -n "${data}" ]] || return 0
    local row col labels
    IFS=$'\t' read -r row col labels <<< "${data}"
    local -a tl=()
    IFS=$'\x1f' read -ra tl <<< "${labels}"
    (( ${#tl[@]} == 0 )) && return 0
    local -i cur="${TUI_APP_TAB_CURSOR[${id}]:-0}" x="${col}"
    (( cur < 0 || cur >= ${#tl[@]} )) && cur=0
    local st_active st_dim
    tui::theme::out st_active sel
    tui::theme::out st_dim dim
    local -i i
    for (( i = 0; i < ${#tl[@]}; i++ )); do
        if (( i > 0 )); then
            tui::put "${row}" "${x}" "│" "${st_dim}"
            x=$(( x + 1 ))
        fi
        if (( i == cur )); then
            tui::put "${row}" "${x}" " ${tl[i]} " "${st_active}"
        else
            tui::put "${row}" "${x}" " ${tl[i]} " "${st_dim}"
        fi
        x=$(( x + ${#tl[i]} + 2 ))
    done
    if [[ "${id}" == "${TUI_APP_FOCUS}" ]]; then
        tui::put "${row}" "${col}" "▌" "$(tui::theme::get accent)"
    fi
    return 0
}

# @description Dispatch one key to the app (used by run; testable directly).
# @description Передать одну клавишу приложению (используется run; можно
# @description вызывать напрямую в тестах).
# @param $1 key (same names as TUI_KEY)
tui::app::key() {
    TUI_KEY="${1:-}"
    case "${TUI_APP_MODAL}" in
        message)
            case "${TUI_KEY}" in
                ENTER|ESC|q|Q|й|Й)
                    tui::app::close_modal
                    is::not_empty "${TUI_APP_MODAL_CLOSE}" && "${TUI_APP_MODAL_CLOSE}"
                    ;;
            esac
            return 0
            ;;
        input)
            tui::app::__key_input
            return 0
            ;;
        confirm)
            case "${TUI_KEY}" in
                ENTER)
                    tui::app::close_modal
                    if (( TUI_APP_CONFIRM_SEL == 0 )); then
                        "${TUI_APP_MODAL_YES}"
                    else
                        is::not_empty "${TUI_APP_MODAL_CANCEL}" && "${TUI_APP_MODAL_CANCEL}"
                    fi
                    ;;
                ESC|n|N|н|Н)
                    tui::app::close_modal
                    is::not_empty "${TUI_APP_MODAL_CANCEL}" && "${TUI_APP_MODAL_CANCEL}"
                    ;;
                y|Y|д|Д)
                    tui::app::close_modal
                    "${TUI_APP_MODAL_YES}"
                    ;;
                LEFT|RIGHT|TAB)
                    TUI_APP_CONFIRM_SEL=$(( 1 - TUI_APP_CONFIRM_SEL ))
                    ;;
            esac
            return 0
            ;;
        picker)
            tui::app::__key_picker
            return 0
            ;;
        form)
            tui::app::__key_form
            return 0
            ;;
        palette)
            tui::app::__key_palette
            return 0
            ;;
    esac

    # Явные биндинги имеют приоритет / Explicit bindings take precedence
    if is::not_empty "${TUI_APP_BINDINGS["${TUI_KEY}"]:-}"; then
        local bdata="${TUI_APP_BINDINGS["${TUI_KEY}"]}"
        local bcb="${bdata%%$'\x1e'*}"
        local -a barg=()
        if [[ "${bdata}" == *$'\x1e'* ]]; then
            IFS=$'\x1e' read -ra barg <<< "${bdata#*$'\x1e'}"
        fi
        "${bcb}" "${barg[@]}"
        return 0
    fi

    # Ctrl-P открывает палитру команд; key_read отдаёт символ как есть,
    # именованной клавиши у Ctrl-P нет / Ctrl-P opens the command palette;
    # key_read passes the char through, Ctrl-P has no key name
    if [[ "${TUI_KEY}" == $'\x10' ]]; then
        tui::app::palette::open
        return 0
    fi

    # Клавиши полос вкладок перехватываются, когда фокус на вкладках
    # Tab strip keys are intercepted while a tab strip has focus
    if [[ -n "${TUI_APP_FOCUS:-}" ]] && [[ -v "TUI_APP_TABS[${TUI_APP_FOCUS}]" ]]; then
        case "${TUI_KEY}" in
            LEFT|RIGHT|h|l|ENTER|[1-9])
                tui::app::__key_tabs "${TUI_KEY}"
                return 0
                ;;
        esac
    fi

    # Клавиши таблицы перехватываются, когда фокус на таблице
    # Table keys are intercepted while a table has focus
    case "${TUI_KEY}" in
        UP|DOWN|PGUP|PGDN|HOME|END|F5|ENTER)
            if [[ -n "${TUI_APP_FOCUS:-}" ]] \
                && [[ -v "TUI_APP_TABLE_HEADS[${TUI_APP_FOCUS}]" ]]; then
                tui::app::__key_table "${TUI_KEY}"
                return 0
            fi
            ;;
    esac

    case "${TUI_KEY}" in
        q|Q|й|Й) tui::app::quit ;;
        TAB) tui::app::__focus_move next ;;
        UP|LEFT) tui::app::__focus_move prev ;;
        DOWN|RIGHT) tui::app::__focus_move next ;;
        ENTER)
            if is::not_empty "${TUI_APP_FOCUS}" && is::not_empty "${TUI_APP_CALLBACKS["${TUI_APP_FOCUS}"]:-}"; then
                "${TUI_APP_CALLBACKS["${TUI_APP_FOCUS}"]}"
            fi
            ;;
    esac
    return 0
}

# @description Draw one frame: resize handling, buffer clear, windows, draw
#   hooks, statusbar and the active modal, then flush to the screen. Usable
#   outside the app loop (tests, one-shot redraws).
# @description Отрисовать один кадр: обработка ресайза, очистка буфера, окна,
#   draw-хуки, статус-бар и активная модалка, затем сброс на экран. Можно
#   вызывать вне цикла приложения (тесты, разовая перерисовка).
tui::app::render() {
    tui::handle_resize
    tui::buf::clear
    tui::app::__draw
    local hook
    for hook in "${TUI_APP_DRAW_HOOKS[@]}"; do
        is::function "${hook}" && "${hook}"
    done
    if is::not_empty "${TUI_APP_STATUS}"; then
        tui::statusbar "  ${TUI_APP_STATUS}" "$(tui::style bg_black white)"
    fi
    tui::app::__draw_modal
    tui::render
    return 0
}

# @description Run the app loop (init, draw, key dispatch, quit).
# @description Запустить цикл приложения (init, отрисовка, диспатч, выход).
tui::app::run() {
    tui::init
    TUI_APP_STOP=0
    while (( TUI_APP_STOP == 0 )); do
        tui::app::render
        tui::key_read
        if [[ "${TUI_KEY}" == "EOF" ]]; then
            break
        fi
        tui::app::key "${TUI_KEY}"
    done
    tui::quit
    return 0
}