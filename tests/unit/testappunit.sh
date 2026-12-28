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

test_picker_scroll_and_page_keys() {
    TUI_COLS=60
    TUI_LINES=8
    tui::app::__reset
    tui::app::picker_modal "Pick" test_picker_submit test_cb alpha beta gamma delta epsilon
    # Экран задан 8 строками: видимая ёмкость пикера = TUI_LINES-6 = 2
    # The screen is set to 8 rows: picker visible capacity = TUI_LINES-6 = 2
    testframework::assert_equal "2" "$(( TUI_LINES - 6 ))" "picker visible capacity is 2 rows"

    tui::app::key DOWN
    tui::app::key DOWN
    testframework::assert_equal "2" "${TUI_APP_PICKER_CURSOR}" "DOWN twice moves to row 2"
    testframework::assert_equal "1" "${TUI_APP_PICKER_SCROLL}" "scroll follows the cursor past the window"

    tui::app::key PGDN
    testframework::assert_equal "4" "${TUI_APP_PICKER_CURSOR}" "PGDN jumps a page"
    testframework::assert_equal "3" "${TUI_APP_PICKER_SCROLL}" "scroll follows PGDN"

    tui::app::key PGUP
    testframework::assert_equal "2" "${TUI_APP_PICKER_CURSOR}" "PGUP jumps back a page"
    testframework::assert_equal "2" "${TUI_APP_PICKER_SCROLL}" "scroll follows PGUP"

    tui::app::key END
    testframework::assert_equal "4" "${TUI_APP_PICKER_CURSOR}" "END jumps to the last item"
    testframework::assert_equal "3" "${TUI_APP_PICKER_SCROLL}" "scroll follows END"

    tui::app::key HOME
    testframework::assert_equal "0" "${TUI_APP_PICKER_CURSOR}" "HOME jumps to the first item"
    testframework::assert_equal "0" "${TUI_APP_PICKER_SCROLL}" "scroll resets on HOME"

    # На коротком списке PGDN/END не уходят за конец
    # On a short list PGDN/END never pass the end
    tui::app::__reset
    tui::app::picker_modal "Pick" test_picker_submit test_cb a b
    tui::app::key PGDN
    testframework::assert_equal "1" "${TUI_APP_PICKER_CURSOR}" "PGDN clamps on a short list"
    tui::app::key END
    testframework::assert_equal "1" "${TUI_APP_PICKER_CURSOR}" "END clamps on a short list"

    # Фильтр, сужающий список, зажимает прокрутку
    # A filter that narrows the list clamps the scroll
    tui::app::__reset
    tui::app::picker_modal "Pick" test_picker_submit test_cb alpha beta gamma delta epsilon
    tui::app::key END
    testframework::assert_equal "3" "${TUI_APP_PICKER_SCROLL}" "END scrolls deep first"
    tui::app::key /
    tui::app::key e
    tui::app::key p
    tui::app::key s
    testframework::assert_equal "1" "${#TUI_APP_PICKER_VIEW[@]}" "filter narrows to one item"
    testframework::assert_equal "0" "${TUI_APP_PICKER_SCROLL}" "scroll clamps when the list narrows"
}

test_picker_draw_scroll() {
    test_app_setup_draw
    tui::app::picker_modal "Pick" test_picker_submit test_cb alpha beta gamma delta epsilon
    tui::app::key END
    testframework::assert_equal "3" "${TUI_APP_PICKER_SCROLL}" "END scrolls the window"
    tui::app::__draw_modal

    # ph=6, CENTER_Y=1, CENTER_X=2; элемент i на put-строке 4+i-scroll,
    # т.е. delta (i=3, scroll=3) — cell-строка 3, epsilon (i=4) — cell-
    # строка 4; метка «[ ] » занитает cell-колонки 4–7, текст — с колонки 8
    # ph=6, CENTER_Y=1, CENTER_X=2; item i sits on put row 4+i-scroll, i.e.
    # delta (i=3, scroll=3) on cell row 3, epsilon (i=4) on cell row 4; the
    # «[ ] » mark takes cell columns 4–7, text starts at column 8
    testframework::assert_equal "d" "$(tui::cell 3 8)" "first visible row shows delta, not alpha"
    testframework::assert_equal "e" "$(tui::cell 4 8)" "last item drawn above the bottom border"
    testframework::assert_equal "[" "$(tui::cell 3 4)" "item mark drawn at the scrolled position"
}

declare -g TEST_PALETTE_FIRED=""
declare -g TEST_PALETTE_NAME=""

test_palette_cb() {
    TEST_PALETTE_FIRED="1"
    TEST_PALETTE_NAME="${1:-}"
}

test_palette_bound() {
    TEST_PALETTE_FIRED="bound"
}

