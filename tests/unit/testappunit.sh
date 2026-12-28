#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testappunit.sh — Unit tests for lib/tui/app high-level layer
# tests/unit/testappunit.sh — Модульные тесты высокоуровневого слоя lib/tui/app

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

load "lib/tui/app"

declare -g TEST_FIRED=""
declare -g TEST_ARGS=""

test_cb() {
    TEST_FIRED="yes"
}

test_cb_with_arg() {
    TEST_ARGS="${1}"
}

declare -g TEST_PICKER_ARGS=""

test_picker_submit() {
    local IFS=' '
    TEST_FIRED="yes"
    TEST_PICKER_ARGS="$*"
}

test_register() {
    tui::app::__reset
    tui::app::window main "Hello" 2 2 30 9
    testframework::assert_true '-n "${TUI_APP_WINDOWS[main]:-}"' "window registered"
    testframework::assert_equal "Hello" "${TUI_APP_WINDOWS[main]%%$'\t'*}" "window title stored"
    testframework::assert_equal "main" "${TUI_APP_WINDOW_ORDER[0]}" "window in window order"

    tui::app::button main greet "Say hello" 3 4
    testframework::assert_true '-n "${TUI_APP_BUTTONS[greet]:-}"' "button registered"
    testframework::assert_equal "greet" "${TUI_APP_FOCUS_ORDER[0]}" "button in focus order"

    tui::app::on greet test_cb
    testframework::assert_equal "test_cb" "${TUI_APP_CALLBACKS[greet]}" "button callback stored"

    tui::app::bind "q|Q" test_cb
    testframework::assert_equal "test_cb" "${TUI_APP_BINDINGS[q]}" "binding stored (q)"
    testframework::assert_equal "test_cb" "${TUI_APP_BINDINGS[Q]}" "binding stored (Q)"

    tui::app::bind "UP" test_cb_with_arg up
    testframework::assert_true '"${TUI_APP_BINDINGS[UP]}" == test_cb_with_arg*$'"'"'\x1e'"'"'up' "binding stores args"

    tui::app::focus greet
    testframework::assert_equal "greet" "${TUI_APP_FOCUS}" "initial focus set"

    tui::app::statusbar "hello"
    testframework::assert_equal "hello" "${TUI_APP_STATUS}" "statusbar text stored"
}

test_unknown_ids_warn() {
    tui::app::__reset
    local err
    err="$(tui::app::button ghost btn "B" 3 4 2>&1)"
    testframework::assert_true '"${err}" == *"unknown window"*' "button with unknown window warns"
    err="$(tui::app::on ghost test_cb 2>&1)"
    testframework::assert_true '"${err}" == *"unknown button"*' "on with unknown button warns"
    err="$(tui::app::focus ghost 2>&1)"
    testframework::assert_true '"${err}" == *"unknown button"*' "focus with unknown id warns"
}

test_focus_navigation() {
    tui::app::__reset
    tui::app::window main "Hello" 2 2 30 9
    tui::app::button main one "One" 3 4
    tui::app::button main two "Two" 5 4
    tui::app::button main three "Three" 7 4
    tui::app::focus one

    tui::app::key TAB
    testframework::assert_equal "two" "${TUI_APP_FOCUS}" "TAB moves to next button"

    tui::app::key DOWN
    testframework::assert_equal "three" "${TUI_APP_FOCUS}" "DOWN moves to next button"

    tui::app::key TAB
    testframework::assert_equal "main" "${TUI_APP_FOCUS}" "TAB wraps to the first window"

    tui::app::key UP
    testframework::assert_equal "three" "${TUI_APP_FOCUS}" "UP moves to previous button"

    tui::app::key LEFT
    testframework::assert_equal "two" "${TUI_APP_FOCUS}" "LEFT moves to previous button"
}

