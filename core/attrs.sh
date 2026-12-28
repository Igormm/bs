#!/bin/sh
# shellcheck shell=sh
# @shell posix — валидный POSIX sh: case, подстановки параметров, while/read; без [[ ]], массивов и ${x^^} / valid POSIX sh: case, parameter expansions, while/read; no [[ ]], arrays or ${x^^}
# @tier core — builtins only; works everywhere
#
# core/attrs.sh — канонический реестр @-атрибутов и их парсеры
# core/attrs.sh — the canonical @-attribute registry and its parsers
#
# ЗАЧЕМ / WHY
#   @-атрибуты (# @shell, # @tier, # @depends, # @optdeps, @var-блоки, DocBlock-теги)
#   были распылены по пяти читателям: pre-kernel их читают bootstrap/shell.sh
#   (@shell, @tier) и bootstrap/loader.sh (@depends) — до загрузки ядра; после
#   ядра — core/deps.sh (@optdeps), scripts/gen_var_schema.sh (14 ключей @var),
#   lib/data/langdoc.jq (DocBlock-теги). Здесь реестр собран в одном месте:
#   каждый атрибут инвентаря имеет reader, а `bs attrs FILE` делает чтение
#   наблюдаемым. core/var.sh делегирует свой allowlist ключей сюда.
#   The @-attributes were scattered over five readers: pre-kernel,
#   bootstrap/shell.sh (@shell, @tier) and bootstrap/loader.sh (@depends) read them
#   before the kernel; after it — core/deps.sh (@optdeps),
#   scripts/gen_var_schema.sh (the 14 @var keys), lib/data/langdoc.jq (DocBlock
#   tags). Here the registry lives in one place: every inventoried attribute has a
#   reader, and `bs attrs FILE` makes the reading observable. core/var.sh delegates
#   its key allowlist here.
#
#   Формат строк-атрибутов едина во всём фреймворке: «# @ключ значение», колонка 0,
#   ровно один пробел после «#» (его же держат bs_shell_file_tier и gen_var_schema;
#   тест tests/unit/testattrsunit.sh сверяет pre-kernel зеркало с этим реестром).
#   The attribute-line format is uniform across the framework: «# @key value»,
#   column 0, exactly one space after «#» (the same format bs_shell_file_tier and
#   gen_var_schema hold; tests/unit/testattrsunit.sh checks the pre-kernel mirror
#   against this registry).
#
# Использование / Usage:
#   загружается ядром после core/prereq.sh (bs_guard делает повторный source
#   безопасным); standalone — после bootstrap/shell.sh и core/prereq.sh.
#   loaded by the kernel after core/prereq.sh (bs_guard makes a re-source safe);
#   standalone — after bootstrap/shell.sh and core/prereq.sh.

# @depends core/prereq

bs_guard ATTRS || return 0

# @global CORE_ATTRS_VERSION — Module version (category: module-flag)
# @global CORE_ATTRS_VERSION — Версия модуля (категория: module-flag)
# shellcheck disable=SC2034  # читают другие модули и тесты / read by other modules and tests
CORE_ATTRS_VERSION="1.0.0"

# Канонические списки ключей / The canonical key lists
#
# file — атрибуты заголовка файла; var — 14 ключей блока @var (allowlist
# gen_var_schema.sh и var.sh); marks — маркер блока @var и автономные
# аннотации переменных; func — теги DocBlock функции.
# file — the file-header attributes; var — the 14 keys of a @var block (the
# allowlist of gen_var_schema.sh and var.sh); marks — the @var block marker and
# the standalone variable annotations; func — the DocBlock tags of a function.

# @global __BS_ATTRS_FILE_KEYS — Attrs: canonical file-level keys (category: private)
# @global __BS_ATTRS_FILE_KEYS — Attrs: канонические ключи уровня файла (категория: private)
__BS_ATTRS_FILE_KEYS='shell tier depends optdeps version author'

# @global __BS_ATTRS_VAR_KEYS — Attrs: the 14 canonical @var spec keys (category: private)
# @global __BS_ATTRS_VAR_KEYS — Attrs: 14 канонических ключей спеки @var (категория: private)
__BS_ATTRS_VAR_KEYS='type ops scope visibility default range unit on_invalid on_change secret since deprecated owner description'

# @global __BS_ATTRS_VAR_MARKS — Attrs: the @var block marker plus standalone variable annotations (category: private)
# @global __BS_ATTRS_VAR_MARKS — Attrs: маркер блока @var и автономные аннотации переменных (категория: private)
__BS_ATTRS_VAR_MARKS='var global export'

