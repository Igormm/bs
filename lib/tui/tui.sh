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
# Pure bash terminal UI: row-buffered diff renderer, truecolor styles,
# full key parser (arrows/F-keys/Ctrl/Alt/mouse), widgets (list, input,
# confirm, menu, progress, spinner, scrollbar), modal stack.
# Чистый bash TUI: построчный буфер с diff-рендером, truecolor-стили,
# полный парсер клавиш (стрелки/F/Ctrl/Alt/мышь), виджеты (list, input,
# confirm, menu, progress, spinner, scrollbar), стек модальных окон.
#
# Frames live in TUI_ROW_TEXT/TUI_ROW_STY (one entry per terminal row) and are
# diffed against TUI_LAST_TEXT/TUI_LAST_STY; a changed row is re-emitted whole.
# Cells are read through tui::cell / tui::cell_style, never through the retired
# per-cell maps / Кадры живут в TUI_ROW_TEXT/TUI_ROW_STY (по записи на строку
# терминала) и сравниваются с TUI_LAST_TEXT/TUI_LAST_STY; изменённая строка
# выводится целиком. Ячейки читаются через tui::cell / tui::cell_style, а не
# через упразднённые посимвольные map'ы. Multibyte text needs a UTF-8 LC_CTYPE /
# Многобайтный текст требует UTF-8 LC_CTYPE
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
#                   TUI_COLS, TUI_LINES, TUI_ROW_TEXT, TUI_MODAL_TOP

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

# Row buffers / Построчные буферы.
#
# The frame used to live in cell maps (TUI_BUF["r,c"]): one put() wrote one map
# entry per character and render() walked thousands of keys per frame, which is
# what made the wizards feel sluggish. Rows are plain strings now, so a put() is
# two substring splices (C-level) and render() compares whole rows / Кадр раньше
# жил в посимвольных map'ах (TUI_BUF["r,c"]): put() писал по записи на символ, а
# render() обходил тысячи ключей за кадр — именно это делало визарды медленными.
# Теперь строки — обычные строки bash: put() — два сращивания подстрок (на
# уровне C), а render() сравнивает строки целиком.
#
# TUI_ROW_TEXT[r]  — текст строки (0-based), без правого дополнения
# TUI_ROW_STY[r]   — посимвольная палитра стилей той же длины (' ' = без стиля)
# TUI_LAST_TEXT/STY — снимок предыдущего кадра для diff
# TUI_ROW_DIRTY[r] — строка записана с прошлого кадра
# @global TUI_ROW_TEXT — Tui: row text buffer, 0-based (category: state)
# @global TUI_ROW_TEXT — Tui: построчный текстовый буфер (категория: state)
declare -ga TUI_ROW_TEXT=()
# @global TUI_ROW_STY — Tui: per-cell style palette chars (category: state)
# @global TUI_ROW_STY — Tui: посимвольные стили строк (категория: state)
declare -ga TUI_ROW_STY=()
# @global TUI_LAST_TEXT — Tui: previous frame rows (category: state)
# @global TUI_LAST_TEXT — Tui: строки предыдущего кадра (категория: state)
declare -ga TUI_LAST_TEXT=()
# @global TUI_LAST_STY — Tui: previous frame style rows (category: state)
# @global TUI_LAST_STY — Tui: стили строк предыдущего кадра (категория: state)
declare -ga TUI_LAST_STY=()
# @global TUI_ROW_DIRTY — Tui: rows written since last render (category: state)
# @global TUI_ROW_DIRTY — Tui: строки, записанные с прошлого рендера (категория: state)
declare -ga TUI_ROW_DIRTY=()
# Style palette: one shell-safe char per distinct SGR string. The chars must be
# glob-safe because render() finds a run with ${row%%[!$ch]*} / Палитра стилей:
# один безопасный символ на уникальную SGR-строку. Символы обязаны быть
# безопасными для glob, потому что render() ищет серию через ${row%%[!$ch]*}
declare -g TUI_PAL_CHARS='abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
# @global TUI_PAL_ID — Tui: SGR string to palette char (category: state)
# @global TUI_PAL_ID — Tui: соответствие SGR-строки символу палитры (категория: state)
declare -gA TUI_PAL_ID=()
# @global TUI_PAL — Tui: palette char to SGR string (category: state)
# @global TUI_PAL — Tui: соответствие символа палитры SGR-строке (категория: state)
declare -gA TUI_PAL=()
# Kept for source compatibility with older callers; no longer written by the
# engine. Use tui::cell / tui::cell_style to read cells / Оставлено для
# совместимости со старыми вызовами; движок больше сюда не пишет. Для чтения
# ячеек — tui::cell / tui::cell_style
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
# @global TUI_BUF_STYLE — Tui: legacy cell styles map, filled by tui::cells_snapshot
# @global TUI_BUF_STYLE — Tui: старая map стилей, заполняется tui::cells_snapshot
declare -gA TUI_BUF_STYLE=()
# @global TUI_LAST — Tui: legacy last-frame map, unused by the engine
# @global TUI_LAST — Tui: старая map прошлого кадра, движком не используется
declare -gA TUI_LAST=()
# @global TUI_LAST_STYLE — Tui: legacy last-frame styles, unused by the engine
# @global TUI_LAST_STYLE — Tui: старые стили прошлого кадра, не используются
declare -gA TUI_LAST_STYLE=()
# @global TUI_DIRTY — Tui: legacy dirty-cell map, unused by the engine
# @global TUI_DIRTY — Tui: старая map грязных ячеек, не используется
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
# @global TUI_MODAL_TOP — Tui: topmost modal name, "" when none (category: state)
# @global TUI_MODAL_TOP — Tui: имя верхней модалки, "" если нет (категория: state)
#   Read this instead of $(tui::modal::top) in a key loop: the command
#   substitution costs one fork per keypress / Читайте это вместо
#   $(tui::modal::top) в цикле клавиш: подстановка команды стоит форк на нажатие
declare -g TUI_MODAL_TOP=""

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
  TUI_LAST_TEXT=()
  TUI_LAST_STY=()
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
    TUI_ROW_TEXT=()
    TUI_ROW_STY=()
    TUI_LAST_TEXT=()
    TUI_LAST_STY=()
    TUI_ROW_DIRTY=()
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