test_window_focus() {
    tui::app::__reset
    tui::app::window main "Hello" 2 2 30 9
    tui::app::window side "Side" 2 34 20 9
    tui::app::button main one "One" 3 4

    # focus() принимает id окна / focus() accepts a window id
    tui::app::focus side
    testframework::assert_equal "side" "${TUI_APP_FOCUS}" "focus accepts a window id"

    # общий порядок фокуса: окна (порядок объявления), затем кнопки
    # combined focus order: windows (declaration order), then buttons
    tui::app::focus one
    tui::app::key TAB
    testframework::assert_equal "main" "${TUI_APP_FOCUS}" "TAB from the last button wraps to the first window"
    tui::app::key TAB
    testframework::assert_equal "side" "${TUI_APP_FOCUS}" "TAB moves between windows"
    tui::app::key TAB
    testframework::assert_equal "one" "${TUI_APP_FOCUS}" "TAB leaves the window group for buttons"
    tui::app::key UP
    testframework::assert_equal "side" "${TUI_APP_FOCUS}" "UP returns into the window group"
}

test_empty_focus_first_last() {
    tui::app::__reset
    tui::app::window main "Hello" 2 2 30 9
    tui::app::button main one "One" 3 4
    tui::app::button main two "Two" 5 4

    # без фокуса: next — первый элемент, prev — последний
    # no focus: next picks the first element, prev the last
    tui::app::__focus_move next
    testframework::assert_equal "main" "${TUI_APP_FOCUS}" "next with no focus picks the first element"

    tui::app::__reset
    tui::app::window main "Hello" 2 2 30 9
    tui::app::button main one "One" 3 4
    tui::app::button main two "Two" 5 4
    tui::app::__focus_move prev
    testframework::assert_equal "two" "${TUI_APP_FOCUS}" "prev with no focus picks the last element"
}

test_order_dedup() {
    tui::app::__reset
    tui::app::window a "A" 1 1 10 5
    tui::app::window b "B" 1 12 10 5
    tui::app::window a "A2" 3 3 12 6
    testframework::assert_equal "2" "${#TUI_APP_WINDOW_ORDER[@]}" "window redefine does not duplicate the order"
    testframework::assert_equal "a" "${TUI_APP_WINDOW_ORDER[0]}" "window order position kept (first)"
    testframework::assert_equal "b" "${TUI_APP_WINDOW_ORDER[1]}" "window order position kept (second)"

    tui::app::button a b1 "B1" 0 0
    tui::app::button a b2 "B2" 1 0
    tui::app::button a b1 "B1b" 0 0
    testframework::assert_equal "2" "${#TUI_APP_FOCUS_ORDER[@]}" "button redefine does not duplicate the order"
    testframework::assert_equal "b1" "${TUI_APP_FOCUS_ORDER[0]}" "button order position kept"

    # __reset очищает оба порядка / __reset clears both orders
    tui::app::__reset
    testframework::assert_equal "0" "${#TUI_APP_WINDOW_ORDER[@]}" "__reset clears the window order"
    testframework::assert_equal "0" "${#TUI_APP_FOCUS_ORDER[@]}" "__reset clears the button order"
}

# @description Детерминированная тема и рамка по умолчанию для тестов draw.
# Deterministic theme and default border for draw tests.
test_app_setup_draw() {
    tui::app::__reset
    tui::theme::reset
    tui::theme::set border normal bold magenta
    tui::theme::set border focus bold red
    tui::theme::set label bold yellow
    TUI_COLS=60
    TUI_LINES=8
    tui::border::set
    tui::buf::clear
}

