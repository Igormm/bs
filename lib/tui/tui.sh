#!/usr/bin/env bs
# shellcheck shell=bash
# lib/tui/tui.sh — terminal UI framework for BS (opencode/Claude-style)
# lib/tui/tui.sh — TUI-фреймворк для BS (в стиле opencode/Claude)

# @depends core/lang, core/utils
# @tier core
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], arithmetic command (( )), array, nameref / needs bash constructs: double-bracket [[ ]], arithmetic command (( )), array, nameref

# Source Guard
bs::guard "LIB_TUI" || return 0

# Dependencies
bs::source_relative "../../core/lang.sh" "../../core/utils.sh"

# TUI framework / TUI-фреймворк
#
# Pure bash terminal UI: double-buffered diff renderer, truecolor styles,
# full key parser (arrows/F-keys/Ctrl/Alt/mouse), widgets (list, input,
# confirm, menu, progress, spinner, scrollbar), modal stack.
# Чистый bash TUI: двойной буфер с diff-рендером, truecolor-стили,
# полный парсер клавиш (стрелки/F/Ctrl/Alt/мышь), виджеты (list, input,
# confirm, menu, progress, spinner, scrollbar), стек модальных окон.
#
# Usage / Использование:
#   load "lib/tui"
#   tui::init
#   tui::buf::clear
#   tui::box 2 2 40 8 "title"
#   tui::list 2 4 40 5 items 0
#   tui::render
#   key="$(tui::key_read && printf '%s' "${TUI_KEY}")"  # см. globals
#   tui::quit
#
# Globals / Глобалы: TUI_KEY, TUI_KEY_CHAR, TUI_MOUSE_{X,Y,BUTTON},
#                   TUI_COLS, TUI_LINES, TUI_BUF, TUI_LAST, TUI_MODAL_STACK

# Terminal state / Состояние терминала

# @global TUI_ACTIVE — Tui: active flag (0/1) (category: state)
# @global TUI_ACTIVE — Tui: флаг активности (0/1) (категория: state)
declare -g TUI_ACTIVE=0
# @global TUI_COLS — Tui: terminal columns (category: state)
# @global TUI_COLS — Tui: число колонок терминала (категория: state)
declare -g TUI_COLS=80
# @global TUI_LINES — Tui: terminal lines (category: state)
# @global TUI_LINES — Tui: число строк терминала (категория: state)
declare -g TUI_LINES=24
# @global TUI_TRUECOLOR — Tui: truecolor support (0/1) (category: state)
# @global TUI_TRUECOLOR — Tui: поддержка truecolor (0/1) (категория: state)
declare -g TUI_TRUECOLOR=0
# @global TUI_STTY_SAVE — Tui: saved stty state (category: state)
# @global TUI_STTY_SAVE — Tui: сохранённое состояние stty (категория: state)
declare -g TUI_STTY_SAVE=""
# @global TUI_KEY — Tui: last pressed key (category: state)
# @global TUI_KEY — Tui: последняя нажатая клавиша (категория: state)
declare -g TUI_KEY=""
# @global TUI_KEY_CHAR — Tui: last key character (category: state)
# @global TUI_KEY_CHAR — Tui: символ последней клавиши (категория: state)
declare -g TUI_KEY_CHAR=""
# @global TUI_PASTE — Tui: text of the last bracketed paste (TUI_KEY=PASTE) (category: state)
# @global TUI_PASTE — Tui: текст последней вставки в скобках (TUI_KEY=PASTE) (категория: state)
declare -g TUI_PASTE=""
# @global TUI_MOUSE_X — Tui: mouse X position (category: state)
# @global TUI_MOUSE_X — Tui: позиция мыши X (категория: state)
declare -g TUI_MOUSE_X=0
# @global TUI_MOUSE_Y — Tui: mouse Y position (category: state)
# @global TUI_MOUSE_Y — Tui: позиция мыши Y (категория: state)
declare -g TUI_MOUSE_Y=0
# @global TUI_MOUSE_BUTTON — Tui: mouse button state (category: state)
# @global TUI_MOUSE_BUTTON — Tui: состояние кнопки мыши (категория: state)
declare -g TUI_MOUSE_BUTTON=0
# @global TUI_RESIZED — Tui: resize flag (0/1) (category: state)
# @global TUI_RESIZED — Tui: флаг изменения размера (0/1) (категория: state)
declare -g TUI_RESIZED=0

# @global TUI_BUF — Tui: screen buffer map (category: state)
# @global TUI_BUF — Tui: буфер экрана (категория: state)
declare -gA TUI_BUF=()
# @global TUI_STYLES — Tui: named-style map (built by tui::style_get) (category: state)
# @global TUI_STYLES — Tui: карта именованных стилей (заполняется tui::style_get) (категория: state)
#   Wizard-side pattern: the caller invokes tui::style_get once per
#   state-key change to populate TUI_STYLES[name] = SGR-string, then reads
#   TUI_STYLES[name] in tui::put with no per-frame subshell fork. This is
#   exactly the cache-the-strings-not-the-function pattern locale_wizard
#   uses (WIZ_STYLES[name]); centralising it here lets every wizard share
#   the same key/value namespace and the same hot path.
declare -gA TUI_STYLES=()
# @global TUI_BUF_STYLE — Tui: screen buffer styles map (category: state)
# @global TUI_BUF_STYLE — Tui: стили буфера экрана (категория: state)
declare -gA TUI_BUF_STYLE=()
# @global TUI_LAST — Tui: last frame map (category: state)
# @global TUI_LAST — Tui: последний кадр (категория: state)
declare -gA TUI_LAST=()
# @global TUI_LAST_STYLE — Tui: last frame styles map (category: state)
# @global TUI_LAST_STYLE — Tui: стили последнего кадра (категория: state)
declare -gA TUI_LAST_STYLE=()
# @global TUI_DIRTY — Tui: cells written since last render (category: state)
# @global TUI_DIRTY — Tui: клетки, записанные с прошлого рендера (категория: state)
declare -gA TUI_DIRTY=()
# @global TUI_FULL — Tui: 1 = next render scans the whole buffer (category: state)
# @global TUI_FULL — Tui: 1 = следующий рендер сканирует весь буфер (категория: state)
declare -gi TUI_FULL=1
# @global TUI_TRACE — Tui: 1 = write frame/key/modal trace (category: config)
# @global TUI_TRACE — Tui: 1 = писать трейс кадров/клавиш/модалок (категория: config)
declare -g TUI_TRACE="${TUI_TRACE:-0}"
# @global TUI_TRACE_LOG — Tui: file for TUI_TRACE lines (empty = stderr) (category: config)
# @global TUI_TRACE_LOG — Tui: файл для строк TUI_TRACE (пусто = stderr) (категория: config)
declare -g TUI_TRACE_LOG="${TUI_TRACE_LOG:-}"