# @private Cached tui::style for hot widgets / Кешированный tui::style для
# горячих виджетов. The first call for a given argument set forks once, later
# calls only read TUI_STYLES / Первый вызов с данными аргументами форкается один
# раз, дальше — только чтение TUI_STYLES
# @param $1 output variable name, $@ style words
# @example tui::__style_cached sel_style bold reverse cyan
tui::__style_cached() {
  local -n __tui_cs_out="$1"
  shift
  local __tui_cs_key="__cache_$*"
  if [[ -z "${TUI_STYLES[${__tui_cs_key}]+computed}" ]]; then
    TUI_STYLES["${__tui_cs_key}"]="$(tui::style "$@")"
  fi
  __tui_cs_out="${TUI_STYLES[${__tui_cs_key}]}"
  return 0
}

# Theme / Тема: реестр семантических слотов и состояний
# Theme: registry of semantic slots and states

# @global TUI_THEME — Tui: semantic style registry, key "slot,state" → style words (category: state)
# @global TUI_THEME — Tui: реестр семантических стилей, ключ «slot,state» → слова стиля (категория: state)
#
# Слот — роль (border, title, sel, ok, warn, err, …), состояние — норм/focus/disabled.
# A slot is a role (border, title, sel, ok, warn, err, …), a state is normal/focus/disabled.
# Чтение без форка: tui::theme::out VAR SLOT [STATE] кладёт SGR в nameref-переменную
# (кеш в TUI_STYLES, сбрасывается счётчиком TUI_THEME_EPOCH при смене темы).
# Fork-free read: tui::theme::out VAR SLOT [STATE] puts the SGR into a nameref
# variable (cached in TUI_STYLES, invalidated via TUI_THEME_EPOCH on theme change).
declare -gA TUI_THEME=()

# @global TUI_THEME_EPOCH — Tui: theme change counter, invalidates cached SGR (category: state)
# @global TUI_THEME_EPOCH — Tui: счётчик смен темы, инвалидирует кеш SGR (категория: state)
declare -g TUI_THEME_EPOCH=0

# @description Reset the theme to framework defaults (the styles that were
# @description Сбросить тему к значениям фреймворка (стили, которые были
#   hardcoded в виджетах до появления темы / зашиты в виджетах до темы).
#   Increments TUI_THEME_EPOCH so cached SGR strings are recomputed.
# @exit 0 always
tui::theme::reset() {
  TUI_THEME=(
    [border,normal]="bold magenta"
    [border,focus]="bold cyan"
    [border,disabled]="gray"
    [title,normal]="bold"
    [label,normal]="bold cyan"
    [sel,normal]="bold reverse cyan"
    [menu,normal]="bold magenta"
    [menu_sel,normal]="reverse"
    [modal,normal]="bold cyan"
    [cursor,normal]="reverse"
    [button,normal]="cyan"
    [button,focus]="bold reverse cyan"
    [button,disabled]="gray"
    [ok,normal]="green"
    [ok,sel]="reverse green"
    [warn,normal]="yellow"
    [err,normal]="red"
    [err,sel]="reverse red"
    [accent,normal]="cyan"
    [dim,normal]="gray"
    [bar,normal]="green"
    [thumb,normal]="cyan"
  )
  TUI_THEME_EPOCH=$(( TUI_THEME_EPOCH + 1 ))
  return 0
}

# @description Set a theme slot. $2 is a state (normal|focus|disabled) only when
# @description Установить слот темы. $2 — состояние (normal|focus|disabled) только если
#   it is exactly one of those words; otherwise the state is normal.
# @param $1 slot, $2 [state], $3.. style words / слова стиля
# @exit 0 always; invalidates the SGR cache via TUI_THEME_EPOCH
tui::theme::set() {
  local slot="${1:?tui::theme::set needs a slot}" state="normal"
  shift
  case "${1-}" in
    normal|focus|disabled) state="$1"; shift ;;
  esac
  # "$*" нельзя: в некоторых окружениях IFS начинается с '\n' и слова
  # склеивались бы переводом строки. Собираем через пробел вручную.
  # Can't use "$*": in some environments IFS starts with '\n' and words
  # would be joined with newlines. Join with spaces manually.
  local words="" w
  for w in "$@"; do
    words+="${words:+ }${w}"
  done
  if [[ -z "${words}" ]]; then
    unset 'TUI_THEME[${slot},${state}]'
  else
    TUI_THEME["${slot},${state}"]="${words}"
  fi
  TUI_THEME_EPOCH=$(( TUI_THEME_EPOCH + 1 ))
  return 0
}