test_app_draw_focus() {
    test_app_setup_draw
    tui::app::window a "Aa" 1 1 20 5
    tui::app::window b "Bb" 1 22 20 5
    tui::app::focus a
    tui::app::__draw

    # фокус: двойная рамка / focus: double border
    testframework::assert_equal "╔" "$(tui::cell 0 0)" "focused window: double TL"
    testframework::assert_equal "╗" "$(tui::cell 0 19)" "focused window: double TR"
    testframework::assert_equal "║" "$(tui::cell 1 0)" "focused window: double side"
    # лейбл в стиле темы label, рамка — в стиле border,focus
    # label in the theme label style, frame in the border,focus style
    testframework::assert_equal "A" "$(tui::cell 0 3)" "focused window: title char"
    testframework::assert_equal "$(tui::theme::get label)" "$(tui::cell_style 0 3)" \
        "focused window: label gets the theme label style"
    testframework::assert_equal "$(tui::theme::get border focus)" "$(tui::cell_style 0 1)" \
        "focused window: frame gets the border focus style"

    # без фокуса: rounded, лейбл наследует стиль рамки
    # unfocused: rounded, label inherits the frame style
    testframework::assert_equal "╭" "$(tui::cell 0 21)" "unfocused window: rounded TL"
    testframework::assert_equal "B" "$(tui::cell 0 24)" "unfocused window: title char"
    testframework::assert_equal "$(tui::theme::get border)" "$(tui::cell_style 0 24)" \
        "unfocused window: label inherits the box style"

    # глобалы рамки не мутируются / border globals are not mutated
    testframework::assert_equal "╭" "${TUI_BORDER_TL}" "draw does not mutate border globals"
}

test_button_press() {
    tui::app::__reset
    tui::app::window main "Hello" 2 2 30 9
    tui::app::button main greet "Say hello" 3 4
    tui::app::on greet test_cb
    tui::app::focus greet

    TEST_FIRED=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER presses the focused button"
}

test_bind_precedence() {
    tui::app::__reset
    tui::app::window main "Hello" 2 2 30 9
    tui::app::button main quit "Quit" 3 4
    tui::app::on quit test_cb

    TEST_FIRED=""
    tui::app::bind "q" test_cb
    tui::app::key q
    testframework::assert_equal "yes" "${TEST_FIRED}" "explicit binding wins over default quit"

    TEST_FIRED=""
    tui::app::bind "ENTER" test_cb
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "explicit ENTER binding wins over button press"

    tui::app::key q
    testframework::assert_equal "0" "${TUI_APP_STOP}" "bound q does not quit the app"
}

test_binding_args() {
    tui::app::__reset
    tui::app::bind "UP" test_cb_with_arg up

    TEST_ARGS=""
    tui::app::key UP
    testframework::assert_equal "up" "${TEST_ARGS}" "binding passes extra args to the callback"
}

test_input_modal() {
    tui::app::__reset
    tui::app::input_modal "Add task" test_cb_with_arg test_cb

    tui::app::key h
    tui::app::key e
    tui::app::key l
    tui::app::key l
    tui::app::key o
    testframework::assert_equal "hello" "${TUI_APP_INPUT}" "typed chars accumulate"

    tui::app::key BACKSPACE
    testframework::assert_equal "hell" "${TUI_APP_INPUT}" "BACKSPACE removes a char"

    tui::app::key a
    tui::app::key LEFT
    tui::app::key X
    testframework::assert_equal "hellXa" "${TUI_APP_INPUT}" "insert at cursor position"

    tui::app::key RIGHT
    tui::app::key Y
    testframework::assert_equal "hellXaY" "${TUI_APP_INPUT}" "insert after cursor"

    TEST_ARGS=""
    tui::app::key ENTER
    testframework::assert_equal "hellXaY" "${TEST_ARGS}" "ENTER submits the text"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "input modal closed after submit"

    tui::app::input_modal "Add task" test_cb_with_arg test_cb
    TEST_FIRED=""
    tui::app::key ESC
    testframework::assert_equal "yes" "${TEST_FIRED}" "ESC runs the cancel callback"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "input modal closed after cancel"
}

test_input_modal_prefill() {
    tui::app::__reset
    tui::app::input_modal "Edit task" test_cb_with_arg "" "old text"

    testframework::assert_equal "old text" "${TUI_APP_INPUT}" "prefill text loaded"
    testframework::assert_equal "8" "${TUI_APP_INPUT_CURSOR}" "cursor at end of prefill"
}