# @private
# @description Emit one trace line when TUI_TRACE=1.
#   With TUI_TRACE_LOG set the line goes to that file; otherwise to stderr.
#   A TUI app owns the terminal, so tracing to stderr corrupts the screen —
#   callers that want a readable trace point TUI_TRACE_LOG at a file.
# @description Вывести строку трейса при TUI_TRACE=1.
#   Если задан TUI_TRACE_LOG — в файл, иначе в stderr. TUI владеет
#   терминалом, поэтому трейс в stderr ломает экран; для читаемого трейса
#   вызывающий направляет TUI_TRACE_LOG в файл.
tui::__trace() {
  [[ "${TUI_TRACE:-0}" = "1" ]] || return 0
  local line
  printf -v line '%s[%s] %s\n' \
      "$(date +%H:%M:%S.%3N 2>/dev/null || date +%H:%M:%S)" "$$" "$*"
  if [[ -n "${TUI_TRACE_LOG:-}" ]]; then
    printf '%s' "${line}" >> "${TUI_TRACE_LOG}" 2>/dev/null || true
  else
    printf '%s' "${line}" >&2
  fi
  return 0
}

# @global TUI_MODAL_DRAW — Tui: modal draw map (category: state)
# @global TUI_MODAL_DRAW — Tui: карта отрисовки модалок (категория: state)
declare -gA TUI_MODAL_DRAW=()
# @global TUI_MODAL_STACK — Tui: modal stack (category: state)
# @global TUI_MODAL_STACK — Tui: стек модальных окон (категория: state)
declare -ga TUI_MODAL_STACK=()

# @global TUI_CENTER_X — Tui: centered box column result (category: state)
# @global TUI_CENTER_X — Tui: колонка центрированного блока (категория: state)
declare -gi TUI_CENTER_X=0
# @global TUI_CENTER_Y — Tui: centered box row result (category: state)
# @global TUI_CENTER_Y — Tui: строка центрированного блока (категория: state)
declare -gi TUI_CENTER_Y=0

# ANSI primitives / ANSI-примитивы

tui::enter_alt() { printf '\e[?1049h'; }
tui::leave_alt() { printf '\e[?1049l'; }
tui::hide_cursor() { printf '\e[?25l'; }
tui::show_cursor() { printf '\e[?25h'; }
tui::cursor_to()  { printf '\e[%d;%dH' "$1" "$2"; }
tui::clear_screen() { printf '\e[2J\e[H'; }
tui::mouse_on()   { printf '\e[?1000h\e[?1006h'; }
tui::mouse_off()  { printf '\e[?1000l\e[?1006l'; }
# bracketed paste: the terminal wraps pasted text in ESC[200~ … ESC[201~
# bracketed paste: терминал оборачивает вставку в ESC[200~ … ESC[201~
tui::paste_on()   { printf '\e[?2004h'; }
tui::paste_off()  { printf '\e[?2004l'; }

# @description Detect truecolor support (COLORTERM).
# @description Определить поддержку truecolor (COLORTERM).
tui::detect_color() {
  case "${COLORTERM:-}" in
    truecolor|24bit) TUI_TRUECOLOR=1 ;;
    *) TUI_TRUECOLOR=0 ;;
  esac
}

# @description Terminal size (fallback 80x24) / Размер терминала.
#   stty size — ioctl по stdin (работает и без TERM); tput — только с TERM.
#   stty size — ioctl on stdin (works without TERM); tput needs TERM.
tui::size() {
  local cols lines size
  if is::command stty && size="$(stty size 2>/dev/null)"; then
    lines="${size%% *}"
    cols="${size##* }"
  elif is::command tput; then
    cols="$(tput cols 2>/dev/null || printf 80)"
    lines="$(tput lines 2>/dev/null || printf 24)"
  else
    cols=80
    lines=24
  fi
  (( cols > 0 )) || cols=80
  (( lines > 0 )) || lines=24
  TUI_COLS="${cols}"
  TUI_LINES="${lines}"
}

