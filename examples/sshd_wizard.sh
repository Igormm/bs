#!/usr/bin/env bs
# shellcheck shell=bash
# examples/sshd_wizard.sh — interactive TUI for building an sshd config
# examples/sshd_wizard.sh — интерактивный TUI для сборки конфига sshd
#
# Full-screen wizard on lib/tui/tui. Left: sections. Center: parameters of the
# selected section with their values. Bottom: a two-line Russian tip for the
# selected parameter. Modals edit values. P — profile; V — preview; A — apply.
# Полноэкранный визард на lib/tui/tui. Слева — секции. По центру — параметры
# секции со значениями. Внизу — двухстрочная русская подсказка выбранного
# параметра. Модалки редактируют значения. P — профиль, V — предпросмотр,
# A — применить.
#
# Run / Запуск:
#   bs run examples/sshd_wizard.sh
#   ./examples/sshd_wizard.sh [--dry-run] [--help]
#
# Keys / Клавиши:
#   ← — фокус в левое меню секций · → — назад к параметрам · ↑↓ — выбор в
#   панели под фокусом · Enter — правка (в меню — вход в параметры) ·
#   T цель · P профиль · M match · C критерии · V preview · A apply ·
#   S save · B backups · R сброс · U откат · ? справка · q выход
#   ← — focus the left sections menu · → — back to parameters · ↑↓ — move in
#   the focused pane · Enter — edit (in the menu — enter parameters) ·
#   T target · P profile · M match · C criteria · V preview · A apply ·
#   ? help · q quit
#
# External programs (the alt-screen is dropped while they run; the wizard
#   catches up on return):
#   E — открыть preview во внешнем $EDITOR и вернуться в wizard
#   Pg — открыть preview во внешнем $PAGER (less/more)
#   E — open preview in $EDITOR and resume the wizard
#   Pg — open preview in $PAGER (less/more)

load "lib/system/sshd"
load "lib/tui/tui"
load "lib/util/editor"
load "lib/util/pager"

# Диагностический трейс: включается через `--verbose` (или
# `BS_DEBUG_TUI=1 bs examples/sshd_wizard.sh`).
# Логи пишутся в файл (по умолчанию /tmp/sshd-wz-debug.log); stderr-овские
# printf не портят alt-screen вывод tui::render, вывод идёт параллельно.
# Трейс стейт-машины wizard'а: каждый шаг логирует причину и эффект.
# We log via stderr (printf >&2) — alt-screen occupies stdout, so logs
# would corrupt the TUI. Concurrency-safe: lines go to the file, not
# the user terminal.
declare -g SSHD_WZ_DEBUG_LOG="${SSHD_WZ_DEBUG_LOG:-/tmp/sshd-wz-debug.log}"
_SSHD_WZ_DEBUG_GUARD=0
:
_sshd_wz_log() {
    [[ "${BS_DEBUG_TUI:-0}" = "1" ]] || return 0
    # Strict-safe: no bare `[[ ]] && { ... }`, which returns 1 under set -e
    # when the guard is already set.
    if [[ "${_SSHD_WZ_DEBUG_GUARD}" = "0" ]]; then
        _SSHD_WZ_DEBUG_GUARD=1
        : > "${SSHD_WZ_DEBUG_LOG}" 2>/dev/null || true
    fi
    local _ts
    _ts="$(date +%H:%M:%S.%3N 2>/dev/null || date +%H:%M:%S)"
    printf '%s [pid=%s] %s\n' "${_ts}" "$$" "$*" >> "${SSHD_WZ_DEBUG_LOG}" 2>/dev/null || true
    return 0
}
# TUI_TRACE may already be set by the caller (lib/tui declares it);
# BS_DEBUG_TUI=1 is the wizard's own shorthand for the same switch.
# Point the lib/tui trace at the same file: writing it to stderr would
# corrupt the alt-screen the wizard owns.
if [[ "${BS_DEBUG_TUI:-0}" = "1" ]]; then
    TUI_TRACE=1
fi
if [[ "${TUI_TRACE:-0}" = "1" && -z "${TUI_TRACE_LOG:-}" ]]; then
    TUI_TRACE_LOG="${SSHD_WZ_DEBUG_LOG}"
fi

# @description Enable the on-disk trace (sets BS_DEBUG_TUI + TUI_TRACE).
# @description Включить трейс в файл (ставит BS_DEBUG_TUI + TUI_TRACE).
_sshd_wz_enable_verbose() {
    export BS_DEBUG_TUI=1
    TUI_TRACE=1
    # Same file as _sshd_wz_log: stderr belongs to the alt-screen.
    TUI_TRACE_LOG="${SSHD_WZ_DEBUG_LOG}"
}

# State / Состояние