test_confirm_modal() {
    tui::app::__reset
    tui::app::confirm_modal "Delete task" "task text" test_cb test_cb

    TEST_FIRED=""
    tui::app::key y
    testframework::assert_equal "yes" "${TEST_FIRED}" "y activates Yes"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "confirm modal closed after yes"

    tui::app::confirm_modal "Delete task" "task text" test_cb test_cb
    TEST_FIRED=""
    tui::app::key n
    testframework::assert_equal "yes" "${TEST_FIRED}" "n activates No (cancel callback)"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "confirm modal closed after no"

    tui::app::confirm_modal "Delete task" "task text" test_cb test_cb
    tui::app::key LEFT
    testframework::assert_equal "1" "${TUI_APP_CONFIRM_SEL}" "LEFT switches to No"
    tui::app::key RIGHT
    testframework::assert_equal "0" "${TUI_APP_CONFIRM_SEL}" "RIGHT switches to Yes"

    TEST_FIRED=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER activates the selected option"

    tui::app::confirm_modal "Delete task" "task text" test_cb test_cb
    tui::app::key ESC
    testframework::assert_equal "yes" "${TEST_FIRED}" "ESC cancels"
}

test_message_modal() {
    tui::app::__reset
    tui::app::message_modal "Hello" "message text" test_cb

    TEST_FIRED=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER closes the message and runs the close callback"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "message modal closed"

    tui::app::message_modal "Hello" "message text"
    tui::app::key q
    testframework::assert_equal "" "${TUI_APP_MODAL}" "q closes the message modal"
}

test_picker_modal() {
    tui::app::__reset
    tui::app::picker_modal "Pick tasks" test_picker_submit test_cb alpha beta gamma

    testframework::assert_equal "picker" "${TUI_APP_MODAL}" "picker modal opens"
    testframework::assert_equal "3" "${#TUI_APP_PICKER_ITEMS[@]}" "items stored"
    testframework::assert_equal "3" "${#TUI_APP_PICKER_VIEW[@]}" "full view initially"

    tui::app::key DOWN
    testframework::assert_equal "1" "${TUI_APP_PICKER_CURSOR}" "DOWN moves the cursor"
    tui::app::key ' '
    testframework::assert_equal "1" "${TUI_APP_PICKER_SEL[1]:-}" "space selects the item under the cursor"
    tui::app::key ' '
    testframework::assert_true '-z "${TUI_APP_PICKER_SEL[1]:-}"' "space toggles the selection off"

    # Filter keeps the selection keyed by the original index
    # Фильтр хранит выбор по исходному индексу
    tui::app::key /
    tui::app::key g
    tui::app::key a
    testframework::assert_equal "1" "${#TUI_APP_PICKER_VIEW[@]}" "filter narrows the view"
    testframework::assert_equal "2" "${TUI_APP_PICKER_VIEW[0]}" "filtered view keeps original indices"
    tui::app::key UP
    testframework::assert_equal "0" "${TUI_APP_PICKER_CURSOR}" "cursor clamps into the narrowed view"
    # В режиме фильтра пробел печатается, поэтому выходим через ENTER
    # Space is typed in filter mode, so leave it with ENTER first
    tui::app::key ENTER
    tui::app::key ' '
    testframework::assert_equal "1" "${TUI_APP_PICKER_SEL[2]:-}" "space selects gamma while filtered"
    tui::app::key /
    tui::app::key ESC
    testframework::assert_equal "3" "${#TUI_APP_PICKER_VIEW[@]}" "clearing the filter restores the view"
    testframework::assert_equal "1" "${TUI_APP_PICKER_SEL[2]:-}" "selection survives filtering"

    # ENTER submits the selected values in the original order
    # ENTER отправляет выбранные значения в исходном порядке
    tui::app::key ' '
    testframework::assert_equal "1" "${TUI_APP_PICKER_SEL[0]:-}" "alpha selected at cursor 0"
    TEST_FIRED=""
    TEST_PICKER_ARGS=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER submits the picker"
    testframework::assert_equal "alpha gamma" "${TEST_PICKER_ARGS}" "submit receives values in original order"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "picker modal closed after submit"
}

