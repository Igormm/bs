#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testtuiunit.sh — Unit tests for lib/tui/tui framework
# tests/unit/testtuiunit.sh — Модульные тесты TUI-фреймворка

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
export BS_ROOT="${BS_PROJECT_ROOT}"
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

load "lib/tui/tui"

test_keys() {
    tui::key_read < <(printf '\e[A')
    testframework::assert_equal "UP" "${TUI_KEY}" "arrow up"

    tui::key_read < <(printf '\e[B')
    testframework::assert_equal "DOWN" "${TUI_KEY}" "arrow down"

    tui::key_read < <(printf '\e[5~')
    testframework::assert_equal "PGUP" "${TUI_KEY}" "page up"

    tui::key_read < <(printf '\e[3~')
    testframework::assert_equal "DELETE" "${TUI_KEY}" "delete key"

    tui::key_read < <(printf '\e[1;5C')
    testframework::assert_equal "CTRL+RIGHT" "${TUI_KEY}" "ctrl+right"

    tui::key_read < <(printf '\eOP')
    testframework::assert_equal "F1" "${TUI_KEY}" "f1"

    tui::key_read < <(printf '\e[24~')
    testframework::assert_equal "F12" "${TUI_KEY}" "f12"

    tui::key_read < <(printf '\e')
    testframework::assert_equal "ESC" "${TUI_KEY}" "escape"

    tui::key_read < <(printf '\n')
    testframework::assert_equal "ENTER" "${TUI_KEY}" "enter"

    tui::key_read < <(printf 'q')
    testframework::assert_equal "q" "${TUI_KEY}" "plain char"
    testframework::assert_equal "q" "${TUI_KEY_CHAR}" "plain char value"

    tui::key_read < <(printf '\eX')
    testframework::assert_equal "ALT+X" "${TUI_KEY}" "alt+char"

    # Ctrl-D — терминальный сигнал EOF / Ctrl-D is the terminal EOF signal
    tui::key_read < <(printf '\004')
    testframework::assert_equal "EOF" "${TUI_KEY}" "ctrl-d reports EOF"
    testframework::assert_equal "" "${TUI_KEY_CHAR}" "ctrl-d carries no char"

    # Настоящий EOF stdin (fd закрыт): 5 повторов, затем EOF / real stdin EOF: 5 retries, then EOF
    tui::key_read < /dev/null
    testframework::assert_equal "EOF" "${TUI_KEY}" "stdin EOF reports EOF"
}

test_styles() {
    testframework::assert_equal $'\e[1;34m' "$(tui::style bold blue)" "style bold blue"

    TUI_TRUECOLOR=1
    testframework::assert_equal $'\e[1;44;38;2;255;136;0m' "$(tui::style bold bg_blue "#ff8800")" "style truecolor"
    testframework::assert_equal $'\e[1;44;48;2;255;136;0m' "$(tui::style bold bg:blue "bg:#ff8800")" "style bg: colon named + hex"
    TUI_TRUECOLOR=0
    testframework::assert_equal $'\e[44m' "$(tui::style bg:blue)" "style bg: colon named without truecolor"
    testframework::assert_equal $'\e[7m' "$(tui::style reverse)" "style reverse"
    testframework::assert_equal "" "$(tui::style)" "style empty"
}

