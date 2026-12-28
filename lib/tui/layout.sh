#!/usr/bin/env bs
# shellcheck shell=bash
# lib/tui/layout.sh — integer-only geometry math for TUI frames
# lib/tui/layout.sh — целочисленная геометрия TUI-фреймов

# @depends lib/tui/tui
# @tier core
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], arithmetic command (( )), nameref / needs bash constructs: double-bracket [[ ]], arithmetic command (( )), nameref

# Source Guard
bs::guard "LIB_TUI_LAYOUT" || return 0

# Dependencies
bs::source_relative "tui.sh"

# Layout math / Математика раскладки
#
# Frame convention / Соглашение о фрейме: строка «R C W H» —
# row, column, width, height / строка, колонка, ширина, высота;
# non-negative integers only, no subshells, no floats.
# Only non-negative integers, без субшеллов и чисел с плавающей точкой.
# All results are written to a nameref variable.
# Все результаты пишутся в переменную-сылку (nameref).

# @description Clamp an integer value into [MIN, MAX].
# @description Ограничить целое значение диапазоном [MIN, MAX].
# @param $1 output variable, $2 value, $3 min, $4 max / выходная переменная, значение, минимум, максимум
# @example tui::layout::clamp v 17 0 12   # v=12
tui::layout::clamp() {
  local -n __tl_clamp_out="$1"
  local -i val="$2" lo="$3" hi="$4"
  (( val < lo )) && val="$lo"
  (( val > hi )) && val="$hi"
  __tl_clamp_out="${val}"
  return 0
}

# @description Content region inside a one-cell border of a frame.
# @description Область содержимого внутри одноячейечной рамки фрейма.
#   «R C W H» → «R+1 C+1 W-2 H-2» (floored at zero).
# @param $1 output variable, $2 frame «R C W H»
# @example tui::layout::inner body "0 0 40 10"   # body="1 1 38 8"
tui::layout::inner() {
  local -n __tl_inner_out="$1"
  local -i r c w h
  IFS=' ' read -r r c w h <<< "${2:?tui::layout::inner needs a frame}"
  (( w -= 2 )) && (( w >= 0 )) || w=0
  (( h -= 2 )) && (( h >= 0 )) || h=0
  __tl_inner_out="$(( r + 1 )) $(( c + 1 )) ${w} ${h}"
  return 0
}

# @description Place a WxH box at one of nine positions inside a frame.
# @description Разместить бокс WxH на одной из девяти позиций фрейма.
#   Positions / Позиции: tl tc tr cl cc cr bl bc br
#   (top/middle/bottom × left/center/right). MARGIN is added to the
#   offset from each touched edge / Отступ прибавляется к каждому
#   задетому краю. Result frame is clamped inside the parent.
# @param $1 output variable, $2 parent frame «R C W H», $3 position, $4 box width, $5 box height, [$6 margin]
# @example tui::layout::anchor f "0 0 80 24" br 20 5 1   # bottom-right 20x5, 1-cell margin
tui::layout::anchor() {
  local -n __tl_anchor_out="$1"
  local -i pr pc pw ph
  IFS=' ' read -r pr pc pw ph <<< "${2:?tui::layout::anchor needs a frame}"
  local pos="${3:?tui::layout::anchor needs a position}"
  local -i bw="$4" bh="$5" margin="${6:-0}"
  local -i r c
  case "${pos}" in
    tl) r="$(( pr + margin ))";        c="$(( pc + margin ))" ;;
    tc) r="$(( pr + margin ))";        c="$(( pc + ( pw - bw ) / 2 ))" ;;
    tr) r="$(( pr + margin ))";        c="$(( pc + pw - bw - margin ))" ;;
    cl) r="$(( pr + ( ph - bh ) / 2 ))"; c="$(( pc + margin ))" ;;
    cc) r="$(( pr + ( ph - bh ) / 2 ))"; c="$(( pc + ( pw - bw ) / 2 ))" ;;
    cr) r="$(( pr + ( ph - bh ) / 2 ))"; c="$(( pc + pw - bw - margin ))" ;;
    bl) r="$(( pr + ph - bh - margin ))"; c="$(( pc + margin ))" ;;
    bc) r="$(( pr + ph - bh - margin ))"; c="$(( pc + ( pw - bw ) / 2 ))" ;;
    br) r="$(( pr + ph - bh - margin ))"; c="$(( pc + pw - bw - margin ))" ;;
    *) return 1 ;;
  esac
  __tl_anchor_out="${r} ${c} ${bw} ${bh}"
  return 0
}