# @description Initialize the TUI: raw mode, alt screen, traps.
# @description Инициализация TUI: raw-режим, alt-экран, обработчики.
tui::init() {
  TUI_STTY_SAVE="$(stty -g 2>/dev/null || true)"
  stty -icanon -echo 2>/dev/null || true
  tui::enter_alt
  # Drop modes a previously-run external editor may have enabled.
  # Сбрасываем режимы, которые мог включить внешний редактор.
  printf '\e[?1004l\e[?2004l\e[<u' 2>/dev/null || true
  tui::hide_cursor
  tui::mouse_on
  tui::detect_color
  tui::size
  # The size was just re-read, so an old resize signal is already handled.
  # Размер только что перечитан — старый сигнал resize уже неактуален.
  TUI_RESIZED=0
  tui::buf::clear
  # Fresh alt-screen is blank, so throw away the previous frame snapshot too.
  # Otherwise the diff renderer thinks the screen still holds the pre-exit
  # frame (e.g. right after an external editor/pager took over the terminal)
  # and emits almost nothing — the wizard comes back as a black screen with
  # only the few cells that happened to change.
  # Свежий alt-screen пуст, поэтому выбрасываем и прошлый снимок кадра. Иначе
  # diff-рендер считает, что экран всё ещё содержит кадр до выхода (после
  # внешнего редактора/пейджера), и почти ничего не выводит — визард
  # возвращается чёрным экраном с парой изменившихся клеток.
  TUI_LAST=()
  TUI_LAST_STYLE=()
  # Chain the caller's EXIT trap instead of replacing it (and do not chain ourselves twice)
  # Дополнить EXIT-обработчик вызывающего, а не заменять его (и не цеплять себя дважды)
  local __tui_prev_trap=""
  local -a __tui_t=()
  eval "__tui_t=($(trap -p EXIT))"
  (( ${#__tui_t[@]} >= 3 )) && __tui_prev_trap="${__tui_t[2]}"
  if [[ "${__tui_prev_trap}" == *"tui::quit"* ]]; then
    :
  elif [[ -n "${__tui_prev_trap}" ]]; then
    # shellcheck disable=SC2064
    trap "tui::quit; ${__tui_prev_trap}" EXIT
  else
    trap 'tui::quit' EXIT
  fi
  trap 'TUI_RESIZED=1' WINCH
  TUI_ACTIVE=1
}

# @description Restore the terminal / Восстановить терминал.
tui::quit() {
  (( TUI_ACTIVE == 1 )) || return 0
  TUI_ACTIVE=0
  tui::mouse_off
  tui::show_cursor
  tui::leave_alt
  stty "${TUI_STTY_SAVE}" 2>/dev/null || true
}

# @description Handle resize: re-read size, clear buffers.
# @description Обработать изменение размера: перечитать, очистить буферы.
tui::handle_resize() {
  if (( TUI_RESIZED == 1 )); then
    local -i _old_cols="${TUI_COLS}" _old_lines="${TUI_LINES}"
    tui::__trace "tui::handle_resize before cols=${TUI_COLS} lines=${TUI_LINES}"
    tui::size
    TUI_RESIZED=0
    # If dimensions did not actually change, don't wipe buffers.
    # Если размер не изменился — не сбрасываем буферы.
    if (( TUI_COLS == _old_cols && TUI_LINES == _old_lines )); then
      tui::__trace "tui::handle_resize: size unchanged, skip"
      return 0
    fi
    TUI_BUF=()
    TUI_BUF_STYLE=()
    TUI_LAST=()
    TUI_LAST_STYLE=()
    TUI_DIRTY=()
    TUI_FULL=1
    tui::__trace "tui::handle_resize after cols=${TUI_COLS} lines=${TUI_LINES} (new buf, full=1)"
  fi
  return 0
}

# Styles / Стили

# @description Build an SGR style code.
# @description Собрать SGR-код стиля.
#   Named colors: black red green yellow blue magenta cyan white
#   bright_<color>, gray, orange. Hex colors (truecolor): #RRGGBB.
#   Attributes: bold dim italic underline strike reverse blink
# @param $@ style words / слова стиля
# @stdout SGR sequence without \e[0m / SGR-последовательность
# @example
#   st="$(tui::style bold blue)"           # "\e[1;34m"
#   st="$(tui::style bold bg:blue #ff8800)"
tui::style() {
  local -a parts=()
  local w
  for w in "$@"; do
    # bg:<name> → bg_<name> (ветки ниже); bg:#hex остаётся для truecolor-ветки.
    # bg:<name> → bg_<name> (branches below); bg:#hex stays for the truecolor branch.
    [[ "${w}" == bg:* && "${w}" != bg:\#* ]] && w="bg_${w#bg:}"
    case "${w}" in
      bold)      parts+=(1) ;;
      dim)       parts+=(2) ;;
      italic)    parts+=(3) ;;
      underline) parts+=(4) ;;
      strike)    parts+=(9) ;;
      blink)     parts+=(5) ;;
      reverse)   parts+=(7) ;;
      black)     parts+=(30) ;;
      red)       parts+=(31) ;;
      green)     parts+=(32) ;;
      yellow)    parts+=(33) ;;
      blue)      parts+=(34) ;;
      magenta)   parts+=(35) ;;
      cyan)      parts+=(36) ;;
      white)     parts+=(37) ;;
      gray)      parts+=(90) ;;
      orange)    parts+=(38\;5\;214) ;;
      bright_black)   parts+=(90) ;;
      bright_red)     parts+=(91) ;;
      bright_green)   parts+=(92) ;;
      bright_yellow)  parts+=(93) ;;
      bright_blue)    parts+=(94) ;;
      bright_magenta) parts+=(95) ;;
      bright_cyan)    parts+=(96) ;;
      bright_white)   parts+=(97) ;;
      bg_black)  parts+=(40) ;;
      bg_red)    parts+=(41) ;;
      bg_green)  parts+=(42) ;;
      bg_yellow) parts+=(43) ;;
      bg_blue)   parts+=(44) ;;
      bg_magenta) parts+=(45) ;;
      bg_cyan)   parts+=(46) ;;
      bg_white)  parts+=(47) ;;
      # hex-цвета (truecolor) / hex colors
      \#*)
        if (( TUI_TRUECOLOR == 1 )); then
          local hex="${w#\#}"
          local r g b
          r=$(( 16#${hex:0:2} )); g=$(( 16#${hex:2:2} )); b=$(( 16#${hex:4:2} ))
          parts+=("38;2;${r};${g};${b}")
        fi
        ;;
      bg:\#*)
        if (( TUI_TRUECOLOR == 1 )); then
          local hex="${w#bg:\#}"
          local r g b
          r=$(( 16#${hex:0:2} )); g=$(( 16#${hex:2:2} )); b=$(( 16#${hex:4:2} ))
          parts+=("48;2;${r};${g};${b}")
        fi
        ;;
    esac
  done
  if (( ${#parts[@]} > 0 )); then
    # Склейка в процессе без $(...) — каждый форк подшелла стоил ~3 мс,
    # а tui::style вызывается десятки раз за кадр.
    # In-process join without $(...) — each subshell fork cost ~3ms and
    # tui::style is called dozens of times per frame.
    local out="" p
    for p in "${parts[@]}"; do
      is::empty "${out}" || out+=";"
      out+="${p}"
    done
    printf '\e[%sm' "${out}"
  fi
}

# @description Build an SGR string and store it under a named slot in
#   TUI_STYLES[NAME] for use in tui::put. Use this in the wizards'
#   draw_refresh: once per state-key change, not once per frame.
# @description Построить SGR-строку и положить её в именованный слот
#   TUI_STYLES[NAME] для последующего tui::put. Используйте в
#   draw_refresh визарда — один раз на смену ключа состояния, а не каждый
#   кадр; tui::put затем читает TUI_STYLES[NAME] без subshell'а.
# @param $1 slot name under TUI_STYLES; $2..style args / имя слота; аргументы стиля
# @exit 0 always; populates TUI_STYLES[NAME]
# @example
#   tui::style_get sel_cyan bold reverse cyan
#   tui::put 1 1 "selected" "${TUI_STYLES[sel_cyan]}"
tui::style_get() {
  # The assignment below is what locale_wizard's WIZ_STYLES[name] does
  # manually. Doing it here means wizards can rely on the framework's
  # key/value namespace and the same hole-punch-though-tui::style behaviour
  # without forking in their draw loops.
  local name="${1:?tui::style_get needs a slot name}"
  shift
  TUI_STYLES["${name}"]="$(tui::style "$@")"
}

# Screen buffer / Буфер экрана (double-buffer)

tui::buf::clear() {
  # Пустой буфер: отсутствующие ячейки рендер трактует как пробелы
  # (${TUI_BUF[${key}]:- }), поэтому нет смысла заполнять сетку 1920
  # ячейками — это была основная стоимость кадра.
  # Empty buffer: the render treats missing cells as spaces
  # (${TUI_BUF[${key}]:- }), so filling the whole grid is pure overhead.
  TUI_BUF=()
  TUI_BUF_STYLE=()
  TUI_DIRTY=()
  # полный кадр: рендер обязан стереть старые клетки, которых нет в буфере
  # full frame: the render must erase old cells missing from the buffer
  TUI_FULL=1
}

# @description Blank the physical screen and drop every frame snapshot.
#   Use for a screen that fully replaces the previous one (a full-screen
#   modal, a wizard repaint after an external editor, a resize): erasing
#   the old frame costs one terminal clear instead of one cursor move per
#   stale cell, and no stale style can survive into the new frame.
# @description Очистить физический экран и сбросить все снимки кадра.
#   Для экрана, который полностью заменяет предыдущий (полноэкранная
#   модалка, перерисовка визарда после внешнего редактора, resize):
#   стирание старого кадра стоит одну очистку терминала вместо
#   перемещения курсора на каждую старую клетку, и старые стили не
#   переживают смену кадра.
tui::screen_reset() {
  tui::clear_screen
  TUI_BUF=()
  TUI_BUF_STYLE=()
  TUI_DIRTY=()
  TUI_LAST=()
  TUI_LAST_STYLE=()
  TUI_FULL=1
}

# @description Put a styled string at (r,c).
# @description Положить строку со стилем в (r,c).
# @param $1 row (1-based), $2 col, $3 text, $4 [style]
tui::put() {
  # Hot path: this function is called once per character in a full-screen
  # repaint (4800+ calls per frame in the wizard). Three bash-map writes
  # per call dominated the per-frame budget measured by
  # tests/perf/bench-tui-render.sh. One micro-optimisation helps:
  #
  #   Skip the TUI_BUF_STYLE write when style is empty. Most puts in
  #   the wizard pass style="" (plain text); updating 4800 cells with
  #   the empty string produces the same map state and just doubles the
  #   array-write cost.
  #
  # We don't use `(( cc++ ))` here because `set -euo pipefail` in callers
  # turns the zero-eval into an exit; the assignment form below is
  # fork-friendly and works under every strict-mode combination.
  #
  # TUI_DIRTY[k]=1 stays: the diff-render relies on it for incremental
  # updates when TUI_FULL=0. We always set it (the redundant writes are
  # cheaper than a key-existence check), but its eventual read is bounded
  # by TUI_BUF's size.
  local -r r="$1" c="$2" text="$3" style="${4-}"
  local -i rr=$(( r - 1 )) cc=$(( c - 1 )) len=${#text}
  local -i i
  local ch k
  if [[ -z "${style}" ]]; then
    for (( i = 0; i < len; i++ )); do
      (( cc >= TUI_COLS )) && break
      ch="${text:i:1}"
      k="${rr},${cc}"
      TUI_BUF["${k}"]="${ch}"
      # Writing an unstyled cell over a styled one must clear the style.
      # Skipping this left the old SGR (e.g. the selected-row background)
      # on what is now a plain space: "текст выделен серым фоном".
      # Запись нестилизованной клетки поверх стилизованной должна снимать
      # стиль; иначе на пробеле оставался старый SGR («серый фон»).
      [[ -n "${TUI_BUF_STYLE[${k}]:-}" ]] && TUI_BUF_STYLE["${k}"]=""
      TUI_DIRTY["${k}"]=1
      cc=$(( cc + 1 ))
    done
  else
    for (( i = 0; i < len; i++ )); do
      (( cc >= TUI_COLS )) && break
      ch="${text:i:1}"
      k="${rr},${cc}"
      TUI_BUF["${k}"]="${ch}"
      TUI_BUF_STYLE["${k}"]="${style}"
      TUI_DIRTY["${k}"]=1
      cc=$(( cc + 1 ))
    done
  fi
}

# @private Repeat a character into a variable WITHOUT a subshell: printf -v pads
# with spaces, then each space becomes the character. $(str::repeat …) forks a
# process per call, which dominated TUI frame time / Повторить символ в переменную
# БЕЗ подоболочки: printf -v набивает пробелы, затем каждый пробел заменяется
# символом. $(str::repeat …) порождает процесс на каждый вызов и съедал время кадра
# @param $1 char, $2 count, $3 output variable name
tui::__repeat() {
  local -n __tui_rep_out="$3"
  local -i __tui_rep_n="$2"
  if (( __tui_rep_n <= 0 )); then
    __tui_rep_out=""
    return 0
  fi
  printf -v __tui_rep_out '%*s' "${__tui_rep_n}" ''
  __tui_rep_out="${__tui_rep_out// /$1}"
  return 0
}

# @description Fill a rectangle / Залить прямоугольник.
# @param $1 row, $2 col, $3 width, $4 height, $5 [char], $6 [style]
tui::fill() {
  local -r r="$1" c="$2" w="$3" h="$4" ch="${5:- }" style="${6-}"
  local -i i j
  local __fill_line
  tui::__repeat "${ch}" "${w}" __fill_line
  for (( j = 0; j < h; j++ )); do
    tui::put "$(( r + j ))" "${c}" "${__fill_line}" "${style}"
  done
}

# @description Diff-render: emit only changed cells.
# @description Diff-рендер: выводить только изменившиеся клетки.
tui::render() {
  # Выводим только изменённое. После tui::buf::clear (TUI_FULL=1) — два прохода:
  # (A) клетки, которые были в TUI_LAST, но исчезли из TUI_BUF (выводим пробел),
  # (B) клетки TUI_BUF, отличные от TUI_LAST. Так избегаем третьего map'а-объединения
  # 'keys=' (по 4800 ячейкам аллокация занимает заметное время в bash 4.2).
  # Иначе (TUI_FULL=0) — обход только TUI_DIRTY, что делает кадр damage-redraw дешёвым.
  # Emit only changes. After tui::buf::clear (TUI_FULL=1) two passes: (A) cells
  # in TUI_LAST that vanished from TUI_BUF (emit space); (B) cells in TUI_BUF
  # different from TUI_LAST. We avoid a third union map (the cost of
  # `local -A keys=()` and 9600 writes on a 4800-cell screen dominates render
  # latency in bash 4.2). Otherwise (TUI_FULL=0) — walk TUI_DIRTY only,
  # keeping the damage-redraw frame cheap.
  tui::__trace "tui::render full=${TUI_FULL} buf=${#TUI_BUF[@]} last=${#TUI_LAST[@]} dirty=${#TUI_DIRTY[@]} modals=${#TUI_MODAL_STACK[@]}"
  # Output is accumulated in an array and printed once. Appending to a
  # string with += in a 6000-cell frame re-copies the whole prefix each
  # time (O(n²)); the array keeps each write O(1). Same bytes, ~2-3x less
  # time on a full-screen repaint.
  # Вывод копится в массиве и печатается один раз: `out+=` на кадре из
  # 6000 клеток каждый раз копирует весь префикс (O(n²)); массив даёт O(1)
  # на запись. Байты те же, полный кадр в 2-3 раза быстрее.
  local key new old newst oldst cur_style=""
  local -a out=()
  local -i rr cc last_r=-1 last_c=-1
  if (( TUI_FULL == 1 )); then
    # Pass A: vanished cells / исчезнувшие клетки
    for key in "${!TUI_LAST[@]}"; do
      [[ -v TUI_BUF["${key}"] ]] && continue
      new=" "
      old="${TUI_LAST[$key]}"
      oldst="${TUI_LAST_STYLE[$key]:-}"
      [[ "${new}" == "${old}" && -z "${oldst}" ]] && continue
      rr=$(( ${key%,*} + 1 )); cc=$(( ${key#*,} + 1 ))
      if (( rr != last_r || cc != last_c )); then
        out+=($'\e['"${rr};${cc}H")
      fi
      if [[ "${cur_style}" != "" ]]; then
        out+=($'\e[0m')
        cur_style=""
      fi
      out+=("${new}")
      last_r=${rr}; last_c=$(( cc + 1 ))
    done
    # Pass B: present cells / текущие клетки
    for key in "${!TUI_BUF[@]}"; do
      new="${TUI_BUF[$key]}"
      old="${TUI_LAST[$key]:- }"
      newst="${TUI_BUF_STYLE[$key]:-}"
      oldst="${TUI_LAST_STYLE[$key]:-}"
      [[ "${new}" == "${old}" && "${newst}" == "${oldst}" ]] && continue
      rr=$(( ${key%,*} + 1 )); cc=$(( ${key#*,} + 1 ))
      if (( rr != last_r || cc != last_c )); then
        out+=($'\e['"${rr};${cc}H")
      fi
      if [[ "${newst}" != "${cur_style}" ]]; then
        out+=($'\e[0m'"${newst}")
        cur_style="${newst}"
      fi
      out+=("${new}")
      last_r=${rr}; last_c=$(( cc + 1 ))
    done
    # Roll TUI_BUF -> TUI_LAST / откатить буфер в last
    TUI_LAST=()
    TUI_LAST_STYLE=()
    for key in "${!TUI_BUF[@]}"; do
      TUI_LAST["${key}"]="${TUI_BUF[$key]}"
      TUI_LAST_STYLE["${key}"]="${TUI_BUF_STYLE[$key]:-}"
    done
    TUI_DIRTY=()
    TUI_FULL=0
  else
    for key in "${!TUI_DIRTY[@]}"; do
      new="${TUI_BUF[$key]:- }"
      old="${TUI_LAST[$key]:- }"
      newst="${TUI_BUF_STYLE[$key]:-}"
      oldst="${TUI_LAST_STYLE[$key]:-}"
      TUI_LAST["${key}"]="${new}"
      TUI_LAST_STYLE["${key}"]="${newst}"
      [[ "${new}" == "${old}" && "${newst}" == "${oldst}" ]] && continue
      rr=$(( ${key%,*} + 1 )); cc=$(( ${key#*,} + 1 ))
      if (( rr != last_r || cc != last_c )); then
        out+=($'\e['"${rr};${cc}H")
      fi
      if [[ "${newst}" != "${cur_style}" ]]; then
        out+=($'\e[0m'"${newst}")
        cur_style="${newst}"
      fi
      out+=("${new}")
      last_r=${rr}; last_c=$(( cc + 1 ))
    done
    TUI_DIRTY=()
  fi
  # Кадр заканчивается сбросом стиля: следующий рендер начинает с cur_style="",
  # и без сброса клетки без стиля унаследовали бы, например, инверсию курсора.
  # The frame ends with a style reset: the next render starts with cur_style="",
  # and without it unstyled cells would inherit, say, the cursor's reverse video.
  if [[ -n "${cur_style}" ]]; then
    out+=($'\e[0m')
  fi
  printf '%s' "${out[@]}"
}

# Key parsing / Парсер клавиш

# @private
# @description Trace one parsed key when TUI_TRACE=1.
# @description Записать разобранную клавишу при TUI_TRACE=1.
# @param $1 raw byte
tui::__trace_key() {
  local byte="${1:-<eof>}" quoted
  printf -v quoted '%q' "${byte}"
  tui::__trace "tui::key_read byte=${quoted} -> TUI_KEY=${TUI_KEY:-} TUI_KEY_CHAR=${TUI_KEY_CHAR:-}"
}

# @description Discard keys already queued in the tty (e.g. key auto-repeat
#   that arrived while a modal was closing).
# @description Отбросить клавиши, уже накопленные в tty (например, автоповтор
#   клавиши, пришедший, пока закрывалась модалка).
# @param $1 [per-byte timeout, default 0.01]
tui::drain_input() {
  local _b
  while IFS= read -r -s -n1 -t "${1:-0.01}" _b; do :; done
  return 0
}

# @description Read one key (raw mode), fill TUI_KEY/TUI_KEY_CHAR.
# @description Прочитать клавишу (raw-режим), заполнить TUI_KEY.
tui::key_read() {
  TUI_KEY=""
  TUI_KEY_CHAR=""
  local k seq
  local -i rc=0 tries=0
  # A failed read is NOT Enter. After an external editor the tty can return
  # a transient error (EINTR / a pending signal); the empty string then
  # matched the Enter branch and opened an edit modal the operator never
  # asked for — the "after :q the wizard breaks" report. Retry a few times,
  # then report a real EOF so the caller can leave cleanly.
  # Неудачный read — не Enter. После внешнего редактора tty может вернуть
  # транзиентную ошибку (EINTR/сигнал); пустая строка попадала в ветку
  # Enter и открывала окно правки, которого оператор не просил — тот самый
  # «после :q визард ломается». Повторяем несколько раз, затем отдаём EOF.
  while :; do
    IFS= read -r -s -n1 k
    rc=$?
    if (( rc == 0 )); then
      break
    fi
    # rc!=0: read error or real EOF. Do NOT turn this into Enter — a
    # transient error after an external editor used to produce a phantom
    # Enter that opened the edit modal ("after :q the wizard breaks").
    # rc!=0: ошибка чтения или настоящий EOF. Не превращаем в Enter —
    # транзиентная ошибка после внешнего редактора давала фантомный Enter.
    tries=$(( tries + 1 ))
    if (( tries < 5 )); then
      sleep 0.02 2>/dev/null || true
      continue
    fi
    TUI_KEY="EOF"
    tui::__trace_key ""
    return 0
  done
  case "${k}" in
    # '' with rc==0 is the newline delimiter consumed by read -n1 (Enter).
    $'\n'|$'\r'|'') TUI_KEY="ENTER" ;;
    $'\t')    TUI_KEY="TAB" ;;
    $'\x7f'|$'\b') TUI_KEY="BACKSPACE" ;;
    $'\e')
      # escape-последовательность / sequence
      IFS= read -r -s -n1 -t 0.05 k2 || k2=""
      if [[ -z "${k2}" ]]; then
        TUI_KEY="ESC"
        tui::__trace_key "${k}"
        return 0
      fi
      case "${k2}" in
        '[')
          IFS= read -r -s -n1 -t 0.05 k3 || k3=""
          case "${k3}" in
            'A') TUI_KEY="UP" ;;
            'B') TUI_KEY="DOWN" ;;
            'C') TUI_KEY="RIGHT" ;;
            'D') TUI_KEY="LEFT" ;;
            'H') TUI_KEY="HOME" ;;
            'F') TUI_KEY="END" ;;
            'Z') TUI_KEY="BTAB" ;;
            'M') tui::__mouse_sgr; tui::__trace_key "${k}"; return 0 ;;
            '<') tui::__mouse_sgr; tui::__trace_key "${k}"; return 0 ;;
            '1'|'2'|'3'|'4'|'5'|'6'|'7'|'8')
              # модификатор: [1;5A = Ctrl+Up, [3~ = Delete, [5~ = PgUp
              IFS= read -r -s -n1 -t 0.05 k4 || k4=""
              local mod=""
              if [[ "${k4}" == ';' ]]; then
                IFS= read -r -s -n1 -t 0.05 mod || mod=""
                IFS= read -r -s -n1 -t 0.05 k5 || k5=""
                case "${mod}" in
                  5) mod="CTRL" ;;
                  3) mod="ALT" ;;
                  2) mod="SHIFT" ;;
                  *) mod="" ;;
                esac
                case "${k5}" in
                  'A') TUI_KEY="UP" ;;
                  'B') TUI_KEY="DOWN" ;;
                  'C') TUI_KEY="RIGHT" ;;
                  'D') TUI_KEY="LEFT" ;;
                  'H') TUI_KEY="HOME" ;;
                  'F') TUI_KEY="END" ;;
                  '~') TUI_KEY="SOME" ;;
                esac
                is::not_empty "${mod}" && TUI_KEY="${mod}+${TUI_KEY}"
              elif [[ "${k4}" == '~' ]]; then
                case "${k3}" in
                  1) TUI_KEY="HOME" ;;
                  2) TUI_KEY="INSERT" ;;
                  3) TUI_KEY="DELETE" ;;
                  4) TUI_KEY="END" ;;
                  5) TUI_KEY="PGUP" ;;
                  6) TUI_KEY="PGDN" ;;
                  7) TUI_KEY="HOME" ;;
                  8) TUI_KEY="END" ;;
                esac
              elif [[ "${k4}" =~ ^[0-9]$ ]]; then
                IFS= read -r -s -n1 -t 0.05 k5 || k5=""
                if [[ "${k3}${k4}${k5}" == '200' ]]; then
                  IFS= read -r -s -n1 -t 0.05 k5 || k5=""
                  tui::__paste_read
                  tui::__trace_key "${k}"
                  return 0
                fi
                case "${k3}${k4}${k5}" in
                  '15~') TUI_KEY="F5" ;;
                  '17~') TUI_KEY="F6" ;;
                  '18~') TUI_KEY="F7" ;;
                  '19~') TUI_KEY="F8" ;;
                  '20~') TUI_KEY="F9" ;;
                  '21~') TUI_KEY="F10" ;;
                  '23~') TUI_KEY="F11" ;;
                  '24~') TUI_KEY="F12" ;;
                  *) TUI_KEY="UNKNOWN" ;;
                esac
              else
                TUI_KEY="UNKNOWN"
              fi
              ;;
            *) TUI_KEY="UNKNOWN" ;;
          esac
          ;;
        'O')
          IFS= read -r -s -n1 -t 0.05 k3 || k3=""
          case "${k3}" in
            'P') TUI_KEY="F1" ;;
            'Q') TUI_KEY="F2" ;;
            'R') TUI_KEY="F3" ;;
            'S') TUI_KEY="F4" ;;
            *) TUI_KEY="UNKNOWN" ;;
          esac
          ;;
        *)
          # Alt+<char> / Alt+символ
          TUI_KEY="ALT+${k2}"
          TUI_KEY_CHAR="${k2}"
          ;;
      esac
      ;;
    *)
      # обычный символ / plain char
      TUI_KEY="${k}"
      TUI_KEY_CHAR="${k}"
      ;;
  esac
  tui::__trace_key "${k}"
  return 0
}