test_palette_add_and_open() {
    tui::app::__reset
    tui::app::palette::add save "Save file" test_palette_cb
    tui::app::palette::add open "Open file" test_palette_cb

    testframework::assert_equal "2" "${#TUI_APP_PALETTE_CMDS[@]}" "commands registered"
    testframework::assert_equal "Save file"$'\x1f'"test_palette_cb" \
        "${TUI_APP_PALETTE_CMDS[save]}" "registry entry is desc\x1fcb"
    testframework::assert_equal "save" "${TUI_APP_PALETTE_ORDER[0]}" "first declaration first"
    testframework::assert_equal "open" "${TUI_APP_PALETTE_ORDER[1]}" "declaration order kept"

    # Переопределение имени обновляет запись и сохраняет позицию
    # Redefining a name updates the entry and keeps the position
    tui::app::palette::add save "Save now" test_palette_cb
    testframework::assert_equal "2" "${#TUI_APP_PALETTE_ORDER[@]}" "redefining does not duplicate"
    testframework::assert_equal "save" "${TUI_APP_PALETTE_ORDER[0]}" "redefining keeps position"
    testframework::assert_equal "Save now"$'\x1f'"test_palette_cb" \
        "${TUI_APP_PALETTE_CMDS[save]}" "redefining updates the entry"

    tui::app::palette::open "Run"
    testframework::assert_equal "palette" "${TUI_APP_MODAL}" "palette modal opens"
    testframework::assert_equal "Run" "${TUI_APP_MODAL_TITLE}" "custom title"
    testframework::assert_equal "2" "${#TUI_APP_PALETTE_VIEW[@]}" "view lists commands"
    testframework::assert_equal "save" "${TUI_APP_PALETTE_VIEW[0]}" "view follows declaration order"

    # close_modal чистит состояние, но не реестр
    # close_modal clears the state but keeps the registry
    tui::app::close_modal
    testframework::assert_equal "" "${TUI_APP_MODAL}" "palette closes"
    testframework::assert_equal "0" "${#TUI_APP_PALETTE_VIEW[@]}" "close clears the view"
    testframework::assert_equal "2" "${#TUI_APP_PALETTE_CMDS[@]}" "close keeps the registry"

    tui::app::palette::open
    testframework::assert_equal "Commands" "${TUI_APP_MODAL_TITLE}" "default title"
    tui::app::close_modal
}

test_palette_filter_ranking() {
    tui::app::__reset
    tui::app::palette::add find-file "Find a file" test_palette_cb
    tui::app::palette::add new-file "Create a new file" test_palette_cb
    tui::app::palette::add next-fix "Fix next issue" test_palette_cb
    tui::app::palette::add build "Build" test_palette_cb
    tui::app::palette::open

    # fuzzy-подпоследовательность: «nf» совпадает с new-file (n@0),
    # next-fix (n@0) и find-file (n@2); более раннее первое совпадение
    # выше, при равенстве сохраняется порядок объявления
    # fuzzy subsequence: «nf» matches new-file (n@0), next-fix (n@0) and
    # find-file (n@2); the earlier first match ranks higher, ties keep the
    # declaration order
    tui::app::key n
    tui::app::key f
    testframework::assert_equal "nf" "${TUI_APP_PALETTE_FILTER}" "typing filters"
    testframework::assert_equal "3" "${#TUI_APP_PALETTE_VIEW[@]}" "only subsequence matches survive"
    testframework::assert_equal "new-file" "${TUI_APP_PALETTE_VIEW[0]}" "earliest first match ranks first"
    testframework::assert_equal "next-fix" "${TUI_APP_PALETTE_VIEW[1]}" "ties keep declaration order"
    testframework::assert_equal "find-file" "${TUI_APP_PALETTE_VIEW[2]}" "later first match ranks lower"

    # Фильтр без учёта регистра
    # The filter is case-insensitive
    tui::app::key BACKSPACE
    tui::app::key BACKSPACE
    tui::app::key N
    tui::app::key F
    testframework::assert_equal "NF" "${TUI_APP_PALETTE_FILTER}" "uppercase filter typed"
    testframework::assert_equal "new-file" "${TUI_APP_PALETTE_VIEW[0]}" "uppercase filter matches too"

    # Нет совпадений — пустой вид, курсор сброшен
    # No matches — empty view, cursor reset
    tui::app::key z
    testframework::assert_equal "0" "${#TUI_APP_PALETTE_VIEW[@]}" "no match yields empty view"
    testframework::assert_equal "0" "${TUI_APP_PALETTE_CURSOR}" "cursor resets on filter change"

    # Напрямую: ранг — позиция первого совпадения, -1 — нет совпадения
    # Directly: the rank is the first match position, -1 means no match
    tui::app::__palette_match "Git-Commit" "gc"
    testframework::assert_equal "0" "${REPLY}" "rank is the first match position"
    tui::app::__palette_match "build" "bc"
    testframework::assert_equal "-1" "${REPLY}" "non-subsequence does not match"
    tui::app::__palette_match "" "a"
    testframework::assert_equal "-1" "${REPLY}" "empty name does not match"
}