test_picker_modal_empty_and_cancel() {
    tui::app::__reset
    tui::app::picker_modal "Pick" test_picker_submit

    testframework::assert_equal "0" "${#TUI_APP_PICKER_ITEMS[@]}" "picker accepts zero items"
    TEST_FIRED=""
    TEST_PICKER_ARGS=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER with no selection still submits"
    testframework::assert_equal "" "${TEST_PICKER_ARGS}" "empty selection submits no arguments"

    tui::app::picker_modal "Pick" test_picker_submit test_cb x y
    TEST_FIRED=""
    tui::app::key ESC
    testframework::assert_equal "yes" "${TEST_FIRED}" "ESC runs the cancel callback"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "picker modal closed after cancel"

    tui::app::picker_modal "Pick" test_picker_submit test_cb x y
    TEST_FIRED=""
    tui::app::key q
    testframework::assert_equal "yes" "${TEST_FIRED}" "q cancels the picker instead of quitting"
    testframework::assert_equal "0" "${TUI_APP_STOP}" "q inside the picker does not quit the app"
}

test_picker_filter_mode_keys() {
    tui::app::__reset
    tui::app::picker_modal "Pick" test_picker_submit test_cb alpha beta gamma

    tui::app::key /
    testframework::assert_equal "1" "${TUI_APP_PICKER_FILTER_MODE}" "/ enters filter mode"
    tui::app::key UP
    testframework::assert_equal "0" "${TUI_APP_PICKER_CURSOR}" "navigation keys are ignored in filter mode"
    testframework::assert_equal "" "${TUI_APP_PICKER_FILTER}" "UP is not typed into the filter"
    tui::app::key ESC
    testframework::assert_equal "0" "${TUI_APP_PICKER_FILTER_MODE}" "ESC in filter mode leaves filter mode"
    testframework::assert_equal "picker" "${TUI_APP_MODAL}" "ESC in filter mode does not close the picker"
    testframework::assert_equal "" "${TUI_APP_PICKER_FILTER}" "ESC in filter mode clears the filter"

    # Non-printable keys never leak into the filter
    # Непечатываемые клавиши не протекают в фильтр
    tui::app::key /
    tui::app::key ENTER
    testframework::assert_equal "0" "${TUI_APP_PICKER_FILTER_MODE}" "ENTER leaves filter mode"
    testframework::assert_equal "" "${TUI_APP_PICKER_FILTER}" "ENTER is not typed into the filter"
}

declare -g TEST_TABLE_ARGS=""

test_table_pick() {
    local IFS=' '
    TEST_FIRED="yes"
    TEST_TABLE_ARGS="$*"
}

test_table_register() {
    tui::app::__reset
    tui::app::table t1 "Files" 2 2 30 8 name size

    testframework::assert_true '-n "${TUI_APP_WINDOWS[t1]:-}"' "table creates a window"
    testframework::assert_equal $'name\x1fsize' "${TUI_APP_TABLE_HEADS[t1]}" "columns stored"
    testframework::assert_equal "0" "${TUI_APP_TABLE_CURSOR[t1]}" "cursor starts at 0"
    testframework::assert_true '"${TUI_APP_WINDOW_ORDER[0]:-}" == "t1"' \
        "table window joins the focus order"

    # Без колонок заголовки пустые, но таблица помечена
    # No columns: headers empty but the table is marked
    tui::app::table t2 "Plain" 2 2 20 6
    testframework::assert_equal "" "${TUI_APP_TABLE_HEADS[t2]}" "no columns declared"
    testframework::assert_true '-v TUI_APP_TABLE_HEADS[t2]' "table is marked without columns"

    # __reset очищает реестр таблиц
    # __reset clears the table registry
    tui::app::__reset
    testframework::assert_equal "0" "${#TUI_APP_TABLE_HEADS[@]}" "__reset clears tables"
    testframework::assert_equal "0" "${#TUI_APP_TABLE_ROWS[@]}" "__reset clears table rows"
}