# @description Resolve a theme slot+state to style words (fallback: slot,normal).
# @description Разрешить слот+состояние темы в слова стиля (fallback: slot,normal).
# @param $1 output variable, $2 slot, $3 [state]
tui::theme::__words() {
  local -n __tui_tw_out="$1"
  local slot="${2:?tui::theme::__words needs a slot}" state="${3:-normal}"
  __tui_tw_out="${TUI_THEME[${slot},${state}]:-${TUI_THEME[${slot},normal]:-}}"
  return 0
}

# @description Fork-free style lookup for draw loops: stores the SGR string of
# @description Поиск стиля без форка для циклов отрисовки: кладёт SGR-строку
#   slot+state into a nameref variable, cached per theme epoch.
# @param $1 output variable, $2 slot, $3 [state]
# @example tui::theme::out st sel
tui::theme::out() {
  local -n __tui_to_out="$1"
  local slot="${2:?tui::theme::out needs a slot}" state="${3:-normal}"
  local words key="theme_${TUI_THEME_EPOCH}_${slot}_${state}"
  # Локальные имена не должны совпадать с возможными целями nameref.
  # Local names must not collide with possible nameref targets.
  local __tui_to_words
  tui::theme::__words __tui_to_words "${slot}" "${state}"
  if [[ -z "${TUI_STYLES[${key}]+computed}" ]]; then
    # Локальный IFS: окружение (bs run, testframework) может не содержать
    # пробела; word splitting слов темы не должен зависеть от него.
    # Local IFS: environments (bs run, testframework) may lack a space;
    # the theme word splitting must not depend on it.
    local IFS=' '
    # shellcheck disable=SC2086
    TUI_STYLES["${key}"]="$(tui::style ${__tui_to_words})"
  fi
  __tui_to_out="${TUI_STYLES[${key}]}"
  return 0
}

# @description Print the SGR string of a theme slot+state (subshell; for
# @description Напечатать SGR-строку слота+состояния темы (субшелл; для
#   setup code, not draw loops — use tui::theme::out there).
# @param $1 slot, $2 [state]
# @stdout SGR sequence without \e[0m
tui::theme::get() {
  local words
  tui::theme::__words words "${1:?}" "${2:-normal}"
  # Локальный IFS — см. tui::theme::out. / Local IFS — see tui::theme::out.
  local IFS=' '
  # shellcheck disable=SC2086
  tui::style ${words}
  return 0
}

# @description Light-theme preset: darker accents for light terminals.
# @description Пресет светлой темы: тёмные акценты для светлых терминалов.
#   Экспериментально / Experimental.
# @exit 0 always
tui::theme::use::light() {
  TUI_THEME=(
    [border,normal]="blue"
    [border,focus]="bold blue"
    [border,disabled]="gray"
    [title,normal]="bold"
    [label,normal]="bold blue"
    [sel,normal]="bold reverse blue"
    [menu,normal]="bold blue"
    [menu_sel,normal]="reverse"
    [modal,normal]="bold blue"
    [cursor,normal]="reverse"
    [button,normal]="blue"
    [button,focus]="bold reverse blue"
    [button,disabled]="gray"
    [ok,normal]="green"
    [ok,sel]="reverse green"
    [warn,normal]="orange"
    [err,normal]="red"
    [err,sel]="reverse red"
    [accent,normal]="blue"
    [dim,normal]="gray"
    [bar,normal]="green"
    [thumb,normal]="blue"
  )
  TUI_THEME_EPOCH=$(( TUI_THEME_EPOCH + 1 ))
  return 0
}

# @description Switch theme preset: default (framework) or light.
# @description Переключить пресет темы: default (фреймворк) или light.
# @param $1 preset name
# @return 0 ok, 1 unknown preset
tui::theme::use() {
  case "${1:-default}" in
    default) tui::theme::reset ;;
    light)   tui::theme::use::light ;;
    *) return 1 ;;
  esac
  return 0
}

tui::theme::reset

# Screen buffer / Буфер экрана (double-buffer)

tui::buf::clear() {
  # Empty rows: render pads a row to TUI_COLS before emitting it, so there is
  # no need to allocate a full grid of spaces / Пустые строки: render дополняет
  # строку до TUI_COLS перед выводом, поэтому выделять сетку пробелов не нужно
  TUI_ROW_TEXT=()
  TUI_ROW_STY=()
  TUI_ROW_DIRTY=()
  # полный кадр: рендер обязан стереть старые клетки, которых нет в буфере
  # full frame: the render must erase old cells missing from the buffer
  TUI_FULL=1
}