# @global SSHD_WZ_SECTIONS — Sshd wizard: section names (category: state)
# @global SSHD_WZ_SECTIONS — Визард sshd: имена секций (категория: state)
declare -ga SSHD_WZ_SECTIONS=()
# @global SSHD_WZ_NAMES — Sshd wizard: params of current section (category: state)
# @global SSHD_WZ_NAMES — Визард sshd: параметры текущей секции (категория: state)
declare -ga SSHD_WZ_NAMES=()
# @global SSHD_WZ_VALUES — Sshd wizard: chosen param=value (category: state)
# @global SSHD_WZ_VALUES — Визард sshd: выбранные param=value (категория: state)
declare -gA SSHD_WZ_VALUES=()
# @global SSHD_WZ_SECTION — Sshd wizard: selected section index (category: state)
# @global SSHD_WZ_SECTION — Визард sshd: индекс выбранной секции (категория: state)
declare -gi SSHD_WZ_SECTION=0
# @global SSHD_WZ_SELECT — Sshd wizard: selected param index (category: state)
# @global SSHD_WZ_SELECT — Визард sshd: индекс выбранного параметра (категория: state)
declare -gi SSHD_WZ_SELECT=0
# @global SSHD_WZ_PROFILE — Sshd wizard: chosen profile (category: state)
# @global SSHD_WZ_PROFILE — Визард sshd: выбранный профиль (категория: state)
declare -g SSHD_WZ_PROFILE="custom"
# @global SSHD_WZ_TARGET — Sshd wizard: apply target dropin|main|print (category: state)
# @global SSHD_WZ_TARGET — Визард sshd: цель dropin|main|print (категория: state)
declare -g SSHD_WZ_TARGET="dropin"
# @global SSHD_WZ_VIEW — Sshd wizard: active view (category: state)
# @global SSHD_WZ_VIEW — Визард sshd: активный экран (категория: state)
declare -g SSHD_WZ_VIEW="params"
# @global SSHD_WZ_STATUS — Sshd wizard: status message (category: state)
# @global SSHD_WZ_STATUS — Визард sshd: сообщение статуса (категория: state)
declare -g SSHD_WZ_STATUS=""
# @global TUI_LINES_MINUS — Sshd wizard: section box height (category: state)
# @global TUI_LINES_MINUS — Визард sshd: высота рамки секций (категория: state)
declare -gi TUI_LINES_MINUS=20
# @global SSHD_WZ_EDIT_VALUE — Sshd wizard: input modal buffer (category: state)
# @global SSHD_WZ_EDIT_VALUE — Визард sshd: буфер ввода модалки (категория: state)
declare -g SSHD_WZ_EDIT_VALUE=""
# @global SSHD_WZ_EDIT_PRESETS — Sshd wizard: presets of the parameter being edited (category: state)
# @global SSHD_WZ_EDIT_PRESETS — Визард sshd: типовые значения редактируемого параметра (категория: state)
declare -g SSHD_WZ_EDIT_PRESETS=""
# @global SSHD_WZ_BACKUP_ROWS — Sshd wizard: pre-split backup list (category: state)
# @global SSHD_WZ_BACKUP_ROWS — Визард sshd: заранее разбитый список backup'ов (категория: state)
declare -ga SSHD_WZ_BACKUP_ROWS=()
# @global SSHD_WZ_EDIT_CURSOR — Sshd wizard: input modal cursor (category: state)
# @global SSHD_WZ_EDIT_CURSOR — Визард sshd: курсор ввода модалки (категория: state)
declare -gi SSHD_WZ_EDIT_CURSOR=0
# @global SSHD_WZ_EDIT_OPTIONS — Sshd wizard: choice options (category: state)
# @global SSHD_WZ_EDIT_OPTIONS — Визард sshd: варианты выбора (категория: state)
declare -ga SSHD_WZ_EDIT_OPTIONS=()
# @global SSHD_WZ_EDIT_SEL — Sshd wizard: choice selection (category: state)
# @global SSHD_WZ_EDIT_SEL — Визард sshd: выбранный вариант (категория: state)
declare -gi SSHD_WZ_EDIT_SEL=0
# @global SSHD_WZ_EDIT_ERR — Sshd wizard: validation error (category: state)
# @global SSHD_WZ_EDIT_ERR — Визард sshd: ошибка валидации (категория: state)
declare -g SSHD_WZ_EDIT_ERR=""
# @global SSHD_WZ_EDIT_MODE — Sshd wizard: input|choice (category: state)
# @global SSHD_WZ_EDIT_MODE — Визард sshd: input|choice (категория: state)
declare -g SSHD_WZ_EDIT_MODE=""
# @global SSHD_WZ_MATCH_CRITERIA — Sshd wizard: Match criteria (category: state)
# @global SSHD_WZ_MATCH_CRITERIA — Визард sshd: критерии Match (категория: state)
declare -g SSHD_WZ_MATCH_CRITERIA="Group sftponly"
# @global SSHD_WZ_MATCH_VALUE — Sshd wizard: Match criteria input buffer (category: state)
# @global SSHD_WZ_MATCH_VALUE — Визард sshd: буфер ввода критериев Match (категория: state)
declare -g SSHD_WZ_MATCH_VALUE=""
# @global SSHD_WZ_MATCH_CURSOR — Sshd wizard: Match criteria cursor (category: state)
# @global SSHD_WZ_MATCH_CURSOR — Визард sshd: курсор ввода критериев Match (категория: state)
declare -gi SSHD_WZ_MATCH_CURSOR=0
# @global SSHD_WZ_CONFIRM_SEL — Sshd wizard: confirm selection (category: state)
# @global SSHD_WZ_CONFIRM_SEL — Визард sshd: выбор подтверждения (категория: state)
declare -gi SSHD_WZ_CONFIRM_SEL=0
# @global SSHD_WZ_FOCUS — Sshd wizard: focused pane menu|params (category: state)
# @global SSHD_WZ_FOCUS — Визард sshd: панель под фокусом menu|params (категория: state)
declare -g SSHD_WZ_FOCUS="params"
# @global SSHD_WZ_PARAMS_PAINTED — Sshd wizard: param rows currently painted (category: state)
# @global SSHD_WZ_PARAMS_PAINTED — Визард sshd: сколько строк параметров нарисовано (категория: state)
declare -gi SSHD_WZ_PARAMS_PAINTED=0
# @global SSHD_WZ_PAD — Sshd wizard: padding scratch buffer (category: state)
# @global SSHD_WZ_PAD — Визард sshd: буфер выравнивания (категория: state)
declare -g SSHD_WZ_PAD=""
# @global SSHD_WZ_SEC_LEN — Sshd wizard: painted section text lengths (category: state)
# @global SSHD_WZ_SEC_LEN — Визард sshd: длины нарисованных секций (категория: state)
declare -gA SSHD_WZ_SEC_LEN=()
# @global SSHD_WZ_PAR_LEN — Sshd wizard: painted param text lengths (category: state)
# @global SSHD_WZ_PAR_LEN — Визард sshd: длины нарисованных параметров (категория: state)
declare -gA SSHD_WZ_PAR_LEN=()
# @global SSHD_WZ_DESC_LEN — Sshd wizard: painted desc text lengths (category: state)
# @global SSHD_WZ_DESC_LEN — Визард sshd: длины нарисованной подсказки (категория: state)
declare -gA SSHD_WZ_DESC_LEN=()
# @global SSHD_WZ_TIP1 — Sshd wizard: first tip line, pre-split per selection (category: state)
# @global SSHD_WZ_TIP1 — Визард sshd: первая строка подсказки, разделено на выборе (категория: state)
declare -g SSHD_WZ_TIP1=""
# @global SSHD_WZ_TIP2 — Sshd wizard: second tip line, pre-split per selection (category: state)
# @global SSHD_WZ_TIP2 — Визард sshd: вторая строка подсказки, разделено на выборе (категория: state)
declare -g SSHD_WZ_TIP2=""
# @global SSHD_WZ_ST_PREVIEW — Sshd wizard: preview frame title style (category: state)
# @global SSHD_WZ_ST_PREVIEW — Визард sshd: стиль заголовка рамки просмотра (категория: state)
declare -g SSHD_WZ_ST_PREVIEW=""
# @global SSHD_WZ_RENDERED — Sshd wizard: cached rendered sshd config text (category: state)
# @global SSHD_WZ_RENDERED — Визард sshd: кеш отрендеренного sshd-конфига (категория: state)
declare -g SSHD_WZ_RENDERED=""
# @global SSHD_WZ_RENDER_LINES — Sshd wizard: rendered config pre-split into lines (category: state)
# @global SSHD_WZ_RENDER_LINES — Визард sshd: отрендеренный конфиг предразбит на строки (категория: state)
declare -ga SSHD_WZ_RENDER_LINES=()
# @global SSHD_WZ_PREVIEW_DIRTY — Sshd wizard: 1 = rebuild the preview frame (category: state)
# @global SSHD_WZ_PREVIEW_DIRTY — Визард sshd: 1 = перестроить кадр превью (категория: state)
declare -gi SSHD_WZ_PREVIEW_DIRTY=1
# @global SSHD_WZ_PREVIEW_SIZE — Sshd wizard: size of the cached preview frame (category: state)
# @global SSHD_WZ_PREVIEW_SIZE — Визард sshd: размер закешированного кадра превью (категория: state)
declare -g SSHD_WZ_PREVIEW_SIZE=""
# @global SSHD_WZ_PREVIEW_TEXT — Sshd wizard: config text the cached frame shows (category: state)
# @global SSHD_WZ_PREVIEW_TEXT — Визард sshd: текст конфига в закешированном кадре (категория: state)
declare -g SSHD_WZ_PREVIEW_TEXT=""
# @global SSHD_WZ_EDITOR_FILE — Sshd wizard: temp file passed to $EDITOR (set by open_editor) (category: state)
# @global SSHD_WZ_EDITOR_FILE — Визард sshd: временный файл, переданный в $EDITOR (выставляется open_editor) (категория: state)
declare -g SSHD_WZ_EDITOR_FILE=""
# @global SSHD_WZ_PAGER_FILE — Sshd wizard: temp file passed to $PAGER (set by open_pager) (category: state)
# @global SSHD_WZ_PAGER_FILE — Визард sshd: временный файл, переданный в $PAGER (выставляется open_pager) (категория: state)
declare -g SSHD_WZ_PAGER_FILE=""
# @global SSHD_WZ_EDITOR_DISPATCHED — Sshd wizard: 1 after E key pressed; tests rely on this (category: state)
# @global SSHD_WZ_EDITOR_DISPATCHED — Визард sshd: 1 после нажатия E; используется тестами (категория: state)
declare -gi SSHD_WZ_EDITOR_DISPATCHED=0
# @global SSHD_WZ_PAGER_DISPATCHED — Sshd wizard: 1 after Pg key pressed; tests rely on this (category: state)
# @global SSHD_WZ_PAGER_DISPATCHED — Визард sshd: 1 после нажатия Pg; используется тестами (категория: state)
declare -gi SSHD_WZ_PAGER_DISPATCHED=0
# @global SSHD_WZ_PREV_VALUES — Sshd wizard: per-param value before its last commit (undo target) (category: state)
# @global SSHD_WZ_PREV_VALUES — Визард sshd: значение параметра ДО последнего коммита (цель undo) (категория: state)
declare -gA SSHD_WZ_PREV_VALUES=()
# @global SSHD_WZ_SAVE_VALUE — Sshd wizard: target path for "save to file" (category: state)
# @global SSHD_WZ_SAVE_VALUE — Визард sshd: целевой путь «сохранить в файл» (категория: state)
declare -g SSHD_WZ_SAVE_VALUE=""
# @global SSHD_WZ_SAVE_CURSOR — Sshd wizard: cursor in save-path input (category: state)
# @global SSHD_WZ_SAVE_CURSOR — Визард sshd: курсор в модалке ввода пути сохранения (категория: state)
declare -gi SSHD_WZ_SAVE_CURSOR=0
# @global SSHD_WZ_BACKUP_HINT — Sshd wizard: target backup path shown before applying (category: state)
# @global SSHD_WZ_BACKUP_HINT — Визард sshd: путь будущего backup перед apply (категория: state)
declare -g SSHD_WZ_BACKUP_HINT=""
# @global SSHD_WZ_BACKUP_TARGET — Sshd wizard: target file the backup menu operates on (category: state)
# @global SSHD_WZ_BACKUP_TARGET — Визард sshd: целевой файл для меню backup'ов (категория: state)
declare -g SSHD_WZ_BACKUP_TARGET=""
# @global SSHD_WZ_BACKUP_LIST — Sshd wizard: newline-separated backup paths for the current target (category: state)
# @global SSHD_WZ_BACKUP_LIST — Визард sshd: список backup'ов текущей цели, по \n (категория: state)
declare -g SSHD_WZ_BACKUP_LIST=""
# @global SSHD_WZ_BACKUP_SEL — Sshd wizard: selected backup index (category: state)
# @global SSHD_WZ_BACKUP_SEL — Визард sshd: выбранный backup в списке (категория: state)
declare -gi SSHD_WZ_BACKUP_SEL=0
# Cached SGR styles (set once per frame; $(tui::style) forks a subshell).
# Кеш SGR-стилей (заполняется раз за кадр; $(tui::style) форкает подшелл).
# @global SSHD_WZ_ST_TITLE — Sshd wizard: title style (category: state)
# @global SSHD_WZ_ST_TITLE — Визард sshd: стиль заголовка (категория: state)
declare -g SSHD_WZ_ST_TITLE=""
# @global SSHD_WZ_ST_SEC — Sshd wizard: sections box style (category: state)
# @global SSHD_WZ_ST_SEC — Визард sshd: стиль рамки секций (категория: state)
declare -g SSHD_WZ_ST_SEC=""
# @global SSHD_WZ_ST_PAR — Sshd wizard: params box style (category: state)
# @global SSHD_WZ_ST_PAR — Визард sshd: стиль рамки параметров (категория: state)
declare -g SSHD_WZ_ST_PAR=""
# @global SSHD_WZ_ST_DESC — Sshd wizard: desc box style (category: state)
# @global SSHD_WZ_ST_DESC — Визард sshd: стиль рамки подсказки (категория: state)
declare -g SSHD_WZ_ST_DESC=""
# @global SSHD_WZ_ST_OK — Sshd wizard: set-value style (category: state)
# @global SSHD_WZ_ST_OK — Визард sshd: стиль заданного значения (категория: state)
declare -g SSHD_WZ_ST_OK=""
# @global SSHD_WZ_ST_DIM — Sshd wizard: dim style (category: state)
# @global SSHD_WZ_ST_DIM — Визард sshd: приглушённый стиль (категория: state)
declare -g SSHD_WZ_ST_DIM=""
# @global SSHD_WZ_ST_SEL — Sshd wizard: focused selection style (category: state)
# @global SSHD_WZ_ST_SEL — Визард sshd: стиль выбора в фокусе (категория: state)
declare -g SSHD_WZ_ST_SEL=""
# @global SSHD_WZ_ST_SEL_OFF — Sshd wizard: unfocused selection style (category: state)
# @global SSHD_WZ_ST_SEL_OFF — Визард sshd: стиль выбора без фокуса (категория: state)
declare -g SSHD_WZ_ST_SEL_OFF=""
# @global SSHD_WZ_ST_STATUS — Sshd wizard: statusbar style (category: state)
# @global SSHD_WZ_ST_STATUS — Визард sshd: стиль статус-бара (категория: state)
declare -g SSHD_WZ_ST_STATUS=""
# @global SSHD_WZ_ST_RED — Sshd wizard: error style (category: state)
# @global SSHD_WZ_ST_RED — Визард sshd: стиль ошибки (категория: state)
declare -g SSHD_WZ_ST_RED=""
# @global SSHD_WZ_STYLES_READY — Sshd wizard: styles cached once for the session (category: state)
# @global SSHD_WZ_STYLES_READY — Визард sshd: стили кэшированы один раз (категория: state)
declare -gi SSHD_WZ_STYLES_READY=0
# @global SSHD_WZ_ST_BOX_CYAN — Sshd wizard: bold cyan for modal frames (help/edit/match/result) (category: state)
# @global SSHD_WZ_ST_BOX_CYAN — Визард sshd: bold cyan для рамок модалок (справка/правка/match/результат) (категория: state)
declare -g SSHD_WZ_ST_BOX_CYAN=""

# @private Fill SSHD_WZ_SECTIONS from the catalog / Заполнить секции из каталога
sshd_wz::load_sections() {
    SSHD_WZ_SECTIONS=()
    local name section
    for name in "${SSHD_PARAM_ORDER[@]}"; do
        section="${SSHD_PARAMS[$name]%%|*}"
        arr::contains SSHD_WZ_SECTIONS "${section}" || SSHD_WZ_SECTIONS+=("${section}")
    done
}