test_table_add_and_dims() {
    tui::app::__reset
    tui::app::table t1 "Files" 2 2 30 8 name size
    tui::app::table::add t1 init 1024
    tui::app::table::add t1 readme 2048

    testframework::assert_equal $'init\x1f1024\nreadme\x1f2048' "${TUI_APP_TABLE_ROWS[t1]}" "rows appended"
    tui::app::__table_dims t1
    testframework::assert_equal "2" "${TUI_APP_TABLE_NROWS}" "row count"
    testframework::assert_equal "2" "${TUI_APP_TABLE_NCOLS}" "column count"
    testframework::assert_equal "5" "${TUI_APP_TABLE_VIS}" "visible rows = height - 3"

    # Неизвестная таблица — ошибка и предупреждение
    # Unknown table is an error with a warning
    local rc=0
    tui::app::table::add nope a b || rc=$?
    testframework::assert_true '"${rc}" != "0"' "add to unknown table fails"
}

test_table_cmd_source() {
    tui::app::__reset
    tui::app::table t1 "Cmd" 2 2 40 8
    tui::app::table::cmd t1 printf 'name\tsize\ninit\t1024\nreadme\t2048\n'

    # Первая TSV-строка без объявленных колонок — заголовки
    # First TSV line without declared columns becomes headers
    testframework::assert_equal $'name\x1fsize' "${TUI_APP_TABLE_HEADS[t1]}" "TSV first line becomes headers"
    testframework::assert_equal $'init\x1f1024\nreadme\x1f2048' "${TUI_APP_TABLE_ROWS[t1]}" "remaining lines become rows"

    # Пустая команда очищает источник
    # Empty command clears the source
    tui::app::table::cmd t1
    testframework::assert_equal "" "${TUI_APP_TABLE_CMD[t1]:-}" "clearing the command"
}

test_table_navigation_keys() {
    tui::app::__reset
    tui::app::table t1 "Files" 2 2 30 8 name size
    tui::app::table::add t1 r1 a
    tui::app::table::add t1 r2 b
    tui::app::table::add t1 r3 c
    tui::app::focus t1

    tui::app::key DOWN
    testframework::assert_equal "1" "${TUI_APP_TABLE_CURSOR[t1]}" "DOWN moves the row cursor"
    tui::app::key DOWN
    tui::app::key DOWN
    testframework::assert_equal "2" "${TUI_APP_TABLE_CURSOR[t1]}" "DOWN clamps at the last row"
    tui::app::key UP
    testframework::assert_equal "1" "${TUI_APP_TABLE_CURSOR[t1]}" "UP moves back"
    tui::app::key HOME
    testframework::assert_equal "0" "${TUI_APP_TABLE_CURSOR[t1]}" "HOME jumps to the first row"
    tui::app::key END
    testframework::assert_equal "2" "${TUI_APP_TABLE_CURSOR[t1]}" "END jumps to the last row"

    # Таблица перехватывает UP/DOWN только под своим фокусом
    # The table intercepts UP/DOWN only while it has focus
    tui::app::__reset
    tui::app::table t1 "Files" 2 2 30 8 name size
    tui::app::table::add t1 r1 a
    tui::app::key UP
    testframework::assert_equal "0" "${TUI_APP_TABLE_CURSOR[t1]}" "no focus change without focus on the table"
}

test_table_enter_submits_row() {
    tui::app::__reset
    tui::app::table t1 "Files" 2 2 30 8 name size
    tui::app::table::add t1 init 1024
    tui::app::table::add t1 readme 2048
    tui::app::focus t1
    tui::app::on t1 test_table_pick
    tui::app::key DOWN

    TEST_FIRED=""
    TEST_TABLE_ARGS=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER on a table fires the callback"
    testframework::assert_equal "readme 2048" "${TEST_TABLE_ARGS}" "callback receives the row cells"

    # Пустая таблица: ENTER зовёт колбэк без аргументов
    # Empty table: ENTER calls the callback without arguments
    tui::app::__reset
    tui::app::table t2 "E" 2 2 30 8 x
    tui::app::focus t2
    tui::app::on t2 test_table_pick
    TEST_FIRED=""
    TEST_TABLE_ARGS=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER on an empty table fires the callback"
    testframework::assert_equal "" "${TEST_TABLE_ARGS}" "empty table callback gets no arguments"
}