# @private
# @description Read a bracketed paste body up to ESC[201~ into TUI_PASTE,
#   TUI_KEY=PASTE. Escapes inside the pasted text are kept.
# @description Прочитать тело вставки до ESC[201~ в TUI_PASTE, TUI_KEY=PASTE.
#   Escape-последовательности внутри вставки сохраняются.
tui::__paste_read() {
  TUI_KEY="PASTE"
  TUI_PASTE=""
  local chunk tail c
  local -i n
  while :; do
    # всё до следующего ESC за одно чтение / everything up to the next ESC in one read
    if ! IFS= read -r -s -d $'\e' chunk; then
      TUI_PASTE+="${chunk}"
      return 0
    fi
    TUI_PASTE+="${chunk}"
    # ESC прочитан: это конец вставки или ESC из самого текста
    # ESC consumed: the end marker or an ESC from the text itself
    while :; do
      tail=""
      for (( n = 0; n < 5; n++ )); do
        IFS= read -r -s -n1 -d '' -t 1 c || { TUI_PASTE+=$'\e'"${tail}"; return 0; }
        if [[ "${c}" == $'\e' ]]; then
          TUI_PASTE+=$'\e'"${tail}"
          continue 2
        fi
        tail+="${c}"
        [[ '[201~' == "${tail}"* ]] || break
      done
      [[ "${tail}" == '[201~' ]] && return 0
      TUI_PASTE+=$'\e'"${tail}"
      continue 2
    done
  done
}