# @private Fill SSHD_WZ_NAMES with the parameters of the current section
sshd_wz::load_names() {
    SSHD_WZ_NAMES=()
    local -r section="${SSHD_WZ_SECTIONS[$SSHD_WZ_SECTION]:-}"
    local name
    for name in "${SSHD_PARAM_ORDER[@]}"; do
        [[ "${SSHD_PARAMS[$name]%%|*}" == "${section}" ]] && SSHD_WZ_NAMES+=("${name}")
    done
    if (( SSHD_WZ_SELECT >= ${#SSHD_WZ_NAMES[@]} )); then
        SSHD_WZ_SELECT=0
    fi
    return 0
}

# @private Apply a profile into SSHD_WZ_VALUES / Применить профиль в значения
# @param $1 basic|strict|paranoid|custom
sshd_wz::apply_profile() {
    local -r profile="${1:?profile required}"
    SSHD_WZ_PROFILE="${profile}"
    [[ "${profile}" == "custom" ]] && return 0
    local line key val
    while IFS= read -r line; do
        is::empty "${line}" && continue
        key="${line%%=*}"; val="${line#*=}"
        # Snapshot the previous value so Undo reverts to the pre-profile
        # state, not to the catalog default.
        SSHD_WZ_PREV_VALUES["${key}"]="${SSHD_WZ_VALUES[$key]:-_}"
        SSHD_WZ_VALUES["${key}"]="${val}"
    done < <(sshd::profile "${profile}")
    sshd_wz::drop_render
    return 0
}

# @private Open the right editor for the selected parameter
sshd_wz::begin_edit() {
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    is::empty "${name}" && return 0
    SSHD_WZ_EDIT_ERR=""
    SSHD_WZ_EDIT_SEL=0
    local -r type="$(sshd::param_type "${name}")"
    local current="${SSHD_WZ_VALUES[$name]:-$(sshd::param_default "${name}")}"
    case "${type}" in
        bool) SSHD_WZ_EDIT_OPTIONS=("yes" "no") ;;
        enum:*)
            local IFS=','
            read -ra SSHD_WZ_EDIT_OPTIONS <<< "${type#enum:}"
            ;;
        *) SSHD_WZ_EDIT_OPTIONS=() ;;
    esac
    if (( ${#SSHD_WZ_EDIT_OPTIONS[@]} > 0 )); then
        SSHD_WZ_EDIT_MODE="choice"
        local i
        for i in "${!SSHD_WZ_EDIT_OPTIONS[@]}"; do
            [[ "${SSHD_WZ_EDIT_OPTIONS[$i]}" == "${current}" ]] && SSHD_WZ_EDIT_SEL=$i
        done
    else
        SSHD_WZ_EDIT_MODE="input"
        SSHD_WZ_EDIT_VALUE="${current}"
        SSHD_WZ_EDIT_CURSOR=${#current}
        # One substitution when the editor opens, not one per drawn frame /
        # Одна подстановка при открытии редактора, а не на каждый кадр
        SSHD_WZ_EDIT_PRESETS="$(sshd::param_presets "${name}")"
    fi
    tui::modal::open edit sshd_wz::modal_edit_draw
    return 0
}

# @private Validate and commit the editor value
sshd_wz::commit_edit() {
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    local value="${SSHD_WZ_EDIT_VALUE}"
    (( ${#SSHD_WZ_EDIT_OPTIONS[@]} > 0 )) && value="${SSHD_WZ_EDIT_OPTIONS[$SSHD_WZ_EDIT_SEL]}"
    if sshd::validate "${name}" "${value}"; then
        # Save the value that was in place before this commit so Undo can
        # restore it. Empty cells become an empty string slot, distinct
        # from "unset".
        SSHD_WZ_PREV_VALUES["${name}"]="${SSHD_WZ_VALUES[$name]:-_}"
        SSHD_WZ_VALUES["${name}"]="${value}"
        sshd_wz::drop_render
        SSHD_WZ_EDIT_ERR=""
        tui::modal::close
    else
        SSHD_WZ_EDIT_ERR="Недопустимое значение / invalid value: ${value}"
    fi
    return 0
}

# @private Reset the selected parameter to its catalog default.
# @private Сбросить выбранный параметр к значению по умолчанию из каталога.
sshd_wz::reset_selected() {
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    is::empty "${name}" && return 0
    SSHD_WZ_PREV_VALUES["${name}"]="${SSHD_WZ_VALUES[$name]:-_}"
    SSHD_WZ_VALUES["${name}"]=""
    sshd_wz::drop_render
    return 0
}

# @private Undo the last edit on the selected parameter: restore the value
#   captured by commit_edit/apply_profile. "_" sentinel means "was unset",
#   in which case the slot is cleared again.
# @private Откатить последнюю правку выбранного параметра: вернуть значение,
#   сохранённое commit_edit/apply_profile. "_" значит "было пусто" — слот
#   снова очищается.
sshd_wz::undo_selected() {
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    is::empty "${name}" && return 0
    local prev="${SSHD_WZ_PREV_VALUES[$name]:-}"
    [[ "${prev}" == "_" ]] && prev=""
    SSHD_WZ_PREV_VALUES["${name}"]=""
    SSHD_WZ_VALUES["${name}"]="${prev}"
    sshd_wz::drop_render
    return 0
}

# @private Open the save-to-file modal, default to a relative path next
#   to the current working directory.
# @private Открыть модалку «сохранить в файл» с путём по умолчанию в
#   текущей директории.
sshd_wz::begin_save() {
    SSHD_WZ_SAVE_VALUE="${SSHD_WZ_SAVE_VALUE:-./sshd_config.bs.conf}"
    SSHD_WZ_SAVE_CURSOR=${#SSHD_WZ_SAVE_VALUE}
    tui::modal::open save sshd_wz::modal_save_draw
    return 0
}

sshd_wz::modal_save_draw() {
    local -i w=72 h=6
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Сохранить в файл / Save to file" "${SSHD_WZ_ST_BOX_CYAN}"
    tui::put $(( by + 1 )) $(( bx + 2 )) "целевой путь / target path (абсолютный или ./local-conf)" "${SSHD_WZ_ST_DIM}"
    tui::input $(( by + 2 )) $(( bx + 2 )) $(( w - 4 )) "${SSHD_WZ_SAVE_VALUE}" "${SSHD_WZ_SAVE_CURSOR}"
    tui::put $(( by + h - 1 )) $(( bx + 2 )) "Enter — записать · Esc — отмена" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::handle_save_key() {
    case "${TUI_KEY}" in
        ENTER)
            sshd_wz::do_save
            ;;
        ESC) tui::modal::close ;;
        BACKSPACE)
            (( SSHD_WZ_SAVE_CURSOR > 0 )) || return 0
            SSHD_WZ_SAVE_VALUE="${SSHD_WZ_SAVE_VALUE:0:SSHD_WZ_SAVE_CURSOR-1}${SSHD_WZ_SAVE_VALUE:SSHD_WZ_SAVE_CURSOR}"
            SSHD_WZ_SAVE_CURSOR=$(( SSHD_WZ_SAVE_CURSOR - 1 ))
            ;;
        LEFT)  (( SSHD_WZ_SAVE_CURSOR > 0 )) && SSHD_WZ_SAVE_CURSOR=$(( SSHD_WZ_SAVE_CURSOR - 1 )) ;;
        RIGHT) (( SSHD_WZ_SAVE_CURSOR < ${#SSHD_WZ_SAVE_VALUE} )) && SSHD_WZ_SAVE_CURSOR=$(( SSHD_WZ_SAVE_CURSOR + 1 )) ;;
        *)
            if [[ "${TUI_KEY}" =~ ^[[:print:]]+$ && ${#TUI_KEY} -eq 1 ]]; then
                SSHD_WZ_SAVE_VALUE="${SSHD_WZ_SAVE_VALUE:0:SSHD_WZ_SAVE_CURSOR}${TUI_KEY}${SSHD_WZ_SAVE_VALUE:SSHD_WZ_SAVE_CURSOR}"
                SSHD_WZ_SAVE_CURSOR=$(( SSHD_WZ_SAVE_CURSOR + 1 ))
            fi
            ;;
    esac
    return 0
}

# @private Open the backup menu: list existing backups for the chosen
#   target (dropin or main) and let the user restore one.
# @private Открыть меню backup'ов: список существующих для выбранной цели
#   (dropin или main), пользователь может восстановить.
sshd_wz::begin_backups() {
    if [[ "${SSHD_WZ_TARGET}" == "dropin" ]]; then
        SSHD_WZ_BACKUP_TARGET="${BS_SSHD_DIR}/${BS_SSHD_DROPIN}"
    else
        SSHD_WZ_BACKUP_TARGET="${BS_SSHD_MAIN}"
    fi
    SSHD_WZ_BACKUP_LIST="$(sshd::list_backups "${SSHD_WZ_BACKUP_TARGET}")"
    # Pre-split once: the modal used to run grep/sed on every frame and key /
    # Делим один раз: раньше модалка гоняла grep/sed на каждый кадр и клавишу
    SSHD_WZ_BACKUP_ROWS=()
    if is::not_empty "${SSHD_WZ_BACKUP_LIST}"; then
        mapfile -t SSHD_WZ_BACKUP_ROWS <<< "${SSHD_WZ_BACKUP_LIST}"
    fi
    SSHD_WZ_BACKUP_SEL=0
    tui::modal::open backups sshd_wz::modal_backups_draw
    return 0
}

sshd_wz::modal_backups_draw() {
    local -i w=84 h=18
    local -i lines=${#SSHD_WZ_BACKUP_ROWS[@]}
    # h grows with the list but stays within the screen.
    local -i want=$(( lines + 6 ))
    (( want > TUI_LINES - 4 )) && want=$(( TUI_LINES - 4 ))
    (( want > h )) && h=want
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Резервные копии / Backups for ${SSHD_WZ_BACKUP_TARGET}" "${SSHD_WZ_ST_BOX_CYAN}"
    if (( lines == 0 )); then
        tui::put $(( by + 2 )) $(( bx + 2 )) "Нет backup'ов / no backups yet" "${SSHD_WZ_ST_DIM}"
    else
        local -i row=$(( by + 2 )) i=0
        local line st
        for line in "${SSHD_WZ_BACKUP_ROWS[@]}"; do
            (( i < h - 5 )) || break
            st=""
            if (( i == SSHD_WZ_BACKUP_SEL )); then
                st="${SSHD_WZ_ST_SEL}"
            fi
            tui::put "${row}" $(( bx + 2 )) "▸ ${line:0:$(( w - 5 ))}" "${st}"
            row=$(( row + 1 ))
            i=$(( i + 1 ))
        done
    fi
    tui::put $(( by + h - 3 )) $(( bx + 2 )) "Enter — восстановить / restore selected" "${SSHD_WZ_ST_DIM}"
    tui::put $(( by + h - 2 )) $(( bx + 2 )) "Esc — отмена / cancel" "${SSHD_WZ_ST_DIM}"
    tui::put $(( by + h - 1 )) $(( bx + 2 )) "↑↓ выбор / select" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::handle_backups_key() {
    case "${TUI_KEY}" in
        ESC) tui::modal::close ;;
        UP|k|K|о|О)
            (( SSHD_WZ_BACKUP_SEL > 0 )) && SSHD_WZ_BACKUP_SEL=$(( SSHD_WZ_BACKUP_SEL - 1 ))
            ;;
        DOWN|j|J|л|Л)
            local -i lines=${#SSHD_WZ_BACKUP_ROWS[@]}
            (( lines == 0 )) || (( SSHD_WZ_BACKUP_SEL < lines - 1 )) && SSHD_WZ_BACKUP_SEL=$(( SSHD_WZ_BACKUP_SEL + 1 ))
            ;;
        ENTER)
            sshd_wz::do_restore_selected
            ;;
        *) : ;;
    esac
    return 0
}

sshd_wz::do_restore_selected() {
    local -i lines=${#SSHD_WZ_BACKUP_ROWS[@]}
    (( lines == 0 )) && return 0
    (( SSHD_WZ_BACKUP_SEL >= lines )) && { SSHD_WZ_BACKUP_SEL=$(( lines - 1 )); return 0; }
    local selected="${SSHD_WZ_BACKUP_ROWS[${SSHD_WZ_BACKUP_SEL}]:-}"
    is::empty "${selected}" && return 0
    tui::modal::close
    if sshd::restore_backup "${SSHD_WZ_BACKUP_TARGET}" "${selected}" >/dev/null 2>&1; then
        SSHD_WZ_STATUS="Restored: ${selected##*/}"
    else
        SSHD_WZ_STATUS="Restore failed: ${selected##*/}"
    fi
    tui::modal::open result sshd_wz::modal_result_draw
}

# @private Perform the save: render to a temp file, call sshd::save_to_file,
#   clean up, open the result modal.
# @private Выполнить сохранение: отрендерить во временный файл, вызвать
#   sshd::save_to_file, почистить temp, открыть модалку результата.
sshd_wz::do_save() {
    is::empty "${SSHD_WZ_SAVE_VALUE}" && return 0
    local tmpf
    if ! tmpf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wizard.XXXXXX.conf")"; then
        SSHD_WZ_STATUS="Ошибка / Error: mktemp"
        tui::modal::open result sshd_wz::modal_result_draw
        return 0
    fi
    local rc=0
    sshd_wz::render_config > "${tmpf}" || rc=$?
    if (( rc == 0 )); then
        local backup=""
        backup="$(sshd::save_to_file "${tmpf}" "${SSHD_WZ_SAVE_VALUE}")" || rc=$?
        if [[ -n "${backup}" ]]; then
            SSHD_WZ_STATUS="Saved · backup: ${backup}"
        else
            SSHD_WZ_STATUS="Saved: ${SSHD_WZ_SAVE_VALUE}"
        fi
    else
        SSHD_WZ_STATUS="Ошибка / Error: ${rc}"
    fi
    rm -f -- "${tmpf}"
    tui::modal::open result sshd_wz::modal_result_draw
    return 0
}

sshd_wz::modal_edit_draw() {
    local -i w=64
    # Высота модалки: для choice подгоняемся под количество вариантов,
    # для input — минимум 10 (Value-label / input / presets / error / hint /
    # 2 borders). Раньше input был 8 — после добавления строки presets row
    # требуется больше места.
    # The modal height follows the choice count; for input mode it stays
    # at >=10 (Value-label / input / presets / error / hint / 2 borders).
    local -i h=10
    if [[ "${SSHD_WZ_EDIT_MODE}" == "choice" ]]; then
        h=$(( ${#SSHD_WZ_EDIT_OPTIONS[@]} + 4 ))
        (( h < 5 )) && h=5
    fi
    (( h > TUI_LINES - 4 )) && h=$(( TUI_LINES - 4 ))
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Правка / Edit: ${name}" "${SSHD_WZ_ST_BOX_CYAN}"
    if [[ "${SSHD_WZ_EDIT_MODE}" == "choice" ]]; then
        local i
        for i in "${!SSHD_WZ_EDIT_OPTIONS[@]}"; do
            if (( i == SSHD_WZ_EDIT_SEL )); then
                tui::put $(( by + 1 + i )) $(( bx + 2 )) "▸ ${SSHD_WZ_EDIT_OPTIONS[$i]}" "${SSHD_WZ_ST_SEL}"
            else
                tui::put $(( by + 1 + i )) $(( bx + 2 )) "  ${SSHD_WZ_EDIT_OPTIONS[$i]}" ""
            fi
        done
    else
        tui::put $(( by + 2 )) $(( bx + 2 )) "Значение / Value:" ""
        tui::input $(( by + 3 )) $(( bx + 2 )) $(( w - 4 )) "${SSHD_WZ_EDIT_VALUE}" "${SSHD_WZ_EDIT_CURSOR}"
        # Presets (common values) row — visible hint below the input field so
        # the operator sees typical choices without typing from memory.
        if is::not_empty "${SSHD_WZ_EDIT_PRESETS}"; then
            tui::put $(( by + 5 )) $(( bx + 2 )) "common: ${SSHD_WZ_EDIT_PRESETS:0:$(( w - 12 ))}" "${SSHD_WZ_ST_DIM}"
        fi
    fi
    is::not_empty "${SSHD_WZ_EDIT_ERR}" && tui::put $(( by + h - 2 )) $(( bx + 2 )) "${SSHD_WZ_EDIT_ERR}" "${SSHD_WZ_ST_RED}"
    tui::put $(( by + h - 1 )) $(( bx + 2 )) "Enter — OK · Esc — отмена" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::handle_edit_key() {
    if [[ "${SSHD_WZ_EDIT_MODE}" == "choice" ]]; then
        case "${TUI_KEY}" in
            UP|k|K|о|О)   (( SSHD_WZ_EDIT_SEL > 0 )) && SSHD_WZ_EDIT_SEL=$(( SSHD_WZ_EDIT_SEL - 1 )) ;;
            DOWN|j|J|л|Л) (( SSHD_WZ_EDIT_SEL < ${#SSHD_WZ_EDIT_OPTIONS[@]} - 1 )) && SSHD_WZ_EDIT_SEL=$(( SSHD_WZ_EDIT_SEL + 1 )) ;;
            ENTER) sshd_wz::commit_edit ;;
            ESC|q|Q) tui::modal::close ;;
            *) : ;;
        esac
        return 0
    fi
    case "${TUI_KEY}" in
        ENTER) sshd_wz::commit_edit ;;
        ESC) tui::modal::close ;;
        BACKSPACE)
            (( SSHD_WZ_EDIT_CURSOR > 0 )) || return 0
            SSHD_WZ_EDIT_VALUE="${SSHD_WZ_EDIT_VALUE:0:SSHD_WZ_EDIT_CURSOR-1}${SSHD_WZ_EDIT_VALUE:SSHD_WZ_EDIT_CURSOR}"
            SSHD_WZ_EDIT_CURSOR=$(( SSHD_WZ_EDIT_CURSOR - 1 ))
            ;;
        LEFT)  (( SSHD_WZ_EDIT_CURSOR > 0 )) && SSHD_WZ_EDIT_CURSOR=$(( SSHD_WZ_EDIT_CURSOR - 1 )) ;;
        RIGHT) (( SSHD_WZ_EDIT_CURSOR < ${#SSHD_WZ_EDIT_VALUE} )) && SSHD_WZ_EDIT_CURSOR=$(( SSHD_WZ_EDIT_CURSOR + 1 )) ;;
        *)
            if [[ "${TUI_KEY}" =~ ^[[:print:]]+$ && ${#TUI_KEY} -eq 1 ]]; then
                SSHD_WZ_EDIT_VALUE="${SSHD_WZ_EDIT_VALUE:0:SSHD_WZ_EDIT_CURSOR}${TUI_KEY}${SSHD_WZ_EDIT_VALUE:SSHD_WZ_EDIT_CURSOR}"
                SSHD_WZ_EDIT_CURSOR=$(( SSHD_WZ_EDIT_CURSOR + 1 ))
            fi
            ;;
    esac
    return 0
}

# Draw / Отрисовка

# @private Cache SGR style strings once per frame / Заполнить стили раз за кадр
sshd_wz::cache_styles() {
    SSHD_WZ_ST_TITLE="$(tui::style bold bg_blue white)"
    SSHD_WZ_ST_SEC="$(tui::style bold magenta)"
    SSHD_WZ_ST_PAR="$(tui::style bold cyan)"
    SSHD_WZ_ST_DESC="$(tui::style bold yellow)"
    SSHD_WZ_ST_OK="$(tui::style green)"
    SSHD_WZ_ST_DIM="$(tui::style dim)"
    SSHD_WZ_ST_SEL="$(tui::style bold reverse cyan)"
    # reverse без явных цветов: инверсия дефолтных (reverse black давал
    # чёрное-на-чёрном на чёрном фоне терминала).
    # reverse with default colors: inverts the terminal defaults (reverse
    # black rendered black-on-black on a black-background terminal).
    SSHD_WZ_ST_SEL_OFF="$(tui::style reverse)"
    SSHD_WZ_ST_STATUS="$(tui::style bg_black white)"
    SSHD_WZ_ST_RED="$(tui::style bold red)"
    SSHD_WZ_ST_BOX_CYAN="$(tui::style bold cyan)"
    SSHD_WZ_ST_PREVIEW="$(tui::style bold green)"
    return 0
}

sshd_wz::draw_title() {
    tui::titlebar "  BS sshd wizard  •  профиль/profile: ${SSHD_WZ_PROFILE}  •  цель/target: ${SSHD_WZ_TARGET}" "${SSHD_WZ_ST_TITLE}"
}

# @private Put a row and erase the tail left over from a longer previous text
# @private Нарисовать строку и стереть хвост от более длинного прежнего текста
# @param $1 row, $2 col, $3 text, $4 style, $5 length-map name, $6 key
sshd_wz::put_row() {
    local -i r="$1" c="$2"
    local text="$3" st="$4"
    local -n __lenmap="$5"
    local key="$6"
    local -i prev="${__lenmap[${key}]:-0}" len=${#text}
    tui::put "${r}" "${c}" "${text}" "${st}"
    if (( prev > len )); then
        printf -v SSHD_WZ_PAD '%*s' $(( prev - len )) ''
        tui::put "${r}" $(( c + len )) "${SSHD_WZ_PAD}" ""
    fi
    __lenmap["${key}"]="${len}"
    return 0
}

# @private Paint one section row / Нарисовать одну строку секций
sshd_wz::paint_section_row() {
    local -i i="$1"
    local -i row=$(( 3 + i ))
    local name="${SSHD_WZ_SECTIONS[$i]:-}"
    local text="  ${name}" st=""
    if (( i == SSHD_WZ_SECTION )); then
        text="▸ ${name}"
        if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then st="${SSHD_WZ_ST_SEL}"; else st="${SSHD_WZ_ST_SEL_OFF}"; fi
    fi
    sshd_wz::put_row "${row}" 3 "${text}" "${st}" SSHD_WZ_SEC_LEN "${i}"
}

sshd_wz::draw_sections() {
    tui::box 2 1 26 "${TUI_LINES_MINUS}" "Секции / Sections" "${SSHD_WZ_ST_SEC}"
    local -i i
    for (( i = 0; i < ${#SSHD_WZ_SECTIONS[@]}; i++ )); do
        sshd_wz::paint_section_row "${i}"
    done
}

# @private Paint one parameter row (blank if the index is past the list)
# @private Нарисовать одну строку параметра (пусто, если индекс за списком)
sshd_wz::paint_param_row() {
    local -i i="$1"
    local -i row=$(( 3 + i ))
    local name="${SSHD_WZ_NAMES[$i]:-}"
    local text="" st=""
    if is::not_empty "${name}"; then
        local value="${SSHD_WZ_VALUES[$name]:-}"
        text="${name} = ${value}"
        if (( i == SSHD_WZ_SELECT )); then
            if [[ "${SSHD_WZ_FOCUS}" == "params" ]]; then st="${SSHD_WZ_ST_SEL}"; else st="${SSHD_WZ_ST_SEL_OFF}"; fi
        elif is::not_empty "${value}"; then
            st="${SSHD_WZ_ST_OK}"
        else
            st="${SSHD_WZ_ST_DIM}"
        fi
    fi
    sshd_wz::put_row "${row}" 30 "${text}" "${st}" SSHD_WZ_PAR_LEN "${i}"
}

# @private Repaint param rows only (box borders are static)
# @private Перерисовать только строки параметров (рамка статична)
sshd_wz::paint_params_rows() {
    local -i n=${#SSHD_WZ_NAMES[@]}
    local -i total=$(( n > SSHD_WZ_PARAMS_PAINTED ? n : SSHD_WZ_PARAMS_PAINTED ))
    local -i i
    for (( i = 0; i < total; i++ )); do
        sshd_wz::paint_param_row "${i}"
    done
    SSHD_WZ_PARAMS_PAINTED=$n
    return 0
}

sshd_wz::draw_params() {
    local -i top=2 left=28
    local -i width=$(( TUI_COLS - left - 1 ))
    local -i height=$(( TUI_LINES - 8 ))
    tui::box "${top}" "${left}" "${width}" "${height}" "Параметры / Parameters" "${SSHD_WZ_ST_PAR}"
    sshd_wz::paint_params_rows
}

# @private Repaint the three desc text rows (the desc box is static).
#   Layout (каждая строка шириной в TUI_COLS):
#   row 1 — ping "Параметр: <name>  [section/<type>]  = <value>"
#   row 2 — TIP line 1
#   row 3 — TIP line 2 — the second tip line
# @private Перерисовать три текстовые строки подсказки (рамка статична).
sshd_wz::paint_desc_rows() {
    local -i top=$(( TUI_LINES - 5 ))
    local name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    local meta section rtype def rec cur
    if is::not_empty "${name}"; then
        meta="${SSHD_PARAMS[$name]:-}"
        section="${meta%%|*}"
        rtype="${meta#*|}"; rtype="${rtype%%|*}"
        # 4-field meta: section|type|default|recommended. To grab the third
        # field, strip TWO `|*` from the front so we keep the suffix `default|recommended`
        # and then peel the recommended off with `%%|*`. Missing `|` would silently
        # return the second field — wrong but not loud.
        def_raw="${meta#*|*|}"; def="${def_raw%%|*}"
        rec="${meta##*|}"
        cur="${SSHD_WZ_VALUES[$name]:-}"
        local head
        head="Параметр: ${name}  [${section}/${rtype}]  = ${cur:-<empty>}"
        # Если значение отличается от рекомендованного — покажем разницу.
        # If the value differs from the recommended one, show the delta.
        if [[ -n "${cur}" && "${cur}" != "${rec}" && "${rec}" != "" ]]; then
            head="${head}  ·  рекомендовано / recommended ${rec}  ·  default ${def:-<none>}"
        elif [[ -z "${cur}" && -n "${def}" ]]; then
            head="${head}  ·  default ${def}"
        fi
    else
        head="Параметр: <no selection>"
    fi
    sshd_wz::put_row $(( top + 1 )) 3 "${head}" "${SSHD_WZ_ST_DIM}" SSHD_WZ_DESC_LEN 0
    sshd_wz::put_row $(( top + 2 )) 3 "${SSHD_WZ_TIP1:-}" "" SSHD_WZ_DESC_LEN 1
    sshd_wz::put_row $(( top + 3 )) 3 "${SSHD_WZ_TIP2:-}" "${SSHD_WZ_ST_DIM}" SSHD_WZ_DESC_LEN 2
    return 0
}

# @private Pre-split the selected param tip into two lines so paint_desc_rows
#   never forks a mapfile subshell.
# @private Предрасколоть подсказку выбранного параметра на две строки, чтобы
#   paint_desc_rows не форкал подшелл через mapfile.
sshd_wz::cache_tip() {
    local name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    SSHD_WZ_TIP1="" SSHD_WZ_TIP2=""
    is::empty "${name}" && return 0
    local tip="${SSHD_TIPS[$name]:-}"
    is::empty "${tip}" && return 0
    # Двухстрочный tip: первая строка до '\n', вторая — после. read -d ''
    #   тут не нужен — он ждёт EOF и блокирует; просто два параметризованных
    #   извлечения.
    # Two-line tip: line 1 = before '\n', line 2 = after. read -d '' isn't
    #   suitable here (it blocks on EOF), so use two substring extractions.
    SSHD_WZ_TIP1="${tip%%$'\\n'*}"
    [[ "${tip}" == *$'\n'* ]] && SSHD_WZ_TIP2="${tip#*$'\n'}"
    return 0
}

sshd_wz::draw_desc() {
    local -i top=$(( TUI_LINES - 5 ))
    tui::box "${top}" 1 "${TUI_COLS}" 5 "Подсказка / Tip" "${SSHD_WZ_ST_DESC}"
    sshd_wz::paint_desc_rows
}

sshd_wz::update_desc() { sshd_wz::cache_tip; sshd_wz::paint_desc_rows; }

sshd_wz::draw_status() {
    # Read the prepared string, do not fork per status repaint / Читаем готовую
    # строку, а не форкаемся на каждую перерисовку статуса
    if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
        tui::statusbar "${SSHD_WZ_HINT_MENU_RU}" "${SSHD_WZ_STATUS}"
    else
        tui::statusbar "${SSHD_WZ_HINT_PARAMS_RU}" "${SSHD_WZ_STATUS}"
    fi
}

# @description EN hint band — list of one-shot keys rendered on the bottom
#   status-bar. Single source of truth, returned as a single string so the
#   test can grep for `E EDITOR` / `Pg PAGER(less)`.
sshd_wz::hint_band_text_en() {
    if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
        printf '%s\n' "  ↑↓ section · → params · P profile (switch) · V preview(in-wiz) · E EDITOR · Pg PAGER(less) · A apply · S save · B backups · ? help · q quit"
    else
        printf '%s\n' "  ↑↓ param · ← menu · Enter edit · T target · P profile (switch) · V preview(in-wiz) · E EDITOR · Pg PAGER(less) · A apply · S save · B backups · R reset · U undo · ? help · q quit"
    fi
}

# @description RU hint band — аналог hint_band_text_en, по-русски.
# @global SSHD_WZ_HINT_MENU_RU — Sshd wizard: RU status hint for the section menu (category: const)
# @global SSHD_WZ_HINT_MENU_RU — Визард sshd: RU-подсказка для меню разделов (категория: const)
declare -g SSHD_WZ_HINT_MENU_RU="  ↑↓ секция · → параметры · P профиль (смена) · V preview(в-виз) · E EDITOR · Pg PAGER(less) · A apply · S save · B backups · ? справка · q выход"
# @global SSHD_WZ_HINT_PARAMS_RU — Sshd wizard: RU status hint for the parameter list (category: const)
# @global SSHD_WZ_HINT_PARAMS_RU — Визард sshd: RU-подсказка для списка параметров (категория: const)
declare -g SSHD_WZ_HINT_PARAMS_RU="  ↑↓ параметр · ← меню · Enter правка · T цель · P профиль (смена) · V preview(в-виз) · E EDITOR · Pg PAGER(less) · A apply · S save · B backups · R сброс · U откат · ? справка · q выход"

sshd_wz::hint_band_text_ru() {
    if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
        printf '%s\n' "${SSHD_WZ_HINT_MENU_RU}"
    else
        printf '%s\n' "${SSHD_WZ_HINT_PARAMS_RU}"
    fi
}

# @private Full repaint: clear + the whole frame (start/resize/modal/section).
#   Styles are cached once in "ready" (clone cost: ~38 ms / 11 fork'ов per
#   call). repeat only when the terminal forces it (resize clears state).
# @private Полная перерисовка: очистка и весь кадр (старт/resize/модалка/секция).
#   Стили кэшируются один раз в "ready"; повторяются только при изменении
#   состояния терминала после resize.
sshd_wz::paint_all() {
    # Клампинг маленького терминала: пока TUI_LINES_MINUS становился
    # отрицательным при TUI_LINES<7, боксы draw_sections/draw_desc/draw_status
    # получали отрицательные размеры и сжимались в 0-строчные боксы,
    # после чего resize не «чувствовался» — старый layout залипал на буфере.
    # Теперь: минимальная внутренняя высота 0, ассеты боксов раскрадут сами
    # себя по месту. Если оператор работает в окне 5 строк, layout коллапсирует
    # чисто, а не с артефактами.
    local -i sz=$(( TUI_LINES - 7 ))
    (( sz < 0 )) && sz=0
    TUI_LINES_MINUS="${sz}"
    tui::border::set rounded
    (( SSHD_WZ_STYLES_READY == 0 )) && { sshd_wz::cache_styles; SSHD_WZ_STYLES_READY=1; }
    sshd_wz::cache_tip
    # Full repaint: blank the terminal once and rebuild. Erasing a stale
    # full-screen preview cell by cell cost ~7000 cursor moves; one clear is
    # effectively free. С полной перерисовкой: очищаем терминал один раз;
    # поштучное стирание старого полноэкранного превью стоило ~7000
    # перемещений курсора.
    tui::screen_reset
    SSHD_WZ_PARAMS_PAINTED=0
    SSHD_WZ_SEC_LEN=()
    SSHD_WZ_PAR_LEN=()
    SSHD_WZ_DESC_LEN=()
    sshd_wz::draw_title
    sshd_wz::draw_sections
    sshd_wz::draw_params
    sshd_wz::draw_desc
    sshd_wz::draw_status
}

# Legacy alias used by tests / Алиас для тестов
sshd_wz::draw() { sshd_wz::paint_all; }

sshd_wz::draw_help() {
    # Размеры модалки:
    #   width 72 — самая широкая строка это
    #     "R — сброс параметра к дефолту / reset param to default" → подобрано.
    #   height 17 — заголовок (1) + верхний паддинг (1) + 14 строк команд
    #   (включая E/Pg) = 16 + нижняя подсказка "Enter/Esc — закрыть" внутри
    #   рамки. Должны вмещаться 14 команд + 1 хинт = 15 строк внутри рамки
    #   (h-2=15 при h=17).
    local -i w=72 h=17
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Справка / Help" "${SSHD_WZ_ST_BOX_CYAN}"
    tui::put $(( by + 2 )) $(( bx + 2 )) "←→  секция / section" ""
    tui::put $(( by + 3 )) $(( bx + 2 )) "↑↓  параметр / param" ""
    tui::put $(( by + 4 )) $(( bx + 2 )) "Enter — правка значения / edit value" ""
    tui::put $(( by + 5 )) $(( bx + 2 )) "T — цель (dropin/main/print) · C — критерии Match" ""
    tui::put $(( by + 6 )) $(( bx + 2 )) "P — профиль (basic/strict/paranoid/custom)" ""
    tui::put $(( by + 7 )) $(( bx + 2 )) "M — секция Match/chroot · V — предпросмотр" ""
    tui::put $(( by + 8 )) $(( bx + 2 )) "A — применить / apply" ""
    tui::put $(( by + 9 )) $(( bx + 2 )) "R — сброс параметра к дефолту / reset param to default" ""
    tui::put $(( by + 10 )) $(( bx + 2 )) "U — откатить правку / undo last edit" ""
    tui::put $(( by + 11 )) $(( bx + 2 )) "S — сохранить в файл / save to file" ""
    tui::put $(( by + 12 )) $(( bx + 2 )) "B — резервные копии / backups" ""
    tui::put $(( by + 13 )) $(( bx + 2 )) "E — внешний редактор (\$EDITOR)" ""
    tui::put $(( by + 14 )) $(( bx + 2 )) "Pg — пейджер (\$PAGER)" ""
    tui::put $(( by + 15 )) $(( bx + 2 )) "Enter/Esc — закрыть / close" "${SSHD_WZ_ST_DIM}"
}

# Preview / Apply / Просмотр и применение

# @private Render current values as config text / Отрендерить текущие значения
sshd_wz::render_config() {
    local name value
    {
        for name in "${SSHD_PARAM_ORDER[@]}"; do
            value="${SSHD_WZ_VALUES[$name]:-}"
            is::not_empty "${value}" || continue
            [[ "${SSHD_PARAMS[$name]%%|*}" == "Match" ]] && continue
            printf '%s=%s\n' "${name}" "${value}"
        done
        local -a mparams=()
        for name in "${SSHD_PARAM_ORDER[@]}"; do
            value="${SSHD_WZ_VALUES[$name]:-}"
            is::not_empty "${value}" || continue
            [[ "${SSHD_PARAMS[$name]%%|*}" == "Match" ]] || continue
            mparams+=("${name}=${value}")
        done
        if (( ${#mparams[@]} > 0 )); then
            printf '@match %s\n' "${SSHD_WZ_MATCH_CRITERIA}"
            printf '%s\n' "${mparams[@]}"
            printf '\n'
        fi
    } | sshd::render
}

# @private Cache the rendered sshd config AND pre-split it into lines so
#   draw_preview is fork-free and the preview modal opens with content
#   already in the cache (first-frame correctness).
# @private Закэшировать отрендеренный sshd-конфиг И предразбить на строки
#   чтобы draw_preview был без форка и первый кадр preview был корректен.
sshd_wz::cache_render() {
    SSHD_WZ_RENDERED="$(sshd_wz::render_config)"
    # Split the cached config into lines using bash parameter expansion.
    # "read -ra lines" with IFS=$'\n' against a here-string DOES NOT split
    # multi-line input in bash 4 — the whole text becomes a single element
    # and only one row gets painted. Parameter expansion has no fork.
    SSHD_WZ_RENDER_LINES=()
    local _cur="${SSHD_WZ_RENDERED}"
    while :; do
        SSHD_WZ_RENDER_LINES+=("${_cur%%$'\n'*}")
        [[ "${_cur}" == *$'\n'* ]] || break
        _cur="${_cur#*$'\n'}"
    done
}

# @private Invalidate the rendered cache (called when any value changes).
# @private Сбросить кеш рендера (вызов при любом изменении значения).
sshd_wz::drop_render() {
    SSHD_WZ_RENDERED=""
    SSHD_WZ_RENDER_LINES=()
}

# @description Write the wizard's current rendered config into a fresh
#   temp file prepended with a bilingual "managed by sshd_wizard" banner.
#   Returns the chosen path on stdout. Used by both the editor (E) and the
#   pager (Pg) flows — split out so tests can verify the contract without
#   firing up nano/less in CI.
# @description Записать текущий отрендеренный конфиг визарда в свежий
#   временный файл, добавив в начало двуязычный комментарий «managed by
#   sshd_wizard». Печатает путь в stdout. Используется обоими путями —
#   редактора (E) и пейджера (Pg) — и вынесен отдельно, чтобы тесты
#   проверяли контракт без запуска nano/less.
# @stdout absolute path to the freshly created temp file (or empty on failure)
sshd_wz::write_editor_file() {
    sshd_wz::cache_render
    local tmp
    # mktemp с явным суффиксом .conf: $EDITOR/Vim обычно подсвечивает синтаксис
    # по расширению. mktemp -t <prefix>.XXXXXX.<suffix> поддерживается и в
    # busybox, и в GNU coreutils.
    tmp="$(mktemp -t sshd-wz-edit.XXXXXX.conf 2>/dev/null)" || return 1
    {
        # Комментарий — для человека, открывшего файл напрямую. Визард всё
        # ещё остаётся источником истины; правки в редакторе сохраняются в
        # отдельный override и применяются только при явном согласии.
        printf '# managed by sshd_wizard — не редактируйте без присмотра\n'
        printf '# managed by sshd_wizard — do not edit unless you know why\n'
        printf '%s\n' "${SSHD_WZ_RENDERED}"
    } > "${tmp}"
    printf '%s\n' "${tmp}"
    return 0
}

# @description Stage the editor flow: write the temp file and pick a
#   binary. Stores the path in SSHD_WZ_EDITOR_FILE so the main loop can
#   `tui::quit` + `exec` it. On success returns 0; on no-editor returns 1
#   and EDITOR_RESOLVED is empty.
# @description Подготовить запуск редактора: создать временный файл и
#   выбрать программу. Путь сохраняется в SSHD_WZ_EDITOR_FILE; главный
#   цикл делает tui::quit + exec. На успех rc=0; если редактор не
#   найден — rc=1 и EDITOR_RESOLVED пустой.
sshd_wz::open_editor() {
    _sshd_wz_log "open_editor: enter; VISUAL='${VISUAL-}' EDITOR='${EDITOR-}'"
    SSHD_WZ_EDITOR_DISPATCHED=1
    SSHD_WZ_EDITOR_FILE=""
    local tmp
    tmp="$(sshd_wz::write_editor_file)" || { _sshd_wz_log "open_editor: write_editor_file failed"; return 1; }
    SSHD_WZ_EDITOR_FILE="${tmp}"
    _sshd_wz_log "open_editor: file='${tmp}'"
    editor::pick || { _sshd_wz_log "open_editor: editor::pick failed (rc=$?)"; return 1; }
    _sshd_wz_log "open_editor: picked='${EDITOR_RESOLVED}'"
    return 0
}

# @description Stage the pager flow: write the temp file and pick a
#   binary. Same shape as open_editor but read-only.
# @description Подготовить запуск пейджера: создать временный файл и
#   выбрать программу. То же, что open_editor, но в режиме чтения.
sshd_wz::open_pager() {
    _sshd_wz_log "open_pager: enter; PAGER='${PAGER-}'"
    SSHD_WZ_PAGER_DISPATCHED=1
    SSHD_WZ_PAGER_FILE=""
    local tmp
    tmp="$(sshd_wz::write_editor_file)" || { _sshd_wz_log "open_pager: write_editor_file failed"; return 1; }
    SSHD_WZ_PAGER_FILE="${tmp}"
    _sshd_wz_log "open_pager: file='${tmp}'"
    pager::pick || { _sshd_wz_log "open_pager: pager::pick failed (rc=$?)"; return 1; }
    _sshd_wz_log "open_pager: picked='${PAGER_RESOLVED}'"
    return 0
}

# @description Если нажатие E/Pg поставило SSHD_WZ_EDITOR_FILE /
#   SSHD_WZ_PAGER_FILE и соответствующая программа резолвится — выйти из
#   TUI, запустить внешнюю программу на временном файле, после возврата
#   восстановить TUI и перерисовать визард. Применение правок из
#   редактора (SSHD_WZ_FILE_OVERRIDE) намеренно оставлено отдельным
#   шагом — здесь только «зайти и выйти».
sshd_wz::maybe_invoke_editor_pager() {
    # Хелпер: нормализовать TTY после внешней программы. Vim/nano/joe
    # могут оставить stty в неожиданных режимах (raw-без-echo,
    # inverted-icannon + disabled-extproc), и tui::init тогда не сможет
    # перевести его обратно в raw. Это и был «виснет после выхода
    # из редактора». Два немощных вызова stty под 2>/dev/null: если
    # termios sane доступен — применим, иначе вернёмся к cooked-mode.
    _sshd_wz_normalize_tty() {
        stty sane 2>/dev/null && return 0
        stty cooked echo icanon 2>/dev/null || true
        return 0
    }

    if [[ -n "${SSHD_WZ_EDITOR_FILE}" && -n "${EDITOR_RESOLVED:-}" ]]; then
        _sshd_wz_log "maybe_invoke: branch=editor; file='${SSHD_WZ_EDITOR_FILE}' cmd='${EDITOR_RESOLVED}'"
        local file="${SSHD_WZ_EDITOR_FILE}" ed="${EDITOR_RESOLVED}"
        # Сбрасываем флаг ДО exec, чтобы повторный цикл (после возврата)
        # не зациклился. SSHD_WZ_EDITOR_FILE / EDITOR_RESOLVED оставляем
        # живыми — render_config их не трогает, и apply обычным путём
        # берёт SSHD_WZ_VALUES, а не файл.
        SSHD_WZ_EDITOR_FILE=""
        _sshd_wz_log "maybe_invoke: tui::quit begin (out of TUI)"
        tui::quit
        _sshd_wz_log "maybe_invoke: exec cmd='${ed}' file='${file}' begin"
        # `set -e` is active in the real entry point: an editor that exits
        # non-zero (`:cq`, a crash) must not abort the wizard — restore the
        # TUI and report the status instead.
        # В точке входа включён `set -e`: ненулевой код редактора (`:cq`, сбой)
        # не должен убивать визард — возвращаем TUI и показываем статус.
        local rc=0
        "${ed}" "${file}" || rc=$?
        _sshd_wz_log "maybe_invoke: editor exited rc=$rc"
        # Нормализуем TTY перед повторным raw-режимом — иначе редакторы типа
        # vim/jed/joe оставляют termios в «сыром но без echo», и tui::init
        # не может это поправить одним stty -icanon -echo.
        _sshd_wz_log "maybe_invoke: normalize_tty begin (stty sane || cooked)"
        _sshd_wz_normalize_tty
        _sshd_wz_log "maybe_invoke: tui::init begin (re-enter TUI)"
        tui::init
        # Editors (vim) may answer terminal queries / leave focus/mouse/kitty
        # reports queued. Drain longer than one frame so slow replies don't
        # leak into key_read as garbage keys.
        # Редакторы (vim) могут оставить ответы на запросы терминала; читаем
        # дольше одного кадра, чтобы мусор не попал в key_read.
        tui::drain_input 0.15
        tui::drain_input 0.05
        _sshd_wz_log "maybe_invoke: paint_all begin"
        sshd_wz::paint_all
        SSHD_WZ_STATUS="Отредактировано во внешнем редакторе / edited in \$EDITOR (см. ${file})"
        sshd_wz::draw_status
        _sshd_wz_log "maybe_invoke: branch=editor done"
    elif [[ -n "${SSHD_WZ_PAGER_FILE}" && -n "${PAGER_RESOLVED:-}" ]]; then
        _sshd_wz_log "maybe_invoke: branch=pager; file='${SSHD_WZ_PAGER_FILE}' cmd='${PAGER_RESOLVED}'"
        local file="${SSHD_WZ_PAGER_FILE}" pg="${PAGER_RESOLVED}"
        SSHD_WZ_PAGER_FILE=""
        _sshd_wz_log "maybe_invoke: tui::quit begin"
        tui::quit
        _sshd_wz_log "maybe_invoke: exec pager='${pg}' file='${file}' </dev/null begin"
        "${pg}" "${file}" </dev/null || true
        _sshd_wz_log "maybe_invoke: pager exited"
        _sshd_wz_normalize_tty
        tui::init
        tui::drain_input 0.15
        tui::drain_input 0.05
        sshd_wz::paint_all
        _sshd_wz_log "maybe_invoke: branch=pager done"
    else
        _sshd_wz_log "maybe_invoke: no editor nor pager file set; nothing to invoke (will only redraw)"
    fi
    return 0
}

sshd_wz::draw_preview() {
    _sshd_wz_log "draw_preview: enter; TUI_COLS=$TUI_COLS TUI_LINES=$TUI_LINES rendered_lines=${#SSHD_WZ_RENDER_LINES[@]} rendered_chars=${#SSHD_WZ_RENDERED}"
    # Force one regeneration up-front so the very first paint contains the
    # full config, not an empty box that fills only after another frame.
    is::empty "${SSHD_WZ_RENDERED}" && sshd_wz::cache_render
    # The preview is read-only: nothing in it can change while the modal is
    # open. modal::draw_all calls this on every loop iteration, and redrawing a
    # 174x40 frame is ~7000 tui::put calls (~0.4 s at that size) — keys feel
    # stuck. Reuse the frame until the size or the config text changes.
    # Превью read-only: пока модалка открыта, в ней ничего не меняется.
    # modal::draw_all зовёт эту функцию на каждой итерации, а перерисовка
    # кадра 174x40 — ~7000 вызовов tui::put (~0,4 с) — клавиши «залипают».
    # Переиспользуем кадр, пока не изменился размер или текст конфига.
    # TUI_FULL=1 means the buffer was cleared (open/resize/explicit clear), so
    # the cached pixels are gone even when the text is unchanged — redraw.
    # TUI_FULL=1 значит буфер очищен (открытие/resize/явная очистка), и
    # закешированные пиксели потеряны даже при том же тексте — рисуем заново.
    local _size="${TUI_COLS}x${TUI_LINES}"
    if (( TUI_FULL == 0 && SSHD_WZ_PREVIEW_DIRTY == 0 )) \
        && [[ "${SSHD_WZ_PREVIEW_SIZE}" == "${_size}" ]] \
        && [[ "${SSHD_WZ_PREVIEW_TEXT}" == "${SSHD_WZ_RENDERED}" ]]; then
        _sshd_wz_log "draw_preview: cached frame (skip redraw)"
        return 0
    fi
    # Full-screen read-only modal: blank the entire buffer first, otherwise the
    # base wizard (section/param lists, hint band, layout corners) shows through
    # the preview margins — the "V shows garbage" report. A preview replaces the
    # screen, it does not float over it. Enter/Esc/q closes back to the wizard.
    # Полноэкранная read-only модалка: сначала чистим весь буфер, иначе базовый
    # визард (списки, hint-band, углы раскладки) просвечивает по краям превью —
    # тот самый «V показывает мусор». Превью заменяет экран. Enter/Esc/q — назад.
    local -i w="${TUI_COLS}" h="${TUI_LINES}"
    # The preview replaces the screen. Clearing the physical screen costs one
    # escape instead of w*h tui::put calls (~7000 on 174x40) and also drops
    # the base frame's styles — tui::fill with an empty style left the old
    # SGR on the spaces, the "grey background" in the preview.
    # Превью заменяет экран. Очистка терминала — одна escape-последова-
    # тельность вместо w*h вызовов tui::put (~7000 на 174x40) и заодно
    # сбрасывает стили базового кадра: tui::fill с пустым стилем оставлял
    # старый SGR на пробелах — тот самый «серый фон» в превью.
    tui::screen_reset
    _sshd_wz_log "draw_preview: full-screen box w=$w h=$h"
    tui::box 1 1 "${w}" "${h}" "Предпросмотр / Preview" "${SSHD_WZ_ST_PREVIEW}"
    # Last interior row (h-1) is the close hint, so config lines stop at h-2.
    local -i i drawn=0
    for (( i = 0; i < h - 3 && i < ${#SSHD_WZ_RENDER_LINES[@]}; i++ )); do
        tui::put $(( 2 + i )) 3 "${SSHD_WZ_RENDER_LINES[$i]:0:$(( w - 4 ))}" ""
        drawn=$(( drawn + 1 ))
    done
    tui::put "$(( h - 1 ))" 3 "Enter / Esc / q — закрыть / close" "${SSHD_WZ_ST_DIM:-}"
    SSHD_WZ_PREVIEW_DIRTY=0
    SSHD_WZ_PREVIEW_SIZE="${_size}"
    SSHD_WZ_PREVIEW_TEXT="${SSHD_WZ_RENDERED}"
    _sshd_wz_log "draw_preview: drew=${drawn} lines; first_line='${SSHD_WZ_RENDER_LINES[0]:0:60}'"
}

sshd_wz::open_preview() {
    # Recompute the rendered config *before* opening the modal so the first
    # draw_preview call already has content in the cache and the first frame
    # of the preview modal matches subsequent frames.
    sshd_wz::cache_render
    # Fresh modal: rebuild the cached frame even if the text is unchanged
    # (the buffer may have been cleared while the modal was closed).
    SSHD_WZ_PREVIEW_DIRTY=1
    tui::modal::open preview sshd_wz::draw_preview
}

sshd_wz::modal_result_draw() {
    local -i w=64 h=6
    tui::center "${w}" "${h}"
    tui::box "${TUI_CENTER_Y}" "${TUI_CENTER_X}" "${w}" "${h}" "Результат / Result" "${SSHD_WZ_ST_BOX_CYAN}"
    tui::put $(( TUI_CENTER_Y + 2 )) $(( TUI_CENTER_X + 2 )) "${SSHD_WZ_STATUS:0:$(( w - 4 ))}" ""
    tui::put $(( TUI_CENTER_Y + 4 )) $(( TUI_CENTER_X + 2 )) "Enter — закрыть / close" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::apply() {
    if [[ "${SSHD_WZ_TARGET}" == "print" ]]; then
        SSHD_WZ_VIEW="preview"
        sshd_wz::open_preview
        return 0
    fi
    # Умолчание — No: запись в /etc/ssh и reload требуют осознанного выбора /
    # default is No: writing /etc/ssh + reload must be a deliberate choice
    # Surface the up-coming backup target so the user sees what will be
    # preserved before pressing Yes.
    if [[ "${SSHD_WZ_TARGET}" == "dropin" ]]; then
        SSHD_WZ_BACKUP_HINT="$(sshd::next_backup "${BS_SSHD_DIR}/${BS_SSHD_DROPIN}")"
    else
        SSHD_WZ_BACKUP_HINT="$(sshd::next_backup "${BS_SSHD_MAIN}")"
    fi
    SSHD_WZ_CONFIRM_SEL=1
    tui::modal::open confirm sshd_wz::modal_confirm_draw
    return 0
}

sshd_wz::modal_confirm_draw() {
    local msg="Записать в ${SSHD_WZ_TARGET} и reload? / write and reload?"
    if is::not_empty "${SSHD_WZ_BACKUP_HINT}"; then
        msg="${msg}\nBACKUP: ${SSHD_WZ_BACKUP_HINT}"
    else
        msg="${msg}\n(нового backup еще нет — будет создан файл / no existing file to back up)"
    fi
    tui::confirm "Применить / Apply" "${msg}" "${SSHD_WZ_CONFIRM_SEL}"
}

sshd_wz::do_apply() {
    # local + присваивание раздельно: иначе статус mktemp маскируется / split
    # local and assignment: otherwise mktemp's exit status is masked
    local tmpf
    if ! tmpf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wizard.XXXXXX.conf")"; then
        SSHD_WZ_STATUS="Ошибка / Error: mktemp"
        tui::modal::open result sshd_wz::modal_result_draw
        return 0
    fi
    local rc=0
    sshd_wz::render_config > "${tmpf}" || rc=$?
    if (( rc == 0 )); then
        if [[ "${SSHD_WZ_TARGET}" == "main" ]]; then
            sshd::install_main "${tmpf}" || rc=$?
        else
            sshd::install "${tmpf}" || rc=$?
        fi
    fi
    rm -f -- "${tmpf}"
    if (( rc == 0 )); then
        SSHD_WZ_STATUS="Установлено / Installed (${SSHD_WZ_TARGET})"
    else
        SSHD_WZ_STATUS="Ошибка / Error: ${rc}"
    fi
    tui::modal::open result sshd_wz::modal_result_draw
    return 0
}

sshd_wz::handle_confirm_key() {
    case "${TUI_KEY}" in
        ENTER) tui::modal::close; (( SSHD_WZ_CONFIRM_SEL == 0 )) && sshd_wz::do_apply ;;
        ESC|n|N|н|Н) tui::modal::close ;;
        LEFT|RIGHT|TAB) SSHD_WZ_CONFIRM_SEL=$(( 1 - SSHD_WZ_CONFIRM_SEL )) ;;
        y|Y|д|Д) tui::modal::close; sshd_wz::do_apply ;;
        *) : ;;
    esac
    return 0
}

sshd_wz::cycle_target() {
    case "${SSHD_WZ_TARGET}" in
        dropin) SSHD_WZ_TARGET="main" ;;
        main)   SSHD_WZ_TARGET="print" ;;
        *)      SSHD_WZ_TARGET="dropin" ;;
    esac
    return 0
}

sshd_wz::begin_match_edit() {
    SSHD_WZ_MATCH_VALUE="${SSHD_WZ_MATCH_CRITERIA}"
    SSHD_WZ_MATCH_CURSOR=${#SSHD_WZ_MATCH_VALUE}
    tui::modal::open matchcrit sshd_wz::modal_match_draw
    return 0
}

sshd_wz::modal_match_draw() {
    local -i w=64 h=6
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Match критерии / criteria" "${SSHD_WZ_ST_BOX_CYAN}"
    tui::put $(( by + 1 )) $(( bx + 2 )) "напр. / e.g. User alice · Group sftponly · Address 10.0.0.0/8" "${SSHD_WZ_ST_DIM}"
    tui::input $(( by + 2 )) $(( bx + 2 )) $(( w - 4 )) "${SSHD_WZ_MATCH_VALUE}" "${SSHD_WZ_MATCH_CURSOR}"
    tui::put $(( by + h - 1 )) $(( bx + 2 )) "Enter — OK · Esc — назад / back" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::handle_match_key() {
    case "${TUI_KEY}" in
        ENTER)
            if is::not_empty "${SSHD_WZ_MATCH_VALUE}"; then
                SSHD_WZ_MATCH_CRITERIA="${SSHD_WZ_MATCH_VALUE}"
                sshd_wz::drop_render
            fi
            tui::modal::close
            ;;
        ESC) tui::modal::close ;;
        BACKSPACE)
            (( SSHD_WZ_MATCH_CURSOR > 0 )) || return 0
            SSHD_WZ_MATCH_VALUE="${SSHD_WZ_MATCH_VALUE:0:SSHD_WZ_MATCH_CURSOR-1}${SSHD_WZ_MATCH_VALUE:SSHD_WZ_MATCH_CURSOR}"
            SSHD_WZ_MATCH_CURSOR=$(( SSHD_WZ_MATCH_CURSOR - 1 ))
            ;;
        LEFT)  (( SSHD_WZ_MATCH_CURSOR > 0 )) && SSHD_WZ_MATCH_CURSOR=$(( SSHD_WZ_MATCH_CURSOR - 1 )) ;;
        RIGHT) (( SSHD_WZ_MATCH_CURSOR < ${#SSHD_WZ_MATCH_VALUE} )) && SSHD_WZ_MATCH_CURSOR=$(( SSHD_WZ_MATCH_CURSOR + 1 )) ;;
        *)
            if [[ "${TUI_KEY}" =~ ^[[:print:]]+$ && ${#TUI_KEY} -eq 1 ]]; then
                SSHD_WZ_MATCH_VALUE="${SSHD_WZ_MATCH_VALUE:0:SSHD_WZ_MATCH_CURSOR}${TUI_KEY}${SSHD_WZ_MATCH_VALUE:SSHD_WZ_MATCH_CURSOR}"
                SSHD_WZ_MATCH_CURSOR=$(( SSHD_WZ_MATCH_CURSOR + 1 ))
            fi
            ;;
    esac
    return 0
}

sshd_wz::cycle_profile() {
    case "${SSHD_WZ_PROFILE}" in
        custom)   sshd_wz::apply_profile basic ;;
        basic)    sshd_wz::apply_profile strict ;;
        strict)   sshd_wz::apply_profile paranoid ;;
        paranoid) sshd_wz::apply_profile custom ;;
        *)        sshd_wz::apply_profile basic ;;
    esac
    return 0
}

sshd_wz::jump_match() {
    local -i old="${SSHD_WZ_SECTION}" i
    for i in "${!SSHD_WZ_SECTIONS[@]}"; do
        if [[ "${SSHD_WZ_SECTIONS[$i]}" == "Match" && i -ne old ]]; then
            SSHD_WZ_SECTION=$i; SSHD_WZ_SELECT=0; sshd_wz::load_names
            sshd_wz::paint_section_row "$old"
            sshd_wz::paint_section_row "$i"
            sshd_wz::paint_params_rows
            sshd_wz::update_desc
            break
        fi
    done
    return 0
}

# Keys / Клавиши

# @private Repaint the selected rows of both panes (focus style change)
# @private Перерисовать выбранные строки обеих панелей (смена фокуса)
sshd_wz::repaint_selection() {
    sshd_wz::paint_section_row "${SSHD_WZ_SECTION}"
    sshd_wz::paint_param_row "${SSHD_WZ_SELECT}"
}

# @private Move the selection in the focused pane / Двигать выбор в панели под фокусом
sshd_wz::move_selection() {
    local -i d="$1"
    if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
        local -i old="${SSHD_WZ_SECTION}" n=${#SSHD_WZ_SECTIONS[@]} new=$(( SSHD_WZ_SECTION + d ))
        (( new < 0 || new >= n )) && return 0
        SSHD_WZ_SECTION=$new; SSHD_WZ_SELECT=0
        sshd_wz::load_names
        sshd_wz::paint_section_row "$old"
        sshd_wz::paint_section_row "$new"
        sshd_wz::paint_params_rows
        sshd_wz::update_desc
    else
        local -i old="${SSHD_WZ_SELECT}" n=${#SSHD_WZ_NAMES[@]} new=$(( SSHD_WZ_SELECT + d ))
        (( new < 0 || new >= n )) && return 0
        SSHD_WZ_SELECT=$new
        sshd_wz::paint_param_row "$old"
        sshd_wz::paint_param_row "$new"
        sshd_wz::update_desc
    fi
    return 0
}

# @private Switch focus between the menu and the params pane
# @private Переключить фокус между меню и панелью параметров
sshd_wz::set_focus() {
    local -r f="$1"
    [[ "${f}" == "${SSHD_WZ_FOCUS}" ]] && return 0
    SSHD_WZ_FOCUS="${f}"
    sshd_wz::repaint_selection
    sshd_wz::draw_status
    return 0
}

sshd_wz::handle_view_key() {
    case "${TUI_KEY}" in
        q|Q|й|Й) _sshd_wz_log "handle_view_key: q -> running=0"; return 1 ;;
        LEFT)  sshd_wz::set_focus menu ;;
        RIGHT) sshd_wz::set_focus params ;;
        UP|k|K|о|О)   sshd_wz::move_selection -1 ;;
        DOWN|j|J|л|Л) sshd_wz::move_selection 1 ;;
        ENTER)
            if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
                sshd_wz::set_focus params
            else
                sshd_wz::begin_edit
            fi
            ;;
        V|v) _sshd_wz_log "handle_view_key: V -> open_preview"; sshd_wz::open_preview ;;
        A|a) sshd_wz::apply ;;
        P|p) sshd_wz::cycle_profile; sshd_wz::draw_title; sshd_wz::paint_params_rows; sshd_wz::update_desc ;;
        # E открывает preview во внешнем $EDITOR (Vim/Nano/...). Главный
        # цикл после handle_view_key делает tui::quit + exec EDITOR_RESOLVED
        # SSHD_WZ_EDITOR_FILE + tui::init + paint_all; правки в файле
        # сохраняются в SSHD_WZ_EDITOR_FILE для возможного override.
        E|e) _sshd_wz_log "handle_view_key: E -> open_editor"; sshd_wz::open_editor ;;
        # Pg открывает preview во внешнем $PAGER (less/more) — read-only.
        # Pg instead of P because P is taken by the profile cycle.
        Pg|pg) _sshd_wz_log "handle_view_key: Pg -> open_pager"; sshd_wz::open_pager ;;
        T|t) sshd_wz::cycle_target; sshd_wz::draw_title ;;
        M|m) sshd_wz::jump_match ;;
        C|c) sshd_wz::begin_match_edit ;;
        # B lists existing backups for the chosen target and lets the
        # user restore one. The list is fed by sshd::list_backups —
        # (B — меню backup'ов текущей цели, можно восстановить).
        B|b) sshd_wz::begin_backups ;;
        # S saves the current values into a user-chosen file path
        # (S — сохранить текущие значения в указанный путь; no reload,
        # no target preset — caller names where the file lands).
        S|s) sshd_wz::begin_save ;;
        '?') tui::modal::open help sshd_wz::draw_help ;;
        # R resets the currently selected parameter to its catalog default
        # (R — сбросить выбранный параметр к дефолту каталога).
        R|r) sshd_wz::reset_selected; sshd_wz::paint_param_row "${SSHD_WZ_SELECT}"; sshd_wz::draw_status ;;
        # U undoes the last commit (по одному уровню) for the selected
        # parameter (U — откатить последний коммит выбранного параметра).
        U|u) sshd_wz::undo_selected; sshd_wz::paint_param_row "${SSHD_WZ_SELECT}"; sshd_wz::draw_status ;;
        *) : ;;
    esac
    return 0
}