test_palette_navigate_and_run() {
    TUI_COLS=60
    TUI_LINES=8
    tui::app::__reset
    tui::app::palette::add c1 "one" test_palette_cb
    tui::app::palette::add c2 "two" test_palette_cb
    tui::app::palette::add c3 "three" test_palette_cb
    tui::app::palette::add c4 "four" test_palette_cb
    tui::app::palette::add c5 "five" test_palette_cb
    tui::app::palette::open
    # Видимая ёмкость = TUI_LINES-6 = 2
    # Visible capacity = TUI_LINES-6 = 2

    tui::app::key DOWN
    testframework::assert_equal "1" "${TUI_APP_PALETTE_CURSOR}" "DOWN moves down"
    testframework::assert_equal "0" "${TUI_APP_PALETTE_SCROLL}" "scroll stays inside the window"
    tui::app::key DOWN
    testframework::assert_equal "2" "${TUI_APP_PALETTE_CURSOR}" "DOWN twice"
    testframework::assert_equal "1" "${TUI_APP_PALETTE_SCROLL}" "scroll follows past the window"
    tui::app::key PGDN
    testframework::assert_equal "4" "${TUI_APP_PALETTE_CURSOR}" "PGDN jumps a page"
    testframework::assert_equal "3" "${TUI_APP_PALETTE_SCROLL}" "scroll follows PGDN"
    tui::app::key PGUP
    testframework::assert_equal "2" "${TUI_APP_PALETTE_CURSOR}" "PGUP jumps back a page"
    testframework::assert_equal "2" "${TUI_APP_PALETTE_SCROLL}" "scroll follows PGUP"
    tui::app::key END
    testframework::assert_equal "4" "${TUI_APP_PALETTE_CURSOR}" "END jumps to the last command"
    testframework::assert_equal "3" "${TUI_APP_PALETTE_SCROLL}" "scroll follows END"
    tui::app::key HOME
    testframework::assert_equal "0" "${TUI_APP_PALETTE_CURSOR}" "HOME jumps to the first command"
    testframework::assert_equal "0" "${TUI_APP_PALETTE_SCROLL}" "scroll resets on HOME"

    # Курсор не уходит за границы
    # The cursor never leaves the bounds
    tui::app::key UP
    testframework::assert_equal "0" "${TUI_APP_PALETTE_CURSOR}" "UP does not go below zero"
    local -i i
    for (( i = 0; i < 5; i++ )); do
        tui::app::key DOWN
    done
    testframework::assert_equal "4" "${TUI_APP_PALETTE_CURSOR}" "DOWN clamps at the end"

    # ENTER выполняет команду под курсором и закрывает палитру
    # ENTER runs the command under the cursor and closes the palette
    TEST_PALETTE_FIRED=""
    TEST_PALETTE_NAME=""
    tui::app::key ENTER
    testframework::assert_equal "1" "${TEST_PALETTE_FIRED}" "ENTER runs the callback"
    testframework::assert_equal "c5" "${TEST_PALETTE_NAME}" "callback receives the command name"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "ENTER closes the palette"
}

test_palette_typing_and_esc() {
    tui::app::__reset
    tui::app::palette::add alpha "a" test_palette_cb
    tui::app::palette::add beta "b" test_palette_cb
    tui::app::palette::open

    tui::app::key b
    testframework::assert_equal "b" "${TUI_APP_PALETTE_FILTER}" "printable key extends the filter"
    testframework::assert_equal "1" "${#TUI_APP_PALETTE_VIEW[@]}" "filter narrows the view"
    testframework::assert_equal "beta" "${TUI_APP_PALETTE_VIEW[0]}" "matching command stays"

    # Управляющие символы не попадают в фильтр
    # Control chars never leak into the filter
    tui::app::key $'\x01'
    testframework::assert_equal "b" "${TUI_APP_PALETTE_FILTER}" "control char is ignored"

    tui::app::key BACKSPACE
    testframework::assert_equal "" "${TUI_APP_PALETTE_FILTER}" "BACKSPACE deletes"
    testframework::assert_equal "2" "${#TUI_APP_PALETTE_VIEW[@]}" "empty filter restores the full list"

    # q печатается в фильтр (в отличие от пикера, где закрывает)
    # q goes into the filter (unlike the picker, where it closes)
    tui::app::key q
    testframework::assert_equal "q" "${TUI_APP_PALETTE_FILTER}" "q goes into the filter"
    testframework::assert_equal "palette" "${TUI_APP_MODAL}" "q does not close the palette"

    tui::app::key ESC
    testframework::assert_equal "" "${TUI_APP_MODAL}" "ESC closes the palette"
    testframework::assert_equal "2" "${#TUI_APP_PALETTE_CMDS[@]}" "registry survives closing"
}

test_palette_ctrl_p_hook() {
    tui::app::__reset
    tui::app::key $'\x10'
    testframework::assert_equal "palette" "${TUI_APP_MODAL}" "Ctrl-P opens the palette"
    testframework::assert_equal "" "${TUI_APP_PALETTE_FILTER}" "fresh open has an empty filter"
    tui::app::close_modal

    # Явный биндинг на Ctrl-P приоритетнее палитры
    # An explicit binding on Ctrl-P wins over the palette
    TEST_PALETTE_FIRED=""
    tui::app::bind $'\x10' test_palette_bound
    tui::app::key $'\x10'
    testframework::assert_equal "bound" "${TEST_PALETTE_FIRED}" "binding wins over Ctrl-P"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "palette does not open over a binding"
}

test_palette_empty_and_enter() {
    tui::app::__reset
    tui::app::palette::open
    testframework::assert_equal "0" "${#TUI_APP_PALETTE_VIEW[@]}" "empty registry yields empty view"
    TEST_PALETTE_FIRED=""
    tui::app::key ENTER
    testframework::assert_equal "" "${TEST_PALETTE_FIRED}" "ENTER on an empty palette does nothing"
    testframework::assert_equal "palette" "${TUI_APP_MODAL}" "palette stays open on empty ENTER"
    tui::app::key ESC
    testframework::assert_equal "" "${TUI_APP_MODAL}" "ESC closes the empty palette"
}