# @global __BS_ATTRS_FUNC_KEYS — Attrs: canonical DocBlock tags (category: private)
# @global __BS_ATTRS_FUNC_KEYS — Attrs: канонические теги DocBlock (категория: private)
__BS_ATTRS_FUNC_KEYS='description param return returns stdout stderr example deprecated tier private contract function see stdin exit warning note sideeffect usage sets'

# Private helpers / Приватные вспомогательные функции

# @private
# @description Входит ли ключ в пробельно-разделённый список / Whether a key is in a space-separated list
# @param $1 key / ключ
# @param $2 list (keys через пробел / keys separated by spaces)
# @returns 0 in list / 1 not
bs_attrs__in_list() {
  [ -n "${1-}" ] || return 1
  case " ${2-} " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# @private
# @description Разобрать строку комментария «# @ключ значение».
# @description Split a «# @key value» comment line.
#   Устанавливает __bs_as_key и __bs_as_val; колонка 0, ровно один пробел после
#   «#» — формат всех readers реестра (bs_shell_file_tier, gen_var_schema).
#   Sets __bs_as_key and __bs_as_val; column 0, exactly one space after «#» —
#   the format of every registry reader (bs_shell_file_tier, gen_var_schema).
# @param $1 line / строка
# @returns 0 строка разобрана / line parsed; 1 не строка атрибута / not an attribute line
bs_attrs__split() {
  __bs_as_key=''
  __bs_as_val=''
  case ${1-} in
    '# '@*) ;;
    *) return 1 ;;
  esac
  __bs_as_r=${1#'# '@}
  case $__bs_as_r in
    *[!A-Za-z0-9_]*) __bs_as_key=${__bs_as_r%%[!A-Za-z0-9_]*} ;;
    *) __bs_as_key=$__bs_as_r ;;
  esac
  # Пустой ключ («# @», «# @ shell») — не строка атрибута / Empty key («# @», «# @ shell») is not an attribute line
  [ -n "$__bs_as_key" ] || return 1
  __bs_as_val=${__bs_as_r#"$__bs_as_key"}
  # Срезать ведущий пробелный прогон: ##[[:space:]]* съёл бы всю строку (самое
  # длинное совпадение), поэтому сначала отделяем прогон, потом его же и срезаем.
  # Trim the leading whitespace run: ##[[:space:]]* would eat the whole string
  # (longest match), so separate the run first, then trim exactly that run.
  __bs_as_ws=${__bs_as_val%%[![:space:]]*}
  __bs_as_val=${__bs_as_val#"$__bs_as_ws"}
  __bs_as_val=${__bs_as_val%"${__bs_as_val##*[![:space:]]}"}
  return 0
}

# @private
# @description Вывести «уровень<TAB>ключ» для каждого слова пробельного списка.
#   Разделение ручное: zsh не делит нераскрытые $var на слова (AGENTS §6),
#   поэтому for-in-${list} непригоден для всего posix-ядра.
# @description Print «level<TAB>key» for every word of a whitespace list.
#   Splitting is manual: zsh does not split unquoted $var into words (AGENTS §6),
#   so for-in-${list} is unfit for the whole posix kernel.
# @param $1 level / уровень
# @param $2 list / список
# @stdout строки «уровень<TAB>ключ» / «level<TAB>key» lines
bs_attrs__dump_level() {
  __bs_dl_r=" ${2-}"
  while :; do
    __bs_dl_ws=${__bs_dl_r%%[![:space:]]*}
    __bs_dl_r=${__bs_dl_r#"$__bs_dl_ws"}
    [ -n "$__bs_dl_r" ] || return 0
    __bs_dl_k=${__bs_dl_r%%[[:space:]]*}
    __bs_dl_r=${__bs_dl_r#"$__bs_dl_k"}
    printf '%s\t%s\n' "$1" "$__bs_dl_k"
  done
}

# Public API / Публичный API

# @description Известен ли атрибут (на любом уровне реестра).
# @description Whether an attribute key is known (at any registry level).
# @param $1 key / ключ
# @returns 0 известен / known; 1 неизвестен / unknown
bs_attrs_known() {
  bs_attrs_file_key_ok "$@" && return 0
  bs_attrs_var_key_ok "$@" && return 0
  bs_attrs_func_key_ok "$@" && return 0
  bs_attrs__in_list "${1-}" "$__BS_ATTRS_VAR_MARKS"
}

# @description Известен ли ключ уровня файла (shell, tier, depends, optdeps, version, author).
# @description Whether a file-level key is known (shell, tier, depends, optdeps, version, author).
# @param $1 key / ключ
# @returns 0 известен / known; 1 неизвестен / unknown
bs_attrs_file_key_ok() {
  bs_attrs__in_list "${1-}" "$__BS_ATTRS_FILE_KEYS"
}

# @description Известен ли ключ спеки @var (ровно 14; маркер var и global/export — не ключи спеки).
# @description Whether a @var spec key is known (exactly the 14; the var marker and global/export are not spec keys).
# @param $1 key / ключ
# @returns 0 известен / known; 1 неизвестен / unknown
bs_attrs_var_key_ok() {
  bs_attrs__in_list "${1-}" "$__BS_ATTRS_VAR_KEYS"
}

# @description Известен ли тег DocBlock функции (включая алиас returns к return).
# @description Whether a function DocBlock tag is known (including the returns alias of return).
# @param $1 key / ключ
# @returns 0 известен / known; 1 неизвестен / unknown
bs_attrs_func_key_ok() {
  bs_attrs__in_list "${1-}" "$__BS_ATTRS_FUNC_KEYS"
}

# @description Выгрузить реестр: уровень<TAB>ключ по строке, сгруппировано file/var/func.
# @description Dump the registry: LEVEL<TAB>KEY per line, grouped file/var/func.
# @stdout уровни и ключи реестра / the registry levels and keys
bs_attrs_dump() {
  # Порядок записи: file(6) + marks(3) + var(14) + func(20) = 43 строки.
  # Entry order: file(6) + marks(3) + var(14) + func(20) = 43 lines.
  bs_attrs__dump_level file "$__BS_ATTRS_FILE_KEYS"
  bs_attrs__dump_level var "$__BS_ATTRS_VAR_MARKS"
  bs_attrs__dump_level var "$__BS_ATTRS_VAR_KEYS"
  bs_attrs__dump_level func "$__BS_ATTRS_FUNC_KEYS"
  unset __bs_dl_r __bs_dl_ws __bs_dl_k
}

# @description Просканировать файл на строки-атрибуты.
# @description Scan a file for attribute lines.
# @param $1 file / файл
# @stdout строка<TAB>ключ<TAB>значение на каждую «# @ключ …» / line<TAB>key<TAB>value per «# @key …»
# @returns 0 ok; 1 файла нет / no such file
bs_attrs_scan() {
  __bs_sc_f=${1-}
  if [ -z "$__bs_sc_f" ] || [ ! -f "$__bs_sc_f" ]; then
    return 1
  fi
  __bs_sc_n=0
  while IFS= read -r __bs_sc_l || [ -n "$__bs_sc_l" ]; do
    __bs_sc_n=$((__bs_sc_n + 1))
    if bs_attrs__split "$__bs_sc_l"; then
      printf '%s\t%s\t%s\n' "$__bs_sc_n" "$__bs_as_key" "$__bs_as_val"
    fi
  done < "$__bs_sc_f"
  return 0
}

# @description Первое значение атрибута файла (зеркалит grep -m1 audit и @optdeps deps).
# @description The first value of a file attribute (mirrors the grep -m1 of audit and @optdeps of deps).
# @param $1 file / файл
# @param $2 key / ключ (только file-level / file-level keys only)
# @stdout значение (может быть пустым) / the value (may be empty)
# @returns 0 найдено / found; 1 не найдено / not found; 2 ключ пуст или не file-level / empty or non-file key
bs_attrs_file_attr() {
  __bs_fa_f=${1-}
  __bs_fa_k=${2-}
  [ -n "$__bs_fa_k" ] || return 2
  bs_attrs_file_key_ok "$__bs_fa_k" || return 2
  if [ -z "$__bs_fa_f" ] || [ ! -f "$__bs_fa_f" ]; then
    return 1
  fi
  while IFS= read -r __bs_fa_l || [ -n "$__bs_fa_l" ]; do
    if bs_attrs__split "$__bs_fa_l" && [ "$__bs_as_key" = "$__bs_fa_k" ]; then
      printf '%s\n' "$__bs_as_val"
      return 0
    fi
  done < "$__bs_fa_f"
  return 1
}

# @description Все атрибуты уровня файла в файле (в отличие от file_attr — все, а не первый).
# @description Every file-level attribute of a file (unlike file_attr — all, not just the first).
# @param $1 file / файл
# @stdout строка<TAB>ключ<TAB>значение для каждого атрибута файла / line<TAB>key<TAB>value per file attribute
# @returns 0 ok; 1 файла нет / no such file
bs_attrs_file_attrs() {
  __bs_fb_f=${1-}
  if [ -z "$__bs_fb_f" ] || [ ! -f "$__bs_fb_f" ]; then
    return 1
  fi
  __bs_fb_n=0
  while IFS= read -r __bs_fb_l || [ -n "$__bs_fb_l" ]; do
    __bs_fb_n=$((__bs_fb_n + 1))
    if bs_attrs__split "$__bs_fb_l" && bs_attrs_file_key_ok "$__bs_as_key"; then
      printf '%s\t%s\t%s\n' "$__bs_fb_n" "$__bs_as_key" "$__bs_as_val"
    fi
  done < "$__bs_fb_f"
  return 0
}

# @description Разобрать @var-блоки файла (семантика gen_var_schema.sh scan_file).
# @description Parse the @var blocks of a file (the scan_file semantics of gen_var_schema.sh).
# @param $1 file / файл
# @stdout имя<TAB>ключ=значение;… на каждый блок / name<TAB>key=value;… per block
# @returns 0 ok; 1 файла нет / no such file
bs_attrs_var_block() {
  __bs_vb_f=${1-}
  if [ -z "$__bs_vb_f" ] || [ ! -f "$__bs_vb_f" ]; then
    return 1
  fi
  __bs_vb_in=0
  __bs_vb_name=''
  __bs_vb_spec=''
  while IFS= read -r __bs_vb_l || [ -n "$__bs_vb_l" ]; do
    case $__bs_vb_l in
      '# @var '*)
        if [ "$__bs_vb_in" = 1 ]; then
          printf '%s\t%s\n' "$__bs_vb_name" "$__bs_vb_spec"
        fi
        __bs_vb_name=${__bs_vb_l#'# @var '}
        __bs_vb_name=${__bs_vb_name%% *}
        __bs_vb_spec=''
        __bs_vb_in=1
        ;;
      '# @'*)
        if [ "$__bs_vb_in" = 1 ]; then
          __bs_vb_body=${__bs_vb_l#'# @'}
          __bs_vb_key=${__bs_vb_body%% *}
          __bs_vb_val=${__bs_vb_body#* }
          [ "$__bs_vb_val" = "$__bs_vb_body" ] && __bs_vb_val=
          __bs_vb_spec="${__bs_vb_spec}${__bs_vb_spec:+;}${__bs_vb_key}=${__bs_vb_val}"
        fi
        ;;
      *)
        if [ "$__bs_vb_in" = 1 ]; then
          printf '%s\t%s\n' "$__bs_vb_name" "$__bs_vb_spec"
          __bs_vb_in=0
          __bs_vb_name=''
          __bs_vb_spec=''
        fi
        ;;
    esac
  done < "$__bs_vb_f"
  if [ "$__bs_vb_in" = 1 ]; then
    printf '%s\t%s\n' "$__bs_vb_name" "$__bs_vb_spec"
  fi
  return 0
}

# @description Теги DocBlock по функциям (семантика накопления langdoc.jq: строки
#   «# @ключ …» копятся, пустая строка и код сбрасывают; определение функции
#   выгружает накопленное под своим именем).
# @description The DocBlock tags per function (the accumulation semantics of
#   langdoc.jq: «# @key …» lines accumulate, a blank line and code reset; a
#   function definition flushes what accumulated under its name).
# @param $1 file / файл
# @stdout функция<TAB>тег<TAB>значение на каждый тег DocBlock / function<TAB>tag<TAB>value per DocBlock tag
# @returns 0 ok; 1 файла нет / no such file
bs_attrs_func() {
  __bs_fn_f=${1-}
  if [ -z "$__bs_fn_f" ] || [ ! -f "$__bs_fn_f" ]; then
    return 1
  fi
  __bs_fn_nl='
'
  __bs_fn_t=$(printf '\t')
  __bs_fn_buf=''
  while IFS= read -r __bs_fn_l || [ -n "$__bs_fn_l" ]; do
    case $__bs_fn_l in
      '#'*)
        case $__bs_fn_l in
          '# '@*)
            if bs_attrs__split "$__bs_fn_l"; then
              __bs_fn_buf="${__bs_fn_buf}${__bs_fn_buf:+$__bs_fn_nl}${__bs_as_key}${__bs_fn_t}${__bs_as_val}"
            fi
            ;;
        esac
        continue
        ;;
    esac
    # Не комментарий: определение функции выгружает буфер, всё остальное сбрасывает
    # (семантика reduce в langdoc.jq). Определение — `name() {`, `name ()` или
    # `function name`; пустые скобки обязательны, поэтому `if (`, `while (` и
    # подобные не считаются определениями.
    # Not a comment: a function definition flushes the buffer, anything else resets
    # it (the reduce semantics of langdoc.jq). A definition is `name() {`, `name ()`
    # or `function name`; the empty parens are required, so `if (`, `while (` and
    # the like are not definitions.
    __bs_fn_x=$__bs_fn_l
    __bs_fn_ws=${__bs_fn_x%%[![:space:]]*}
    __bs_fn_x=${__bs_fn_x#"$__bs_fn_ws"}
    __bs_fn_cand=''
    __bs_fn_isdef=0
    case $__bs_fn_x in
      function' '*)
        __bs_fn_x=${__bs_fn_x#'function'}
        __bs_fn_ws=${__bs_fn_x%%[![:space:]]*}
        __bs_fn_x=${__bs_fn_x#"$__bs_fn_ws"}
        __bs_fn_cand=${__bs_fn_x%%[[:space:]]*}
        __bs_fn_cand=${__bs_fn_cand%%\(*}
        __bs_fn_isdef=1
        ;;
      *'('*)
        __bs_fn_cand=${__bs_fn_x%%\(*}
        __bs_fn_cand=${__bs_fn_cand%"${__bs_fn_cand##*[![:space:]]}"}
        case $__bs_fn_cand in
          ''|*[!A-Za-z0-9_:]*) ;;
          *)
            __bs_fn_r=${__bs_fn_x#*\(}
            case $__bs_fn_r in
              *')'*)
                __bs_fn_p=${__bs_fn_r%%\)*}
                case $__bs_fn_p in
                  *[![:space:]]*) ;;
                  *) __bs_fn_isdef=1 ;;
                esac
                ;;
            esac
            ;;
        esac
        ;;
    esac
    if [ "$__bs_fn_isdef" = 1 ] && [ -n "$__bs_fn_buf" ] && [ -n "$__bs_fn_cand" ]; then
      printf '%s\n' "$__bs_fn_buf" | while IFS="$__bs_fn_t" read -r __bs_fk __bs_fv; do
        [ -n "$__bs_fk" ] && printf '%s%s%s%s%s\n' "$__bs_fn_cand" "$__bs_fn_t" "$__bs_fk" "$__bs_fn_t" "$__bs_fv"
      done
    fi
    __bs_fn_buf=''
    __bs_fn_isdef=0
  done < "$__bs_fn_f"
  return 0
}