# Main loop / Главный цикл

main() {
    local arg
    for arg in "$@"; do
        case "${arg}" in
            --help)
                printf 'BS sshd wizard — собирает sshd_config (drop-in или main).\n'
                printf 'Клавиши: ← меню · → параметры · ↑↓ выбор · Enter правка · T цель\n'
                printf '         P профиль (смена профиля) · M match · C критерии · V preview · A apply\n'
                printf '         S save · B backups · R reset · U undo · ? справка · q выход\n'
                printf 'Внешние программы (alt-screen выключается на время вызова):\n'
                printf '         E — \$EDITOR — открыть preview в редакторе и вернуться\n'
                printf '         Pg — \$PAGER — открыть preview в пейджере (read-only)\n'
                printf 'Диагностический трейс: --verbose (или BS_DEBUG_TUI=1)\n'
                printf '       логи пишутся в /tmp/sshd-wz-debug.log (или ${SSHD_WZ_DEBUG_LOG}).\n'
                return 0
                ;;
            --dry-run) BS_SSHD_DRY_RUN=1 ;;
            -v|--verbose) _sshd_wz_enable_verbose ;;
        esac
    done
    # Announce the trace file on the normal screen (stderr), before the
    # alt-screen takes over, so the operator knows where the log goes.
    if [[ "${BS_DEBUG_TUI:-0}" = "1" ]]; then
        printf 'Диагностический трейс → %s\nDiagnostic trace → %s\n' \
            "${SSHD_WZ_DEBUG_LOG}" "${SSHD_WZ_DEBUG_LOG}" >&2
    fi
    _sshd_wz_log "main: enter; pid=$$; args=$*"
    utils::attempt sshd::init
    _sshd_wz_log "main: sshd::init done; BS_SSHD_DRY_RUN=${BS_SSHD_DRY_RUN:-0}"
    sshd_wz::load_sections
    sshd_wz::load_names
    _sshd_wz_log "main: sections=${#SSHD_WZ_SECTIONS[@]}; names=${#SSHD_WZ_NAMES[@]} (first section=${SSHD_WZ_SECTION})"
    tui::init
    _sshd_wz_log "main: tui::init done; TUI_COLS=$TUI_COLS TUI_LINES=$TUI_LINES TUI_TRUECOLOR=$TUI_TRUECOLOR"
    sshd_wz::paint_all
    local running=1 top top_before iteration=0 drain_next=0
    while (( running )); do
        # `(( iteration++ ))` returns 1 when the pre-increment value is 0,
        # which kills the wizard on its very first iteration under `set -e`
        # (bs run / the entry point enables strict mode). Assign instead.
        iteration=$(( iteration + 1 ))
        _sshd_wz_log "iter=#${iteration}: loop-top; TUI_RESIZED=${TUI_RESIZED:-0} TUI_FULL=${TUI_FULL:-0}"
        if (( TUI_RESIZED == 1 )); then
            _sshd_wz_log "iter=#${iteration}: resize detected"
            # Debounce: terminal drag emits SIGWINCH repeatedly; wait for the
            # size to settle so we redraw once, not once per signal.
            # Дребезг: drag даёт серию SIGWINCH; ждём, пока размер устоится.
            sleep 0.08 2>/dev/null || true
            TUI_RESIZED=1
            local -i _sz_cols_before=${TUI_COLS} _sz_lines_before=${TUI_LINES}
            tui::handle_resize
            if (( TUI_COLS != _sz_cols_before || TUI_LINES != _sz_lines_before )); then
                # Styles cached by the first paint_all are still valid across
                # resize — only the dimensions change.
                sshd_wz::paint_all
            fi
            TUI_RESIZED=0
        fi
        tui::modal::draw_all
        tui::render
        # A key that closed a modal can auto-repeat while the base screen is
        # being repainted; the repeat would land in the base view and, for q,
        # quit the wizard. Drop input queued during that repaint.
        # Клавиша, закрывшая модалку, может автоповториться, пока рисуется
        # базовый экран; повтор попадёт в базовый вид и для q завершит визард.
        # Отбрасываем ввод, накопившийся за эту перерисовку.
        if (( drain_next )); then
            _sshd_wz_log "iter=#${iteration}: draining queued input after modal close"
            tui::drain_input
            drain_next=0
        fi
        tui::key_read
        _sshd_wz_log "iter=#${iteration}: post-key; TUI_KEY=$TUI_KEY TUI_KEY_CHAR=$TUI_KEY_CHAR"
        if [[ "${TUI_KEY}" == "EOF" ]]; then
            _sshd_wz_log "iter=#${iteration}: EOF on stdin; leaving"
            running=0
            continue
        fi

        top_before="${TUI_MODAL_TOP}"
        _sshd_wz_log "iter=#${iteration}: dispatch; top_before='${top_before}' TUI_KEY=$TUI_KEY"
        if [[ "${top_before}" == "edit" ]]; then
            sshd_wz::handle_edit_key
        elif [[ "${top_before}" == "confirm" ]]; then
            sshd_wz::handle_confirm_key
        elif [[ "${top_before}" == "matchcrit" ]]; then
            sshd_wz::handle_match_key
        elif [[ "${top_before}" == "save" ]]; then
            sshd_wz::handle_save_key
        elif [[ "${top_before}" == "backups" ]]; then
            sshd_wz::handle_backups_key
        elif is::not_empty "${top_before}"; then
            case "${TUI_KEY}" in
                ENTER|ESC|q|Q) tui::modal::close ;;
                *) : ;;
            esac
        else
            sshd_wz::handle_view_key || running=0
        fi
        # После E / Pg визард ставит SSHD_WZ_EDITOR_FILE или SSHD_WZ_PAGER_FILE
        # и выставляет EDITOR_RESOLVED / PAGER_RESOLVED. Здесь мы
        # «выпрыгиваем» из TUI: tui::quit восстанавливает терминал,
        # exec … запускает внешнюю программу с временным файлом, после
        # возврата делаем tui::init + paint_all и продолжаем. Сам ключ
        # выбора (Yes/no подтверждение правки) намеренно оставлен на
        # следующую итерацию: для первой версии — только просмотр.
        _sshd_wz_log "iter=#${iteration}: invoking maybe_invoke_editor_pager; SSHD_WZ_EDITOR_FILE='${SSHD_WZ_EDITOR_FILE:-}' EDITOR_RESOLVED='${EDITOR_RESOLVED:-}' TUI_ACTIVE=${TUI_ACTIVE:-0}"
        sshd_wz::maybe_invoke_editor_pager
        _sshd_wz_log "iter=#${iteration}: returned from maybe_invoke_editor_pager; TUI_ACTIVE=${TUI_ACTIVE:-0}"
        top="${TUI_MODAL_TOP}"
        # Полная перерисовка нужна только когда модалка ЗАКРЫЛАСЬ: её пиксели
        # надо стереть. При открытии база цела — модалка рисуется поверх.
        # A full repaint is needed only when a modal CLOSED: its pixels must be
        # erased. On open the base is intact — the modal draws over it.
        if [[ "${top_before}" != "${top}" && -n "${top_before}" ]]; then
            _sshd_wz_log "iter=#${iteration}: modal closed; repainting"
            drain_next=1
            sshd_wz::paint_all
        fi
    done
    _sshd_wz_log "main: loop done; running=$running"
    tui::quit
    _sshd_wz_log "main: tui::quit done; bye"
}

if bs::is_main; then
    main "$@"
fi
