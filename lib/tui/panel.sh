#!/usr/bin/env bs
# shellcheck shell=bash
# lib/tui/panel.sh — focusable panels: registry, focus cycling, drawing
# lib/tui/panel.sh — фокусируемые панели: реестр, цикл фокуса, отрисовка

# @depends lib/tui/tui, lib/tui/layout
# @tier core
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], массивы, local/declare flags / needs bash constructs: double-bracket [[ ]], arrays, local/declare flags

# Source Guard
bs::guard "LIB_TUI_PANEL" || return 0

# Dependencies (so the module also works when sourced directly, without the loader)
bs::source_relative "tui.sh" "layout.sh"

# Panel layer on top of lib/tui: named focusable regions (titled boxes).
#
# A panel is a box with a title, geometry and an optional content callback.
# Panels are the building blocks of multi-window TUIs: exactly one panel can
# be focused; the focused one is drawn with a double border and an accent
# label (theme slot «label»), the others with the normal border and a label
# that inherits the border style. Focus cycles with tui::panel::next/prev.
#
#   load "lib/tui/panel"
#   main() {
#       tui::panel::define files "Files" 1 1 40 12
#       tui::panel::define log   "Log"   1 42 38 12
#       tui::panel::content files draw_files
#       tui::panel::focus files
#       tui::app::bind "TAB" tui::panel::next
#       tui::panel::draw
#   }
#
# Слой панелей поверх lib/tui: именованные фокусируемые области (рамки
# с заголовком). Панель — бокс с заголовком, геометрией и необязательным
# колбэком контента. Панели — строительные блоки многооконных TUI: фокус
# может быть ровно у одной панели; фокусируемая рисуется двойной рамкой
# и акцентным лейблом (слот темы «label»), остальные — обычной рамкой,
# лейбл наследует стиль рамки. Фокус циклический: tui::panel::next/prev.
#
# Content callbacks receive the panel's inner frame «R C W H» (1-based,
# one-cell border excluded) as $1 and draw with tui::put/tui::box etc.
# Колбэки контента получают внутренний фрейм панели «R C W H» (1-основные,
# одноячейечная рамка исключена) в $1 и рисуют через tui::put/tui::box и т.п.

# @global TUI_PANELS — Tui: panel registry, key id → «title\trow\tcol\tw\th\tstyle» (category: state)
# @global TUI_PANELS — Tui: реестр панелей, ключ id → «title\trow\tcol\tw\th\tstyle» (категория: state)
declare -gA TUI_PANELS=()
# @global TUI_PANEL_ORDER — Tui: panel focus order, definition order (category: state)
# @global TUI_PANEL_ORDER — Tui: порядок фокуса панелей, порядок объявления (категория: state)
declare -ga TUI_PANEL_ORDER=()
# @global TUI_PANEL_FOCUS — Tui: focused panel id, empty when none (category: state)
# @global TUI_PANEL_FOCUS — Tui: id фокусируемой панели, пусто когда нет (категория: state)
declare -g TUI_PANEL_FOCUS=""
# @global TUI_PANEL_CONTENT — Tui: panel content callbacks, key id → callback (category: state)
# @global TUI_PANEL_CONTENT — Tui: колбэки контента панелей, ключ id → колбэк (категория: state)
declare -gA TUI_PANEL_CONTENT=()

# @private
# @description Reset all panel state (also before draw in tests).
# @description Сбросить всё состояние панелей (и перед draw в тестах).
# @exit 0 always
tui::panel::__reset() {
    TUI_PANELS=()
    TUI_PANEL_ORDER=()
    TUI_PANEL_FOCUS=""
    TUI_PANEL_CONTENT=()
    return "${E_SUCCESS:-0}"
}

# @description Declare a focusable panel (a titled box). Redefining an id
# @description overwrites its data but keeps its position in the focus order.
# @description Объявить фокусируемую панель (рамку с заголовком).
# @description Переопределение id перезаписывает данные, но сохраняет
# @description позицию в порядке фокуса.
# @param $1 id, $2 [title], $3 [row, default 2], $4 [col, default 2],
# @param $5 [width, default 40], $6 [height, default 10], $7 [style]
# @exit 0 always
tui::panel::define() {
    local -r id="${1:?panel id required}" title="${2:-}"
    local -r row="${3:-2}" col="${4:-2}" w="${5:-40}" h="${6:-10}" style="${7-}"
    local -i seen=0
    local pid
    for pid in "${TUI_PANEL_ORDER[@]}"; do
        [[ "${pid}" == "${id}" ]] && { seen=1; break; }
    done
    TUI_PANELS["${id}"]="${title}"$'\t'"${row}"$'\t'"${col}"$'\t'"${w}"$'\t'"${h}"$'\t'"${style}"
    (( seen )) || TUI_PANEL_ORDER+=("${id}")
    return "${E_SUCCESS:-0}"
}

# @description Set a panel's content callback. It is called on every draw
# @description with the panel's inner frame «R C W H» (1-based) as $1.
# @description Задать колбэк контента панели. Вызывается при каждой
# @description отрисовке с внутренним фреймом панели «R C W H» (1-осн.) в $1.
# @param $1 panel id, $2 callback
# @exit 0 always; warns when the panel is unknown
tui::panel::content() {
    local -r id="${1:?panel id required}" cb="${2:?callback required}"
    if is::empty "${TUI_PANELS["${id}"]:-}"; then
        log::warn "tui::panel::content: unknown panel \"${id}\", declare it with tui::panel::define first"
    fi
    TUI_PANEL_CONTENT["${id}"]="${cb}"
    return "${E_SUCCESS:-0}"
}