# @description Проверить файл на неизвестные @-ключи (контекст-независимо: ключ
#   сверяется с объединением всех уровней реестра).
# @description Check a file for unknown @-keys (context-free: the key is checked
#   against the union of all registry levels).
# @param $1 file / файл
# @stderr attrs: ФАЙЛ:СТРОКА: unknown key @КЛЮЧ на каждый неизвестный / per unknown key
# @returns 0 неизвестных нет / no unknowns; 2 есть неизвестные / unknowns found; 1 файла нет / no such file
bs_attrs_check() {
  __bs_ck_f=${1-}
  if [ -z "$__bs_ck_f" ] || [ ! -f "$__bs_ck_f" ]; then
    return 1
  fi
  __bs_ck_n=0
  __bs_ck_bad=0
  while IFS= read -r __bs_ck_l || [ -n "$__bs_ck_l" ]; do
    __bs_ck_n=$((__bs_ck_n + 1))
    if bs_attrs__split "$__bs_ck_l" && ! bs_attrs_known "$__bs_as_key"; then
      printf '%s\n' "attrs: $__bs_ck_f:$__bs_ck_n: unknown key @$__bs_as_key" >&2
      __bs_ck_bad=1
    fi
  done < "$__bs_ck_f"
  if [ "$__bs_ck_bad" = 1 ]; then
    return 2
  fi
  return 0
}

# Алиасы attrs::* для bash и zsh / attrs::* aliases for bash and zsh
bs_shell_alias bs_attrs_scan attrs::scan
bs_shell_alias bs_attrs_file_attr attrs::file_attr
bs_shell_alias bs_attrs_file_attrs attrs::file_attrs
bs_shell_alias bs_attrs_var_block attrs::var_block
bs_shell_alias bs_attrs_func attrs::func
bs_shell_alias bs_attrs_check attrs::check
bs_shell_alias bs_attrs_known attrs::known
bs_shell_alias bs_attrs_dump attrs::dump