test_table_f5_reload() {
    tui::app::__reset
    tui::app::table t1 "Cmd" 2 2 40 8
    tui::app::table::cmd t1 printf 'a\tb\n'
    tui::app::focus t1
    tui::app::key DOWN
    testframework::assert_equal "0" "${TUI_APP_TABLE_CURSOR[t1]}" "single row stays at 0"

    # Источник меняется, F5 перечитывает строки
    # Source changes, F5 rereads the rows
    tui::app::table::cmd t1 printf 'x\ty\nz\tw\n'
    testframework::assert_equal $'x\x1fy\nz\x1fw' "${TUI_APP_TABLE_ROWS[t1]}" "cmd stores the new rows"
    TUI_APP_TABLE_ROWS[t1]=""
    tui::app::key F5
    testframework::assert_equal $'x\x1fy\nz\x1fw' "${TUI_APP_TABLE_ROWS[t1]}" "F5 reloads the command output"
    testframework::assert_equal "0" "${TUI_APP_TABLE_CURSOR[t1]}" "F5 resets the cursor"
}

test_table_draw() {
    test_app_setup_draw
    tui::app::table t1 "Files" 1 1 30 6 name size
    tui::app::table::add t1 init 1024
    tui::app::table::add t1 readme 2048
    tui::app::focus t1
    tui::app::__draw

    # Внутренность начинается с 0-based (1,1): заголовки и строки под ними
    # Interior starts at 0-based (1,1): headers and rows under them
    testframework::assert_equal "n" "$(tui::cell 1 1)" "header cell is drawn"
    testframework::assert_equal "a" "$(tui::cell 1 2)" "second header char"
    testframework::assert_equal "i" "$(tui::cell 2 1)" "first data row under headers"
    testframework::assert_equal "r" "$(tui::cell 3 1)" "second data row"
}

test_quit() {
    tui::app::__reset
    tui::app::key q
    testframework::assert_equal "1" "${TUI_APP_STOP}" "unbound q sets the quit flag"

    tui::app::__reset
    tui::app::quit
    testframework::assert_equal "1" "${TUI_APP_STOP}" "tui::app::quit sets the quit flag"
}

main() {
    testframework::init

    testframework::section "Registration / Регистрация"
    test_register
    test_unknown_ids_warn

    testframework::section "Focus navigation / Навигация фокуса"
    test_focus_navigation
    test_window_focus
    test_empty_focus_first_last

    testframework::section "Order dedup / Дедупликация порядка"
    test_order_dedup

    testframework::section "Draw focus / Отрисовка фокуса"
    test_app_draw_focus

    testframework::section "Button press / Нажатие кнопки"
    test_button_press

    testframework::section "Bindings / Биндинги"
    test_bind_precedence
    test_binding_args

    testframework::section "Input modal / Модалка ввода"
    test_input_modal
    test_input_modal_prefill

    testframework::section "Confirm modal / Модалка подтверждения"
    test_confirm_modal

    testframework::section "Message modal / Модалка сообщения"
    test_message_modal

    testframework::section "Picker modal / Модалка мультивыбора"
    test_picker_modal
    test_picker_modal_empty_and_cancel
    test_picker_filter_mode_keys

    testframework::section "Table / Таблица"
    test_table_register
    test_table_add_and_dims
    test_table_cmd_source
    test_table_navigation_keys
    test_table_enter_submits_row
    test_table_f5_reload
    test_table_draw

    testframework::section "Quit / Выход"
    test_quit

    testframework::summary
}

main "$@"