# @description Split a total length into N integer parts by a ratio spec.
# @description Разбить длину на N целых частей по спеке отношений.
#   RATIO is «w1:w2[:w3…]» (positive integers); GAP cells are removed
#   between parts. The remainder of integer division goes to the first
#   parts. If the total is smaller than N, the first parts get one cell.
# @param $1 output variable, $2 ratio spec, $3 total, [$4 gap]
# @stdout space-separated sizes / размеры через пробел
# @example tui::layout::split s "1:2" 10   # s="3 7"
# @example tui::layout::split s "1:1" 5 1  # s="2 2"
tui::layout::split() {
  local -n __tl_split_out="$1"
  local ratio="${2:?tui::layout::split needs a ratio}"
  local -i total="$3" gap="${4:-0}"
  # Локальный IFS: split не должен зависеть от внешнего IFS.
  # Local IFS: split must not depend on the ambient IFS.
  local IFS=' '
  # shellcheck disable=SC2268
  local -a parts=(${ratio//:/ })
  local -i n="${#parts[@]}"
  (( n == 0 )) && { __tl_split_out=""; return 1; }
  local -i i avail="$(( total - gap * ( n - 1 ) ))" sum=0 w
  (( avail < 0 )) && avail=0
  local -a __tl_split_sizes=()
  if (( avail < n )); then
    for (( i = 0; i < n; i++ )); do
      (( i < avail )) && __tl_split_sizes+=(1) || __tl_split_sizes+=(0)
    done
  else
    local -i wsum=0
    for w in "${parts[@]}"; do
      (( w < 1 )) && w=1
      wsum+=w
    done
    for (( i = 0; i < n; i++ )); do
      (( parts[i] < 1 )) && parts[i]=1
      __tl_split_sizes+=( $(( avail * parts[i] / wsum )) )
      (( sum += __tl_split_sizes[i] ))
    done
    # Remainder to the first parts / Остаток — первым частям
    for (( i = 0; sum < avail; i = ( i + 1 ) % n )); do
      __tl_split_sizes[i]=$(( __tl_split_sizes[i] + 1 ))
      (( ++sum ))
    done
  fi
  local out=""
  for w in "${__tl_split_sizes[@]}"; do
    out+="${out:+ }${w}"
  done
  __tl_split_out="${out}"
  return 0
}

# @description Frame of one pane of a vertical or horizontal split.
# @description Фрейм одной панели вертикального или горизонтального сплита.
#   Splits the parent along the axis by the ratio spec and returns the
#   frame of pane INDEX. GAP cells go between panes.
# @param $1 output variable, $2 parent frame «R C W H», $3 ratio, $4 gap, $5 pane index, $6 axis (v|h)
# @example tui::layout::pane f "0 0 80 24" "1:2" 0 0 v   # top pane, 1/3 height
tui::layout::pane() {
  local -n __tl_pane_out="$1"
  local -i pr pc pw ph gap="${4:-0}" index="$5"
  local axis="${6:-v}"
  IFS=' ' read -r pr pc pw ph <<< "${2:?tui::layout::pane needs a frame}"
  local sizes
  local -i total_len
  if [[ "${axis}" == v ]]; then total_len="${ph}"; else total_len="${pw}"; fi
  tui::layout::split sizes "${3:?}" "${total_len}" "${gap}"
  local -i i off=0 sz
  local IFS=' '
  # shellcheck disable=SC2206
  local -a s=(${sizes})
  (( index < 0 || index >= ${#s[@]} )) && return 1
  for (( i = 0; i <= index; i++ )); do
    (( i == index )) || (( off += s[i] + gap ))
    sz="${s[i]}"
  done
  if [[ "${axis}" == v ]]; then
    __tl_pane_out="$(( pr + off )) ${pc} ${pw} ${sz}"
  else
    __tl_pane_out="${pr} $(( pc + off )) ${sz} ${ph}"
  fi
  return 0
}

# @description Fit a frame into the screen (defaults: TUI_LINES/TUI_COLS).
# @description Вписать фрейм в экран (по умолчанию: TUI_LINES/TUI_COLS).
#   Width/height are capped at the screen size; the position is clamped
#   so the frame stays fully visible. Useful on resize.
# @param $1 output variable, $2 frame «R C W H», [$3 rows], [$4 cols]
# @example tui::layout::fit f "20 70 30 10"   # into 80x24
tui::layout::fit() {
  local -n __tl_fit_out="$1"
  local -i r c w h
  IFS=' ' read -r r c w h <<< "${2:?tui::layout::fit needs a frame}"
  local -i rows="${3:-${TUI_LINES}}" cols="${4:-${TUI_COLS}}"
  (( w > cols )) && w="${cols}"
  (( h > rows )) && h="${rows}"
  (( r < 0 )) && r=0
  (( c < 0 )) && c=0
  (( r > rows - h )) && r="$(( rows - h ))"
  (( c > cols - w )) && c="$(( cols - w ))"
  __tl_fit_out="${r} ${c} ${w} ${h}"
  return 0
}