test_palette_draw() {
    test_app_setup_draw
    tui::app::palette::add alpha "first" test_palette_cb
    tui::app::palette::add beta "second" test_palette_cb
    tui::app::palette::add gamma "third" test_palette_cb
    tui::app::palette::open
    tui::app::__draw_modal

    # Экран 60x8: w=56, ph=3+4 зажат до 6, vis=2, центр (Y=1, X=2);
    # фильтр — put-строка 3 → cell-строка 2; команда i на put-строке 4+i
    # → cell-строка 3+i; «▸ » занитает cell-колонки 4–5, имя — с колонки 6
    # Screen 60x8: w=56, ph=3+4 clamped to 6, vis=2, centre (Y=1, X=2);
    # the filter sits on put row 3 → cell row 2; command i on put row 4+i
    # → cell row 3+i; «▸ » takes cell columns 4–5, the name starts at 6
    testframework::assert_equal "1" "${TUI_CENTER_Y}" "palette vertically centred"
    testframework::assert_equal "2" "${TUI_CENTER_X}" "palette horizontally centred"
    testframework::assert_equal "/" "$(tui::cell 2 3)" "filter prompt drawn"
    testframework::assert_equal "▸" "$(tui::cell 3 4)" "cursor mark on the first row"
    testframework::assert_equal "$(tui::theme::get sel)" "$(tui::cell_style 3 4)" \
        "cursor row styled with the sel theme"
    testframework::assert_equal "a" "$(tui::cell 3 6)" "command name drawn after the mark"
    testframework::assert_equal "—" "$(tui::cell 3 12)" "description separator drawn"
    testframework::assert_equal "f" "$(tui::cell 3 14)" "description drawn after the dash"
    testframework::assert_equal "b" "$(tui::cell 4 6)" "second command drawn"
    testframework::assert_equal " " "$(tui::cell 4 4)" "non-cursor row has no mark"

    # gamma (i=2) вне видимого окна (vis=2) — на его месте нижняя рамка;
    # левый угол — put-строка 6, put-колонка 2 → cell(5, 1), рамка round
    # gamma (i=2) is outside the visible window (vis=2) — the bottom border
    # sits on its row; the left corner is put row 6, put column 2 → cell(5, 1),
    # the border variant is the rounded default
    testframework::assert_equal "╰" "$(tui::cell 5 1)" "bottom border where the third row would be"
}

test_palette_draw_scroll() {
    test_app_setup_draw
    tui::app::palette::add alpha "" test_palette_cb
    tui::app::palette::add beta "" test_palette_cb
    tui::app::palette::add gamma "" test_palette_cb
    tui::app::palette::add delta "" test_palette_cb
    tui::app::palette::add epsilon "" test_palette_cb
    tui::app::palette::open
    tui::app::key END
    testframework::assert_equal "4" "${TUI_APP_PALETTE_CURSOR}" "END at the last command"
    testframework::assert_equal "3" "${TUI_APP_PALETTE_SCROLL}" "window scrolled to the end"
    tui::app::__draw_modal

    # ph=6 (зажат), vis=2: delta (i=3) — cell-строка 3, epsilon (i=4,
    # курсор) — cell-строка 4; имя начинается с cell-колонки 6
    # ph=6 (clamped), vis=2: delta (i=3) on cell row 3, epsilon (i=4,
    # cursor) on cell row 4; the name starts at cell column 6
    testframework::assert_equal "d" "$(tui::cell 3 6)" "first visible row shows delta"
    testframework::assert_equal "e" "$(tui::cell 4 6)" "last command drawn above the bottom border"
    testframework::assert_equal "▸" "$(tui::cell 4 4)" "cursor mark on the last row"
}

test_palette_reset() {
    tui::app::__reset
    tui::app::palette::add x "y" test_palette_cb
    tui::app::palette::open
    tui::app::__reset
    testframework::assert_equal "0" "${#TUI_APP_PALETTE_CMDS[@]}" "__reset clears the registry"
    testframework::assert_equal "0" "${#TUI_APP_PALETTE_ORDER[@]}" "__reset clears the order"
    testframework::assert_equal "0" "${#TUI_APP_PALETTE_VIEW[@]}" "__reset clears the view"
    testframework::assert_equal "" "${TUI_APP_PALETTE_FILTER}" "__reset clears the filter"
    testframework::assert_equal "0" "${TUI_APP_PALETTE_CURSOR}" "__reset clears the cursor"
    testframework::assert_equal "0" "${TUI_APP_PALETTE_SCROLL}" "__reset clears the scroll"
}

declare -g TEST_FORM_ARGS=""

test_form_submit() {
    local IFS=' '
    TEST_FIRED="yes"
    TEST_FORM_ARGS="$*"
}

test_form_validate_ok() {
    return 0
}

test_form_validate_fail_custom() {
    TUI_APP_FORM_ERR="name too short"
    return 1
}

test_form_validate_fail_default() {
    return 1
}

test_form_register() {
    tui::app::__reset
    tui::app::form "New task" test_form_submit test_cb \
        "text:name:Task" \
        "password:pass:Secret:hunter2" \
        "select:prio:Prio:low,high" \
        "checkbox:notify:Notify"

    testframework::assert_equal "form" "${TUI_APP_MODAL}" "form modal opens"
    testframework::assert_equal "4" "${#TUI_APP_FORM_FIELDS[@]}" "four fields stored"
    testframework::assert_equal $'text\x1fname\x1fTask\x1f' "${TUI_APP_FORM_FIELDS[0]}" \
        "field record: type, name, label, extra"
    testframework::assert_equal "" "${TUI_APP_FORM_VALUES[name]}" "text starts empty"
    testframework::assert_equal "hunter2" "${TUI_APP_FORM_VALUES[pass]}" "password initial value"
    testframework::assert_equal "low" "${TUI_APP_FORM_VALUES[prio]}" "select starts at the first option"
    testframework::assert_equal "0" "${TUI_APP_FORM_VALUES[notify]}" "checkbox starts off"
    testframework::assert_equal "0" "${TUI_APP_FORM_CURSOR}" "cursor starts at the first field"

    # Битые спеки пропускаются с предупреждением
    # Bad specs are skipped with a warning
    tui::app::form "T" test_form_submit "text::NoName" "widget:x:Why" "text:ok:Ok"
    testframework::assert_equal "1" "${#TUI_APP_FORM_FIELDS[@]}" "nameless and unknown-type fields are skipped"
    testframework::assert_equal $'text\x1fok\x1fOk\x1f' "${TUI_APP_FORM_FIELDS[0]}" \
        "valid field survives"
}