# @private
# @description Parse SGR mouse sequence: ESC[<b;x;yM / m.
# @description Разобрать SGR-последовательность мыши: ESC[<b;x;yM / m.
tui::__mouse_sgr() {
  # SGR: ESC[<b;x;yM / ESC[<b;x;ym. '<' уже прочитан как k3 / '<' already read as k3.
  # Хвостовой разделитель M/m поглощается самим read (-d) / trailing M/m consumed by read.
  local rest=""
  IFS= read -r -s -d 'M' -n 50 -t 0.1 rest || IFS= read -r -s -d 'm' -n 50 -t 0.1 rest || rest=""
  rest="${rest#<}"
  local b x y
  b="${rest%%;*}"
  rest="${rest#*;}"
  x="${rest%%;*}"
  y="${rest#*;}"
  y="${y%;*}"
  TUI_MOUSE_BUTTON="${b}"
  TUI_MOUSE_X="${x}"
  TUI_MOUSE_Y="${y}"
  TUI_KEY="MOUSE"
  return 0
}

# Primitives / Примитивы

# Borders / Рамки

# @global TUI_BORDER_TL — Tui: top-left corner char (category: state)
# @global TUI_BORDER_TL — Tui: символ верхнего левого угла (категория: state)
declare -g TUI_BORDER_TL="╭" TUI_BORDER_TR="╮" TUI_BORDER_BL="╰" TUI_BORDER_BR="╯"
# @global TUI_BORDER_H — Tui: horizontal border char (category: state)
# @global TUI_BORDER_H — Tui: символ горизонтальной рамки (категория: state)
declare -g TUI_BORDER_H="─" TUI_BORDER_V="│"