test_buffer() {
    TUI_COLS=20
    TUI_LINES=5
    tui::buf::clear
    tui::put 2 2 "hello" "$(tui::style green)"
    local key="1,1"
    testframework::assert_equal "h" "$(tui::cell "${key%,*}" "${key#*,}")" "buffer stores char"
    testframework::assert_equal $'\e[32m' "$(tui::cell_style "${key%,*}" "${key#*,}")" "buffer stores style"

    local out
    out="$(tui::render | head -c 40)"
    # Row engine: a changed row is emitted from its first column / Построчный
    # движок: изменённая строка выводится с первой колонки
    testframework::assert_command "printf '%s' '${out}' | grep -q $'\e\[2;1H'" "render positions cursor at the row start"
    testframework::assert_command "printf '%s' '${out}' | grep -q 'hello'" "render emits the row content"
}

test_render_diff_noncontiguous() {
    TUI_COLS=10
    TUI_LINES=2
    tui::buf::clear
    tui::render >/dev/null
    # изменения в (0,0) и (0,5): одна строка — одно перепозиционирование
    # changes at (0,0) and (0,5): same row, so a single cursor jump
    tui::put 1 1 "X"
    tui::put 1 6 "Y"
    local out
    out="$(tui::render)"
    testframework::assert_command "printf '%s' '${out}' | grep -q $'\e\[1;1H'" "render jumps to the changed row"
    testframework::assert_command "printf '%s' '${out}' | grep -q 'X'" "render emits X"
    testframework::assert_command "printf '%s' '${out}' | grep -q 'Y'" "render emits Y"
    testframework::assert_equal "1" "$(printf '%s' "${out}" | grep -o $'\e\[1;1H' | wc -l)" "one row means one cursor jump"
}

test_render_dirty() {
    TUI_COLS=20
    TUI_LINES=5
    tui::buf::clear
    tui::put 2 2 "hello" "$(tui::style green)"
    tui::render >/dev/null
    # после полного кадра меняем одну клетку — рендер выводит только её строку
    # after a full frame, change one cell — only its row is re-emitted
    tui::put 2 2 "H" "$(tui::style green)"
    local out
    out="$(tui::render)"
    testframework::assert_command "printf '%s' '${out}' | grep -q $'\e\[2;1H'" "dirty render positions the changed row"
    testframework::assert_command "printf '%s' '${out}' | grep -q 'H'" "dirty render has the new char"
    testframework::assert_command "! printf '%s' '${out}' | grep -q $'\e\[1;1H'" "dirty render does not resend row 1"
    testframework::assert_command "! printf '%s' '${out}' | grep -q $'\e\[3;1H'" "dirty render does not resend row 3"
    testframework::assert_true "${#out} -lt 40" "dirty render emits one row, not the screen"
}

test_mouse_sgr() {
    tui::key_read < <(printf '\e[<0;23;5M')
    testframework::assert_equal "MOUSE" "${TUI_KEY}" "SGR mouse key"
    testframework::assert_equal "0" "${TUI_MOUSE_BUTTON}" "SGR mouse button"
    testframework::assert_equal "23" "${TUI_MOUSE_X}" "SGR mouse x"
    testframework::assert_equal "5" "${TUI_MOUSE_Y}" "SGR mouse y"
}

test_box_long_title() {
    TUI_COLS=20
    TUI_LINES=4
    tui::buf::clear
    # заголовок длиннее w-5: раньше str::repeat получал -10 и убивал shell
    # title longer than w-5: str::repeat used to get -10 and kill the shell
    tui::border::set
    tui::box 1 1 10 3 "long title here"
    testframework::assert_equal "╭" "$(tui::cell 0 0)" "box TL drawn with long title"
    testframework::assert_equal "╮" "$(tui::cell 0 9)" "box TR drawn with long title"
    testframework::assert_equal "─" "$(tui::cell 0 1)" "box top line continuous"
}

test_modal_stack() {
    draw_a() { :; }
    draw_b() { :; }
    tui::modal::open a draw_a
    tui::modal::open b draw_b
    testframework::assert_equal "b" "$(tui::modal::top)" "top modal is b"
    tui::modal::close
    testframework::assert_equal "a" "$(tui::modal::top)" "close pops to a"
    tui::modal::close
    testframework::assert_equal "" "$(tui::modal::top)" "empty stack"
    testframework::assert_equal "0" "$?" "empty top returns 0"
}

# @description Нажатие модалки должно форсить полный кадр — иначе клетки,
#   совпадающие с base-frame (например, после resize или при первом показе
#   preview в sshd_wizard) не переэмитятся и содержимое кажется пустым.
# @description Opening a modal must force a full repaint — otherwise cells
#   that already match the base frame (e.g. after a resize or a wizard's
#   first preview) are skipped by diff-render and look empty.
test_modal_open_forces_full_repaint() {
    _modal_open_draw() { :; }
    TUI_FULL=0
    tui::modal::open force_full _modal_open_draw
    testframework::assert_equal "1" "${TUI_FULL}" "modal::open forces TUI_FULL=1 so first frame is complete"
    tui::modal::close >/dev/null
    testframework::assert_equal "0" "${TUI_FULL}" "modal::close resets TUI_FULL so next frame is diff-only"
}

# @description tui::style_get populates TUI_STYLES[name] in the parent shell,
#   so wizards can read the SGR string with ${TUI_STYLES[name]} without a
#   per-frame `$(tui::style ...)` subshell. Same arithmetic as
#   $(tui::style …) but the cost is paid once per state-key change, not
#   once per frame.
test_style_get_populates_named_slot() {
    TUI_STYLES=()
    tui::style_get sel_cyan bold reverse cyan
    testframework::assert_equal $'\e[1;7;36m' "${TUI_STYLES[sel_cyan]}" "named slot stores the right SGR"
    local direct
    direct="$(tui::style bold reverse cyan)"
    testframework::assert_equal "${direct}" "${TUI_STYLES[sel_cyan]}" "named slot and direct call agree"
}

test_style_get_replaces_existing_slot() {
    TUI_STYLES=()
    tui::style_get title bold red
    tui::style_get title bold green    # same slot, different args
    testframework::assert_equal $'\e[1;32m' "${TUI_STYLES[title]}" "named slot is replaced on the second call"
}

test_borders() {
    # По умолчанию — скруглённая одинарная рамка (стиль BS)
    # Default is the rounded single-line frame (BS look)
    tui::border::set
    testframework::assert_equal "╭" "${TUI_BORDER_TL}" "border default is rounded TL"
    testframework::assert_equal "│" "${TUI_BORDER_V}" "border default is single-line"

    tui::border::set double
    testframework::assert_equal "╔" "${TUI_BORDER_TL}" "border double TL"
    testframework::assert_equal "╝" "${TUI_BORDER_BR}" "border double BR"

    tui::border::set rounded
    testframework::assert_equal "╭" "${TUI_BORDER_TL}" "border rounded TL"
    testframework::assert_equal "╯" "${TUI_BORDER_BR}" "border rounded BR"

    tui::border::set dashed
    testframework::assert_equal "┄" "${TUI_BORDER_H}" "border dashed horizontal"
    testframework::assert_equal "┆" "${TUI_BORDER_V}" "border dashed vertical"

    tui::border::set none
    # Без углов: угловые глифы = горизонтальная линия / no corners
    testframework::assert_equal "─" "${TUI_BORDER_TL}" "border none has no corner glyph"

    tui::border::set thick
    testframework::assert_equal "┏" "${TUI_BORDER_TL}" "border thick TL"

    testframework::assert_false "tui::border::set bogus" "border rejects unknown style"

    # Рамка с заголовком рисует непрерывную линию / box with title keeps line
    TUI_COLS=20
    TUI_LINES=4
    tui::buf::clear
    tui::border::set double
    tui::box 1 1 18 3 "T"
    testframework::assert_equal "╔" "$(tui::cell 0 0)" "box TL drawn"
    testframework::assert_equal "╗" "$(tui::cell 0 17)" "box TR drawn"
    testframework::assert_equal "═" "$(tui::cell 0 1)" "box top line continuous"
    testframework::assert_equal "T" "$(tui::cell 0 3)" "box title in line"
    testframework::assert_equal "╚" "$(tui::cell 2 0)" "box BL drawn"
    testframework::assert_equal "╝" "$(tui::cell 2 17)" "box BR drawn"
    testframework::assert_equal "║" "$(tui::cell 1 0)" "box side drawn"
}

# @description Позиция лейбла $7: center / right / bottom. box — 1-основные
#   координаты, tui::cell — 0-основные.
# @description Label position $7: center / right / bottom. box takes 1-based
#   coordinates, tui::cell reads 0-based.
test_box_labelpos() {
    TUI_COLS=20
    TUI_LINES=4
    tui::border::set

    # center: w=20, «Hi» → блок « Hi » (4), leftH=(18-4)/2=7, блок на 0-based кол. 8
    # center: w=20, "Hi" → block " Hi " (4), leftH=(18-4)/2=7, block at 0-based col 8
    tui::buf::clear
    tui::box 1 1 20 3 "Hi" "" center
    testframework::assert_equal "╭" "$(tui::cell 0 0)" "center: TL drawn"
    testframework::assert_equal "─" "$(tui::cell 0 1)" "center: left filler is border"
    testframework::assert_equal " " "$(tui::cell 0 8)" "center: block starts at col 8"
    testframework::assert_equal "H" "$(tui::cell 0 9)" "center: title char"
    testframework::assert_equal " " "$(tui::cell 0 11)" "center: trailing space"
    testframework::assert_equal "─" "$(tui::cell 0 18)" "center: right filler is border"
    testframework::assert_equal "╮" "$(tui::cell 0 19)" "center: TR drawn"

    # right: блок на 0-based кол. 14..17, один символ рамки перед TR
    # right: block at 0-based cols 14..17, one border char before TR
    tui::buf::clear
    tui::box 1 1 20 3 "Hi" "" right
    testframework::assert_equal "─" "$(tui::cell 0 13)" "right: filler before block"
    testframework::assert_equal " " "$(tui::cell 0 14)" "right: block starts at col 14"
    testframework::assert_equal "H" "$(tui::cell 0 15)" "right: title char"
    testframework::assert_equal " " "$(tui::cell 0 17)" "right: trailing space"
    testframework::assert_equal "─" "$(tui::cell 0 18)" "right: single filler before TR"
    testframework::assert_equal "╮" "$(tui::cell 0 19)" "right: TR drawn"

    # bottom: верхняя рамка сплошная, лейбл на нижней строке (0-based row 2)
    # bottom: top frame solid, label on the bottom row (0-based row 2)
    tui::buf::clear
    tui::box 1 1 20 3 "Hi" "" bottom
    testframework::assert_equal "─" "$(tui::cell 0 1)" "bottom: top frame solid"
    testframework::assert_equal "─" "$(tui::cell 0 3)" "bottom: top frame has no label"
    testframework::assert_equal "╰" "$(tui::cell 2 0)" "bottom: BL drawn"
    testframework::assert_equal " " "$(tui::cell 2 2)" "bottom: block starts at col 2"
    testframework::assert_equal "H" "$(tui::cell 2 3)" "bottom: title char"
    testframework::assert_equal "─" "$(tui::cell 2 6)" "bottom: line continues after label"
    testframework::assert_equal "╯" "$(tui::cell 2 19)" "bottom: BR drawn"
}

# @description Явный стиль лейбла $8 перекрывает стиль рамки только на клетках
#   блока; пустой $8 — лейбл наследует стиль рамки (старое поведение).
# @description The explicit label style $8 overrides the box style on the
#   block cells only; an empty $8 makes the label inherit the box style.
test_box_label_style() {
    TUI_COLS=20
    TUI_LINES=4
    tui::border::set
    local box_sty label_sty
    box_sty="$(tui::style white)"
    label_sty="$(tui::style bold cyan)"

    # default left: блок « Hi » на 0-based кол. 2..5, символ заголовка на кол. 3
    # default left: block " Hi " at 0-based cols 2..5, title char at col 3
    tui::buf::clear
    tui::box 1 1 20 3 "Hi" "${box_sty}" "" "${label_sty}"
    testframework::assert_equal "${box_sty}" "$(tui::cell_style 0 1)" "label style: border keeps box style"
    testframework::assert_equal "${label_sty}" "$(tui::cell_style 0 3)" "label style: title gets explicit style"
    testframework::assert_equal "H" "$(tui::cell 0 3)" "label style: title char intact"

    # пустой $8: лейбл наследует стиль рамки (байт-в-байт старое поведение)
    # empty $8: label inherits the box style (byte-for-byte old behavior)
    tui::buf::clear
    tui::box 1 1 20 3 "Hi" "${box_sty}"
    testframework::assert_equal "${box_sty}" "$(tui::cell_style 0 3)" "label style: empty \$8 inherits box style"
}

# @description Вариант рамки $9 меняет символы только этого box'а: глобалы
#   TUI_BORDER_* не мутируются, неизвестный вариант игнорируется.
# @description The border variant $9 changes this box only: TUI_BORDER_*
#   globals are never mutated, an unknown variant is ignored.
test_box_border_variant() {
    TUI_COLS=20
    TUI_LINES=4
    tui::border::set   # rounded globals

    # $9=double: box рисуется с двойными углами, глобалы не тронуты
    # $9=double: box drawn with double corners, globals untouched
    tui::buf::clear
    tui::box 1 1 10 3 "" "" "" "" double
    testframework::assert_equal "╔" "$(tui::cell 0 0)" "variant: double TL"
    testframework::assert_equal "╗" "$(tui::cell 0 9)" "variant: double TR"
    testframework::assert_equal "═" "$(tui::cell 0 1)" "variant: double top line"
    testframework::assert_equal "║" "$(tui::cell 1 0)" "variant: double side"
    testframework::assert_equal "╚" "$(tui::cell 2 0)" "variant: double BL"
    testframework::assert_equal "╝" "$(tui::cell 2 9)" "variant: double BR"
    testframework::assert_equal "╭" "${TUI_BORDER_TL}" "variant: globals not mutated"

    # пустой $9: текущие глобалы (rounded) / empty $9: current globals
    tui::buf::clear
    tui::box 1 1 10 3 "" "" "" "" ""
    testframework::assert_equal "╭" "$(tui::cell 0 0)" "variant: empty keeps globals"

    # неизвестный вариант: игнорируется, рисуется текущая рамка, код возврата 0
    # unknown variant: ignored, current border drawn, return code 0
    tui::buf::clear
    tui::box 1 1 10 3 "" "" "" "" bogus
    local rc=$?
    testframework::assert_equal "0" "${rc}" "variant: unknown variant returns 0"
    testframework::assert_equal "╭" "$(tui::cell 0 0)" "variant: unknown ignored"
}

main() {
    print_header "TUI Unit Tests / Модульные тесты TUI"

    testframework::init

    testframework::section "Keys / Клавиши"
    test_keys

    testframework::section "Styles / Стили"
    test_styles

    testframework::section "Buffer / Буфер"
    test_buffer

    testframework::section "Diff render / Diff-рендер"
    test_render_diff_noncontiguous
    test_render_dirty

    testframework::section "Mouse / Мышь"
    test_mouse_sgr

    testframework::section "Box / Рамка"
    test_box_long_title
    test_box_labelpos
    test_box_label_style
    test_box_border_variant

    testframework::section "Modals / Модальные окна"
    test_modal_stack
    test_modal_open_forces_full_repaint

    testframework::section "Named styles / Именованные стили"
    test_style_get_populates_named_slot
    test_style_get_replaces_existing_slot

    testframework::section "Borders / Рамки"
    test_borders

    testframework::summary
}

main "$@"