test_form_navigation() {
    tui::app::__reset
    tui::app::form "T" test_form_submit "text:a:A" "text:b:B" "text:c:C"

    tui::app::key TAB
    testframework::assert_equal "1" "${TUI_APP_FORM_CURSOR}" "TAB moves to the next field"
    tui::app::key TAB
    tui::app::key TAB
    testframework::assert_equal "0" "${TUI_APP_FORM_CURSOR}" "TAB wraps around"
    tui::app::key BTAB
    testframework::assert_equal "2" "${TUI_APP_FORM_CURSOR}" "BTAB wraps backwards"

    # UP/DOWN ходят по полям не-select типа
    # UP/DOWN walk non-select fields
    tui::app::key UP
    testframework::assert_equal "1" "${TUI_APP_FORM_CURSOR}" "UP moves to the previous field"
    tui::app::key DOWN
    testframework::assert_equal "2" "${TUI_APP_FORM_CURSOR}" "DOWN moves to the next field"

    # В select UP/DOWN перебирают варианты, а не поля
    # In a select, UP/DOWN cycle options instead of fields
    tui::app::form "T" test_form_submit "select:p:P:a,b,c"
    tui::app::key DOWN
    testframework::assert_equal "b" "${TUI_APP_FORM_VALUES[p]}" "DOWN cycles the select option"
    testframework::assert_equal "0" "${TUI_APP_FORM_CURSOR}" "select keys do not move the field cursor"
    tui::app::key UP
    tui::app::key UP
    testframework::assert_equal "c" "${TUI_APP_FORM_VALUES[p]}" "UP cycles the select option backwards"
}

test_form_text_editing() {
    tui::app::__reset
    tui::app::form "T" test_form_submit "text:t:Text"

    tui::app::key a
    tui::app::key b
    testframework::assert_equal "ab" "${TUI_APP_FORM_VALUES[t]}" "printable chars are inserted"
    testframework::assert_equal "2" "${TUI_APP_FORM_ICOL}" "caret follows the inserted chars"

    tui::app::key LEFT
    testframework::assert_equal "1" "${TUI_APP_FORM_ICOL}" "LEFT moves the caret left"
    tui::app::key X
    testframework::assert_equal "aXb" "${TUI_APP_FORM_VALUES[t]}" "char is inserted at the caret"
    tui::app::key RIGHT
    tui::app::key END
    testframework::assert_equal "3" "${TUI_APP_FORM_ICOL}" "END jumps to the end of the value"
    tui::app::key Z
    testframework::assert_equal "aXbZ" "${TUI_APP_FORM_VALUES[t]}" "char appended after END"

    tui::app::key HOME
    testframework::assert_equal "0" "${TUI_APP_FORM_ICOL}" "HOME jumps to the start"
    tui::app::key BACKSPACE
    testframework::assert_equal "0" "${TUI_APP_FORM_ICOL}" "BACKSPACE at column 0 is a no-op"
    testframework::assert_equal "aXbZ" "${TUI_APP_FORM_VALUES[t]}" "value unchanged at column 0"

    tui::app::key END
    tui::app::key BACKSPACE
    testframework::assert_equal "aXb" "${TUI_APP_FORM_VALUES[t]}" "BACKSPACE deletes before the caret"
    testframework::assert_equal "3" "${TUI_APP_FORM_ICOL}" "caret moves left after BACKSPACE"

    # Правее длины значения каретка не уходит
    # The caret never passes the value length
    tui::app::key RIGHT
    testframework::assert_equal "3" "${TUI_APP_FORM_ICOL}" "RIGHT clamps at the value end"

    # Управляющие символы в текст не вставляются
    # Control characters are never inserted into text
    tui::app::key $'\x01'
    tui::app::key $'\x10'
    testframework::assert_equal "aXb" "${TUI_APP_FORM_VALUES[t]}" "control chars are ignored"
    testframework::assert_equal "3" "${TUI_APP_FORM_ICOL}" "caret stays put after control chars"
}

test_form_select_and_checkbox() {
    tui::app::__reset
    tui::app::form "T" test_form_submit "select:p:P:a,b" "checkbox:c:C"

    tui::app::key RIGHT
    testframework::assert_equal "b" "${TUI_APP_FORM_VALUES[p]}" "RIGHT cycles the select forward"
    tui::app::key RIGHT
    testframework::assert_equal "a" "${TUI_APP_FORM_VALUES[p]}" "select cycles around"
    tui::app::key LEFT
    testframework::assert_equal "b" "${TUI_APP_FORM_VALUES[p]}" "LEFT cycles the select backward"

    tui::app::key TAB
    testframework::assert_equal "1" "${TUI_APP_FORM_CURSOR}" "TAB leaves the select"
    tui::app::key ' '
    testframework::assert_equal "1" "${TUI_APP_FORM_VALUES[c]}" "space turns the checkbox on"
    tui::app::key ' '
    testframework::assert_equal "0" "${TUI_APP_FORM_VALUES[c]}" "space turns the checkbox off"
    tui::app::key RIGHT
    testframework::assert_equal "1" "${TUI_APP_FORM_VALUES[c]}" "RIGHT sets a checkbox to on"
    tui::app::key LEFT
    testframework::assert_equal "0" "${TUI_APP_FORM_VALUES[c]}" "LEFT sets a checkbox to off"

    # q в форме не выходит из приложения и не печатается в не-текст
    # q in a form neither quits nor types into non-text fields
    tui::app::key q
    testframework::assert_equal "0" "${TUI_APP_STOP}" "q does not quit while the form is open"
    testframework::assert_equal "form" "${TUI_APP_MODAL}" "q does not close the form"
    testframework::assert_equal "0" "${TUI_APP_FORM_VALUES[c]}" "q is ignored by a checkbox"
}