# @description Select a border style / Выбрать стиль рамки.
#   rounded (default, стиль BS / BS look) — ╭─╮│╰╯   single — ┌─┐│└┘
#   double — ╔═╗║╚╝   dashed — ┌┄┐┆└┄┘
#   thick — ┏━┓┃┗━┛     none — без углов, только линии
# @param $1 style name / имя стиля
# @return 0 ok, 1 unknown
tui::border::set() {
  case "${1:-rounded}" in
    double)  TUI_BORDER_TL="╔" TUI_BORDER_TR="╗" TUI_BORDER_BL="╚" TUI_BORDER_BR="╝" TUI_BORDER_H="═" TUI_BORDER_V="║" ;;
    single)  TUI_BORDER_TL="┌" TUI_BORDER_TR="┐" TUI_BORDER_BL="└" TUI_BORDER_BR="┘" TUI_BORDER_H="─" TUI_BORDER_V="│" ;;
    rounded) TUI_BORDER_TL="╭" TUI_BORDER_TR="╮" TUI_BORDER_BL="╰" TUI_BORDER_BR="╯" TUI_BORDER_H="─" TUI_BORDER_V="│" ;;
    dashed)  TUI_BORDER_TL="┌" TUI_BORDER_TR="┐" TUI_BORDER_BL="└" TUI_BORDER_BR="┘" TUI_BORDER_H="┄" TUI_BORDER_V="┆" ;;
    thick)   TUI_BORDER_TL="┏" TUI_BORDER_TR="┓" TUI_BORDER_BL="┗" TUI_BORDER_BR="┛" TUI_BORDER_H="━" TUI_BORDER_V="┃" ;;
    none)    TUI_BORDER_TL="─" TUI_BORDER_TR="─" TUI_BORDER_BL="─" TUI_BORDER_BR="─" TUI_BORDER_H="─" TUI_BORDER_V="│" ;;
    *) return 1 ;;
  esac
  return 0
}