# @description Read one cell of the frame (0-based row/col) / Прочитать одну
# ячейку кадра (строка и колонка с нуля). Replaces direct TUI_BUF["r,c"] reads /
# Замена прямого чтения TUI_BUF["r,c"]
# @param $1 row (0-based), $2 col (0-based)
# @stdout The character, or a space when the cell was never written
tui::cell_to() {
  local -n __tui_cell_out="$1"
  local -r rr="$2" cc="$3"
  local row="${TUI_ROW_TEXT[${rr}]:-}"
  if (( cc < 0 || cc >= ${#row} )); then
    __tui_cell_out=' '
  else
    __tui_cell_out="${row:${cc}:1}"
  fi
  return 0
}

tui::cell() {
  local __tui_cell_ch=""
  tui::cell_to __tui_cell_ch "$1" "$2"
  printf '%s' "${__tui_cell_ch}"
  return 0
}

# @description Read the SGR style of one cell (0-based) / Прочитать SGR-стиль
# ячейки (с нуля). Replaces TUI_BUF_STYLE["r,c"] / Замена TUI_BUF_STYLE["r,c"]
# @param $1 row (0-based), $2 col (0-based)
# @stdout SGR sequence, empty for an unstyled cell
tui::cell_style() {
  local -r rr="$1" cc="$2"
  local srow="${TUI_ROW_STY[${rr}]:-}"
  local ch=' '
  (( cc >= 0 && cc < ${#srow} )) && ch="${srow:${cc}:1}"
  [[ "${ch}" == ' ' ]] && return 0
  printf '%s' "${TUI_PAL[${ch}]:-}"
  return 0
}

# @description Fill the legacy cell maps TUI_BUF/TUI_BUF_STYLE from the row
# buffers / Заполнить старые посимвольные map TUI_BUF/TUI_BUF_STYLE из построчных
# буферов. Only for legacy callers and tests; costs one pass over the cells, so
# never call it in a draw loop / Только для старых вызовов и тестов; стоит один
# проход по ячейкам, поэтому в цикле отрисовки не вызывать
# @description List populated cells as "row,col" lines (0-based) / Вывести
# заполненные ячейки строками "строка,колонка" (с нуля). Replacement for
# iterating ${!TUI_BUF[@]} in legacy callers and tests / Замена обхода
# ${!TUI_BUF[@]} в старых вызовах и тестах. Not for draw loops / Не для циклов
# отрисовки
tui::cell_keys() {
  local -i rr cc
  local row
  for rr in "${!TUI_ROW_TEXT[@]}"; do
    row="${TUI_ROW_TEXT[${rr}]}"
    for (( cc = 0; cc < ${#row}; cc++ )); do
      printf '%s,%s\n' "${rr}" "${cc}"
    done
  done
  return 0
}

tui::cells_snapshot() {
  TUI_BUF=()
  TUI_BUF_STYLE=()
  local -i rr cc n
  local row srow ch
  for rr in "${!TUI_ROW_TEXT[@]}"; do
    row="${TUI_ROW_TEXT[${rr}]}"
    srow="${TUI_ROW_STY[${rr}]:-}"
    n=${#row}
    for (( cc = 0; cc < n; cc++ )); do
      TUI_BUF["${rr},${cc}"]="${row:${cc}:1}"
      (( cc < ${#srow} )) || continue
      ch="${srow:${cc}:1}"
      [[ "${ch}" == ' ' ]] || TUI_BUF_STYLE["${rr},${cc}"]="${TUI_PAL[${ch}]:-}"
    done
  done
  return 0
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
  TUI_ROW_TEXT=()
  TUI_ROW_STY=()
  TUI_ROW_DIRTY=()
  TUI_LAST_TEXT=()
  TUI_LAST_STY=()
  TUI_FULL=1
}

# @description Put a styled string at (r,c).
# @description Положить строку со стилем в (r,c).
# @param $1 row (1-based), $2 col, $3 text, $4 [style]
# @private Map an SGR string to its palette char without forking / Сопоставить
# SGR-строку символу палитры без форка. Space means "no style" / Пробел = «без
# стиля»
# @param $1 SGR string (possibly empty), $2 output variable name
tui::__style_char() {
  local -n __tui_sc_out="$2"
  local -r __tui_sc_st="$1"
  if [[ -z "${__tui_sc_st}" ]]; then
    __tui_sc_out=' '
    return 0
  fi
  if [[ -n "${TUI_PAL_ID[${__tui_sc_st}]:-}" ]]; then
    __tui_sc_out="${TUI_PAL_ID[${__tui_sc_st}]}"
    return 0
  fi
  local -i __tui_sc_n=${#TUI_PAL_ID[@]}
  if (( __tui_sc_n >= ${#TUI_PAL_CHARS} )); then
    # More distinct styles than palette chars: fall back to no style rather
    # than corrupting the row. A wizard uses about a dozen / Статистик стилей
    # больше, чем символов палитры: показываем без стиля, а не портим строку.
    # Визард использует около десятка
    __tui_sc_out=' '
    return 0
  fi
  __tui_sc_out="${TUI_PAL_CHARS:${__tui_sc_n}:1}"
  TUI_PAL_ID["${__tui_sc_st}"]="${__tui_sc_out}"
  TUI_PAL["${__tui_sc_out}"]="${__tui_sc_st}"
  return 0
}

# @description Put a styled string at (r,c).
# @description Положить строку со стилем в (r,c).
#   Hot path, row edition: two substring splices per call instead of one
#   associative-array write per character. The unstyled case (most puts in a
#   wizard) needs no palette lookup at all / Горячий путь, построчный вариант:
#   два сращивания подстрок на вызов вместо записи в ассоциативный массив на
#   каждый символ. Нестилизованный случай (большинство вызовов) вообще не
#   трогает палитру
# @param $1 row (1-based), $2 col, $3 text, $4 [style]
# Hot-path scratch variables, declared once at module level. `local` costs one
# statement per variable per call, and on the reference box a statement is
# ~8 µs while a function call is ~75 µs, so the per-character widgets avoid both
# / Рабочие переменные горячего пути, объявлены один раз на модуль. `local` —
# это оператор на переменную за вызов, а на эталонной машине оператор стоит
# ~8 мкс, вызов функции — ~75 мкс, поэтому посимвольные виджеты избегают и того,
# и другого. Not recursive: tui::put never calls itself or a helper that uses
# these names / Нерекурсивно: tui::put не вызывает себя и помощники с этими именами
declare -g __tui_put_text __tui_put_row __tui_put_srow __tui_put_st __tui_put_ch
declare -gi __tui_put_rr __tui_put_cc __tui_put_len
# Reusable run of spaces: padding and unstyled style-rows slice it instead of
# calling printf / Запас пробелов: дополнение и нестилизованные строки стилей
# режут его вместо вызова printf
declare -g TUI_SPACES=""
printf -v TUI_SPACES '%*s' 512 ''

tui::put() {
  __tui_put_rr=$(( $1 - 1 ))
  __tui_put_cc=$(( $2 - 1 ))
  (( __tui_put_rr < 0 || __tui_put_rr >= TUI_LINES )) && return 0
  if (( __tui_put_cc < 0 )); then
    # Clip text starting left of the screen instead of dropping the whole put:
    # widgets centre short labels on narrow terminals / Обрезаем текст,
    # начинающийся левее экрана, а не выбрасываем весь вызов: виджеты центрируют
    # короткие подписи на узких терминалах
    __tui_put_text="${3:$(( -__tui_put_cc ))}"
    __tui_put_cc=0
  else
    __tui_put_text="$3"
  fi
  __tui_put_len=${#__tui_put_text}
  (( __tui_put_cc + __tui_put_len > TUI_COLS )) && __tui_put_len=$(( TUI_COLS - __tui_put_cc ))
  (( __tui_put_len <= 0 )) && return 0
  __tui_put_text="${3:0:${__tui_put_len}}"

  __tui_put_row="${TUI_ROW_TEXT[__tui_put_rr]:-}"
  __tui_put_srow="${TUI_ROW_STY[__tui_put_rr]:-}"

  # Style run first: the fresh-row fast path needs it too / Серию стиля считаем
  # заранее: быстрый путь пустой строки тоже её использует
  __tui_put_st="${TUI_SPACES:0:${__tui_put_len}}"
  if [[ -n "${4-}" ]]; then
    # Inline palette lookup: a helper call would cost ~75 µs per put /
    # Палитра инлайн: вызов помощника стоил бы ~75 мкс за put
    __tui_put_ch="${TUI_PAL_ID[$4]:-}"
    if [[ -z "${__tui_put_ch}" ]]; then
      if (( ${#TUI_PAL_ID[@]} < ${#TUI_PAL_CHARS} )); then
        __tui_put_ch="${TUI_PAL_CHARS:${#TUI_PAL_ID[@]}:1}"
        TUI_PAL_ID["$4"]="${__tui_put_ch}"
        TUI_PAL["${__tui_put_ch}"]="$4"
      else
        __tui_put_ch=' '
      fi
    fi
    [[ "${__tui_put_ch}" == ' ' ]] || __tui_put_st="${__tui_put_st// /${__tui_put_ch}}"
  fi

  if [[ -z "${__tui_put_row}" ]]; then
    # Fresh row (the common case right after buf::clear): two concatenations,
    # no substring splicing / Новая строка (обычный случай после buf::clear):
    # две конкатенации, никаких сращиваний подстрок
    TUI_ROW_TEXT[__tui_put_rr]="${TUI_SPACES:0:${__tui_put_cc}}${__tui_put_text}"
    TUI_ROW_STY[__tui_put_rr]="${TUI_SPACES:0:${__tui_put_cc}}${__tui_put_st}"
    TUI_ROW_DIRTY[__tui_put_rr]=1
    return 0
  fi

  if (( ${#__tui_put_row} < __tui_put_cc )); then
    # Pad up to the target column; a space means "no style" in both rows /
    # Дополняем до нужной колонки; пробел означает «без стиля» в обеих строках
    __tui_put_row+="${TUI_SPACES:0:$(( __tui_put_cc - ${#__tui_put_row} ))}"
    __tui_put_srow+="${TUI_SPACES:0:$(( __tui_put_cc - ${#__tui_put_srow} ))}"
  fi
  TUI_ROW_TEXT[__tui_put_rr]="${__tui_put_row:0:${__tui_put_cc}}${__tui_put_text}${__tui_put_row:$(( __tui_put_cc + __tui_put_len ))}"

  # Unstyled text clears any previous style: the run computed above is plain
  # spaces / Нестилизованный текст снимает прошлый стиль: серия, посчитанная
  # выше, — просто пробелы
  TUI_ROW_STY[__tui_put_rr]="${__tui_put_srow:0:${__tui_put_cc}}${__tui_put_st}${__tui_put_srow:$(( __tui_put_cc + __tui_put_len ))}"
  TUI_ROW_DIRTY[__tui_put_rr]=1
  return 0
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
  tui::__trace "tui::render full=${TUI_FULL} rows=${#TUI_ROW_TEXT[@]} last=${#TUI_LAST_TEXT[@]} dirty=${#TUI_ROW_DIRTY[@]} modals=${#TUI_MODAL_STACK[@]}"
  # Output is accumulated in an array and printed once. Appending to a
  # string with += in a 6000-cell frame re-copies the whole prefix each
  # time (O(n²)); the array keeps each write O(1). Same bytes, ~2-3x less
  # time on a full-screen repaint.
  # Вывод копится в массиве и печатается один раз: `out+=` на кадре из
  # 6000 клеток каждый раз копирует весь префикс (O(n²)); массив даёт O(1)
  # на запись. Байты те же, полный кадр в 2-3 раза быстрее.
  local new old newst oldst cur_style=""
  local -a out=()
  local -i rr rr1
  for (( rr = 0; rr < TUI_LINES; rr++ )); do
    rr1=$(( rr + 1 ))
    # Damage redraw: only rows written since the previous frame / Только строки,
    # записанные с прошлого кадра
    if (( TUI_FULL == 0 )) && [[ -z "${TUI_ROW_DIRTY[${rr}]:-}" ]]; then
      continue
    fi
    new="${TUI_ROW_TEXT[${rr}]:-}"
    newst="${TUI_ROW_STY[${rr}]:-}"
    old="${TUI_LAST_TEXT[${rr}]:-}"
    oldst="${TUI_LAST_STY[${rr}]:-}"
    # Compare before touching the snapshot: unchanged rows cost two string
    # comparisons, not two array writes / Сначала сравниваем, потом пишем снимок:
    # неизменная строка стоит два сравнения, а не две записи в массив
    [[ "${new}" == "${old}" && "${newst}" == "${oldst}" ]] && continue
    TUI_LAST_TEXT[${rr}]="${new}"
    TUI_LAST_STY[${rr}]="${newst}"

    # Pad to the full width: this is also what erases cells that disappeared
    # from the previous frame / Дополняем до полной ширины: заодно стираются
    # клетки, исчезнувшие из прошлого кадра
    if (( ${#new} < TUI_COLS )); then
      local pad=""
      printf -v pad '%*s' $(( TUI_COLS - ${#new} )) ''
      new="${new}${pad}"
      newst="${newst}${pad}"
    fi
    out+=($'\e['"${rr1};1H")
    if [[ -z "${newst// }" ]]; then
      # Fast path: the whole row is unstyled / Быстрый путь: строка без стилей
      if [[ -n "${cur_style}" ]]; then
        out+=($'\e[0m')
        cur_style=""
      fi
      out+=("${new}")
      continue
    fi
    # Walk style runs, not cells: ${row%%[!$ch]*} is the leading run of one
    # palette char, so a row with three spans costs three iterations / Идём по
    # сериям стиля, а не по клеткам: ${row%%[!$ch]*} — ведущая серия одного
    # символа палитры, поэтому строка с тремя участками стоит три итерации
    local rest_st="${newst}" rest_tx="${new}" ch run seg st
    local -i sl
    while [[ -n "${rest_st}" ]]; do
      ch="${rest_st:0:1}"
      run="${rest_st%%[!${ch}]*}"
      [[ -n "${run}" ]] || run="${ch}"
      sl=${#run}
      seg="${rest_tx:0:${sl}}"
      if [[ "${ch}" == ' ' ]]; then
        st=""
      else
        st="${TUI_PAL[${ch}]:-}"
      fi
      if [[ "${st}" != "${cur_style}" ]]; then
        out+=($'\e[0m'"${st}")
        cur_style="${st}"
      fi
      out+=("${seg}")
      rest_st="${rest_st:${sl}}"
      rest_tx="${rest_tx:${sl}}"
    done
  done
  TUI_ROW_DIRTY=()
  TUI_FULL=0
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

# @description Read one key (raw mode), fill TUI_KEY/TUI_KEY_CHAR. Ctrl-D
#   (0x04) and a stdin EOF both report TUI_KEY="EOF" (the terminal EOF signal).
# @description Прочитать клавишу (raw-режим), заполнить TUI_KEY/TUI_KEY_CHAR.
#   Ctrl-D (0x04) и EOF stdin оба отдают TUI_KEY="EOF" (терминальный сигнал EOF).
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
    # `|| rc=$?` — не стиль, а корректность: под `set -e` (bs::strict) упавший
    # read убил бы шелл раньше, чем отработает логика повторов ниже, и пути
    # EOF/транзиентной ошибки стали бы мёртвым кодом (воспроизведено: FIFO-EOF
    # ронял мастер с rc=1 без записи «wizard exit» в журнале).
    # `|| rc=$?` is correctness, not style: under `set -e` (bs::strict) a failed
    # read would kill the shell before the retry logic below runs, making the
    # EOF / transient-error paths dead code (reproduced: FIFO EOF crashed the
    # wizard with rc=1 and no "wizard exit" journal line).
    rc=0
    IFS= read -r -s -n1 k || rc=$?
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
    # Ctrl-D — терминальный сигнал EOF. В raw-режиме байт 0x04 приходит
    # литералом (script(1) транслирует EOF своего stdin ровно в него); в
    # canonical-режиме его поглощает line discipline и read падает в rc!=0 —
    # путь повторов выше. Оба пути сходятся в TUI_KEY="EOF".
    # Ctrl-D is the terminal EOF signal. In raw mode the 0x04 byte arrives
    # literally (script(1) translates its stdin EOF into exactly this byte);
    # in canonical mode the line discipline consumes it and read fails with
    # rc!=0 — the retry path above. Both converge on TUI_KEY="EOF".
    $'\x04')  TUI_KEY="EOF" ;;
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
#   Позиция лейбла ($7 labelpos): left (default — верхняя рамка от колонки +2,
#   байт-в-байт старое поведение) / center (по центру верхней рамки) /
#   right (у правого края верхней рамки) / bottom (нижняя рамка, от колонки +2).
#   $8 — явный SGR-стиль лейбла; пусто — лейбл наследует стиль рамки ($6).
#   $9 — вариант рамки только для этого box'а (rounded/single/double/dashed/
#   thick/none, как tui::border::set); пусто — текущие глобалы TUI_BORDER_*.
#   Вариант не мутирует глобалы, box'ы можно вкладывать; неизвестный вариант
#   игнорируется (рисует текущей рамкой). Без заголовка labelpos игнорируется.
#   Label position: left/center/right/bottom; $8 explicit label SGR (empty:
#   inherits the box style); $9 per-box border variant (globals are never
#   mutated; unknown variant is ignored). Title is inline: the line is unbroken.
# @param $1 row, $2 col, $3 width, $4 height, $5 [title], $6 [style],
#   $7 [labelpos], $8 [label style], $9 [border variant]
tui::box() {
  local -r r="$1" c="$2" w="$3" h="$4" title="${5-}" style="${6-}"
  local -r labelpos="${7:-left}" label_style="${8-}" variant="${9-}"
  local -i i blocklen=0 lput=0 avail leftH rightH
  local top shown_title="" label_block="" __box_rep
  # Символы рамки: вариант подменяет их в локалах, глобалы TUI_BORDER_* не
  # трогаем — вложенные и соседние box'ы не влияют друг на друга, без субшеллов.
  # Border chars: a variant swaps them in locals; TUI_BORDER_* globals are never
  # mutated, so nested and neighbouring boxes do not interfere, fork-free
  local tl="${TUI_BORDER_TL}" tr="${TUI_BORDER_TR}"
  local bl="${TUI_BORDER_BL}" br="${TUI_BORDER_BR}"
  local bh="${TUI_BORDER_H}" bv="${TUI_BORDER_V}"
  case "${variant}" in
    ""|rounded) ;;
    single)  tl="┌" tr="┐" bl="└" br="┘" bh="─" bv="│" ;;
    double)  tl="╔" tr="╗" bl="╚" br="╝" bh="═" bv="║" ;;
    dashed)  tl="┌" tr="┐" bl="└" br="┘" bh="┄" bv="┆" ;;
    thick)   tl="┏" tr="┓" bl="┗" br="┛" bh="━" bv="┃" ;;
    none)    tl="─" tr="─" bl="─" br="─" bh="─" bv="│" ;;
    *)       ;; # неизвестный вариант — текущая рамка / unknown: keep current border
  esac
  # Лейбл: блок « текст » (пробелы по краям входят в блок) и его 1-основная
  # колонка-старт lput. Длинный заголовок обрезаем по прежнему правилу w-5,
  # тогда blocklen <= w-3 и все заполнители любой позиции остаются >= 0.
  # Label: " text " block (edge spaces included) and its 1-based start column
  # lput. Long titles are clamped by the usual w-5 rule, so blocklen <= w-3 and
  # every filler of any position stays >= 0
  if is::not_empty "${title}"; then
    shown_title="${title}"
    avail=$(( w - 5 ))
    (( avail < 0 )) && avail=0
    (( ${#title} > avail )) && shown_title="${title:0:${avail}}"
    # Крошечный box: обрезок пуст — лейбла нет, кроме legacy-left (как раньше)
    # Tiny box: empty truncation means no label (except legacy-left, as before)
    if is::not_empty "${shown_title}" || [[ "${labelpos}" == "left" ]]; then
      label_block=" ${shown_title} "
      blocklen=${#label_block}
      lput=$(( c + 2 ))
      case "${labelpos}" in
        center) lput=$(( c + 1 + ( w - 2 - blocklen ) / 2 )) ;;
        right)  lput=$(( c + w - 2 - blocklen )) ;;
      esac
    fi
  fi
  top="${tl}"
  if [[ -n "${label_block}" && "${labelpos}" != "bottom" ]]; then
    # Заполнители: left — 1 символ (как раньше), center — симметрично,
    # right — 1 символ перед правым углом
    # Fillers: one char on the left (as before), symmetric for center, one for right
    case "${labelpos}" in
      center) leftH=$(( ( w - 2 - blocklen ) / 2 )) ;;
      right)  leftH=$(( w - 3 - blocklen )) ;;
      *)      leftH=1 ;;
    esac
    (( leftH < 0 )) && leftH=0
    rightH=$(( w - 2 - leftH - blocklen ))
    (( rightH < 0 )) && rightH=0
    tui::__repeat "${bh}" "${leftH}" __box_rep
    top+="${__box_rep}${label_block}"
    tui::__repeat "${bh}" "${rightH}" __box_rep
    top+="${__box_rep}"
  else
    # без лейбла — сплошная линия / no label: solid line
    tui::__repeat "${bh}" "$(( w - 2 ))" __box_rep
    top+="${__box_rep}"
  fi
  top+="${tr}"
  tui::put "${r}" "${c}" "${top}" "${style}"
  # Явный стиль лейбла: перекладываем его клетки после отрисовки рамки.
  # put инлайн-смотрит палитру и перезаписывает SGR только этих клеток.
  # Explicit label style: overwrite its cells after the frame is drawn; put
  # looks the palette up inline and rewrites only these cells' SGR run
  if [[ -n "${label_style}" && -n "${label_block}" && "${labelpos}" != "bottom" ]]; then
    tui::put "${r}" "${lput}" "${label_block}" "${label_style}"
  fi
  # Side borders without two put() calls per row. A wizard box is ~34 rows, and
  # two calls each used to cost more than everything else in the frame together.
  # The empty-row case (the usual one right after buf::clear) reuses one
  # prebuilt template per box / Боковые границы без двух вызовов put() на строку.
  # В рамке визарда ~34 строки, и два вызова на каждую раньше стоили больше, чем
  # всё остальное в кадре вместе взятое. Пустая строка (обычный случай сразу
  # после buf::clear) использует готовый шаблон
  local -i cc0=$(( c - 1 )) rc0=$(( c + w - 2 ))
  local sch=' '
  if [[ -n "${style}" ]]; then
    sch="${TUI_PAL_ID[${style}]:-}"
    if [[ -z "${sch}" ]]; then
      tui::__style_char "${style}" sch
    fi
  fi
  local side_text side_sty
  side_text="${TUI_SPACES:0:${cc0}}${bv}${TUI_SPACES:0:$(( rc0 - cc0 - 1 ))}${bv}"
  side_sty="${TUI_SPACES:0:${cc0}}${sch}${TUI_SPACES:0:$(( rc0 - cc0 - 1 ))}${sch}"
  local row srow
  for (( i = 1; i < h - 1; i++ )); do
    __tui_put_rr=$(( r + i - 1 ))
    (( __tui_put_rr < 0 || __tui_put_rr >= TUI_LINES )) && continue
    row="${TUI_ROW_TEXT[__tui_put_rr]:-}"
    srow="${TUI_ROW_STY[__tui_put_rr]:-}"
    if [[ -z "${row}" && -z "${srow}" ]]; then
      TUI_ROW_TEXT[__tui_put_rr]="${side_text}"
      TUI_ROW_STY[__tui_put_rr]="${side_sty}"
    else
      (( ${#row} < rc0 + 1 )) && row+="${TUI_SPACES:0:$(( rc0 + 1 - ${#row} ))}"
      (( ${#srow} < rc0 + 1 )) && srow+="${TUI_SPACES:0:$(( rc0 + 1 - ${#srow} ))}"
      TUI_ROW_TEXT[__tui_put_rr]="${row:0:${cc0}}${bv}${row:$(( cc0 + 1 )):$(( rc0 - cc0 - 1 ))}${bv}${row:$(( rc0 + 1 ))}"
      TUI_ROW_STY[__tui_put_rr]="${srow:0:${cc0}}${sch}${srow:$(( cc0 + 1 )):$(( rc0 - cc0 - 1 ))}${sch}${srow:$(( rc0 + 1 ))}"
    fi
    TUI_ROW_DIRTY[__tui_put_rr]=1
  done
  tui::__repeat "${bh}" "$(( w - 2 ))" __box_rep
  tui::put "$(( r + h - 1 ))" "${c}" "${bl}${__box_rep}${br}" "${style}"
  # Лейбл на нижней рамке: врезается поверх сплошной линии тем же правилом,
  # что и верхний (блок от колонки +2); стиль — явный $8 либо стиль рамки.
  # Bottom-frame label: cut into the solid line with the same rule as the top
  # one (block from column +2); style is the explicit $8 or the box style
  if [[ -n "${label_block}" && "${labelpos}" == "bottom" ]]; then
    tui::put "$(( r + h - 1 ))" "$(( c + 2 ))" "${label_block}" "${label_style:-${style}}"
  fi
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
  tui::theme::out st thumb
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
  tui::theme::out sel_style sel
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
  local ch=""
  tui::cell_to ch "$(( r - 1 ))" "$(( cur_x - 1 ))"
  local __tui_input_cur_style=""
  tui::theme::out __tui_input_cur_style cursor
  tui::put "${r}" "$(( cur_x ))" "${ch}" "${__tui_input_cur_style}"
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
  tui::theme::out box_style modal
  tui::box "${by}" "${bx}" "${w}" "${h}" "${title}" "${box_style}"
  tui::put "$(( by + 2 ))" "$(( bx + 2 ))" "${message:0:$(( w - 4 ))}"
  local yes_st no_st
  if (( sel == 0 )); then
    tui::theme::out yes_st ok sel
    no_st=""
  else
    yes_st=""
    tui::theme::out no_st err sel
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
  tui::theme::out bar_style bar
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
  tui::theme::out box_style menu
  tui::box "${r}" "${c}" "${cw}" "${ch}" "${title}" "${box_style}"
  local -i i
  for (( i = 0; i < h; i++ )); do
    if (( i == sel )); then
      local __tui_menu_sel_style=""
      tui::theme::out __tui_menu_sel_style menu_sel
      tui::put "$(( r + 1 + i ))" "$(( c + 2 ))" "▸ ${arr[${i}]}" "${__tui_menu_sel_style}"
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
  TUI_MODAL_TOP="${1}"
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
  if (( ${#TUI_MODAL_STACK[@]} > 0 )); then
    TUI_MODAL_TOP="${TUI_MODAL_STACK[-1]}"
  else
    TUI_MODAL_TOP=""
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