test_form_submit_and_values() {
    tui::app::__reset
    tui::app::form "T" test_form_submit test_cb "text:a:A" "text:b:B"

    TEST_FIRED=""
    TEST_FORM_ARGS=""
    tui::app::key x
    tui::app::key TAB
    tui::app::key z
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER submits the form"
    testframework::assert_equal "a=x b=z" "${TEST_FORM_ARGS}" "submit receives name=value pairs in field order"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "form modal closed after submit"

    # Значения читаются и после закрытия
    # Values stay readable after the modal closes
    testframework::assert_equal "x" "$(tui::app::form::value a)" "form::value works after submit"
    testframework::assert_equal "z" "$(tui::app::form::value b)" "form::value reads the typed value"

    # form::set задаёт значение объявленного поля
    # form::set assigns a declared field value
    tui::app::form::set a "new"
    testframework::assert_equal "new" "$(tui::app::form::value a)" "form::set updates the value"

    # Неизвестное поле — ошибка с предупреждением
    # Unknown field is an error with a warning
    local rc=0
    tui::app::form::set nope v || rc=$?
    testframework::assert_true '"${rc}" != "0"' "form::set on an unknown field fails"

    # Следующий вызов формы очищает старые значения
    # The next form call clears previous values
    tui::app::form "T2" test_form_submit "text:q:Q"
    testframework::assert_equal "" "$(tui::app::form::value a)" "old values are gone after a new form"
    tui::app::__reset
    testframework::assert_equal "" "${TUI_APP_MODAL}" "__reset clears the modal"
    testframework::assert_equal "0" "${#TUI_APP_FORM_FIELDS[@]}" "__reset clears the fields"
}

test_form_cancel() {
    tui::app::__reset
    tui::app::form "T" test_form_submit test_cb "text:a:A"

    TEST_FIRED=""
    TEST_FORM_ARGS=""
    tui::app::key ESC
    testframework::assert_equal "yes" "${TEST_FIRED}" "ESC runs the cancel callback"
    testframework::assert_equal "" "${TEST_FORM_ARGS}" "cancel does not submit values"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "form modal closed after cancel"
}

test_form_validation() {
    tui::app::__reset
    tui::app::form "T" test_form_submit "text:a:A"
    tui::app::form::validate test_form_validate_fail_custom

    TEST_FIRED=""
    tui::app::key ENTER
    testframework::assert_equal "" "${TEST_FIRED}" "a failing validation does not submit"
    testframework::assert_equal "form" "${TUI_APP_MODAL}" "the form stays open on validation failure"
    testframework::assert_equal "name too short" "${TUI_APP_FORM_ERR}" "the callback message is shown"

    # Любая правка поля убирает ошибку
    # Any field edit clears the error
    tui::app::key x
    testframework::assert_equal "" "${TUI_APP_FORM_ERR}" "editing a field clears the error"

    # Колбэк без своего сообщения — дефолтный текст
    # A callback without its own message gets the default text
    tui::app::form::validate test_form_validate_fail_default
    tui::app::key ENTER
    testframework::assert_equal "validation failed" "${TUI_APP_FORM_ERR}" "default error message"

    # Валидная валидация принимает форму
    # A passing validation accepts the form
    tui::app::form::validate test_form_validate_ok
    TEST_FIRED=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "passing validation submits the form"
    testframework::assert_equal "" "${TUI_APP_MODAL}" "form closed after a passing validation"

    # Без колбэка валидации ENTER принимает сразу
    # Without a validation callback, ENTER accepts immediately
    tui::app::__reset
    tui::app::form "T" test_form_submit "text:a:A"
    testframework::assert_equal "" "${TUI_APP_FORM_VALIDATE}" "no validation callback by default"
    TEST_FIRED=""
    tui::app::key ENTER
    testframework::assert_equal "yes" "${TEST_FIRED}" "ENTER submits without validation"
}