# @description Bordered box with optional title.
# @description Рамка с опциональным заголовком.
#   Стили: double/single/rounded/dashed/thick/none (tui::border::set).
#   Заголовок — «встроенный»: линия не прерывается, текст в середине.
#   Title is inline: the line is unbroken, text sits in the middle.
# @param $1 row, $2 col, $3 width, $4 height, $5 [title], $6 [style]
tui::box() {
  local -r r="$1" c="$2" w="$3" h="$4" title="${5-}" style="${6-}"
  local -i i
  local top shown_title="${title}"
  top="${TUI_BORDER_TL}${TUI_BORDER_H}"
  if is::not_empty "${title}"; then
    # длинный заголовок обрезаем, чтобы не уйти в отрицательный repeat
    # clamp long titles so the repeat count never goes negative
    local -i avail=$(( w - 5 ))
    (( avail < 0 )) && avail=0
    (( ${#title} > avail )) && shown_title="${title:0:${avail}}"
    top+=" ${shown_title} "
  else
    shown_title=""
  fi
  # с заголовком в линии ещё два пробела вокруг него / a title adds two spaces around it
  local -i fill=$(( w - 3 ))
  is::not_empty "${shown_title}" && fill=$(( w - ${#shown_title} - 5 ))
  (( fill < 0 )) && fill=0
  local __box_rep
  tui::__repeat "${TUI_BORDER_H}" "${fill}" __box_rep
  top+="${__box_rep}${TUI_BORDER_TR}"
  tui::put "${r}" "${c}" "${top}" "${style}"
  for (( i = 1; i < h - 1; i++ )); do
    tui::put "$(( r + i ))" "${c}" "${TUI_BORDER_V}" "${style}"
    tui::put "$(( r + i ))" "$(( c + w - 1 ))" "${TUI_BORDER_V}" "${style}"
  done
  tui::__repeat "${TUI_BORDER_H}" "$(( w - 2 ))" __box_rep
  tui::put "$(( r + h - 1 ))" "${c}" "${TUI_BORDER_BL}${__box_rep}${TUI_BORDER_BR}" "${style}"
}

# @description Text with clipping / Текст с обрезкой.
# @param $1 row, $2 col, $3 text, $4 [max width], $5 [style]
tui::text() {
  local -r r="$1" c="$2" text="$3"
  local -r maxw="${4:-${TUI_COLS}}"
  tui::put "${r}" "${c}" "${text:0:${maxw}}" "${5-}"
}

# @description Vertical scrollbar on the right edge.
# @description Вертикальный скроллбар у правого края.
# @param $1 row, $2 height, $3 total, $4 offset, $5 visible
tui::scrollbar() {
  local -r r="$1" h="$2" total="$3" offset="$4" visible="$5"
  (( total <= visible )) && return 0
  local -i thumb_h=$(( h * visible / total ))
  (( thumb_h < 1 )) && thumb_h=1
  local -i max_off=$(( total - visible ))
  local -i thumb_start=$(( offset * (h - thumb_h) / max_off ))
  local -i i
  local st
  st="$(tui::style cyan)"
  for (( i = 0; i < h; i++ )); do
    if (( i >= thumb_start && i < thumb_start + thumb_h )); then
      tui::put "$(( r + i ))" "${TUI_COLS}" "█" "${st}"
    else
      tui::put "$(( r + i ))" "${TUI_COLS}" "░" ""
    fi
  done
}

# Widgets / Виджеты

# @description Selectable list with viewport scrolling.
# @description Список с выбором и прокруткой.
# @param $1 row, $2 col, $3 width, $4 height
# @param $5 array name, $6 selected index, $7 [style], $8 [prefix-функция]
tui::list() {
  local -r r="$1" c="$2" w="$3" h="$4"
  local -r arr_name="$5" sel="$6" style="${7-}"
  local -rn arr="${arr_name}"
  local -i total=${#arr[@]}
  local -i offset=0
  (( sel < 0 )) && return 0
  (( total == 0 )) && return 0
  # viewport: выбранный всегда виден / keep selection visible
  if (( sel < offset )); then
    offset="${sel}"
  elif (( sel >= offset + h )); then
    offset=$(( sel - h + 1 ))
  fi
  local -i i idx
  local sel_style norm_style
  sel_style="$(tui::style bold reverse cyan)"
  norm_style="${style}"
  for (( i = 0; i < h; i++ )); do
    idx=$(( offset + i ))
    if (( idx < total )); then
      local row_text="${arr[${idx}]}"
      if (( idx == sel )); then
        tui::put "$(( r + i ))" "${c}" "▸ ${row_text:0:$(( w - 3 ))}" "${sel_style}"
      else
        tui::put "$(( r + i ))" "${c}" "  ${row_text:0:$(( w - 3 ))}" "${norm_style}"
      fi
    fi
  done
  tui::scrollbar "${r}" "${h}" "${total}" "${offset}" "${h}"
}

# @description Input field with block cursor.
# @description Поле ввода с блочным курсором.
# @param $1 row, $2 col, $3 width, $4 value, $5 [cursor pos], $6 [style]
tui::input() {
  local -r r="$1" c="$2" w="$3" value="$4" cur="${5:-${#4}}"
  local -r style="${6-}"
  local -i len="${#value}"
  (( len > w )) && len=w
  tui::put "${r}" "${c}" "${value:0:len}" "${style}"
  # Clear the tail so a shorter value doesn't leave chars from the previous
  # longer value behind the cursor (those are the "grey ghosts" the user
  # reports after backspace). Fill from after the last written char up to
  # the right edge of the input box.
  if (( len < w )); then
      local pad
      printf -v pad '%*s' $(( w - len )) ''
      tui::put "${r}" $(( c + len )) "${pad}" ""
  fi
  # блочный курсор / block cursor
  local -i cur_x=$(( c + cur ))
  (( cur_x >= c + w )) && cur_x=$(( c + w - 1 ))
  local ch="${TUI_BUF["$(( r - 1 )),$(( cur_x - 1 ))"]:- }"
  tui::put "${r}" "$(( cur_x ))" "${ch}" "$(tui::style reverse)"
}

# @description Modal confirm dialog drawn into the buffer.
# @description Модальное окно подтверждения в буфере.
# @param $1 title, $2 message, $3 [0=Yes selected, 1=No], $4 [w]
tui::confirm() {
  local -r title="$1" message="$2" sel="${3:-0}" w="${4:-52}"
  local -i h=7
  local -i bx=$(( (TUI_COLS - w) / 2 ))
  local -i by=$(( (TUI_LINES - h) / 2 ))
  local box_style
  box_style="$(tui::style bold cyan)"
  tui::box "${by}" "${bx}" "${w}" "${h}" "${title}" "${box_style}"
  tui::put "$(( by + 2 ))" "$(( bx + 2 ))" "${message:0:$(( w - 4 ))}"
  local yes_st no_st
  if (( sel == 0 )); then
    yes_st="$(tui::style reverse green)"
    no_st=""
  else
    yes_st=""
    no_st="$(tui::style reverse red)"
  fi
  tui::put "$(( by + 4 ))" "$(( bx + 4 ))" "[ Yes ]" "${yes_st}"
  tui::put "$(( by + 4 ))" "$(( bx + 14 ))" "[ No ]" "${no_st}"
}

# @description Progress bar / Индикатор прогресса.
# @param $1 row, $2 col, $3 width, $4 percent (0-100)
tui::progress() {
  local -r r="$1" c="$2" w="$3" pct="$4"
  local -i filled=$(( pct * (w - 8) / 100 ))
  local bar_style
  bar_style="$(tui::style green)"
  local __bar_a __bar_b
  tui::__repeat "█" "${filled}" __bar_a
  tui::__repeat "░" "$(( w - 8 - filled ))" __bar_b
  tui::put "${r}" "${c}" "[${__bar_a}${__bar_b}]" "${bar_style}"
  tui::put "${r}" "$(( c + w - 7 ))" "$(printf '%3d%%' "${pct}")" ""
}

# @description Spinner frame (braille) / Кадр спиннера (брайль).
# @param $1 row, $2 col, $3 frame index, $4 [style]
tui::spinner() {
  local -r r="$1" c="$2" frame="$3" style="${4-}"
  local -r frames=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
  tui::put "${r}" "${c}" "${frames[${frame} % 10]}" "${style}"
}

# @description Vertical menu in a box / Вертикальное меню в рамке.
# @param $1 row, $2 col, $3 array name, $4 selected, $5 [title]
tui::menu() {
  local -r r="$1" c="$2" arr_name="$3" sel="$4" title="${5-}"
  local -rn arr="${arr_name}"
  local -i h=${#arr[@]}
  local w=20
  local item
  for item in "${arr[@]}"; do
    (( ${#item} + 4 > w )) && w=$(( ${#item} + 4 ))
  done
  local -i bx cw ch
  bx="${c}"; cw=$(( w + 4 )); ch=$(( h + 2 ))
  local box_style
  box_style="$(tui::style bold magenta)"
  tui::box "${r}" "${c}" "${cw}" "${ch}" "${title}" "${box_style}"
  local -i i
  for (( i = 0; i < h; i++ )); do
    if (( i == sel )); then
      tui::put "$(( r + 1 + i ))" "$(( c + 2 ))" "▸ ${arr[${i}]}" "$(tui::style reverse)"
    else
      tui::put "$(( r + 1 + i ))" "$(( c + 2 ))" "  ${arr[${i}]}" ""
    fi
  done
}

# Modal stack / Стек модальных окон

# @description Open a modal (draw fn called after the base frame).
# @description Открыть модальное окно (draw-функция вызывается после базы).
# @param $1 name, $2 draw function name
tui::modal::open() {
  TUI_MODAL_DRAW["${1}"]="${2}"
  TUI_MODAL_STACK+=("${1}")
  # Гарантируем полный кадр на первом показе модалки: diff-render иначе
  # может пропустить клетки, совпадающие с base-frame (после resize,
  # первого открытия preview в sshd_wizard, и т.п.) — содержимое рисуется
  # в буфер, но в терминал не выводится -> выглядит пустым.
  # Force a full frame on first modal paint: diff-render would otherwise
  # skip cells that already match the base frame (after resize, first
  # preview open in sshd_wizard, etc.) — content is in the buffer but
  # never reaches the terminal -> looks empty.
  TUI_FULL=1
  # Optional trace (TUI_TRACE=1) / Необязательный трейс (TUI_TRACE=1)
  tui::__trace "tui::modal::open name=${1} draw=${2} stack_depth=${#TUI_MODAL_STACK[@]} full=1"
}

# @description Close the top modal / Закрыть верхнее модальное окно.
tui::modal::close() {
  local name
  if is::not_empty "${1-}"; then
    name="$1"
    # удалить конкретное / remove specific
    local -a new_stack=()
    local n
    for n in "${TUI_MODAL_STACK[@]}"; do
      [[ "${n}" != "${name}" ]] && new_stack+=("${n}")
    done
    TUI_MODAL_STACK=("${new_stack[@]}")
    map::remove TUI_MODAL_DRAW "${name}"
  elif (( ${#TUI_MODAL_STACK[@]} > 0 )); then
    name="${TUI_MODAL_STACK[-1]}"
    TUI_MODAL_STACK=("${TUI_MODAL_STACK[@]:0:${#TUI_MODAL_STACK[@]}-1}")
    map::remove TUI_MODAL_DRAW "${name}"
  fi
  # Сбрасываем full-repaint, чтобы следующий кадр base+modals был дешёвым
  # diff-render, а не переэмитил всю решётку.
  # Drop the full-repaint flag so the next frame is a cheap diff render,
  # not a full-grid sweep.
  TUI_FULL=0
  tui::__trace "tui::modal::close name=${name:-} stack_depth=${#TUI_MODAL_STACK[@]} full=0"
}

# @description Name of the top modal (empty = none).
# @description Имя верхней модалки (пусто = нет).
tui::modal::top() {
  if (( ${#TUI_MODAL_STACK[@]} > 0 )); then
    printf '%s\n' "${TUI_MODAL_STACK[-1]}"
  fi
  return 0
}

# @description Draw all modals in order (top last).
# @description Нарисовать все модалки по порядку (верхняя последней).
tui::modal::draw_all() {
  local name fn
  for name in "${TUI_MODAL_STACK[@]}"; do
    fn="${TUI_MODAL_DRAW[${name}]:-}"
    is::function "${fn}" && "${fn}"
  done
}

# Helpers / Хелперы

# @description Centered box coordinates / Центрированные координаты.
# @param $1 width, $2 height → TUI_CENTER_X, TUI_CENTER_Y
tui::center() {
  local -r w="$1" h="$2"
  TUI_CENTER_X=$(( (TUI_COLS - w) / 2 ))
  TUI_CENTER_Y=$(( (TUI_LINES - h) / 2 ))
}

# @description Status bar at the bottom / Строка статуса внизу.
# @param $1 text, $2 [style]
tui::statusbar() {
  local -r text="$1" style="${2-}"
  local full
  full="${text:0:${TUI_COLS}}"
  tui::fill "${TUI_LINES}" 1 "${TUI_COLS}" 1 " " "${style}"
  tui::put "${TUI_LINES}" 1 "${full}" "${style}"
}

# @description Title bar at the top / Заголовок сверху.
tui::titlebar() {
  local -r text="$1" style="${2-}"
  tui::fill 1 1 "${TUI_COLS}" 1 " " "${style}"
  tui::put 1 1 "${text:0:${TUI_COLS}}" "${style}"
}