# @description Set the focused panel.
# @description Установить фокус панели.
# @param $1 panel id
# @exit 0 always; warns when the panel is unknown
tui::panel::focus() {
    local -r id="${1:?panel id required}"
    if is::empty "${TUI_PANELS["${id}"]:-}"; then
        log::warn "tui::panel::focus: unknown panel \"${id}\", declare it with tui::panel::define first"
    fi
    TUI_PANEL_FOCUS="${id}"
    return "${E_SUCCESS:-0}"
}

# @private
# @description Move focus cyclically. With no focus yet: next picks the
# @description first panel, prev the last one.
# @description Циклически переместить фокус. Без фокуса: next — первая
# @description панель, prev — последняя.
# @param $1 direction: next|prev
# @exit 0 always
tui::panel::__move() {
    local -r dir="${1:-next}"
    local -i n=${#TUI_PANEL_ORDER[@]}
    (( n == 0 )) && return 0
    local -i cur=-1 i
    for (( i = 0; i < n; i++ )); do
        [[ "${TUI_PANEL_ORDER[${i}]}" == "${TUI_PANEL_FOCUS}" ]] && { cur="${i}"; break; }
    done
    if (( cur < 0 )); then
        if [[ "${dir}" == "prev" ]]; then cur=$(( n - 1 )); else cur=0; fi
    elif [[ "${dir}" == "prev" ]]; then
        cur=$(( (cur + n - 1) % n ))
    else
        cur=$(( (cur + 1) % n ))
    fi
    TUI_PANEL_FOCUS="${TUI_PANEL_ORDER[${cur}]}"
    return "${E_SUCCESS:-0}"
}

# @description Move focus to the next panel (cyclic).
# @description Переместить фокус на следующую панель (циклично).
# @exit 0 always
tui::panel::next() {
    tui::panel::__move next
    return "${E_SUCCESS:-0}"
}

# @description Move focus to the previous panel (cyclic).
# @description Переместить фокус на предыдущую панель (циклично).
# @exit 0 always
tui::panel::prev() {
    tui::panel::__move prev
    return "${E_SUCCESS:-0}"
}

# @description Focus state of a panel, or the focused panel id without args.
# @description Состояние фокуса панели либо id фокусируемой панели без аргумента.
# @param [$1 panel id]
# @stdout «focus»/«normal»/«none» (with an id; «none» for unknown) or the
#   focused id, possibly empty (without args) / id фокуса, возможно пустой
# @exit 0 always
tui::panel::state() {
    if [[ $# -eq 0 ]]; then
        printf '%s\n' "${TUI_PANEL_FOCUS}"
        return "${E_SUCCESS:-0}"
    fi
    local -r id="${1:?panel id required}"
    if is::empty "${TUI_PANELS["${id}"]:-}"; then
        printf 'none\n'
    elif [[ "${id}" == "${TUI_PANEL_FOCUS}" ]]; then
        printf 'focus\n'
    else
        printf 'normal\n'
    fi
    return "${E_SUCCESS:-0}"
}

# @description Draw all panels in focus order: the focused panel gets a
# @description double border and the theme «label» style on its title, the
# @description others the normal border with the label inheriting the border
# @description style. Then each panel's content callback runs with its inner
# @description frame «R C W H» (1-based).
# @description Нарисовать все панели в порядке фокуса: фокусируемая —
# @description двойной рамкой и лейблом в стиле темы «label», остальные —
# @description обычной рамкой (лейбл наследует стиль рамки). Затем каждый
# @description колбэк контента получает внутренний фрейм «R C W H» (1-осн.).
# @exit 0 always
tui::panel::draw() {
    local pid data title row col w h style
    for pid in "${TUI_PANEL_ORDER[@]}"; do
        data="${TUI_PANELS["${pid}"]:-}"
        is::empty "${data}" && continue
        IFS=$'\t' read -r title row col w h style <<< "${data}"
        # Явный стиль важнее темы / Explicit style wins over the theme
        local __tp_style="${style}" __tp_label="" __tp_variant=""
        if [[ "${pid}" == "${TUI_PANEL_FOCUS}" ]]; then
            is::empty "${__tp_style}" && tui::theme::out __tp_style border focus
            tui::theme::out __tp_label label
            __tp_variant="double"
        else
            is::empty "${__tp_style}" && tui::theme::out __tp_style border
        fi
        tui::box "${row}" "${col}" "${w}" "${h}" "${title}" "${__tp_style}" \
            "" "${__tp_label}" "${__tp_variant}"
        # Контент: внутренний фрейм («R C W H», 1-осн.) — аргумент колбэка.
        # Content: the inner frame («R C W H», 1-based) is the callback's arg.
        local cb="${TUI_PANEL_CONTENT["${pid}"]:-}"
        if is::not_empty "${cb}"; then
            local __tp_frame="${row} ${col} ${w} ${h}" __tp_inner
            tui::layout::inner __tp_inner "${__tp_frame}"
            "${cb}" "${__tp_inner}"
        fi
    done
    return "${E_SUCCESS:-0}"
}

# Metadata
# shellcheck disable=SC2034
declare -g TUI_PANEL_VERSION="1.0.0"
# shellcheck disable=SC2034
declare -g TUI_PANEL_LOADED="1"