test_form_draw() {
    test_app_setup_draw
    tui::app::form "New" test_form_submit \
        "text:name:Task:hi" \
        "password:pass:Secret:abc" \
        "select:p:P:a,b" \
        "checkbox:c:Notify"
    tui::app::__draw_modal

    # Тестовый экран 60x8: 4 поля → vis=2, fh=5, центр (Y=1, X=2) в
    # 1-основанных координатах; put-строки 3 и 4 → cell-строки 2 и 3,
    # контент с cell-колонки 3 (mark «▸ » занитает колонки 3–4)
    # Test screen 60x8: 4 fields → vis=2, fh=5, centre (Y=1, X=2) in
    # 1-based coords; put rows 3 and 4 → cell rows 2 and 3, content
    # starts at cell column 3 (the «▸ » mark takes columns 3–4)
    testframework::assert_equal "1" "${TUI_CENTER_Y}" "modal vertically centred"
    testframework::assert_equal "2" "${TUI_CENTER_X}" "modal horizontally centred"

    # Focused-поле: «▸ Task: hi» на cell-строке 2
    testframework::assert_equal "▸" "$(tui::cell 2 3)" "focused field mark"
    testframework::assert_equal "T" "$(tui::cell 2 5)" "field label drawn"
    testframework::assert_equal "h" "$(tui::cell 2 11)" "field value drawn"

    # Пароль — звёздочки той же длины, без метки
    # Password shown as same-length asterisks, without the label
    testframework::assert_equal "*" "$(tui::cell 3 5)" "password masked"
    testframework::assert_equal "*" "$(tui::cell 3 7)" "password mask length matches the value"
    testframework::assert_equal " " "$(tui::cell 3 8)" "password mask does not leak the value"

    #TAB×2 → focus на select; скролл подтягивает его на cell-строку 3.
    #Focused-поле рисуется как «▸ ◂ a ▸»: mark — cell-колонки 3–4
    #TAB×2 → focus on the select; scroll pulls it onto cell row 3.
    #A focused field draws «▸ ◂ a ▸»: the mark takes cell columns 3–4
    tui::app::key TAB
    tui::app::key TAB
    tui::app::__draw_modal
    testframework::assert_equal "1" "${TUI_APP_FORM_SCROLL}" "scroll follows the focused field"
    testframework::assert_equal "◂" "$(tui::cell 3 5)" "select arrow drawn"
    testframework::assert_equal "a" "$(tui::cell 3 7)" "select value drawn"

    #TAB → focus на checkbox; скролл=2; «▸ [ ] Notify» на cell-строке 3
    #TAB → focus on the checkbox; scroll=2; «▸ [ ] Notify» on cell row 3
    tui::app::key TAB
    tui::app::__draw_modal
    testframework::assert_equal "2" "${TUI_APP_FORM_SCROLL}" "scroll keeps the focused field visible"
    testframework::assert_equal "[" "$(tui::cell 3 5)" "checkbox box drawn"
    testframework::assert_equal "]" "$(tui::cell 3 7)" "checkbox box closed"
    tui::app::key ' '
    tui::app::__draw_modal
    testframework::assert_equal "x" "$(tui::cell 3 6)" "checked checkbox drawn"

    # Строка ошибки — в теме err
    # Error line uses the err theme
    tui::app::__reset
    tui::app::form "T" test_form_submit "text:a:A"
    TUI_APP_FORM_ERR="boom"
    tui::app::__draw_modal
    testframework::assert_equal "b" "$(tui::cell 3 3)" "error message drawn"
    testframework::assert_equal "$(tui::theme::get err)" "$(tui::cell_style 3 3)" \
        "error message uses the err theme"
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

declare -g TEST_TABS_ARGS=""
declare -g TEST_TABS_CALLS=0

test_tabs_cb() {
    TEST_FIRED="yes"
    TEST_TABS_CALLS=$(( TEST_TABS_CALLS + 1 ))
    TEST_TABS_ARGS="${1:-}"
}

test_tabs_register() {
    tui::app::__reset
    tui::app::tabs t1 2 3 "Files" "Edit" "Help"

    testframework::assert_equal $'2\t3\tFiles\x1fEdit\x1fHelp' "${TUI_APP_TABS[t1]}" \
        "tab strip stored"
    testframework::assert_equal "0" "${TUI_APP_TAB_CURSOR[t1]}" "active tab starts at zero"
    testframework::assert_true '"${TUI_APP_FOCUS_ORDER[0]:-}" == "t1"' \
        "tab strip joins the focus order"

    # Переопределение id не плодит дубликаты в порядке фокуса
    # Redefining an id does not add focus-order duplicates
    tui::app::tabs t1 5 6 "One" "Two"
    testframework::assert_equal "1" "${#TUI_APP_FOCUS_ORDER[@]}" \
        "redefinition keeps one focus entry"
    testframework::assert_equal $'5\t6\tOne\x1fTwo' "${TUI_APP_TABS[t1]}" \
        "redefinition updates geometry and labels"

    # Без меток — ошибка
    # Without labels it fails
    local rc=0
    tui::app::tabs t2 1 1 || rc=$?
    testframework::assert_true '"${rc}" != "0"' "tabs without labels fails"
    testframework::assert_true '! -v "TUI_APP_TABS[t2]"' "label-less tabs not registered"

    # __reset очищает реестр вкладок
    # __reset clears the tab registry
    tui::app::__reset
    testframework::assert_equal "0" "${#TUI_APP_TABS[@]}" "__reset clears tabs"
    testframework::assert_equal "0" "${#TUI_APP_TAB_CURSOR[@]}" "__reset clears tab cursors"
}

test_tabs_active_and_set() {
    tui::app::__reset
    tui::app::tabs t1 1 1 "Files" "Edit" "Help"

    testframework::assert_equal "Files" "$(tui::app::tabs::active t1)" "active label read"
    tui::app::tabs::set t1 "Help"
    testframework::assert_equal "2" "${TUI_APP_TAB_CURSOR[t1]}" "set by label moves cursor"
    testframework::assert_equal "Help" "$(tui::app::tabs::active t1)" "active follows set"

    # Неизвестная метка и неизвестный id — ошибка, состояние не меняется
    # Unknown label and unknown id fail, state stays unchanged
    local rc=0
    tui::app::tabs::set t1 "Nope" || rc=$?
    testframework::assert_true '"${rc}" != "0"' "set with unknown label fails"
    testframework::assert_equal "2" "${TUI_APP_TAB_CURSOR[t1]}" "cursor unchanged after bad set"
    rc=0
    tui::app::tabs::active nope || rc=$?
    testframework::assert_true '"${rc}" != "0"' "active on unknown tabs fails"
}

test_tabs_keys() {
    tui::app::__reset
    TEST_FIRED=""
    TEST_TABS_ARGS=""
    TEST_TABS_CALLS=0
    tui::app::tabs t1 1 1 "Files" "Edit" "Help"
    tui::app::on t1 test_tabs_cb
    tui::app::focus t1

    tui::app::key RIGHT
    testframework::assert_equal "1" "${TUI_APP_TAB_CURSOR[t1]}" "RIGHT moves to the next tab"
    testframework::assert_equal "Edit" "${TEST_TABS_ARGS}" "callback gets the new label"
    tui::app::key l
    testframework::assert_equal "2" "${TUI_APP_TAB_CURSOR[t1]}" "l moves to the next tab"
    testframework::assert_equal "2" "${TEST_TABS_CALLS}" "two changes, two callbacks"

    # Зажим по краю: колбэк не срабатывает
    # Clamping at the edge: the callback does not fire
    tui::app::key RIGHT
    testframework::assert_equal "2" "${TUI_APP_TAB_CURSOR[t1]}" "RIGHT clamps at the last tab"
    testframework::assert_equal "2" "${TEST_TABS_CALLS}" "no callback at the right clamp"

    tui::app::key h
    tui::app::key LEFT
    testframework::assert_equal "0" "${TUI_APP_TAB_CURSOR[t1]}" "h and LEFT move back"
    testframework::assert_equal "4" "${TEST_TABS_CALLS}" "callbacks on each change"
    tui::app::key LEFT
    testframework::assert_equal "4" "${TEST_TABS_CALLS}" "no callback at the left clamp"

    # Цифры: переход по номеру, за числом — игнор
    # Digits: jump by number, beyond the count — ignored
    tui::app::key 3
    testframework::assert_equal "2" "${TUI_APP_TAB_CURSOR[t1]}" "digit jumps to the tab"
    testframework::assert_equal "Help" "${TEST_TABS_ARGS}" "digit jump passes the label"
    tui::app::key 9
    testframework::assert_equal "2" "${TUI_APP_TAB_CURSOR[t1]}" "digit beyond count ignored"
    testframework::assert_equal "5" "${TEST_TABS_CALLS}" "ignored digit fires no callback"

    # ENTER повторно зовёт колбэк с текущей меткой
    # ENTER re-fires the callback with the current label
    tui::app::key ENTER
    testframework::assert_equal "6" "${TEST_TABS_CALLS}" "ENTER re-fires the callback"
    testframework::assert_equal "Help" "${TEST_TABS_ARGS}" "ENTER passes the active label"

    # Вне фокуса клавиши табов приложение не трогает
    # Outside the focus, tab keys are not handled by the app
    tui::app::window w "W" 1 1 10 4
    tui::app::focus w
    tui::app::key RIGHT
    testframework::assert_equal "2" "${TUI_APP_TAB_CURSOR[t1]}" \
        "keys ignored when the tabs are unfocused"
    testframework::assert_equal "6" "${TEST_TABS_CALLS}" "no callback when the tabs are unfocused"
}

test_tabs_focus_order() {
    tui::app::__reset
    tui::app::window w "W" 1 1 10 4
    tui::app::tabs t1 1 1 "A" "B"

    tui::app::focus w
    tui::app::key TAB
    testframework::assert_equal "t1" "${TUI_APP_FOCUS}" "TAB moves focus to the tab strip"
    tui::app::key TAB
    testframework::assert_equal "w" "${TUI_APP_FOCUS}" "TAB wraps back to the window"
}

test_tabs_draw() {
    test_app_setup_draw
    tui::app::tabs ts 1 1 "AB" "CD"
    tui::app::focus ts
    tui::app::__draw

    # Полоса « AB │ CD » начинается с col 1 (put); координаты cell — на 1
    # меньше; маркер фокуса «▌» встаёт на место начального пробела
    # The strip « AB │ CD » starts at put col 1; cell coordinates are 1 less;
    # the focus marker «▌» takes the leading space's place
    testframework::assert_equal "▌" "$(tui::cell 0 0)" "focus marker drawn"
    testframework::assert_equal "A" "$(tui::cell 0 1)" "first label char"
    testframework::assert_equal "B" "$(tui::cell 0 2)" "second label char"
    testframework::assert_equal "│" "$(tui::cell 0 4)" "separator drawn"
    testframework::assert_equal "C" "$(tui::cell 0 6)" "second tab label char"

    # Без фокуса маркера нет
    # Without focus there is no marker
    tui::app::__reset
    tui::app::tabs ts 1 1 "AB" "CD"
    tui::app::__draw
    testframework::assert_equal " " "$(tui::cell 0 0)" "no marker when unfocused"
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
    test_picker_scroll_and_page_keys
    test_picker_draw_scroll

    testframework::section "Command palette / Палитра команд"
    test_palette_add_and_open
    test_palette_filter_ranking
    test_palette_navigate_and_run
    test_palette_typing_and_esc
    test_palette_ctrl_p_hook
    test_palette_empty_and_enter
    test_palette_draw
    test_palette_draw_scroll
    test_palette_reset

    testframework::section "Form modal / Модалка формы"
    test_form_register
    test_form_navigation
    test_form_text_editing
    test_form_select_and_checkbox
    test_form_submit_and_values
    test_form_cancel
    test_form_validation
    test_form_draw

    testframework::section "Table / Таблица"
    test_table_register
    test_table_add_and_dims
    test_table_cmd_source
    test_table_navigation_keys
    test_table_enter_submits_row
    test_table_f5_reload
    test_table_draw

    testframework::section "Tabs / Полосы вкладок"
    test_tabs_register
    test_tabs_active_and_set
    test_tabs_keys
    test_tabs_focus_order
    test_tabs_draw

    testframework::section "Quit / Выход"
    test_quit

    testframework::summary
}

main "$@"