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
#   T цель · P профиль · M match · C критерии · V preview · I монитор
#   состояния (read-only) · A apply ·
#   S save · B backups · R сброс · U откат · ? справка · q выход
#   ← — focus the left sections menu · → — back to parameters · ↑↓ — move in
#   the focused pane · Enter — edit (in the menu — enter parameters) ·
#   T target · P profile · M match · C criteria · V preview · I state monitor
#   (read-only) · A apply ·
#   ? help · q quit
#
# External programs (the alt-screen is dropped while they run; the wizard
#   catches up on return):
#   E — открыть preview во внешнем $EDITOR и вернуться в wizard
#   O — открыть preview во внешнем $PAGER (less/more)
#   E — open preview in $EDITOR and resume the wizard
#   O — open preview in $PAGER (less/more)

load "lib/system/sshd"
load "lib/io/streams"
load "lib/tui/tui"
load "lib/util/editor"
load "lib/util/pager"
load "lib/ui/steplog"

# Диагностический трейс: включается через `--verbose` (или
# `BS_DEBUG_TUI=1 bs examples/sshd_wizard.sh`).
# Логи пишутся в файл (по умолчанию /tmp/sshd-wz-debug.log); stderr-овские
# printf не портят alt-screen вывод tui::render, вывод идёт параллельно.
# Трейс стейт-машины wizard'а: каждый шаг логирует причину и эффект.
# We log via stderr (printf >&2) — alt-screen occupies stdout, so logs
# would corrupt the TUI. Concurrency-safe: lines go to the file, not
# the user terminal.
declare -g SSHD_WZ_DEBUG_LOG="${SSHD_WZ_DEBUG_LOG:-/tmp/sshd-wz-debug.log}"
# @global SSHD_WZ_LOG — Sshd wizard: step journal path, written on every exit (category: constant)
# @global SSHD_WZ_LOG — Визард sshd: путь журнала шагов, пишется при любом завершении (категория: constant)
declare -g SSHD_WZ_LOG="${SSHD_WZ_LOG:-${TMPDIR:-/tmp}/sshd_wizard.log}"
# @global SSHD_WZ_VERBOSE — Sshd wizard: 1 when --verbose mirrors the journal to stderr (category: state)
# @global SSHD_WZ_VERBOSE — Визард sshd: 1, когда --verbose дублирует журнал в stderr (категория: state)
declare -gi SSHD_WZ_VERBOSE=0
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
    # Spec §7: --verbose only mirrors the step journal to stderr; steplog::init
    # (called from main after arg parsing) reads this flag.
    # Спека §7: --verbose лишь дублирует журнал шагов в stderr; steplog::init
    # (вызывается из main после разбора аргументов) читает этот флаг.
    SSHD_WZ_VERBOSE=1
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

# @global SSHD_WZ_CONFIRM_MODE — Sshd wizard: confirm dialog mode, "apply" or "restore" (category: state)
# @global SSHD_WZ_CONFIRM_MODE — Визард sshd: режим диалога подтверждения, "apply" или "restore" (категория: state)
SSHD_WZ_CONFIRM_MODE="apply"

# @global SSHD_WZ_CONFIRM_RESULT — Sshd wizard: result modal to open after confirm, or empty (category: state)
# @global SSHD_WZ_CONFIRM_RESULT — Визард sshd: модальное окно результата, открываемое после подтверждения, либо пусто (категория: state)
SSHD_WZ_CONFIRM_RESULT=""

# @global SSHD_WZ_RESULT_TITLE — Sshd wizard: result modal title text (category: state)
# @global SSHD_WZ_RESULT_TITLE — Визард sshd: заголовок модального окна результата (категория: state)
SSHD_WZ_RESULT_TITLE=""

# @global SSHD_WZ_RESULT_STYLE — Sshd wizard: tui style for the result status line (category: state)
# @global SSHD_WZ_RESULT_STYLE — Визард sshd: стиль строки статуса результата (категория: state)
SSHD_WZ_RESULT_STYLE=""

# @global SSHD_WZ_RESULT_LINES — Sshd wizard: result modal detail lines (category: state)
# @global SSHD_WZ_RESULT_LINES — Визард sshd: подробные строки модального окна результата (категория: state)
declare -ga SSHD_WZ_RESULT_LINES=()

# @global SSHD_WZ_BACKUP_VIEW — Sshd wizard: first visible backup row index (category: state)
# @global SSHD_WZ_BACKUP_VIEW — Визард sshd: индекс первой видимой строки бэкапов (категория: state)
SSHD_WZ_BACKUP_VIEW=0

# @global SSHD_WZ_RESTORE_FILE — Sshd wizard: backup file pending restore confirmation (category: state)
# @global SSHD_WZ_RESTORE_FILE — Визард sshd: файл backup, ожидающий подтверждения восстановления (категория: state)
SSHD_WZ_RESTORE_FILE=""

# @global SSHD_WZ_PF_DETAIL — Sshd wizard: detail lines collected by the preflight schema validation (category: state)
# @global SSHD_WZ_PF_DETAIL — Визард sshd: подробные строки, собранные схемной проверкой предпроверки (категория: state)
declare -ga SSHD_WZ_PF_DETAIL=()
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
# @global SSHD_WZ_MATCH_ERR — Sshd wizard: Match validation error line (category: state)
# @global SSHD_WZ_MATCH_ERR — Визард sshd: строка ошибки валидации Match (категория: state)
declare -g SSHD_WZ_MATCH_ERR=""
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
# @global SSHD_WZ_DESC_SECTION — Sshd wizard: cached section of the selected param (category: state)
# @global SSHD_WZ_DESC_SECTION — Визард sshd: кеш секции выбранного параметра (категория: state)
declare -g SSHD_WZ_DESC_SECTION=""
# @global SSHD_WZ_DESC_TYPE — Sshd wizard: cached type of the selected param (category: state)
# @global SSHD_WZ_DESC_TYPE — Визард sshd: кеш типа выбранного параметра (категория: state)
declare -g SSHD_WZ_DESC_TYPE=""
# @global SSHD_WZ_DESC_DEF — Sshd wizard: cached default of the selected param (category: state)
# @global SSHD_WZ_DESC_DEF — Визард sshd: кеш дефолта выбранного параметра (категория: state)
declare -g SSHD_WZ_DESC_DEF=""
# @global SSHD_WZ_DESC_REC — Sshd wizard: cached recommended value of the selected param (category: state)
# @global SSHD_WZ_DESC_REC — Визард sshd: кеш рекомендованного значения выбранного параметра (категория: state)
declare -g SSHD_WZ_DESC_REC=""
# @global SSHD_WZ_DESC_PRESETS — Sshd wizard: cached presets of the selected param (category: state)
# @global SSHD_WZ_DESC_PRESETS — Визард sshd: кеш пресетов выбранного параметра (категория: state)
declare -g SSHD_WZ_DESC_PRESETS=""
# @global SSHD_WZ_EDIT_VIS — Sshd wizard: choice rows visible in the edit viewport, set on draw (category: state)
# @global SSHD_WZ_EDIT_VIS — Визард sshd: видимые варианты в viewport правки, выставляется при отрисовке (категория: state)
declare -gi SSHD_WZ_EDIT_VIS=0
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
# @global SSHD_WZ_PREVIEW_OFF — Sshd wizard: offset the cached preview frame was drawn at (category: state)
# @global SSHD_WZ_PREVIEW_OFF — Визард sshd: offset, на котором нарисован закешированный кадр превью (категория: state)
declare -gi SSHD_WZ_PREVIEW_OFF=0
# --- Monitor state / Состояние монитора (spec 2026-12-30) ---
# @global SSHD_WZ_MONITOR_LINES — Sshd wizard: collected monitor frame lines (category: state)
# @global SSHD_WZ_MONITOR_LINES — Визард sshd: собранные строки кадра монитора (категория: state)
declare -ga SSHD_WZ_MONITOR_LINES=()
# @global SSHD_WZ_MONITOR_OFFSET — Sshd wizard: first visible monitor line in the viewport (category: state)
# @global SSHD_WZ_MONITOR_OFFSET — Визард sshd: первая видимая строка монитора в viewport (категория: state)
declare -gi SSHD_WZ_MONITOR_OFFSET=0
# @global SSHD_WZ_MONITOR_DIRTY — Sshd wizard: 1 = rebuild the monitor frame (category: state)
# @global SSHD_WZ_MONITOR_DIRTY — Визард sshd: 1 = перестроить кадр монитора (категория: state)
declare -gi SSHD_WZ_MONITOR_DIRTY=1
# @global SSHD_WZ_MONITOR_SIZE — Sshd wizard: size of the cached monitor frame (category: state)
# @global SSHD_WZ_MONITOR_SIZE — Визард sshd: размер закешированного кадра монитора (категория: state)
declare -g SSHD_WZ_MONITOR_SIZE=""
# @global SSHD_WZ_MONITOR_COUNT — Sshd wizard: line count of the cached monitor frame (category: state)
# @global SSHD_WZ_MONITOR_COUNT — Визард sshd: число строк закешированного кадра монитора (категория: state)
declare -gi SSHD_WZ_MONITOR_COUNT=0
# @global SSHD_WZ_MONITOR_OFF — Sshd wizard: offset the cached monitor frame was drawn at (category: state)
# @global SSHD_WZ_MONITOR_OFF — Визард sshd: offset, на котором нарисован закешированный кадр монитора (категория: state)
declare -gi SSHD_WZ_MONITOR_OFF=0
# @global SSHD_WZ_MONITOR_EFFECTIVE — Sshd wizard: raw `sshd -T` output (stdout) for compare/effective (category: state)
# @global SSHD_WZ_MONITOR_EFFECTIVE — Визард sshd: сырой вывод `sshd -T` (stdout) для сравнения/действующего конфига (категория: state)
declare -g SSHD_WZ_MONITOR_EFFECTIVE=""
# @global SSHD_WZ_MONITOR_LIVE — Sshd wizard: live effective-config map key(lower)->value from `sshd -T` (category: state)
# @global SSHD_WZ_MONITOR_LIVE — Визард sshd: карта live-конфига key(lower)->value из `sshd -T` (категория: state)
declare -gA SSHD_WZ_MONITOR_LIVE=()
# @global SSHD_WZ_MONITOR_T_RC — Sshd wizard: exit code of the last `sshd -T` probe (category: state)
# @global SSHD_WZ_MONITOR_T_RC — Визард sshd: код выхода последнего пробника `sshd -T` (категория: state)
declare -gi SSHD_WZ_MONITOR_T_RC=0
# @global SSHD_WZ_MONITOR_T_ERR — Sshd wizard: stderr of the last `sshd -T` probe (category: state)
# @global SSHD_WZ_MONITOR_T_ERR — Визард sshd: stderr последнего пробника `sshd -T` (категория: state)
declare -g SSHD_WZ_MONITOR_T_ERR=""
# @global SSHD_WZ_MONITOR_AUTH_ROOTS — Sshd wizard: space-separated authorized_keys path patterns to inspect (category: hook)
# @global SSHD_WZ_MONITOR_AUTH_ROOTS — Визард sshd: пробельно-разделённые паттерны путей authorized_keys для осмотра (категория: hook)
declare -g SSHD_WZ_MONITOR_AUTH_ROOTS="${HOME:-/root}/.ssh/authorized_keys /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys"
# @global SSHD_WZ_EDITOR_FILE — Sshd wizard: temp file passed to $EDITOR (set by open_editor) (category: state)
# @global SSHD_WZ_EDITOR_FILE — Визард sshd: временный файл, переданный в $EDITOR (выставляется open_editor) (категория: state)
declare -g SSHD_WZ_EDITOR_FILE=""
# @global SSHD_WZ_PAGER_FILE — Sshd wizard: temp file passed to $PAGER (set by open_pager) (category: state)
# @global SSHD_WZ_PAGER_FILE — Визард sshd: временный файл, переданный в $PAGER (выставляется open_pager) (категория: state)
declare -g SSHD_WZ_PAGER_FILE=""
# @global SSHD_WZ_EDITOR_DISPATCHED — Sshd wizard: 1 after E key pressed; tests rely on this (category: state)
# @global SSHD_WZ_EDITOR_DISPATCHED — Визард sshd: 1 после нажатия E; используется тестами (категория: state)
declare -gi SSHD_WZ_EDITOR_DISPATCHED=0
# @global SSHD_WZ_PAGER_DISPATCHED — Sshd wizard: 1 after O key pressed; tests rely on this (category: state)
# @global SSHD_WZ_PAGER_DISPATCHED — Визард sshd: 1 после нажатия O; используется тестами (категория: state)
declare -gi SSHD_WZ_PAGER_DISPATCHED=0
# Frame stack: one serialized snapshot per open modal (spec §6.2 push/pop).
# Text and style rows are joined into a single string, each row \n-terminated
# (row text never contains \n: the wizard filters input to [[:print:]]).
# Стек кадров: по одному сериализованному снимку на каждую открытую модалку
# (push/pop из спеки §6.2). Строки текста и стилей склеены в одну строку,
# каждая строка завершена \n (текст строки никогда не содержит \n: визард
# фильтрует ввод до [[:print:]]).
# @global SSHD_WZ_FRAME_TEXT_STACK — Sshd wizard: serialized parent-frame text rows per open modal (category: state)
# @global SSHD_WZ_FRAME_TEXT_STACK — Визард sshd: сериализованные строки текста родительского кадра на каждую открытую модалку (категория: state)
declare -ga SSHD_WZ_FRAME_TEXT_STACK=()
# @global SSHD_WZ_FRAME_STY_STACK — Sshd wizard: serialized parent-frame style rows per open modal (category: state)
# @global SSHD_WZ_FRAME_STY_STACK — Визард sshd: сериализованные строки стилей родительского кадра на каждую открытую модалку (категория: state)
declare -ga SSHD_WZ_FRAME_STY_STACK=()
# @global SSHD_WZ_FALLBACK_ON — Sshd wizard: 1 = terminal < 80x20, fallback screen shown (category: state)
# @global SSHD_WZ_FALLBACK_ON — Визард sshd: 1 = терминал < 80x20, показан запасной экран (категория: state)
declare -gi SSHD_WZ_FALLBACK_ON=0
# @global SSHD_WZ_BACKUP_OFFSET — Sshd wizard: first visible backup in the list viewport (category: state)
# @global SSHD_WZ_BACKUP_OFFSET — Визард sshd: первый видимый backup в viewport списка (категория: state)
declare -gi SSHD_WZ_BACKUP_OFFSET=0
# @global SSHD_WZ_EDIT_OFFSET — Sshd wizard: first visible choice in the edit viewport (category: state)
# @global SSHD_WZ_EDIT_OFFSET — Визард sshd: первый видимый вариант в viewport правки (категория: state)
declare -gi SSHD_WZ_EDIT_OFFSET=0
# @global SSHD_WZ_PREVIEW_OFFSET — Sshd wizard: first visible config line in the preview viewport (category: state)
# @global SSHD_WZ_PREVIEW_OFFSET — Визард sshd: первая видимая строка конфига в viewport превью (категория: state)
declare -gi SSHD_WZ_PREVIEW_OFFSET=0
# @global SSHD_WZ_RESTORE_CONFIRM_SEL — Sshd wizard: 0 = Yes, 1 = No (default) in the restore confirm (category: state)
# @global SSHD_WZ_RESTORE_CONFIRM_SEL — Визард sshd: 0 = Yes, 1 = No (по умолчанию) в подтверждении восстановления (категория: state)
declare -gi SSHD_WZ_RESTORE_CONFIRM_SEL=1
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

# ============================================================================
# Frame reuse for modals (spec §6.2): push a snapshot of the parent frame on
# open, restore it on close — instead of a full-screen repaint per modal.
# Стек кадров для модалок (спека §6.2): push снимка родительского кадра при
# открытии, pop при закрытии — вместо полной перерисовки на каждую модалку.
# ============================================================================

# @private Serialize frame rows TUI_ROW_TEXT/TUI_ROW_STY (0..TUI_LINES-1, each
#   row \n-terminated) into one string per stack and push it onto the frame
#   stacks. Row text never contains \n (the wizard filters input to
#   [[:print:]]), so the join is lossless. Called by sshd_wz::modal_open.
# @description Сериализовать строки кадра TUI_ROW_TEXT/TUI_ROW_STY
#   (0..TUI_LINES-1, каждая строка завершена \n) в одну строку на каждый стек
#   и положить в стек кадров. Текст строки никогда не содержит \n (визард
#   фильтрует ввод до [[:print:]]), поэтому склейка обратима.
sshd_wz::__push_frame_snapshot() {
    local -i r
    local text="" sty="" row
    for (( r = 0; r < TUI_LINES; r++ )); do
        row="${TUI_ROW_TEXT[r]:-}"
        text+="${row}"$'\n'
        row="${TUI_ROW_STY[r]:-}"
        sty+="${row}"$'\n'
    done
    SSHD_WZ_FRAME_TEXT_STACK+=("${text}")
    SSHD_WZ_FRAME_STY_STACK+=("${sty}")
    return 0
}

# @description Open a modal and remember the parent frame so modal_close can
#   restore it without a full repaint (spec §6.2). In fallback mode (<80x20)
#   no modal opens over the fallback screen — the call is a no-op.
# @description Открыть модалку и запомнить родительский кадр, чтобы
#   modal_close восстановил его без полной перерисовки (спека §6.2). В
#   запасном режиме (<80x20) модалки поверх запасного экрана не открываются —
#   вызов становится no-op.
# @param $1 modal name, $2 draw function name
# @param $1 имя модалки, $2 имя функции отрисовки
sshd_wz::modal_open() {
    if (( SSHD_WZ_FALLBACK_ON == 1 )); then
        _sshd_wz_log "modal_open: fallback active; refusing '${1:-}'"
        return 0
    fi
    sshd_wz::__push_frame_snapshot
    tui::modal::open "$@"
}

# @description Close the top modal and restore its parent frame (spec §6.2).
#   With a snapshot on the frame stack: pop it and write the rows back,
#   marking every row dirty so the diff renderer re-emits exactly what
#   changed. Without one (snapshots lost to a resize rebase): repaint the
#   base and the remaining modals. The wizard only closes the top modal; a
#   named close would desynchronize the frame stack and is not used here.
# @description Закрыть верхнюю модалку и восстановить её родительский кадр
#   (спека §6.2). Если в стеке кадров есть снимок — извлечь его и записать
#   строки обратно, пометив каждую строку dirty, чтобы diff-рендер вывел
#   ровно изменившееся. Без снимка (снимки потеряны при resize-rebase) —
#   перерисовать базу и оставшиеся модалки. Визард закрывает только верхнюю
#   модалку; именованное закрытие рассинхронизировало бы стек кадров и здесь
#   не используется.
sshd_wz::modal_close() {
    tui::modal::close "$@"
    local -a text_rows=() sty_rows=()
    if (( ${#SSHD_WZ_FRAME_TEXT_STACK[@]} > 0 )); then
        # Pop the top snapshot; bash 4.2 has no negative indices.
        # Извлекаем верхний снимок; в bash 4.2 нет отрицательных индексов.
        local -i idx=$(( ${#SSHD_WZ_FRAME_TEXT_STACK[@]} - 1 ))
        local text_snap="${SSHD_WZ_FRAME_TEXT_STACK[idx]}"
        local sty_snap="${SSHD_WZ_FRAME_STY_STACK[idx]}"
        SSHD_WZ_FRAME_TEXT_STACK=("${SSHD_WZ_FRAME_TEXT_STACK[@]:0:idx}")
        SSHD_WZ_FRAME_STY_STACK=("${SSHD_WZ_FRAME_STY_STACK[@]:0:idx}")
        mapfile -t text_rows <<< "${text_snap}"
        mapfile -t sty_rows <<< "${sty_snap}"
        local -i r count=${#text_rows[@]}
        for (( r = 0; r < TUI_LINES; r++ )); do
            if (( r < count )); then
                TUI_ROW_TEXT[r]="${text_rows[r]}"
                TUI_ROW_STY[r]="${sty_rows[r]}"
            else
                TUI_ROW_TEXT[r]=""
                TUI_ROW_STY[r]=""
            fi
            # The diff renderer walks dirty rows only (TUI_FULL==0 here).
            # Diff-рендер обходит только dirty-строки (здесь TUI_FULL==0).
            TUI_ROW_DIRTY[r]=1
        done
    else
        # Snapshot lost or never pushed: full repaint of base + modals.
        # Снимок потерян или не клали: полная перерисовка базы и модалок.
        tui::buf::clear
        sshd_wz::paint_all
        tui::modal::draw_all
    fi
    return 0
}

# @private Drop every frame snapshot (their dimensions are stale after a
#   real resize; modal_close then falls back to a full repaint).
# @description Очистить все снимки кадров (их размер устарел после фактического
#   resize; modal_close тогда перейдёт на полную перерисовку).
sshd_wz::__rebase_frames() {
    SSHD_WZ_FRAME_TEXT_STACK=()
    SSHD_WZ_FRAME_STY_STACK=()
    return 0
}

# @private Restore the terminal on EXIT: reset SGR, show the cursor, leave the
#   alternate screen. Registered via steplog::on_exit so steplog owns the only
#   EXIT trap (spec §7) — no second standalone trap here. Idempotent: on the
#   normal path tui::quit (chained by tui::init) already did this; the hook
#   also covers exits before tui::init and abnormal states.
# @description Восстановить терминал при EXIT: сброс SGR, показать курсор,
#   выйти из альтернативного экрана. Регистрируется через steplog::on_exit —
#   единственный EXIT-trap принадлежит steplog (спека §7), второго trap здесь
#   нет. Идемпотентно: на штатном пути это уже сделал tui::quit (цепочкой из
#   tui::init); хук также покрывает выходы до tui::init и abnormal-состояния.
sshd_wz::__restore() {
    # Спека §6.6: оставшиеся временные файлы редактора/пейджера удаляются при
    # EOF/аварийном завершении (штатный путь чистит их сам, rm идемпотентен).
    # Spec §6.6: leftover editor/pager temp files are removed on EOF/abort (the
    # normal path cleans them itself; rm is idempotent).
    [[ -n "${SSHD_WZ_EDITOR_FILE:-}" ]] && rm -f -- "${SSHD_WZ_EDITOR_FILE}"
    [[ -n "${SSHD_WZ_PAGER_FILE:-}" ]] && rm -f -- "${SSHD_WZ_PAGER_FILE}"
    printf '\e[0m\e[?25h\e[?1049l' 2>/dev/null || true
    return 0
}

# @private Fill the interior of a box with spaces BEFORE drawing content, so
#   the base frame does not show through a transparent modal (reproduced
#   defect) and a short value never leaves a stale tail from a longer one
#   (tui::put splices). Must run right after tui::box, before content puts.
# @description Заполнить внутренность бокса пробелами ДО отрисовки
#   содержимого, чтобы базовый кадр не просвечивал через прозрачную модалку
#   (воспроизведённый дефект) и короткий текст не оставлял хвост от более
#   длинного (tui::put сращивает строки). Вызывать сразу после tui::box, до
#   отрисовки содержимого.
# @param $1 box x (1-based), $2 box y (1-based), $3 width, $4 height
sshd_wz::fill_interior() {
    local -i bx="$1" by="$2" w="$3" h="$4"
    if (( w < 3 || h < 3 )); then
        return 0
    fi
    tui::fill "$(( by + 1 ))" "$(( bx + 1 ))" "$(( w - 2 ))" "$(( h - 2 ))" " "
    return 0
}

# @description True (rc 0) when the terminal is smaller than 80x20 and the
#   fallback screen must be shown instead of the full layout (spec §6.1).
# @description Истина (rc 0), когда терминал меньше 80x20 и вместо полного
#   layout показывается запасной экран (спека §6.1).
sshd_wz::__too_small() {
    (( TUI_COLS < 80 || TUI_LINES < 20 ))
}

# @description Single-frame fallback for terminals < 80x20 (spec §6.1): one
#   box with the actual and required sizes and the q hint. Replaces the whole
#   screen; no modal opens over it.
# @description Запасной однокадровый экран для терминалов < 80x20 (спека
#   §6.1): один бокс с фактическим и требуемым размером и подсказкой q.
#   Заменяет весь экран; модалки поверх него не открываются.
sshd_wz::draw_fallback() {
    tui::screen_reset
    if (( SSHD_WZ_STYLES_READY == 0 )); then
        sshd_wz::cache_styles
        SSHD_WZ_STYLES_READY=1
    fi
    local -i w h bx by iw row
    if (( TUI_COLS >= 24 )); then
        w=$(( TUI_COLS - 4 ))
    else
        w="${TUI_COLS}"
    fi
    (( w < 10 )) && w=10
    (( w > TUI_COLS )) && w="${TUI_COLS}"
    h=5
    (( h > TUI_LINES )) && h="${TUI_LINES}"
    (( h < 1 )) && h=1
    bx=2
    (( bx > TUI_COLS - w )) && bx=$(( TUI_COLS - w ))
    (( bx < 1 )) && bx=1
    by=1
    (( by > TUI_LINES - h )) && by=$(( TUI_LINES - h ))
    (( by < 1 )) && by=1
    tui::box "${by}" "${bx}" "${w}" "${h}" "SSHD Wizard" "${SSHD_WZ_ST_BOX_CYAN}"
    iw=$(( w - 2 ))
    local l1="Терминал слишком мал / Terminal too small"
    local l2="Факт: ${TUI_COLS}x${TUI_LINES} / Actual: ${TUI_COLS}x${TUI_LINES}"
    local l3="Нужно 80x20 / Need 80x20 · q — выход / quit"
    row=$(( by + 1 ))
    (( row <= by + h - 2 )) && tui::put "${row}" "$(( bx + 1 ))" "${l1:0:iw}"
    row=$(( by + 2 ))
    (( row <= by + h - 2 )) && tui::put "${row}" "$(( bx + 1 ))" "${l2:0:iw}"
    row=$(( by + 3 ))
    (( row <= by + h - 2 )) && tui::put "${row}" "$(( bx + 1 ))" "${l3:0:iw}"
    return 0
}

# @private Open the right editor for the selected parameter.
#   The editor kind is grammar-driven (spec §6.3): rule field 1 decides —
#   `bool` → yes/no choice, `enum` → choice from the type's enum list,
#   every other grammar (port, uint, time, pattern-list, forward-open, …)
#   → free input, because the validator accepts full specs the type field
#   cannot enumerate (PermitOpen host:port, AllowUsers lists, …). The
#   legacy type-driven fallback applies only when a param has no rule.
# @private Открыть подходящий редактор для выбранного параметра.
#   Тип редактора определяется грамматикой (спека §6.3): поле 1 правила —
#   `bool` → выбор yes/no, `enum` → выбор из enum-списка типа, любая
#   другая грамматика (port, uint, time, pattern-list, forward-open, …) →
#   свободный ввод, потому что валидатор принимает полные спецификации,
#   которые поле type перечислить не может (PermitOpen host:port, списки
#   AllowUsers, …). Легаси-фолбэк по типу — только если у параметра нет
#   правила.
sshd_wz::begin_edit() {
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    is::empty "${name}" && return 0
    SSHD_WZ_EDIT_ERR=""
    SSHD_WZ_EDIT_SEL=0
    SSHD_WZ_EDIT_OFFSET=0
    SSHD_WZ_EDIT_OPTIONS=()
    local -r rule="$(sshd::param_rule "${name}")"
    local -r grammar="${rule%%|*}"
    local -r type="$(sshd::param_type "${name}")"
    local current="${SSHD_WZ_VALUES[$name]:-$(sshd::param_default "${name}")}"
    case "${grammar}" in
        bool)
            SSHD_WZ_EDIT_OPTIONS=("yes" "no")
            ;;
        enum)
            if [[ "${type}" == enum:* ]]; then
                local IFS=','
                read -ra SSHD_WZ_EDIT_OPTIONS <<< "${type#enum:}"
            fi
            ;;
        *) : ;;
    esac
    # No rule at all → legacy type-driven fallback (ruleless catalogs).
    # Нет правила вообще → легаси-фолбэк по типу (каталоги без правил).
    if is::empty "${rule}" && [[ "${type}" == enum:* ]]; then
        local IFS=','
        read -ra SSHD_WZ_EDIT_OPTIONS <<< "${type#enum:}"
    fi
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
    sshd_wz::modal_open edit sshd_wz::modal_edit_draw
    return 0
}

# @private Validate and commit the editor value
sshd_wz::commit_edit() {
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    local value="${SSHD_WZ_EDIT_VALUE}"
    (( ${#SSHD_WZ_EDIT_OPTIONS[@]} > 0 )) && value="${SSHD_WZ_EDIT_OPTIONS[$SSHD_WZ_EDIT_SEL]}"
    # Capture the validator's one-line bilingual explanation so the operator
    # sees the actual reason, not a generic message. The subshell fork is
    # fine here: this runs on a user keypress, not in a hot path.
    local err rc=0
    err="$(sshd::validate "${name}" "${value}" 2>&1 >/dev/null)" || rc=$?
    if (( rc == 0 )); then
        # Save the value that was in place before this commit so Undo can
        # restore it. Empty cells become an empty string slot, distinct
        # from "unset".
        SSHD_WZ_PREV_VALUES["${name}"]="${SSHD_WZ_VALUES[$name]:-_}"
        SSHD_WZ_VALUES["${name}"]="${value}"
        sshd_wz::drop_render
        SSHD_WZ_EDIT_ERR=""
        sshd_wz::modal_close
        # Commit mutates base state (SSHD_WZ_VALUES), which both the params
        # list and the desc box render. modal_close only restored the
        # pre-edit frame snapshot, so without a repaint the base would keep
        # showing the stale pre-edit value. Repaint the whole base from the
        # new state — this runs on a keypress, not in a hot path.
        # Коммит меняет базовое состояние (SSHD_WZ_VALUES), которое рисуют
        # и список параметров, и блок описания. modal_close лишь восстановил
        # снимок кадра до правки, потому без перерисовки база показала бы
        # устаревшее значение. Перерисовываем всю базу из нового состояния —
        # это происходит по нажатию клавиши, не в горячей дороге.
        sshd_wz::paint_all
    else
        # Values untouched on error: SSHD_WZ_VALUES only changes in the
        # success branch above; the modal stays open so the user can retry.
        SSHD_WZ_EDIT_ERR="${err:-Недопустимое значение / invalid value: ${value}}"
    fi
    return 0
}

# @private Reset the selected parameter to its catalog default.
# @private Сбросить выбранный параметр к значению по умолчанию из каталога.
sshd_wz::reset_selected() {
    local -r name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    is::empty "${name}" && return 0
    # Policy from rule field 4 ("grammar|min|max|empty_policy"): reject-params
    # get the catalog default (the help text promises "reset to default"),
    # unset-params are cleared to "".
    local -r rule="$(sshd::param_rule "${name}")"
    local -r policy="${rule##*|}"
    SSHD_WZ_PREV_VALUES["${name}"]="${SSHD_WZ_VALUES[$name]:-_}"
    if [[ "${policy}" == "unset" ]]; then
        SSHD_WZ_VALUES["${name}"]=""
    else
        SSHD_WZ_VALUES["${name}"]="$(sshd::param_default "${name}")"
    fi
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
    sshd_wz::modal_open save sshd_wz::modal_save_draw
    return 0
}

sshd_wz::modal_save_draw() {
    local -i w=72 h=6
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Сохранить в файл / Save to file" "${SSHD_WZ_ST_BOX_CYAN}"
    # Clear the interior before content so no base-frame text bleeds through
    # and no stale tail survives a shorter value (spec §6.1).
    # Чистим interior до контента: текст базы не просвечивает и устаревший
    # хвост не выживает после более короткого значения (спека §6.1).
    sshd_wz::fill_interior "${bx}" "${by}" "${w}" "${h}"
    tui::put $(( by + 1 )) $(( bx + 2 )) "целевой путь / target path (абсолютный или ./local-conf)" "${SSHD_WZ_ST_DIM}"
    tui::input $(( by + 2 )) $(( bx + 2 )) $(( w - 4 )) "${SSHD_WZ_SAVE_VALUE}" "${SSHD_WZ_SAVE_CURSOR}"
    # Footer = last interior row (by+h-2), never the border row (spec §6.1).
    # Футер = последняя interior строка (by+h-2), никогда не border (спека §6.1).
    tui::put $(( by + h - 2 )) $(( bx + 2 )) "Enter — записать · Esc — отмена" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::handle_save_key() {
    case "${TUI_KEY}" in
        ENTER)
            sshd_wz::do_save
            ;;
        ESC) sshd_wz::modal_close ;;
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
    SSHD_WZ_BACKUP_VIEW=0
    sshd_wz::modal_open backups sshd_wz::modal_backups_draw
    return 0
}

sshd_wz::modal_backups_draw() {
    local -i w=84 h=18
    local -i lines=${#SSHD_WZ_BACKUP_ROWS[@]}
    # Selection clamp: PGDN/Home/End handlers may overshoot the list; a
    # selection outside [0, lines-1] would render no highlighted row at all.
    # Ограничение выбора: обработчики PGDN/Home/End могут промахнуться мимо
    # списка; выделение вне [0, lines-1] вовсе не оставило бы подсвеченной
    # строки.
    (( lines > 0 && SSHD_WZ_BACKUP_SEL >= lines )) && SSHD_WZ_BACKUP_SEL=$(( lines - 1 ))
    (( SSHD_WZ_BACKUP_SEL < 0 )) && SSHD_WZ_BACKUP_SEL=0
    # h grows with the list but stays within the screen.
    local -i want=$(( lines + 6 ))
    (( want > TUI_LINES - 4 )) && want=$(( TUI_LINES - 4 ))
    (( want > h )) && h=want
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Резервные копии / Backups for ${SSHD_WZ_BACKUP_TARGET}" "${SSHD_WZ_ST_BOX_CYAN}"
    sshd_wz::fill_interior "${bx}" "${by}" "${w}" "${h}"
    if (( lines == 0 )); then
        tui::put $(( by + 2 )) $(( bx + 2 )) "Нет backup'ов / no backups yet" "${SSHD_WZ_ST_DIM}"
    else
        # Viewport (spec §6.5/§9.2): only the rows that fit between the top
        # padding and the three hint rows are drawn; the window shifts so the
        # selection is ALWAYS visible. The list area is h-6 rows.
        # Viewport (спека §6.5/§9.2): рисуются только строки, помещающиеся
        # между верхним паддингом и тремя строками подсказок; окно смещается,
        # чтобы выделение ВСЕГДА оставалось видимым. Область списка — h-6
        # строк.
        local -i vis=$(( h - 6 ))
        (( vis < 1 )) && vis=1
        local -i maxoff=0
        (( lines > vis )) && maxoff=$(( lines - vis ))
        (( SSHD_WZ_BACKUP_VIEW < 0 )) && SSHD_WZ_BACKUP_VIEW=0
        (( SSHD_WZ_BACKUP_VIEW > maxoff )) && SSHD_WZ_BACKUP_VIEW=${maxoff}
        if (( SSHD_WZ_BACKUP_SEL < SSHD_WZ_BACKUP_VIEW )); then
            SSHD_WZ_BACKUP_VIEW=${SSHD_WZ_BACKUP_SEL}
        elif (( SSHD_WZ_BACKUP_SEL >= SSHD_WZ_BACKUP_VIEW + vis )); then
            SSHD_WZ_BACKUP_VIEW=$(( SSHD_WZ_BACKUP_SEL - vis + 1 ))
        fi
        local -i row=$(( by + 2 )) i
        local line st
        for (( i = SSHD_WZ_BACKUP_VIEW; i < lines && i < SSHD_WZ_BACKUP_VIEW + vis; i++ )); do
            line="${SSHD_WZ_BACKUP_ROWS[$i]:-}"
            st=""
            if (( i == SSHD_WZ_BACKUP_SEL )); then
                st="${SSHD_WZ_ST_SEL}"
            fi
            tui::put "${row}" $(( bx + 2 )) "▸ ${line:0:$(( w - 5 ))}" "${st}"
            row=$(( row + 1 ))
        done
    fi
    # Hints sit on the last three interior rows (by+h-4..by+h-2); the old
    # bottom hint landed on the border row (spec §6.1 footer rule). The last
    # hint carries the selection position so a scrolled list stays oriented.
    # Подсказки на трёх последних interior строках (by+h-4..by+h-2); старая
    # нижняя подсказка попадала на строку рамки (правило футера спеки §6.1).
    # Последняя подсказка несёт позицию выбора, чтобы прокрученный список
    # оставался ориентированным.
    tui::put $(( by + h - 4 )) $(( bx + 2 )) "Enter — восстановить / restore selected" "${SSHD_WZ_ST_DIM}"
    tui::put $(( by + h - 3 )) $(( bx + 2 )) "Esc — отмена / cancel" "${SSHD_WZ_ST_DIM}"
    if (( lines > 0 )); then
        tui::put $(( by + h - 2 )) $(( bx + 2 )) "↑↓ выбор / select · $(( SSHD_WZ_BACKUP_SEL + 1 ))/${lines}" "${SSHD_WZ_ST_DIM}"
    else
        tui::put $(( by + h - 2 )) $(( bx + 2 )) "↑↓ выбор / select" "${SSHD_WZ_ST_DIM}"
    fi
}

sshd_wz::handle_backups_key() {
    # Viewport keys (spec §6.5/§9.2): PgUp/PgDown move by 5, Home/End jump to
    # the ends; sshd_wz::modal_backups_draw keeps the selection visible and
    # clamps the offset, so handlers only move SSHD_WZ_BACKUP_SEL.
    # Клавиши viewport (спека §6.5/§9.2): PgUp/PgDown сдвигают на 5,
    # Home/End — на края; modal_backups_draw держит выделение видимым и
    # ограничивает offset, поэтому обработчики двигают только SSHD_WZ_BACKUP_SEL.
    case "${TUI_KEY}" in
        ESC) sshd_wz::modal_close ;;
        UP|k|K|о|О)
            (( SSHD_WZ_BACKUP_SEL > 0 )) && SSHD_WZ_BACKUP_SEL=$(( SSHD_WZ_BACKUP_SEL - 1 ))
            ;;
        DOWN|j|J|л|Л)
            local -i lines=${#SSHD_WZ_BACKUP_ROWS[@]}
            (( lines == 0 )) || (( SSHD_WZ_BACKUP_SEL < lines - 1 )) && SSHD_WZ_BACKUP_SEL=$(( SSHD_WZ_BACKUP_SEL + 1 ))
            ;;
        PGUP)
            SSHD_WZ_BACKUP_SEL=$(( SSHD_WZ_BACKUP_SEL - 5 ))
            (( SSHD_WZ_BACKUP_SEL < 0 )) && SSHD_WZ_BACKUP_SEL=0
            ;;
        PGDN)
            SSHD_WZ_BACKUP_SEL=$(( SSHD_WZ_BACKUP_SEL + 5 ))
            ;;
        HOME) SSHD_WZ_BACKUP_SEL=0 ;;
        END)
            SSHD_WZ_BACKUP_SEL=$(( ${#SSHD_WZ_BACKUP_ROWS[@]} - 1 ))
            (( SSHD_WZ_BACKUP_SEL < 0 )) && SSHD_WZ_BACKUP_SEL=0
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
    SSHD_WZ_RESTORE_FILE="${selected}"
    # Dry-run: показываем план, ничего не пишем (спека §6.5).
    # Dry-run: show the plan, write nothing (spec §6.5).
    if (( ${BS_SSHD_DRY_RUN:-0} == 1 )); then
        if [[ "$(tui::modal::top)" == "backups" ]]; then
            sshd_wz::modal_close
        fi
        sshd_wz::result_set "dry-run: восстановление не выполнялось / restore not performed" "${SSHD_WZ_ST_DESC}" "Dry-run"
        sshd_wz::result_add "План / plan: cp -a ${selected##*/} -> ${SSHD_WZ_BACKUP_TARGET}"
        sshd_wz::result_add "Файлы не записаны, reload не выполнялся / files not written, no reload performed"
        steplog::info "restore: ${selected##*/} into ${SSHD_WZ_BACKUP_TARGET} (dry-run, no write)"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # Нет sshd — restore заблокирован до записи, цель не меняется (спека §6.5);
    # модульный restore_backup без sshd записал бы без валидации.
    # No sshd — restore is blocked before any write, target untouched (spec
    # §6.5); the module restore_backup would write unvalidated without sshd.
    if ! is::command "${BS_SSHD_BIN}"; then
        if [[ "$(tui::modal::top)" == "backups" ]]; then
            sshd_wz::modal_close
        fi
        sshd_wz::result_set "dependency-missing: ${BS_SSHD_BIN} не найден / not found" "${SSHD_WZ_ST_RED}" "Восстановление заблокировано / Restore blocked"
        sshd_wz::result_add "Цель не изменена / target untouched: ${SSHD_WZ_BACKUP_TARGET}"
        steplog::error "restore: dependency missing (${BS_SSHD_BIN}); target untouched"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # Вложенное подтверждение с умолчанием No (спека §6.5): модалка бэкапов
    # закрывается первой, чтобы снимок родительского кадра — базовый кадр.
    # Nested confirmation defaulting to No (spec §6.5): the backups modal
    # closes first so the parent-frame snapshot is the base frame.
    if [[ "$(tui::modal::top)" == "backups" ]]; then
        sshd_wz::modal_close
    fi
    SSHD_WZ_CONFIRM_MODE="restore"
    SSHD_WZ_CONFIRM_SEL=1
    sshd_wz::modal_open confirm sshd_wz::modal_confirm_draw
    return 0
}

# @private Commit the restore confirmation (spec §6.5): run sshd::restore_backup
#   (the module validates with sshd -t and rolls back on rejection), then reload
#   and map the outcome to the named states: restored / reload-failed /
#   validation-failed / dependency-missing / write-failed.
# @private Подтвердить восстановление (спека §6.5): вызвать sshd::restore_backup
#   (модуль валидирует sshd -t и откатывается при отклонении), затем reload и
#   сопоставить итог с именованными состояниями: restored / reload-failed /
#   validation-failed / dependency-missing / write-failed.
sshd_wz::do_restore_commit() {
    if [[ "$(tui::modal::top)" == "confirm" ]]; then
        sshd_wz::modal_close
    fi
    local -r selected="${SSHD_WZ_RESTORE_FILE:-}"
    if is::empty "${selected}"; then
        return 0
    fi
    # Повторная проверка зависимости: между подтверждением и записью цель не
    # должна поменяться, а без sshd модуль записал бы без валидации.
    # Re-check the dependency: the target must not change between confirm and
    # write, and without sshd the module would write unvalidated.
    if ! is::command "${BS_SSHD_BIN}"; then
        sshd_wz::result_set "dependency-missing: ${BS_SSHD_BIN} не найден / not found" "${SSHD_WZ_ST_RED}" "Восстановление заблокировано / Restore blocked"
        sshd_wz::result_add "Цель не изменена / target untouched: ${SSHD_WZ_BACKUP_TARGET}"
        steplog::error "restore: dependency missing (${BS_SSHD_BIN}); target untouched"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # stderr модуля удерживается в файле (TUI владеет экраном) и сжимается в
    # одну строку для журнала и для модалки результата.
    # Module stderr is contained in a file (the TUI owns the screen) and
    # collapsed to one line for the journal and the result modal.
    local errf rc=0 note=""
    errf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wz.XXXXXX.err")" || errf=""
    rc=0
    sshd::restore_backup "${SSHD_WZ_BACKUP_TARGET}" "${selected}" 2>"${errf:-/dev/null}" || rc=$?
    if [[ -n "${errf}" ]]; then
        note="$(sshd_wz::__err_line "${errf}")"
        rm -f -- "${errf}"
    fi
    local -r base="${selected##*/}"
    if (( rc != 0 )); then
        case "${rc}" in
            "${LIB_ERROR_INVALID_INPUT}")
                sshd_wz::result_set "validation-failed: ${base} отклонён sshd -t / rejected by sshd -t" "${SSHD_WZ_ST_RED}" "Восстановление отклонено / Restore rejected"
                [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
                sshd_wz::result_add "Откат выполнен, цель не изменена / rolled back, target unchanged"
                steplog::error "restore: ${base} rejected by sshd -t; rolled back${note:+: ${note}}"
                ;;
            "${LIB_ERROR_DEPENDENCY_MISSING}")
                sshd_wz::result_set "dependency-missing: ${BS_SSHD_BIN} не найден / not found" "${SSHD_WZ_ST_RED}" "Восстановление заблокировано / Restore blocked"
                sshd_wz::result_add "Цель не изменена / target untouched: ${SSHD_WZ_BACKUP_TARGET}"
                steplog::error "restore: dependency missing; target untouched"
                ;;
            *)
                sshd_wz::result_set "write-failed: не удалось восстановить ${base} / could not restore (rc=${rc})" "${SSHD_WZ_ST_RED}" "Ошибка восстановления / Restore error"
                [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
                steplog::error "restore: ${base} into ${SSHD_WZ_BACKUP_TARGET} failed rc=${rc}${note:+: ${note}}"
                ;;
        esac
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # Успешное восстановление: reload и маппинг статуса (спека §6.5).
    # Successful restore: reload and status mapping (spec §6.5).
    sshd::reload || true
    case "${SSHD_LAST_RELOAD_STATUS:-}" in
        0)
            sshd_wz::result_set "restored: ${base} → ${SSHD_WZ_BACKUP_TARGET}; reload подтверждён / reload confirmed" "${SSHD_WZ_ST_OK}" "Восстановлено / Restored"
            steplog::ok "restore: ${base} into ${SSHD_WZ_BACKUP_TARGET}; reload ok"
            ;;
        *)
            sshd_wz::result_set "reload-failed: ${base} восстановлен, reload не подтверждён / restored, reload not confirmed" "${SSHD_WZ_ST_DESC}" "Частичный результат / Partial"
            sshd_wz::result_add "Конфиг восстановлен, но systemctl reload не удался — проверьте сервис вручную."
            sshd_wz::result_add "Config restored, but systemctl reload failed — check the service manually."
            steplog::warn "restore: ${base} restored; reload failed (status=${SSHD_LAST_RELOAD_STATUS:-unset})"
            ;;
    esac
    sshd_wz::modal_open result sshd_wz::modal_result_draw
    return 0
}

# @private Collapse a captured-stderr file into one short log-safe line.
#   The wizard contains module stderr (the TUI owns the screen); this turns
#   the captured text into a single line for the journal error entry. Prints
#   nothing when the file is missing or empty.
# @description Свести захваченный stderr-файл в одну короткую строку,
#   безопасную для журнала. Визард удерживает stderr модулей (экран
#   принадлежит TUI); функция превращает захваченный текст в одну строку для
#   записи об ошибке в журнале. Если файла нет или он пуст — ничего не
#   печатает.
# @param $1 captured-stderr file path / путь к файлу захваченного stderr
sshd_wz::__err_line() {
    local -r f="${1:-}"
    [[ -n "${f}" && -s "${f}" ]] || return 0
    local text
    text="$(<"${f}")"
    text="${text//$'\n'/ }"
    (( ${#text} > 240 )) && text="${text:0:240}..."
    io::streams::print "${text}"
    return 0
}

# @private Set the result-modal summary, style and title WITHOUT opening it.
#   Detail lines are appended with sshd_wz::result_add; the caller opens the
#   modal with sshd_wz::modal_open result sshd_wz::modal_result_draw. Existing
#   simple callers that only set SSHD_WZ_STATUS keep working: the draw fn falls
#   back to defaults for style/title/lines.
# @private Установить итог, стиль и заголовок модалки результата БЕЗ открытия.
#   Подробные строки добавляются sshd_wz::result_add; вызывающий открывает
#   модалку через sshd_wz::modal_open result sshd_wz::modal_result_draw.
#   Существующие простые вызывающие, задающие только SSHD_WZ_STATUS, продолжают
#   работать: функция отрисовки откатывается на значения по умолчанию.
sshd_wz::result_set() {
    SSHD_WZ_STATUS="${1:-}"
    SSHD_WZ_RESULT_STYLE="${2:-}"
    SSHD_WZ_RESULT_TITLE="${3:-Результат / Result}"
    SSHD_WZ_RESULT_LINES=()
    return 0
}

# @private Append one detail line to the pending result modal.
# @private Добавить одну подробную строку в ожидающую модалку результата.
sshd_wz::result_add() {
    SSHD_WZ_RESULT_LINES+=("$1")
    return 0
}

# @private Schema-validate every set wizard value (and the Match criteria when
#   any Match param is set) via sshd::validate, capturing each rejection's
#   stderr into SSHD_WZ_PF_DETAIL. Returns the first failing rc (0 = all good).
# @description Схема-валидация всех установленных значений визарда (и критериев
#   Match, если задан хотя бы один Match-параметр) через sshd::validate, с
#   захватом stderr каждого отклонения в SSHD_WZ_PF_DETAIL. Возвращает первый
#   упавший rc (0 — всё хорошо).
sshd_wz::__validate_values() {
    SSHD_WZ_PF_DETAIL=()
    local name errf rc=0 reason
    for name in "${SSHD_PARAM_ORDER[@]}"; do
        [[ -v SSHD_WZ_VALUES[${name}] ]] || continue
        errf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wz-val.XXXXXX")" || return "${LIB_ERROR_FILE_OPERATION}"
        rc=0
        sshd::validate "${name}" "${SSHD_WZ_VALUES[${name}]}" 2>"${errf}" || rc=$?
        if (( rc != 0 )); then
            reason="$(sshd_wz::__err_line "${errf}")"
            SSHD_WZ_PF_DETAIL+=("Параметр / param: ${name} = ${SSHD_WZ_VALUES[${name}]}")
            [[ -n "${reason}" ]] && SSHD_WZ_PF_DETAIL+=("${reason}")
            rm -f -- "${errf}"
            return "${rc}"
        fi
        rm -f -- "${errf}"
    done
    local has_match=0
    for name in "${SSHD_PARAM_ORDER[@]}"; do
        [[ -v SSHD_WZ_VALUES[${name}] ]] || continue
        [[ "${SSHD_PARAMS[${name}]:-}" == "Match|"* ]] && { has_match=1; break; }
    done
    if (( has_match == 1 )); then
        errf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wz-val.XXXXXX")" || return "${LIB_ERROR_FILE_OPERATION}"
        rc=0
        sshd::validate "Match" "${SSHD_WZ_MATCH_CRITERIA}" 2>"${errf}" || rc=$?
        if (( rc != 0 )); then
            reason="$(sshd_wz::__err_line "${errf}")"
            SSHD_WZ_PF_DETAIL+=("Критерии Match / Match criteria: ${SSHD_WZ_MATCH_CRITERIA}")
            [[ -n "${reason}" ]] && SSHD_WZ_PF_DETAIL+=("${reason}")
            rm -f -- "${errf}"
            return "${rc}"
        fi
        rm -f -- "${errf}"
    fi
    return 0
}

# @private Open the result modal for a schema-validation failure (spec §6.5:
#   the directive and the validator stderr are shown, the target is untouched).
#   Reads SSHD_WZ_PF_DETAIL filled by sshd_wz::__validate_values.
# @private Открыть модалку результата при провале схемной валидации (спека
#   §6.5: директива и stderr валидатора показаны, цель не тронута). Читает
#   SSHD_WZ_PF_DETAIL, заполненный sshd_wz::__validate_values.
sshd_wz::__result_validation_failed() {
    local -r op="${1:-apply}"
    sshd_wz::result_set "validation-failed: значение отклонено схемой / value rejected by the schema" "${SSHD_WZ_ST_RED}" "Предпроверка провалена / Preflight failed"
    local d
    for d in "${SSHD_WZ_PF_DETAIL[@]:-}"; do
        [[ -n "${d}" ]] && sshd_wz::result_add "${d}"
    done
    sshd_wz::result_add "Цель не изменена / target untouched"
    steplog::error "${op}: schema validation failed"
    sshd_wz::modal_open result sshd_wz::modal_result_draw
    return 0
}

# @private Preflight for apply (spec §6.5). $1 = target path. Steps:
#   1. schema-validate every set value (sshd::validate, stderr captured);
#   2. render to a temp file and, when the sshd binary exists, sshd::test it
#      (the hostkeys-only quirk is filtered inside the module);
#   3. content-compare against an existing dropin target — identical content
#      means noop: no backup, no write, no reload.
#   Every terminal state (validation-failed / noop) opens the result modal and
#   returns non-zero so the confirmation does NOT open; only a clean preflight
#   returns 0. The temp render is always removed before returning; do_apply
#   re-renders on its own.
# @private Предпроверка для apply (спека §6.5). $1 = путь цели. Шаги:
#   1) схемная валидация всех значений (sshd::validate, stderr захвачен);
#   2) рендер во временный файл и, если бинарник sshd существует, sshd::test
#      (quirk «только hostkeys» фильтруется внутри модуля);
#   3) сравнение содержимого с существующей dropin-целью — идентичное
#      содержимое означает noop: без backup, записи и reload.
#   Каждое терминальное состояние (validation-failed / noop) открывает модалку
#   результата и возвращает ненулевой код, чтобы подтверждение НЕ открылось;
#   только чистая предпроверка возвращает 0. Временный рендер всегда удаляется
#   перед возвратом; do_apply рендерит заново самостоятельно.
sshd_wz::preflight() {
    local -r target="${1:-}"
    SSHD_WZ_PF_DETAIL=()
    local -i rc=0
    # 1) Схема всех значений / schema of all values
    rc=0
    sshd_wz::__validate_values || rc=$?
    if (( rc != 0 )); then
        sshd_wz::__result_validation_failed "apply"
        return 1
    fi
    # 1b) Зависимость: без sshd apply заблокирован до записи (спека §6.5) —
    #    подтверждение не открывается, цель не меняется.
    # 1b) Dependency: without sshd apply is blocked before any write (spec
    #    §6.5) — the confirmation does not open, the target is untouched.
    if ! is::command "${BS_SSHD_BIN}"; then
        sshd_wz::result_set "dependency-missing: ${BS_SSHD_BIN} не найден / not found" "${SSHD_WZ_ST_RED}" "Применение заблокировано / Apply blocked"
        sshd_wz::result_add "Цель не изменена / target untouched: ${target}"
        steplog::error "apply: dependency missing (${BS_SSHD_BIN}); target untouched"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 1
    fi
    # 2) Рендер + sshd -t / render + sshd -t
    local tmpf
    if ! tmpf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wz-pf.XXXXXX.conf")"; then
        sshd_wz::result_set "write-failed: mktemp не удался / mktemp failed" "${SSHD_WZ_ST_RED}" "Предпроверка не выполнена / Preflight error"
        steplog::error "apply: preflight mktemp failed"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 1
    fi
    local errf="${tmpf}.err"
    rc=0
    sshd_wz::render_config > "${tmpf}" 2>"${errf}" || rc=$?
    if (( rc == 0 )) && is::command "${BS_SSHD_BIN}"; then
        rc=0
        sshd::test "${tmpf}" 2>"${errf}" || rc=$?
    fi
    if (( rc != 0 )); then
        local note d
        note="$(sshd_wz::__err_line "${errf}")"
        sshd_wz::result_set "validation-failed: конфиг отклонён sshd -t / config rejected by sshd -t" "${SSHD_WZ_ST_RED}" "Предпроверка провалена / Preflight failed"
        [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
        sshd_wz::result_add "Цель не изменена / target untouched: ${target}"
        steplog::error "apply: preflight validation failed${note:+: ${note}}"
        rm -f -- "${errf}" "${tmpf}"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 1
    fi
    # 3) noop-сравнение для существующей dropin-цели / noop compare for an
    #    existing dropin target (main keeps the block-replace invariant).
    if is::file "${target}" && cmp -s -- "${tmpf}" "${target}"; then
        sshd_wz::result_set "noop: содержимое уже соответствует цели / content already matches the target" "${SSHD_WZ_ST_DIM}" "Изменений нет / No change"
        sshd_wz::result_add "Новый backup и reload не нужны / no new backup or reload needed: ${target}"
        steplog::info "apply: ${target} unchanged (noop)"
        rm -f -- "${errf}" "${tmpf}"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 1
    fi
    rm -f -- "${errf}" "${tmpf}"
    return 0
}

# @private Perform the save: render to a temp file, call sshd::save_to_file,
#   clean up, open the result modal.
# @description Выполнить сохранение: отрендерить во временный файл, вызвать
#   sshd::save_to_file, почистить temp, открыть модалку результата.
sshd_wz::do_save() {
    is::empty "${SSHD_WZ_SAVE_VALUE}" && return 0
    # Close the save modal BEFORE opening the result: the result's parent-frame
    # snapshot must capture the base frame, not the save modal's pixels —
    # otherwise closing the result resurrects the save modal underneath. The
    # top=="save" guard keeps a direct call with no modal open a no-op.
    # Закрыть модалку сохранения ДО открытия результата: снимок родительского
    # кадра результата должен захватить базовый кадр, а не пиксели модалки
    # сохранения, иначе закрытие результата «воскресит» модалку сохранения.
    # Страховка top=="save": прямой вызов без модалки остаётся no-op.
    if [[ "$(tui::modal::top)" == "save" ]]; then
        sshd_wz::modal_close
    fi
    # local + присваивание раздельно: иначе статус mktemp маскируется / split
    # local and assignment: otherwise mktemp's exit status is masked
    local tmpf
    if ! tmpf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wizard.XXXXXX.conf")"; then
        sshd_wz::result_set "write-failed: mktemp не удался / mktemp failed" "${SSHD_WZ_ST_RED}" "Ошибка / Error"
        steplog::error "save: mktemp failed"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # Contain module stderr: the TUI owns the screen and a stray line (e.g.
    # save_to_file's dry-run note or an sshd -t rejection) would corrupt the
    # frame. The captured text joins the journal error entry and the result
    # modal detail lines.
    # Удержать stderr модуля: экран принадлежит TUI, и посторонняя строка
    # (например dry-run-заметка save_to_file или отклонение sshd -t) испортила
    # бы кадр. Захваченный текст попадает в запись об ошибке в журнале и в
    # подробные строки модалки результата.
    local errf="${tmpf}.err" rc=0 note=""
    rc=0
    sshd_wz::render_config > "${tmpf}" 2>"${errf}" || rc=$?
    if (( rc != 0 )); then
        note="$(sshd_wz::__err_line "${errf}")"
        sshd_wz::result_set "write-failed: не удалось отрендерить конфиг / could not render the config" "${SSHD_WZ_ST_RED}" "Ошибка / Error"
        [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
        steplog::error "save: render failed${note:+: ${note}}"
        rm -f -- "${errf}" "${tmpf}"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # Валидация sshd -t, если бинарник есть: провал — без записи (спека §6.5).
    # Validate with sshd -t when the binary exists: failure means no write.
    if is::command "${BS_SSHD_BIN}"; then
        rc=0
        sshd::test "${tmpf}" 2>"${errf}" || rc=$?
        if (( rc != 0 )); then
            note="$(sshd_wz::__err_line "${errf}")"
            sshd_wz::result_set "validation-failed: конфиг отклонён sshd -t / config rejected by sshd -t" "${SSHD_WZ_ST_RED}" "Сохранение отменено / Save cancelled"
            [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
            sshd_wz::result_add "Файл не записан / file not written: ${SSHD_WZ_SAVE_VALUE}"
            steplog::error "save: ${SSHD_WZ_SAVE_VALUE} validation failed${note:+: ${note}}"
            rm -f -- "${errf}" "${tmpf}"
            sshd_wz::modal_open result sshd_wz::modal_result_draw
            return 0
        fi
    fi
    # noop: содержимое уже равно целевому файлу — без backup и без записи
    # (спека §6.5: no-op определяется сравнением содержимого ДО backup).
    # noop: content already equals the target file — no backup, no write
    # (spec §6.5: the no-op is decided by a content compare BEFORE backup).
    if is::file "${SSHD_WZ_SAVE_VALUE}" && cmp -s -- "${tmpf}" "${SSHD_WZ_SAVE_VALUE}"; then
        sshd_wz::result_set "noop: содержимое уже соответствует файлу / content already matches the file" "${SSHD_WZ_ST_DIM}" "Изменений нет / No change"
        sshd_wz::result_add "Файл не перезаписывался / file not rewritten: ${SSHD_WZ_SAVE_VALUE}"
        steplog::info "save: ${SSHD_WZ_SAVE_VALUE} unchanged (noop)"
        rm -f -- "${errf}" "${tmpf}"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    local backup=""
    rc=0
    backup="$(sshd::save_to_file "${tmpf}" "${SSHD_WZ_SAVE_VALUE}" 2>"${errf}")" || rc=$?
    if (( rc != 0 )); then
        note="$(sshd_wz::__err_line "${errf}")"
        sshd_wz::result_set "write-failed: не удалось записать ${SSHD_WZ_SAVE_VALUE} (rc=${rc}) / could not write" "${SSHD_WZ_ST_RED}" "Ошибка сохранения / Save error"
        [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
        steplog::error "save: ${SSHD_WZ_SAVE_VALUE} failed rc=${rc}${note:+: ${note}}"
        rm -f -- "${errf}" "${tmpf}"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    rm -f -- "${errf}" "${tmpf}"
    # Журнал и модалка должны быть правдивыми: при dry-run save_to_file
    # возвращает 0, ничего не записав; без sshd запись в пользовательский путь
    # разрешена, но не проверена — явное предупреждение (спека §6.5).
    # Journal and modal must be truthful: under dry-run save_to_file returns 0
    # without writing; without sshd a write to a user path is allowed but
    # unverified — an explicit warning (spec §6.5).
    if (( ${BS_SSHD_DRY_RUN:-0} == 1 )); then
        sshd_wz::result_set "dry-run: план сохранения показан, файл не записан / save plan shown, file not written" "${SSHD_WZ_ST_DESC}" "Dry-run"
        sshd_wz::result_add "Цель: ${SSHD_WZ_SAVE_VALUE}; файл не записан / file not written"
        steplog::info "save: ${SSHD_WZ_SAVE_VALUE} (dry-run, no write)"
    elif ! is::command "${BS_SSHD_BIN}"; then
        sshd_wz::result_set "saved-unverified: сохранено ${SSHD_WZ_SAVE_VALUE}${backup:+ · backup: ${backup}}" "${SSHD_WZ_ST_DESC}" "Сохранено без проверки / Saved unverified"
        sshd_wz::result_add "ВНИМАНИЕ: sshd (${BS_SSHD_BIN}) отсутствует — sshd -t не выполнялся."
        sshd_wz::result_add "WARNING: sshd (${BS_SSHD_BIN}) is missing — sshd -t was not run."
        steplog::warn "save: ${SSHD_WZ_SAVE_VALUE} saved unverified (sshd missing)"
    else
        sshd_wz::result_set "success: сохранено ${SSHD_WZ_SAVE_VALUE}${backup:+ · backup: ${backup}}" "${SSHD_WZ_ST_OK}" "Сохранено / Saved"
        steplog::ok "save: ${SSHD_WZ_SAVE_VALUE}${backup:+; backup=${backup}}"
    fi
    sshd_wz::modal_open result sshd_wz::modal_result_draw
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
    sshd_wz::fill_interior "${bx}" "${by}" "${w}" "${h}"
    if [[ "${SSHD_WZ_EDIT_MODE}" == "choice" ]]; then
        # Viewport (spec §6.3): only the rows that fit between the top
        # padding and the error/footer rows are drawn; the selection is
        # always kept visible. With h = n+4 the option area is exactly n
        # rows; when the terminal clamps the height, the area shrinks and
        # the list scrolls instead of overflowing the frame.
        # Viewport (спека §6.3): рисуются только строки, помещающиеся
        # между верхним паддингом и строками ошибки/футера; выделение
        # всегда остаётся видимым. При h = n+4 область вариантов ровно
        # n строк; если высота зажата терминалом, область сжимается и
        # список скроллится вместо переполнения рамки.
        local -i n=${#SSHD_WZ_EDIT_OPTIONS[@]}
        local -i vis=$(( h - 4 ))
        (( vis < 1 )) && vis=1
        (( vis > n )) && vis=n
        SSHD_WZ_EDIT_VIS="${vis}"
        if (( SSHD_WZ_EDIT_SEL < SSHD_WZ_EDIT_OFFSET )); then
            SSHD_WZ_EDIT_OFFSET=${SSHD_WZ_EDIT_SEL}
        elif (( SSHD_WZ_EDIT_SEL - SSHD_WZ_EDIT_OFFSET >= vis )); then
            SSHD_WZ_EDIT_OFFSET=$(( SSHD_WZ_EDIT_SEL - vis + 1 ))
        fi
        (( SSHD_WZ_EDIT_OFFSET > n - vis )) && SSHD_WZ_EDIT_OFFSET=$(( n - vis ))
        (( SSHD_WZ_EDIT_OFFSET < 0 )) && SSHD_WZ_EDIT_OFFSET=0
        local -i i end=$(( SSHD_WZ_EDIT_OFFSET + vis ))
        (( end > n )) && end=${n}
        for (( i = SSHD_WZ_EDIT_OFFSET; i < end; i++ )); do
            local -i rr=$(( by + 1 + i - SSHD_WZ_EDIT_OFFSET ))
            if (( i == SSHD_WZ_EDIT_SEL )); then
                tui::put "${rr}" $(( bx + 2 )) "▸ ${SSHD_WZ_EDIT_OPTIONS[$i]}" "${SSHD_WZ_ST_SEL}"
            else
                tui::put "${rr}" $(( bx + 2 )) "  ${SSHD_WZ_EDIT_OPTIONS[$i]}" ""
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
    if is::not_empty "${SSHD_WZ_EDIT_ERR}"; then
        # Clamp to interior width: the validator line is bilingual and may be
        # longer than the modal; tui::put would clip it at the right border
        # anyway, the explicit clamp keeps it inside the frame.
        # Error row sits one above the footer (by+h-3); footer on by+h-2 —
        # the last interior row, never the border (spec §6.1).
        # Строка ошибки на строку выше футера (by+h-3); футер на by+h-2 —
        # последняя interior строка, никогда не рамка (спека §6.1).
        tui::put $(( by + h - 3 )) $(( bx + 2 )) "${SSHD_WZ_EDIT_ERR:0:$(( w - 4 ))}" "${SSHD_WZ_ST_RED}"
    fi
    tui::put $(( by + h - 2 )) $(( bx + 2 )) "Enter — OK · Esc — отмена" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::handle_edit_key() {
    if [[ "${SSHD_WZ_EDIT_MODE}" == "choice" ]]; then
        # Viewport scroll (spec §6.3): the selection stays visible — the
        # offset follows the cursor across the viewport edges.
        # SSHD_WZ_EDIT_VIS is published by modal_edit_draw; fall back to
        # the full count when it was never drawn.
        # Скролл viewport (спека §6.3): выделение остаётся видимым —
        # offset следует за курсором через края viewport. SSHD_WZ_EDIT_VIS
        # выставляется modal_edit_draw; фолбэк — полное число вариантов,
        # если отрисовки ещё не было.
        local -i vis="${SSHD_WZ_EDIT_VIS}"
        (( vis > 0 )) || vis=${#SSHD_WZ_EDIT_OPTIONS[@]}
        case "${TUI_KEY}" in
            UP|k|K|о|О)
                (( SSHD_WZ_EDIT_SEL > 0 )) || return 0
                SSHD_WZ_EDIT_SEL=$(( SSHD_WZ_EDIT_SEL - 1 ))
                (( SSHD_WZ_EDIT_SEL < SSHD_WZ_EDIT_OFFSET )) && SSHD_WZ_EDIT_OFFSET=${SSHD_WZ_EDIT_SEL}
                ;;
            DOWN|j|J|л|Л)
                (( SSHD_WZ_EDIT_SEL < ${#SSHD_WZ_EDIT_OPTIONS[@]} - 1 )) || return 0
                SSHD_WZ_EDIT_SEL=$(( SSHD_WZ_EDIT_SEL + 1 ))
                (( SSHD_WZ_EDIT_SEL - SSHD_WZ_EDIT_OFFSET >= vis )) && SSHD_WZ_EDIT_OFFSET=$(( SSHD_WZ_EDIT_SEL - vis + 1 ))
                ;;
            ENTER) sshd_wz::commit_edit ;;
            ESC|q|Q) sshd_wz::modal_close ;;
            *) : ;;
        esac
        return 0
    fi
    case "${TUI_KEY}" in
        ENTER) sshd_wz::commit_edit ;;
        ESC) sshd_wz::modal_close ;;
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
    # The desc meta (section/type/default/recommended/presets) is cached on
    # selection change by sshd_wz::cache_desc_meta (spec §6.3), so this
    # function only formats already-parsed values — no inline SSHD_PARAMS
    # parsing and no undeclared-global leak (the old def_raw).
    # Мета описания (секция/тип/дефолт/рекомендация/пресеты) кешируется при
    # смене выбора в sshd_wz::cache_desc_meta (спека §6.3), поэтому эта
    # функция только форматирует уже разобранные значения — без инлайн-
    # разбора SSHD_PARAMS и без утечки не объявленного глобала (старый
    # def_raw).
    local head
    if is::not_empty "${name}"; then
        local cur="${SSHD_WZ_VALUES[$name]:-}"
        head="Параметр: ${name}  [${SSHD_WZ_DESC_SECTION}/${SSHD_WZ_DESC_TYPE}]  = ${cur:-<empty>}"
        # Если значение отличается от рекомендованного — покажем разницу.
        # If the value differs from the recommended one, show the delta.
        if [[ -n "${cur}" && "${cur}" != "${SSHD_WZ_DESC_REC}" && -n "${SSHD_WZ_DESC_REC}" ]]; then
            head="${head}  ·  рекомендовано / recommended ${SSHD_WZ_DESC_REC}  ·  default ${SSHD_WZ_DESC_DEF:-<none>}"
        elif [[ -z "${cur}" && -n "${SSHD_WZ_DESC_DEF}" ]]; then
            head="${head}  ·  default ${SSHD_WZ_DESC_DEF}"
        fi
    else
        head="Параметр: <no selection>"
    fi
    sshd_wz::put_row $(( top + 1 )) 3 "${head}" "${SSHD_WZ_ST_DIM}" SSHD_WZ_DESC_LEN 0
    sshd_wz::put_row $(( top + 2 )) 3 "${SSHD_WZ_TIP1:-}" "" SSHD_WZ_DESC_LEN 1
    sshd_wz::put_row $(( top + 3 )) 3 "${SSHD_WZ_TIP2:-}" "${SSHD_WZ_ST_DIM}" SSHD_WZ_DESC_LEN 2
    return 0
}

# @private Pre-split the selected param tip into two lines and cache the
#   desc meta (section/type/default/recommended/presets) so paint_desc_rows
#   never re-parses SSHD_PARAMS and never forks a mapfile subshell
#   (spec §6.3: cache on selection change). Called from update_desc and
#   paint_all.
# @private Предрасколоть подсказку выбранного параметра на две строки и
#   закешировать мету описания (секция/тип/дефолт/рекомендация/пресеты),
#   чтобы paint_desc_rows не парсил SSHD_PARAMS заново и не форкал
#   подшелл через mapfile (спека §6.3: кеш при смене выбора). Вызывается
#   из update_desc и paint_all.
sshd_wz::cache_desc_meta() {
    local name="${SSHD_WZ_NAMES[$SSHD_WZ_SELECT]:-}"
    SSHD_WZ_TIP1="" SSHD_WZ_TIP2=""
    SSHD_WZ_DESC_SECTION="" SSHD_WZ_DESC_TYPE="" SSHD_WZ_DESC_DEF=""
    SSHD_WZ_DESC_REC="" SSHD_WZ_DESC_PRESETS=""
    is::empty "${name}" && return 0
    local meta="${SSHD_PARAMS[$name]:-}"
    if is::not_empty "${meta}"; then
        SSHD_WZ_DESC_SECTION="${meta%%|*}"
        SSHD_WZ_DESC_TYPE="$(sshd::param_type "${name}")"
        SSHD_WZ_DESC_DEF="$(sshd::param_default "${name}")"
        SSHD_WZ_DESC_REC="$(sshd::param_recommended "${name}")"
        SSHD_WZ_DESC_PRESETS="$(sshd::param_presets "${name}")"
    fi
    local tip="${SSHD_TIPS[$name]:-}"
    is::empty "${tip}" && return 0
    # Двухстрочный tip: первая строка до реального '\n', вторая — после.
    #   read -d '' тут не нужен — он ждёт EOF и блокирует; просто два
    #   параметризованных извлечения. Паттерн обязан быть $'\n' (реальный
    #   newline), а не $'\\n' (literal backslash+n): каталог хранит настоящие
    #   переводы строк, иначе TIP1 получит весь tip с embedded newline и
    #   render перенесёт строку посередине — фрейм поедет.
    # Two-line tip: line 1 = before the real '\n', line 2 = after. read -d ''
    #   isn't suitable here (it blocks on EOF), so use two substring
    #   extractions. The pattern MUST be $'\n' (a real newline), not $'\\n'
    #   (literal backslash+n): the catalog stores real newlines, otherwise
    #   TIP1 would get the whole tip with an embedded newline and render
    #   would wrap mid-row, shifting the frame.
    # Инвариант: текст строки никогда не содержит '\n' (снимок фрейма
    #   сериализуется через '\n'). На случай будущего tips с 3+ строками
    #   вторая строка сплющивается в одну.
    # Invariant: row text never contains '\n' (the frame snapshot is
    #   serialized with '\n'). In case a future tip has 3+ lines, line two
    #   is flattened into one.
    SSHD_WZ_TIP1="${tip%%$'\n'*}"
    if [[ "${tip}" == *$'\n'* ]]; then
        SSHD_WZ_TIP2="${tip#*$'\n'}"
        SSHD_WZ_TIP2="${SSHD_WZ_TIP2//$'\n'/ }"
    fi
    return 0
}

sshd_wz::draw_desc() {
    local -i top=$(( TUI_LINES - 5 ))
    tui::box "${top}" 1 "${TUI_COLS}" 5 "Подсказка / Tip" "${SSHD_WZ_ST_DESC}"
    sshd_wz::paint_desc_rows
}

sshd_wz::update_desc() { sshd_wz::cache_desc_meta; sshd_wz::paint_desc_rows; }

sshd_wz::draw_status() {
    # tui::statusbar($1=text, $2=style): the hint band is the text, and
    # SSHD_WZ_STATUS is a human-readable message ("success: ...") — it must
    # NEVER be passed as the style argument (it would render as garbage).
    # When a status is set, prefix it to the hint: status first (transient
    # feedback wins), hint tail truncated by terminal width.
    # tui::statusbar($1=текст, $2=стиль): полоса подсказок — это текст, а
    # SSHD_WZ_STATUS — человекочитаемое сообщение ("success: ...") — его
    # НИКОГДА нельзя передавать аргументом стиля (отрисовался бы мусором).
    # Когда статус задан, ставим его перед подсказкой: статус первым
    # (переходная обратная связь важнее), хвост подсказки обрезается шириной.
    local hint
    if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
        hint="${SSHD_WZ_HINT_MENU_RU}"
    else
        hint="${SSHD_WZ_HINT_PARAMS_RU}"
    fi
    tui::statusbar "${SSHD_WZ_STATUS:+${SSHD_WZ_STATUS} · }${hint}" ""
}

# @description EN hint band — list of one-shot keys rendered on the bottom
#   status-bar. Single source of truth, returned as a single string so the
#   test can grep for `E EDITOR` / `O PAGER(less)`.
sshd_wz::hint_band_text_en() {
    if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
        io::streams::print "  ↑↓ section · → params · P profile (switch) · V preview(in-wiz) · I monitor · E EDITOR · O PAGER(less) · A apply · S save · B backups · ? help · q quit"
    else
        io::streams::print "  ↑↓ param · ← menu · Enter edit · T target · P profile (switch) · V preview(in-wiz) · I monitor · E EDITOR · O PAGER(less) · A apply · S save · B backups · R reset · U undo · ? help · q quit"
    fi
}

# @description RU hint band — аналог hint_band_text_en, по-русски.
# @global SSHD_WZ_HINT_MENU_RU — Sshd wizard: RU status hint for the section menu (category: const)
# @global SSHD_WZ_HINT_MENU_RU — Визард sshd: RU-подсказка для меню разделов (категория: const)
declare -g SSHD_WZ_HINT_MENU_RU="  ↑↓ секция · → параметры · P профиль (смена) · V preview(в-виз) · I монитор · E EDITOR · O PAGER(less) · A apply · S save · B backups · ? справка · q выход"
# @global SSHD_WZ_HINT_PARAMS_RU — Sshd wizard: RU status hint for the parameter list (category: const)
# @global SSHD_WZ_HINT_PARAMS_RU — Визард sshd: RU-подсказка для списка параметров (категория: const)
declare -g SSHD_WZ_HINT_PARAMS_RU="  ↑↓ параметр · ← меню · Enter правка · T цель · P профиль (смена) · V preview(в-виз) · I монитор · E EDITOR · O PAGER(less) · A apply · S save · B backups · R сброс · U откат · ? справка · q выход"

sshd_wz::hint_band_text_ru() {
    if [[ "${SSHD_WZ_FOCUS}" == "menu" ]]; then
        io::streams::print "${SSHD_WZ_HINT_MENU_RU}"
    else
        io::streams::print "${SSHD_WZ_HINT_PARAMS_RU}"
    fi
}

# @private Full repaint: the whole frame over the current buffers
#   (startup/editor-return/resize/modal-close). This does NOT wipe the
#   physical screen: draw paths must erase stale cells themselves. tui::put
#   splices the tail, so row buffers are reset to empties first — otherwise
#   a shorter string left over from a previous frame keeps its tail. The
#   diff renderer then emits only what actually changed (spec §6.2).
# @private Полная перерисовка всего кадра поверх текущих буферов
#   (старт/возврат из редактора/resize/закрытие модалки). Физический экран
#   НЕ очищается: устаревшие клетки стираются самими draw-путями.
#   tui::put вшивает хвост, поэтому буферы строк сначала обнуляются — иначе
#   короткая строка от прошлого кадра оставит свой хвост. Diff-рендерит
#   затем выводит только реально изменившиеся клетки (спека §6.2).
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
    sshd_wz::cache_desc_meta
    # Full repaint: blank the terminal once and rebuild. Erasing a stale
    # full-screen preview cell by cell cost ~7000 cursor moves; one clear is
    # effectively free. С полной перерисовкой: очищаем терминал один раз;
    # поштучное стирание старого полноэкранного превью стоило ~7000
    # перемещений курсора.
    # Reset row buffers (no physical clear): render() diffs against TUI_LAST
    # and pads to TUI_COLS, so vanished cells are erased without a full reset.
    # Сбрасываем буферы строк (без физической очистки): render() сравнивает с
    # TUI_LAST и дополняет до TUI_COLS, поэтому исчезнувшие клетки стираются
    # сами, без полного сброса.
    tui::buf::clear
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
    #   height 18 — заголовок (1) + верхний паддинг (1) + 15 строк команд
    #   (включая E/O/I) = 16 + нижняя подсказка "Enter/Esc — закрыть" внутри
    #   рамки. Должны вмещаться 15 команд + 1 хинт = 16 строк внутри рамки
    #   (h-2=16 при h=18).
    local -i w=72 h=18
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Справка / Help" "${SSHD_WZ_ST_BOX_CYAN}"
    sshd_wz::fill_interior "${bx}" "${by}" "${w}" "${h}"
    tui::put $(( by + 2 )) $(( bx + 2 )) "←→  секция / section" ""
    tui::put $(( by + 3 )) $(( bx + 2 )) "↑↓  параметр / param" ""
    tui::put $(( by + 4 )) $(( bx + 2 )) "Enter — правка значения / edit value" ""
    tui::put $(( by + 5 )) $(( bx + 2 )) "T — цель (dropin/main/print) · C — критерии Match" ""
    tui::put $(( by + 6 )) $(( bx + 2 )) "P — профиль (basic/strict/paranoid/custom)" ""
    tui::put $(( by + 7 )) $(( bx + 2 )) "M — секция Match/chroot · V — предпросмотр" ""
    tui::put $(( by + 8 )) $(( bx + 2 )) "I — монитор состояния sshd (read-only) / state monitor" ""
    tui::put $(( by + 9 )) $(( bx + 2 )) "A — применить / apply" ""
    tui::put $(( by + 10 )) $(( bx + 2 )) "R — сброс параметра к дефолту / reset param to default" ""
    tui::put $(( by + 11 )) $(( bx + 2 )) "U — откатить правку / undo last edit" ""
    tui::put $(( by + 12 )) $(( bx + 2 )) "S — сохранить в файл / save to file" ""
    tui::put $(( by + 13 )) $(( bx + 2 )) "B — резервные копии / backups" ""
    tui::put $(( by + 14 )) $(( bx + 2 )) "E — внешний редактор (\$EDITOR)" ""
    tui::put $(( by + 15 )) $(( bx + 2 )) "O — пейджер (\$PAGER)" ""
    tui::put $(( by + 16 )) $(( bx + 2 )) "Enter/Esc — закрыть / close" "${SSHD_WZ_ST_DIM}"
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
            io::streams::printf '%s=%s\n' "${name}" "${value}"
        done
        local -a mparams=()
        for name in "${SSHD_PARAM_ORDER[@]}"; do
            value="${SSHD_WZ_VALUES[$name]:-}"
            is::not_empty "${value}" || continue
            [[ "${SSHD_PARAMS[$name]%%|*}" == "Match" ]] || continue
            mparams+=("${name}=${value}")
        done
        if (( ${#mparams[@]} > 0 )); then
            io::streams::printf '@match %s\n' "${SSHD_WZ_MATCH_CRITERIA}"
            io::streams::printf '%s\n' "${mparams[@]}"
            io::streams::printf '\n'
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
#   pager (O) flows — split out so tests can verify the contract without
#   firing up nano/less in CI.
# @description Записать текущий отрендеренный конфиг визарда в свежий
#   временный файл, добавив в начало двуязычный комментарий «managed by
#   sshd_wizard». Печатает путь в stdout. Используется обоими путями —
#   редактора (E) и пейджера (O) — и вынесен отдельно, чтобы тесты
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
        io::streams::print '# managed by sshd_wizard — не редактируйте без присмотра'
        io::streams::print '# managed by sshd_wizard — do not edit unless you know why'
        io::streams::print "${SSHD_WZ_RENDERED}"
    } > "${tmp}"
    io::streams::print "${tmp}"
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
    local prc=0
    prc=0
    editor::pick || prc=$?
    if (( prc != 0 )); then
        # Спека §6.6: при ошибке выбора программы временный файл удаляется,
        # состояние сбрасывается, вызывающий покажет результат с подсказкой.
        # Spec §6.6: on a pick error the temp file is removed, the state is
        # reset, and the caller shows a result modal with a hint.
        _sshd_wz_log "open_editor: editor::pick failed (rc=${prc}); cleaning up ${tmp}"
        rm -f -- "${tmp}"
        SSHD_WZ_EDITOR_FILE=""
        return 1
    fi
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
    local prc=0
    prc=0
    pager::pick || prc=$?
    if (( prc != 0 )); then
        # Спека §6.6: см. open_editor — временный файл удаляется, состояние
        # сбрасывается, вызывающий покажет результат с подсказкой.
        # Spec §6.6: see open_editor — the temp file is removed, the state is
        # reset, and the caller shows a result modal with a hint.
        _sshd_wz_log "open_pager: pager::pick failed (rc=${prc}); cleaning up ${tmp}"
        rm -f -- "${tmp}"
        SSHD_WZ_PAGER_FILE=""
        return 1
    fi
    _sshd_wz_log "open_pager: picked='${PAGER_RESOLVED}'"
    return 0
}

# @description Если нажатие E/O поставило SSHD_WZ_EDITOR_FILE /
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
        # Спека §6.6: временный файл удаляется на успехе — правки в него всё
        # равно не переносятся в значения визарда, а хранившийся бы файл —
        # утечка. Статус больше не ссылается на удалённый файл.
        # Spec §6.6: the temp file is removed on success — its edits are never
        # folded into the wizard values anyway, and keeping it would leak. The
        # status no longer references the deleted file.
        rm -f -- "${file}"
        SSHD_WZ_STATUS="Отредактировано во внешнем редакторе / edited in \$EDITOR; правки не применены / edits not applied"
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
        rm -f -- "${file}"
        sshd_wz::paint_all
        _sshd_wz_log "maybe_invoke: branch=pager done"
    fi
    return 0
}

# @private Open the result modal when E/O found no editor/pager program
#   (spec §6.6: a missing program must not kill the wizard). Guarded by
#   TUI_ACTIVE so unit tests without a live TUI only set the status.
# @private Открыть модалку результата, когда E/O не нашли программу
#   редактора/пейджера (спека §6.6: отсутствие программы не должно убивать
#   визард). Под защитой TUI_ACTIVE: в юнит-тестах без живого TUI задаётся
#   только статус.
sshd_wz::__missing_program_result() {
    local -r role="${1:-program}"
    local msg hint_ru hint_en
    # RU и EN — отдельными строками (как в остальных результат-модалках):
    # модалка режет подробности до w-4=60 символов, а склеенная RU+EN строка
    # (~110 симв.) обрезалась бы на середине и EN-половина не показывалась.
    # RU and EN as separate lines (as in the other result modals): the modal
    # truncates details to w-4=60 chars, so a glued RU+EN line (~110 chars)
    # would be cut in half and the EN half would never be shown.
    if [[ "${role}" == "editor" ]]; then
        msg="dependency-missing: редактор не найден / editor not found"
        # Короткая RU-строка (59 ≤ 60): без «задайте», иначе строка режется.
        # Short RU line (59 ≤ 60): without «задайте», or the line gets cut.
        hint_ru="Установите nano/vim или \$VISUAL/\$EDITOR, затем повторите E."
        hint_en="Install nano/vim or set \$VISUAL/\$EDITOR, then press E again."
    else
        msg="dependency-missing: пейджер не найден / pager not found"
        hint_ru="Установите less/more или задайте \$PAGER, затем повторите O."
        hint_en="Install less/more or set \$PAGER, then press O again."
    fi
    steplog::error "${role}: program not found; wizard continues"
    if (( TUI_ACTIVE == 1 )); then
        sshd_wz::result_set "${msg}" "${SSHD_WZ_ST_RED}" "Программа не найдена / Program not found"
        sshd_wz::result_add "${hint_ru}"
        sshd_wz::result_add "${hint_en}"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
    else
        SSHD_WZ_STATUS="${msg}"
    fi
    return 0
}

sshd_wz::draw_preview() {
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
        && [[ "${SSHD_WZ_PREVIEW_TEXT}" == "${SSHD_WZ_RENDERED}" ]] \
        && [[ "${SSHD_WZ_PREVIEW_OFF}" == "${SSHD_WZ_PREVIEW_OFFSET}" ]]; then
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
    tui::box 1 1 "${w}" "${h}" "Предпросмотр / Preview" "${SSHD_WZ_ST_PREVIEW}"
    # Last interior row (h-1) is the close hint, so config lines stop at h-2.
    # Spec §6.4: viewport shows only lines [off, off+vis); the footer on the
    # last interior row (h-1) reports the "first–last / total" range.
    # Спека §6.4: viewport показывает только строки [off, off+vis); футер на
    # последней interior-строке (h-1) даёт диапазон «first–last / total».
    local -i total=${#SSHD_WZ_RENDER_LINES[@]} vis=$(( h - 3 )) maxoff=0
    (( total > vis )) && maxoff=$(( total - vis ))
    (( SSHD_WZ_PREVIEW_OFFSET > maxoff )) && SSHD_WZ_PREVIEW_OFFSET=${maxoff}
    (( SSHD_WZ_PREVIEW_OFFSET < 0 )) && SSHD_WZ_PREVIEW_OFFSET=0
    local -i off=${SSHD_WZ_PREVIEW_OFFSET} i drawn=0
    for (( i = off; i < off + vis && i < total; i++ )); do
        tui::put $(( 2 + i - off )) 3 "${SSHD_WZ_RENDER_LINES[$i]:0:$(( w - 4 ))}" ""
        drawn=$(( drawn + 1 ))
    done
    local _first=$(( off + 1 )) _last=$(( off + drawn ))
    local _footer="${_first}–${_last} / ${total} · Enter / Esc / q — закрыть / close"
    tui::put "$(( h - 1 ))" 3 "${_footer:0:$(( w - 4 ))}" "${SSHD_WZ_ST_DIM:-}"
    SSHD_WZ_PREVIEW_DIRTY=0
    SSHD_WZ_PREVIEW_SIZE="${_size}"
    SSHD_WZ_PREVIEW_TEXT="${SSHD_WZ_RENDERED}"
    SSHD_WZ_PREVIEW_OFF="${SSHD_WZ_PREVIEW_OFFSET}"
    # A real draw is a state-change event, so one log line here (the old
    # enter/cached/box traces were per-iteration noise — spec §7).
    # Реальная отрисовка — событие изменения состояния, поэтому одна строка
    # лога здесь (старые трейсы enter/cached/box были шумом на каждой
    # итерации — спека §7).
    _sshd_wz_log "draw_preview: drew=${drawn}/${total} lines; off=${off}; size=${_size}; first='${SSHD_WZ_RENDER_LINES[0]:0:60}'"
}

sshd_wz::open_preview() {
    # Recompute the rendered config *before* opening the modal so the first
    # draw_preview call already has content in the cache and the first frame
    # of the preview modal matches subsequent frames.
    sshd_wz::cache_render
    # Spec §6.4: every open starts at the top of the config.
    # Спека §6.4: каждое открытие начинается с верха конфига.
    SSHD_WZ_PREVIEW_OFFSET=0
    # Fresh modal: rebuild the cached frame even if the text is unchanged
    # (the buffer may have been cleared while the modal was closed).
    SSHD_WZ_PREVIEW_DIRTY=1
    sshd_wz::modal_open preview sshd_wz::draw_preview
}

# @private Key handler for the full-screen preview modal (spec §6.4).
#   Movement only changes SSHD_WZ_PREVIEW_OFFSET and marks the frame dirty —
#   render_config is never called again while the prepared lines are reused.
# @private Обработчик клавиш полноэкранного preview (спека §6.4).
#   Движение меняет только SSHD_WZ_PREVIEW_OFFSET и помечает кадр dirty —
#   render_config не вызывается заново, пока используются готовые строки.
sshd_wz::handle_preview_key() {
    local -i total=${#SSHD_WZ_RENDER_LINES[@]} vis=$(( TUI_LINES - 3 ))
    local -i maxoff=0 newoff=${SSHD_WZ_PREVIEW_OFFSET}
    (( total > vis )) && maxoff=$(( total - vis ))
    case "${TUI_KEY}" in
        q|Q|й|Й|ENTER|ESC) sshd_wz::modal_close; return 0 ;;
        UP|k|K|о|О)        newoff=$(( newoff - 1 )) ;;
        DOWN|j|J|л|Л)      newoff=$(( newoff + 1 )) ;;
        PGUP)              newoff=$(( newoff - vis )) ;;
        PGDN)              newoff=$(( newoff + vis )) ;;
        HOME)              newoff=0 ;;
        END)               newoff=${maxoff} ;;
        *)                 return 0 ;;
    esac
    (( newoff < 0 )) && newoff=0
    (( newoff > maxoff )) && newoff=${maxoff}
    if (( newoff != SSHD_WZ_PREVIEW_OFFSET )); then
        SSHD_WZ_PREVIEW_OFFSET=${newoff}
        SSHD_WZ_PREVIEW_DIRTY=1
        _sshd_wz_log "preview: offset -> ${newoff} (key=${TUI_KEY}, total=${total})"
    fi
    return 0
}

# Monitor / Монитор состояния sshd (spec 2026-12-30)
#
# Read-only snapshot of the live sshd state in six categories: status &
# version, sessions + connections (usernames via who / ps, remote peers
# via ss on the listening port, closed by a total line), host keys, key
# settings (a curated network+auth subset of `sshd -T`), authorized_keys
# and a wizard-vs-live comparison. The monitor never writes anything; every
# external probe is guarded by is::command and degrades to an honest
# «нет данных / no data» note when the source is missing or unreadable
# (the typical non-root case: `sshd -T` refuses drop-ins it cannot read).

# @private Probe `sshd -T` once: stdout lands in SSHD_WZ_MONITOR_EFFECTIVE,
#   stderr in SSHD_WZ_MONITOR_T_ERR, the exit code in SSHD_WZ_MONITOR_T_RC.
#   On success the output is parsed into the SSHD_WZ_MONITOR_LIVE map
#   (lowercased keys, last occurrence wins — multi-value directives such as
#   ListenAddress/Subsystem are a known comparison limitation). The stderr
#   probe is a second run and only happens on failure.
# @private Пробник `sshd -T`: stdout → SSHD_WZ_MONITOR_EFFECTIVE, stderr →
#   SSHD_WZ_MONITOR_T_ERR, код выхода → SSHD_WZ_MONITOR_T_RC. При успехе
#   вывод разбирается в карту SSHD_WZ_MONITOR_LIVE (ключи в нижнем регистре,
#   последнее вхождение побеждает — директивы с несколькими значениями
#   known limitation). Второй проб stderr — только при провале.
sshd_wz::__monitor_capture_effective() {
    SSHD_WZ_MONITOR_EFFECTIVE=""
    SSHD_WZ_MONITOR_T_ERR=""
    SSHD_WZ_MONITOR_LIVE=()
    SSHD_WZ_MONITOR_T_RC=0
    if ! is::command "${BS_SSHD_BIN}"; then
        SSHD_WZ_MONITOR_T_RC=127
        SSHD_WZ_MONITOR_T_ERR="sshd не найден / not found: ${BS_SSHD_BIN}"
        return 0
    fi
    local -i rc=0
    SSHD_WZ_MONITOR_EFFECTIVE="$("${BS_SSHD_BIN}" -T 2>/dev/null)" || rc=$?
    SSHD_WZ_MONITOR_T_RC=${rc}
    if (( rc != 0 )); then
        # Capture what went wrong; the message often explains the partial
        # dump (e.g. "Permission denied" on drop-ins for non-root).
        SSHD_WZ_MONITOR_T_ERR="$("${BS_SSHD_BIN}" -T 2>&1 >/dev/null | head -5)" || true
    fi
    # Parse key value pairs; tolerate blank lines and malformed input.
    local line key value
    while IFS= read -r line; do
        [[ -z "${line//[[:space:]]/}" ]] && continue
        key="${line%% *}"
        value="${line#* }"
        [[ -z "${value}" || "${value}" == "${line}" ]] && value="(пусто / empty)"
        key="${key,,}"
        SSHD_WZ_MONITOR_LIVE["${key}"]="${value}"
    done <<< "${SSHD_WZ_MONITOR_EFFECTIVE}"
    return 0
}

# @private Push one frame line onto the collected monitor buffer. Prefixes
#   select the draw style: '## ' category header (bold magenta), '!! ' error
#   (bold red), '++ ' positive state (green), '@@ ' warning (bold yellow),
#   '~~ ' dim annotation; anything else is plain text.
# @private Положить одну строку кадра в буфер монитора. Префиксы выбирают
#   стиль отрисовки: '## ' — заголовок категории (жирный пурпурный), '!! ' —
#   ошибка (красный), '++ ' — позитивное состояние (зелёный), '@@ ' —
#   предупреждение (жёлтый), '~~ ' — приглушённая пометка; остальное —
#   обычный текст.
sshd_wz::__monitor_push() {
    SSHD_WZ_MONITOR_LINES+=("$*")
    return 0
}

# @private Monitor section 1: service status, binary version, config files.
#   Every probe degrades to an honest note instead of failing the whole
#   collection: no systemctl / no sshd / unreadable config are normal
#   non-root or minimal-system states.
# @private Секция 1 монитора: статус сервиса, версия бинарника, файлы
#   конфигурации. Каждый пробник деградирует честной пометкой, не роняя
#   весь сбор: отсутствие systemctl / sshd / нечитаемый конфиг — нормальные
#   состояния без root или в минимальной системе.
sshd_wz::__monitor_collect_status() {
    local out rc=0
    sshd_wz::__monitor_push "## 1. Статус и версия / Status & version"

    if is::command systemctl; then
        out="$(systemctl is-active "${BS_SSHD_SERVICE}" 2>/dev/null)" || rc=$?
        if (( rc == 0 )) && [[ "${out}" == "active" ]]; then
            sshd_wz::__monitor_push "++ сервис ${BS_SSHD_SERVICE}: active (запущен / running)"
        else
            sshd_wz::__monitor_push "@@ сервис ${BS_SSHD_SERVICE}: ${out:-неизвестно / unknown} (rc=${rc})"
        fi
    else
        sshd_wz::__monitor_push "~~ сервис ${BS_SSHD_SERVICE}: systemctl не найден / not found — нет данных / no data"
    fi

    if is::command "${BS_SSHD_BIN}"; then
        # sshd -V prints the version on stderr (stdout stays empty), so
        # merge the streams. rc==0 even on real OpenSSH.
        out="$("${BS_SSHD_BIN}" -V 2>&1 | head -1)"
        sshd_wz::__monitor_push "++ бинарник ${BS_SSHD_BIN}: ${out:-нет данных / no data}"
    else
        sshd_wz::__monitor_push "!! бинарник ${BS_SSHD_BIN}: не найден / not found — нет данных / no data"
    fi

    if [[ -n "${BS_SSHD_MAIN}" && -r "${BS_SSHD_MAIN}" ]]; then
        sshd_wz::__monitor_push "++ основной конфиг ${BS_SSHD_MAIN}: есть / present (читается / readable)"
    elif [[ -n "${BS_SSHD_MAIN}" && -e "${BS_SSHD_MAIN}" ]]; then
        sshd_wz::__monitor_push "@@ основной конфиг ${BS_SSHD_MAIN}: нет прав / no permission"
    else
        sshd_wz::__monitor_push "!! основной конфиг ${BS_SSHD_MAIN:-?}: отсутствует / missing"
    fi

    local -i dropins=0
    local f
    shopt -s nullglob
    for f in "${BS_SSHD_DIR}"/*.conf; do
        dropins=$(( dropins + 1 ))
    done
    shopt -u nullglob
    sshd_wz::__monitor_push "~~ drop-in каталог ${BS_SSHD_DIR}: ${dropins} *.conf"
    return 0
}

# @private Monitor section 2: who is connected and from where, in two
#   complementary blocks. Block 1 «sessions»: one row per login in columns
#   `user pts ip date`, from `who` (USER TTY DATE TIME (HOST)) or — on a
#   utmp-less host — from `ps -eo user=,pid=,lstart=,args=` rows for
#   `sshd-session: USER@pts/N` ([priv]/[listener] helpers skipped). In the ps
#   path the remote IP is correlated with `ss -Htnp state established` by the
#   session pid (root sees the process column; without it every missing field
#   stays an honest «—»), and the date is the process start time from lstart.
#   Block 2 «connections»: established TCP peers on the sshd listening port
#   (`ss -Htn state established`, port from the live `sshd -T` map, 22 when
#   unknown): this shows the REMOTE ADDRESS of every connection even when
#   utmp and session processes are unavailable. A line whose tty equals
#   ${SSH_TTY} (block 1) or whose peer equals the ${SSH_CONNECTION} IP
#   (block 2) is marked «← ты / you»; each block notes its source honestly
#   and the section closes with a total: N sessions · M connections.
# @private Секция 2 монитора: кто подключён и откуда — два взаимодополняющих
#   блока. Блок 1 «сессии»: по строке на вход в колонках
#   `user pts ip дата` — из `who` (USER TTY DATE TIME (HOST)) либо, на хосте
#   без utmp, из `ps -eo user=,pid=,lstart=,args=` по строкам
#   `sshd-session: USER@pts/N` (хелперы [priv]/[listener] пропускаются). В
#   ps-пути удалённый IP коррелируется с `ss -Htnp state established` по pid
#   сессии (без root колонка процессов пуста — тогда каждое недостающее поле
#   остаётся честным «—»), а дата — это время старта процесса из lstart.
#   Блок 2 «подключения»: установленные TCP-пиры на слушающем порту sshd
#   (`ss -Htn state established`, порт из live-карты `sshd -T`, иначе 22):
#   виден УДАЛЁННЫЙ АДРЕС каждого соединения, даже когда utmp и процессы
#   сессий недоступны. Строка с tty = ${SSH_TTY} (блок 1) или пир = IP из
#   ${SSH_CONNECTION} (блок 2) помечается «← ты / you»; каждый блок честно
#   указывает источник, секция завершается итогом: сессий N · подключений M.
sshd_wz::__monitor_collect_sessions() {
    local out="" src="" line user tty w_tty mark found=0 cur_tty="${SSH_TTY-}"
    cur_tty="${cur_tty#/dev/}"
    # Peer IP of the session we are running in (SSH_CONNECTION="IP port IP port").
    # Used to mark "you" in the connections block when SSH_TTY is unavailable.
    # Пир-IP сессии, в которой работаем (SSH_CONNECTION="IP порт IP порт");
    # помечает «ты» в блоке подключений, когда SSH_TTY недоступен.
    local cur_ip=""
    [[ -n "${SSH_CONNECTION-}" ]] && cur_ip="${SSH_CONNECTION%% *}"
    sshd_wz::__monitor_push "## 2. Сессии / Sessions"
    if is::command who; then
        out="$(who 2>/dev/null)" || out=""
    fi
    if [[ -n "${out//[[:space:]]/}" ]]; then
        src="who"
        local w_user w_date w_time w_host w_ip
        while IFS= read -r line; do
            [[ -z "${line//[[:space:]]/}" ]] && continue
            # who line: USER TTY DATE TIME (HOST) — the host may be absent.
            # Строка who: USER TTY DATE TIME (HOST) — host может отсутствовать.
            IFS=$' \t' read -r w_user w_tty w_date w_time w_host <<< "${line}"
            w_ip="${w_host#(}"
            w_ip="${w_ip%)}"
            [[ -n "${w_ip}" ]] || w_ip="—"
            mark=""
            if [[ -n "${cur_tty}" && "${w_tty}" == "${cur_tty}" ]]; then
                mark="  ← ты / you"
            fi
            sshd_wz::__monitor_push "$(printf '  %-12s %-7s %-21s %s %s%s' \
                "${w_user}" "${w_tty}" "${w_ip}" "${w_date}" "${w_time}" "${mark}")"
            found=$(( found + 1 ))
        done <<< "${out}"
    elif is::command ps; then
        src="ps"
        # pid → remote IP from `ss -Htnp state established`: the process column
        # (`users:(("sshd",pid=N,fd=M))`) ties a connection to its session.
        # Without root ss shows no process column, so the map stays empty and
        # every session IP degrades to «—» — honest, never guessed.
        # pid → удалённый IP из `ss -Htnp state established`: колонка процессов
        # (`users:(("sshd",pid=N,fd=M))`) связывает соединение с сессией. Без
        # root у ss нет колонки процессов — карта пуста, IP каждой сессии
        # деградирует в «—», честно, без догадок.
        local -A pid_ip=()
        local ss_line ss_q ss_s ss_l ss_p ss_rest
        if is::command ss; then
            while IFS= read -r ss_line; do
                [[ -z "${ss_line//[[:space:]]/}" ]] && continue
                IFS=$' \t' read -r ss_q ss_s ss_l ss_p ss_rest <<< "${ss_line}"
                [[ "${ss_rest}" =~ pid=([0-9]+) ]] || continue
                [[ -n "${pid_ip[${BASH_REMATCH[1]}]:-}" ]] || \
                    pid_ip["${BASH_REMATCH[1]}"]="${ss_p%%:*}"
            done < <(ss -Htnp state established 2>/dev/null)
        fi
        # ps rows: USER PID «Dow Mon Day Time Year» ARGS (LC_ALL=C keeps the
        # month names English so the mapping below is locale-proof).
        # Строки ps: USER PID «Dow Mon Day Time Year» ARGS (LC_ALL=C держит
        # имена месяцев английскими, чтобы маппинг ниже не зависел от локали).
        local -A seen=()
        local p_user p_pid p_dow p_mon p_day p_time p_year p_args
        local p_mn="" p_ip p_date
        # Anchored: only rows whose ARGS *start* with the sshd session banner,
        # never a log text echoed inside some other process' command line.
        # С якорем: только строки, чей ARGS *начинается* с баннера sshd-сессии,
        # никогда — текст лога внутри командной строки другого процесса.
        local re='^sshd(-session)?:[[:space:]]*([^[:space:]@]+)@([A-Za-z0-9/._-]+)'
        while IFS= read -r line; do
            [[ -z "${line//[[:space:]]/}" ]] && continue
            case "${line}" in
                *" [priv]"*|*" [listener]"*) continue ;;
            esac
            IFS=$' \t' read -r p_user p_pid p_dow p_mon p_day p_time p_year p_args <<< "${line}"
            [[ "${p_args}" =~ ${re} ]] || continue
            user="${BASH_REMATCH[2]}"
            tty="${BASH_REMATCH[3]}"
            [[ -n "${seen[${user}|${tty}]:-}" ]] && continue
            seen["${user}|${tty}"]=1
            p_ip="—"
            [[ -n "${pid_ip[${p_pid}]:-}" ]] && p_ip="${pid_ip[${p_pid}]}"
            # lstart start time → ISO date `YYYY-MM-DD HH:MM`; anything the
            # mapping does not recognise degrades to «—».
            # Время старта из lstart → ISO-дата `ГГГГ-ММ-ДД ЧЧ:ММ`; всё, что
            # маппинг не узнал, деградирует в «—».
            case "${p_mon:-}" in
                Jan) p_mn="01" ;; Feb) p_mn="02" ;; Mar) p_mn="03" ;;
                Apr) p_mn="04" ;; May) p_mn="05" ;; Jun) p_mn="06" ;;
                Jul) p_mn="07" ;; Aug) p_mn="08" ;; Sep) p_mn="09" ;;
                Oct) p_mn="10" ;; Nov) p_mn="11" ;; Dec) p_mn="12" ;;
                *)   p_mn="" ;;
            esac
            if [[ -n "${p_mn}" && "${p_day:-}" =~ ^[0-9]{1,2}$ && \
                  "${p_year:-}" =~ ^[0-9]{4}$ ]]; then
                p_date="$(printf '%s-%s-%02d %s' "${p_year}" "${p_mn}" "${p_day}" "${p_time%:*}")"
            else
                p_date="—"
            fi
            mark=""
            if [[ -n "${cur_tty}" && "${tty}" == "${cur_tty}" ]]; then
                mark="  ← ты / you"
            fi
            sshd_wz::__monitor_push "$(printf '  %-12s %-7s %-21s %s%s' \
                "${user}" "${tty}" "${p_ip}" "${p_date}" "${mark}")"
            found=$(( found + 1 ))
        done < <(LC_ALL=C ps -eo user=,pid=,lstart=,args= 2>/dev/null)
    fi
    # Block 1 «sessions»: who is logged in (who lines, or ps when utmp-less).
    # Блок 1 «сессии»: кто вошёл (строки who, либо ps на хосте без utmp).
    if (( found > 0 )); then
        sshd_wz::__monitor_push "~~ источник сессий / sessions source: ${src}"
    elif is::command who || is::command ps; then
        sshd_wz::__monitor_push "~~ нет активных сессий / no active sessions"
    else
        sshd_wz::__monitor_push "@@ who и ps не найдены / not found — сессии: нет данных / sessions: no data"
    fi
    # Block 2 «connections»: remote addresses on the sshd listening port.
    # Complementary to block 1: without root the user↔socket correlation is
    # not available, so both views are shown side by side, each honest about
    # its source. Port comes from the live `sshd -T` map (22 when unknown).
    # Блок 2 «подключения»: удалённые адреса на слушающем порту sshd.
    # Взаимодополняет блок 1: без root корреляция юзер↔сокет недоступна,
    # поэтому оба взгляда показываются рядом, каждый честно про свой источник.
    # Порт берётся из live-карты `sshd -T` (22, если неизвестен).
    local -i ssfound=0
    if is::command ss; then
        local -r ssport="${SSHD_WZ_MONITOR_LIVE[port]:-22}"
        local -A ssseen=()
        local line_l line_r _q _s _rest pmark
        while IFS= read -r line; do
            [[ -z "${line//[[:space:]]/}" ]] && continue
            # Explicit IFS: strict-mode callers may set IFS to newline+tab,
            # which would swallow the whole ss line into the first variable.
            # Явный IFS: строгие вызывающие могут ставить IFS=\n\t, и вся
            # строка ss ушла бы в первую переменную.
            IFS=$' \t' read -r _q _s line_l line_r _rest <<< "${line}"
            [[ "${line_l}" == *":${ssport}" ]] || continue
            [[ -n "${ssseen[${line_r}]:-}" ]] && continue
            ssseen["${line_r}"]=1
            pmark=""
            [[ -n "${cur_ip}" && "${line_r%%:*}" == "${cur_ip}" ]] && pmark="  ← ты / you"
            sshd_wz::__monitor_push "  ${line_r}${pmark}"
            ssfound=$(( ssfound + 1 ))
        done < <(ss -Htn state established 2>/dev/null)
        if (( ssfound > 0 )); then
            sshd_wz::__monitor_push "~~ источник подключений / connections source: ss (порт / port ${ssport})"
        else
            sshd_wz::__monitor_push "~~ нет активных подключений / no active connections (порт / port ${ssport})"
        fi
        sshd_wz::__monitor_push "~~ всего / total: сессий / sessions: ${found} · подключений / connections: ${ssfound}"
    else
        (( found == 0 )) && \
            sshd_wz::__monitor_push "@@ ss не найден / not found — подключения: нет данных / connections: no data"
        sshd_wz::__monitor_push "~~ всего / total: сессий / sessions: ${found}"
    fi
    return 0
}

# @private Monitor section 3: host keys — every readable ssh_host_*.pub in
#   the config dir, with its fingerprint from `ssh-keygen -lf`. Missing
#   utility or unreadable file degrades per-file, never globally.
# @private Секция 3 монитора: ключи хоста — каждый читаемый ssh_host_*.pub
#   в каталоге конфигов с отпечатком из `ssh-keygen -lf`. Отсутствие утилиты
#   или нечитаемый файл деградируют по-файлово, а не целиком.
sshd_wz::__monitor_collect_hostkeys() {
    sshd_wz::__monitor_push "## 3. Ключи хоста / Host keys"
    local -a pubs=()
    local f
    shopt -s nullglob
    for f in "${BS_SSHD_DIR}"/ssh_host_*.pub; do
        pubs+=("${f}")
    done
    shopt -u nullglob
    if (( ${#pubs[@]} == 0 )); then
        sshd_wz::__monitor_push "!! ключи не найдены в ${BS_SSHD_DIR} / no keys found"
        return 0
    fi
    local -a missing=()
    if ! is::command ssh-keygen; then
        missing+=(1)
    fi
    for f in "${pubs[@]}"; do
        if (( ${#missing[@]} )); then
            sshd_wz::__monitor_push "@@ ${f}: ssh-keygen не найден / not found"
            continue
        fi
        if [[ ! -r "${f}" ]]; then
            sshd_wz::__monitor_push "@@ ${f}: нет прав / no permission"
            continue
        fi
        local fp
        fp="$(ssh-keygen -lf "${f}" 2>/dev/null)" || fp=""
        if [[ -z "${fp}" ]]; then
            sshd_wz::__monitor_push "@@ ${f}: отпечаток недоступен / fingerprint unavailable"
        else
            sshd_wz::__monitor_push "++ ${f##*/}: ${fp}"
        fi
    done
    return 0
}

# @private Print one key setting from the live `sshd -T` map: '++ key=value'
#   when present (value truncated to 60 chars), '~~ key: не задан / not set'
#   when the effective config does not mention it (= sshd default applies).
# @private Напечатать один ключевой параметр из live-карты `sshd -T`:
#   '++ key=value', если задан (значение урезано до 60 символов), '~~
#   key: не задан / not set', если действующий конфиг его не упоминает
#   (значит действует дефолт sshd).
sshd_wz::__monitor_key_line() {
    local key lower val
    for key in "$@"; do
        lower="${key,,}"
        if [[ -n "${SSHD_WZ_MONITOR_LIVE[${lower}]+set}" ]]; then
            val="${SSHD_WZ_MONITOR_LIVE[${lower}]}"
            (( ${#val} > 60 )) && val="${val:0:57}..."
            sshd_wz::__monitor_push "++ ${key}=${val}"
        else
            sshd_wz::__monitor_push "~~ ${key}: не задан / not set (дефолт / default)"
        fi
    done
    return 0
}

# @private Monitor section 4: the KEY settings only — a curated network and
#   authentication subset of `sshd -T`, read from the parsed live map. The
#   raw dump (~90 directives) is deliberately not shown: the full config is
#   one key away in the preview modal (V). Degradation stays honest: missing
#   sshd, empty output (permission denied) and partial dumps each get their
#   own note; per-key absence reads as "not set (default)".
# @private Секция 4 монитора: только КЛЮЧЕВЫЕ параметры — курируемое сетевое
#   и авторизационное подмножество `sshd -T` из разобранной live-карты.
#   Сырой дамп (~90 директив) намеренно не печатается: полный конфиг — одна
#   клавиша в превью (V). Деградация честная: отсутствие sshd, пустой вывод
#   (permission denied) и частичный дамп получают свою пометку; отсутствие
#   отдельного ключа читается как «не задан (дефолт)».
sshd_wz::__monitor_collect_effective() {
    sshd_wz::__monitor_push "## 4. Ключевые параметры / Key settings (sshd -T)"
    if (( SSHD_WZ_MONITOR_T_RC == 127 )); then
        sshd_wz::__monitor_push "!! ${SSHD_WZ_MONITOR_T_ERR}"
        return 0
    fi
    if [[ -z "${SSHD_WZ_MONITOR_EFFECTIVE}" ]]; then
        sshd_wz::__monitor_push "@@ нет данных / no data (rc=${SSHD_WZ_MONITOR_T_RC})"
        [[ -n "${SSHD_WZ_MONITOR_T_ERR}" ]] && \
            sshd_wz::__monitor_push "!! $(head -1 <<< "${SSHD_WZ_MONITOR_T_ERR}")"
        return 0
    fi
    if (( SSHD_WZ_MONITOR_T_RC != 0 )); then
        sshd_wz::__monitor_push "!! частичный вывод / partial dump (rc=${SSHD_WZ_MONITOR_T_RC}) — без root drop-in не читаются / drop-ins unreadable without root"
    fi
    sshd_wz::__monitor_push "~~ Сеть / Network"
    sshd_wz::__monitor_key_line port listenaddress addressfamily
    sshd_wz::__monitor_push "~~ Авторизация / Authentication"
    sshd_wz::__monitor_key_line permitrootlogin passwordauthentication pubkeyauthentication \
        kbdinteractiveauthentication usepam maxauthtries
    sshd_wz::__monitor_push "~~ Полный конфиг / Full config: превью на главном экране / preview on the main screen"
    return 0
}

# @private Monitor section 5: authorized_keys inventory. Files are matched
#   against the SSHD_WZ_MONITOR_AUTH_ROOTS glob patterns; each hit reports
#   path, key count and the first 10 entries (truncated). Unreadable files
#   are reported honestly; nothing is ever modified here.
# @private Секция 5 монитора: опись authorized_keys. Файлы сопоставляются с
#   glob-паттернами SSHD_WZ_MONITOR_AUTH_ROOTS; каждая находка показывает
#   путь, число ключей и первые 10 записей (урезанно). Нечитаемые файлы
#   честно помечаются; здесь ничего не меняется.
sshd_wz::__monitor_collect_auth() {
    sshd_wz::__monitor_push "## 5. Авторизованные ключи / Authorized keys"
    local -a found=() patterns=()
    local pattern f
    # Local IFS: strict-mode callers set IFS to newline+tab, so splitting
    # SSHD_WZ_MONITOR_AUTH_ROOTS on plain spaces must not depend on IFS.
    # Локальный IFS: строгие вызывающие ставят IFS=\n\t, поэтому разбиение
    # SSHD_WZ_MONITOR_AUTH_ROOTS по пробелам не должно зависеть от IFS.
    local -r old_ifs="${IFS}"
    IFS=$' \t\n'
    read -ra patterns <<< "${SSHD_WZ_MONITOR_AUTH_ROOTS}"
    IFS="${old_ifs}"
    shopt -s nullglob
    for pattern in "${patterns[@]}"; do
        for f in ${pattern}; do
            [[ -f "${f}" ]] && found+=("${f}")
        done
    done
    shopt -u nullglob
    if (( ${#found[@]} == 0 )); then
        sshd_wz::__monitor_push "~~ authorized_keys не найдены / none found"
        return 0
    fi
    for f in "${found[@]}"; do
        if [[ ! -r "${f}" ]]; then
            sshd_wz::__monitor_push "@@ ${f}: нет прав / no permission"
            continue
        fi
        local -i count=0 shown=0
        local line
        local firsts=""
        while IFS= read -r line; do
            [[ -z "${line//[[:space:]]/}" ]] && continue
            [[ "${line}" == \#* ]] && continue
            count=$(( count + 1 ))
            if (( shown < 10 )); then
                # Keep only the key type and the tail of the line (comment),
                # so a 4k-character base64 blob cannot flood the frame.
                local entry="${line:0:60}"
                firsts+="${firsts:+; }${entry}"
                shown=$(( shown + 1 ))
            fi
        done < "${f}"
        sshd_wz::__monitor_push "++ ${f}: ключей / keys: ${count}"
        (( shown )) && sshd_wz::__monitor_push "    ${firsts}"
        (( count > 10 )) && sshd_wz::__monitor_push "    … ещё $(( count - 10 )) / ... ${count} total"
    done
    return 0
}

# @private Monitor section 6: wizard-vs-live comparison. Only parameters
#   explicitly set in the wizard (SSHD_WZ_VALUES) are compared; the live
#   side comes from the parsed `sshd -T` map. Without live data every row
#   degrades to the '?' marker instead of claiming a mismatch.
# @private Секция 6 монитора: сравнение мастер vs live. Сравниваются только
#   параметры, явно заданные в мастере (SSHD_WZ_VALUES); live-сторона — из
#   разобранной карты `sshd -T`. Без live-данных каждая строка деградирует
#   в маркер '?' вместо ложного расхождения.
sshd_wz::__monitor_collect_compare() {
    sshd_wz::__monitor_push "## 6. Мастер vs live / Wizard vs live"
    if (( ${#SSHD_WZ_VALUES[@]} == 0 )); then
        sshd_wz::__monitor_push "~~ в мастере не задано ни одного параметра / no params set in the wizard"
        return 0
    fi
    local key lower wval lval
    for key in "${!SSHD_WZ_VALUES[@]}"; do
        [[ -z "${SSHD_WZ_VALUES[$key]}" ]] && continue
        wval="${SSHD_WZ_VALUES[$key]}"
        lower="${key,,}"
        if [[ -n "${SSHD_WZ_MONITOR_EFFECTIVE}" ]] \
            && [[ -n "${SSHD_WZ_MONITOR_LIVE[${lower}]+set}" ]]; then
            lval="${SSHD_WZ_MONITOR_LIVE[${lower}]}"
            if [[ "${wval}" == "${lval}" ]]; then
                sshd_wz::__monitor_push "++ = ${key}=${wval} (совпадает / match)"
            else
                sshd_wz::__monitor_push "!! ≠ ${key}: мастер=${wval} / live=${lval}"
            fi
        else
            sshd_wz::__monitor_push "~~ ? ${key}=${wval} (нет live-данных / no live data)"
        fi
    done
    return 0
}

# @public Collect all six monitor categories into SSHD_WZ_MONITOR_LINES and
#   reset the scroll offset. Probes external state read-only; safe to call
#   repeatedly (R key refresh). Returns 0 even when everything degrades.
# @public Собрать все шесть категорий монитора в SSHD_WZ_MONITOR_LINES и
#   сбросить offset прокрутки. Пробует внешнее состояние только на чтение;
#   безопасно вызывать повторно (клавиша R — refresh). Возвращает 0 даже
#   когда всё задеградировало.
sshd_wz::monitor_collect() {
    SSHD_WZ_MONITOR_LINES=()
    SSHD_WZ_MONITOR_OFFSET=0
    sshd_wz::__monitor_capture_effective
    sshd_wz::__monitor_collect_status
    sshd_wz::__monitor_collect_sessions
    sshd_wz::__monitor_collect_hostkeys
    sshd_wz::__monitor_collect_effective
    sshd_wz::__monitor_collect_auth
    sshd_wz::__monitor_collect_compare
    _sshd_wz_log "monitor_collect: ${#SSHD_WZ_MONITOR_LINES[@]} lines; -T rc=${SSHD_WZ_MONITOR_T_RC}"
    return 0
}

# @private Open the read-only monitor modal (I key). Collects the six
#   categories first so the very first frame already has content.
# @private Открыть read-only модалку монитора (клавиша I). Сначала собирает
#   все шесть категорий, чтобы самый первый кадр уже имел содержимое.
sshd_wz::open_monitor() {
    sshd_wz::monitor_collect
    SSHD_WZ_MONITOR_OFFSET=0
    SSHD_WZ_MONITOR_DIRTY=1
    sshd_wz::modal_open monitor sshd_wz::draw_monitor
}

# @private Draw the full-screen monitor modal with the same frame cache as
#   the preview modal: a 174x40 frame costs thousands of tui::put calls, so
#   the buffer is only repainted when size/offset/line-count change or the
#   frame was explicitly invalidated (TUI_FULL=1, dirty). Line prefixes pick
#   the draw style (see __monitor_push); section headers render with a ◆
#   marker, the rest of the frame stays plain.
# @private Рисовать полноэкранную модалку монитора с тем же кадр-кешем, что
#   и у preview: кадр 174x40 стоит тысяч вызовов tui::put, поэтому буфер
#   перерисовывается только при смене размера/offset/числа строк или явной
#   инвалидации кадра (TUI_FULL=1, dirty). Префиксы строк выбирают стиль
#   отрисовки (см. __monitor_push); заголовки секций рисуются с маркером ◆,
#   остальной кадр — обычный текст.
sshd_wz::draw_monitor() {
    local -r _size="${TUI_COLS}x${TUI_LINES}"
    local -r _count=${#SSHD_WZ_MONITOR_LINES[@]}
    if (( TUI_FULL == 0 && SSHD_WZ_MONITOR_DIRTY == 0 )) \
        && [[ "${SSHD_WZ_MONITOR_SIZE}" == "${_size}" ]] \
        && [[ "${SSHD_WZ_MONITOR_OFF}" == "${SSHD_WZ_MONITOR_OFFSET}" ]] \
        && [[ "${SSHD_WZ_MONITOR_COUNT}" == "${_count}" ]]; then
        return 0
    fi
    local -i w="${TUI_COLS}" h="${TUI_LINES}"
    tui::screen_reset
    tui::box 1 1 "${w}" "${h}" "Монитор sshd / sshd monitor" "${SSHD_WZ_ST_PREVIEW}"
    local -i total=${_count} vis=$(( h - 3 )) maxoff=0
    (( total > vis )) && maxoff=$(( total - vis ))
    (( SSHD_WZ_MONITOR_OFFSET > maxoff )) && SSHD_WZ_MONITOR_OFFSET=${maxoff}
    (( SSHD_WZ_MONITOR_OFFSET < 0 )) && SSHD_WZ_MONITOR_OFFSET=0
    local -i off=${SSHD_WZ_MONITOR_OFFSET} i drawn=0
    local line style body
    for (( i = off; i < off + vis && i < total; i++ )); do
        line="${SSHD_WZ_MONITOR_LINES[$i]}"
        style=""
        body="${line}"
        case "${line}" in
            "## "*) body="◆ ${line#\#\# }"; style="${SSHD_WZ_ST_SEC}" ;;
            "!! "*) body="${line#\!\! }"; style="${SSHD_WZ_ST_RED}" ;;
            "++ "*) body="${line#\+\+ }"; style="${SSHD_WZ_ST_OK}" ;;
            "@@ "*) body="${line#\@\@ }"; style="${SSHD_WZ_ST_DESC}" ;;
            "~~ "*) body="${line#\~\~ }"; style="${SSHD_WZ_ST_DIM}" ;;
        esac
        tui::put $(( 2 + i - off )) 3 "${body:0:$(( w - 4 ))}" "${style}"
        drawn=$(( drawn + 1 ))
    done
    local _first=$(( off + 1 )) _last=$(( off + drawn ))
    local _footer="${_first}–${_last} / ${total} · R — refresh · Enter / Esc / q — закрыть / close"
    tui::put "$(( h - 1 ))" 3 "${_footer:0:$(( w - 4 ))}" "${SSHD_WZ_ST_DIM:-}"
    SSHD_WZ_MONITOR_DIRTY=0
    SSHD_WZ_MONITOR_SIZE="${_size}"
    SSHD_WZ_MONITOR_COUNT="${_count}"
    SSHD_WZ_MONITOR_OFF="${SSHD_WZ_MONITOR_OFFSET}"
    _sshd_wz_log "draw_monitor: drew=${drawn}/${total} lines; off=${off}; size=${_size}"
    return 0
}

# @private Key handler for the monitor modal: close on q/Enter/Esc, scroll
#   with arrows/hjkl/PgUp/PgDown/Home/End, R re-runs monitor_collect.
#   Movement only changes SSHD_WZ_MONITOR_OFFSET and marks the frame dirty —
#   no external probe runs until R.
# @private Обработчик клавиш модалки монитора: закрытие по q/Enter/Esc,
#   прокрутка стрелками/hjkl/PgUp/PgDown/Home/End, R — повторный
#   monitor_collect. Движение меняет только SSHD_WZ_MONITOR_OFFSET и помечает
#   кадр dirty — внешний пробник не запускается до R.
sshd_wz::handle_monitor_key() {
    local -i total=${#SSHD_WZ_MONITOR_LINES[@]} vis=$(( TUI_LINES - 3 ))
    local -i maxoff=0 newoff=${SSHD_WZ_MONITOR_OFFSET}
    (( total > vis )) && maxoff=$(( total - vis ))
    case "${TUI_KEY}" in
        q|Q|й|Й|ENTER|ESC) sshd_wz::modal_close; return 0 ;;
        R|r|к|К)           sshd_wz::monitor_collect; return 0 ;;
        UP|k|K|о|О)        newoff=$(( newoff - 1 )) ;;
        DOWN|j|J|л|Л)      newoff=$(( newoff + 1 )) ;;
        PGUP)              newoff=$(( newoff - vis )) ;;
        PGDN)              newoff=$(( newoff + vis )) ;;
        HOME)              newoff=0 ;;
        END)               newoff=${maxoff} ;;
        *)                 return 0 ;;
    esac
    (( newoff < 0 )) && newoff=0
    (( newoff > maxoff )) && newoff=${maxoff}
    if (( newoff != SSHD_WZ_MONITOR_OFFSET )); then
        SSHD_WZ_MONITOR_OFFSET=${newoff}
        SSHD_WZ_MONITOR_DIRTY=1
        _sshd_wz_log "monitor: offset -> ${newoff} (key=${TUI_KEY}, total=${total})"
    fi
    return 0
}

sshd_wz::modal_result_draw() {
    # Multi-line result modal (spec §6.5): title/style/detail lines come from
    # result_set/result_add; callers that only set SSHD_WZ_STATUS still work
    # via the defaults. Height grows with the detail count, clamped to the
    # screen; detail lines that no longer fit are dropped (the summary and the
    # close hint always stay visible).
    # Многострочная модалка результата (спека §6.5): заголовок/стиль/строки
    # подробностей приходят из result_set/result_add; вызывающие, задающие
    # только SSHD_WZ_STATUS, работают через умолчания. Высота растёт с числом
    # подробностей и ограничена экраном; непоместившиеся строки отбрасываются
    # (итог и подсказка закрытия видны всегда).
    local -i nlines=${#SSHD_WZ_RESULT_LINES[@]}
    local -i w=64
    local -i h=$(( 6 + nlines ))
    (( h > TUI_LINES - 4 )) && h=$(( TUI_LINES - 4 ))
    (( h < 6 )) && h=6
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "${SSHD_WZ_RESULT_TITLE:-Результат / Result}" "${SSHD_WZ_ST_BOX_CYAN}"
    # Opaque interior: base-frame text must not bleed through (spec §6.1).
    # Непрозрачный interior: текст базового кадра не должен просвечивать
    # (спека §6.1).
    sshd_wz::fill_interior "${bx}" "${by}" "${w}" "${h}"
    tui::put $(( by + 2 )) $(( bx + 2 )) "${SSHD_WZ_STATUS:0:$(( w - 4 ))}" "${SSHD_WZ_RESULT_STYLE:-}"
    local -i row=$(( by + 3 )) i
    for (( i = 0; i < nlines; i++ )); do
        (( row >= by + h - 1 )) && break
        tui::put "${row}" $(( bx + 2 )) "${SSHD_WZ_RESULT_LINES[$i]:0:$(( w - 4 ))}" ""
        row=$(( row + 1 ))
    done
    tui::put $(( by + h - 2 )) $(( bx + 2 )) "Enter — закрыть / close" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::apply() {
    if [[ "${SSHD_WZ_TARGET}" == "print" ]]; then
        SSHD_WZ_VIEW="preview"
        sshd_wz::open_preview
        return 0
    fi
    # Предпроверка (спека §6.5): схема всех значений + sshd -t на временном
    # файле + noop-сравнение с целью. До Yes целевой файл не изменяется; при
    # провале открывается результат, подтверждение НЕ открывается.
    # Preflight (spec §6.5): schema of all values + sshd -t on a temp file +
    # noop compare against the target. The target file is not modified before
    # Yes; on failure the result modal opens and the confirmation does NOT.
    local target
    if [[ "${SSHD_WZ_TARGET}" == "dropin" ]]; then
        target="${BS_SSHD_DIR}/${BS_SSHD_DROPIN}"
    else
        target="${BS_SSHD_MAIN}"
    fi
    sshd_wz::preflight "${target}" || return 0
    # Умолчание — No: запись в /etc/ssh и reload требуют осознанного выбора /
    # default is No: writing /etc/ssh + reload must be a deliberate choice
    # Surface the up-coming backup target so the user sees what will be
    # preserved before pressing Yes.
    if [[ "${SSHD_WZ_TARGET}" == "dropin" ]]; then
        SSHD_WZ_BACKUP_HINT="$(sshd::next_backup "${BS_SSHD_DIR}/${BS_SSHD_DROPIN}")"
    else
        SSHD_WZ_BACKUP_HINT="$(sshd::next_backup "${BS_SSHD_MAIN}")"
    fi
    SSHD_WZ_CONFIRM_MODE="apply"
    SSHD_WZ_CONFIRM_SEL=1
    sshd_wz::modal_open confirm sshd_wz::modal_confirm_draw
    return 0
}

sshd_wz::modal_confirm_draw() {
    # Custom modal instead of tui::confirm: the old message embedded a
    # literal "\n" (backslash + n, not a newline) and tui::confirm draws one
    # line, so it rendered verbatim. Two interior lines render the hint
    # properly; Yes/No sit on interior row by+5, border row by+h-1 untouched.
    # Mode-aware (spec §6.5): the same modal confirms apply (write + reload)
    # and restore (overwrite target from a backup); only title and message
    # differ, the default stays No (CONFIRM_SEL=1).
    # Кастомная модалка вместо tui::confirm: старое сообщение содержало
    # литеральный "\n" (обратный слэш + n, не перевод строки), а tui::confirm
    # рисует одну строку — он выводился как есть. Две interior строки
    # корректно показывают подсказку; Yes/No на interior строке by+5, строка
    # рамки by+h-1 не тронута. Модалка учитывает режим (спека §6.5): одним
    # и тем же окном подтверждаются apply (запись + reload) и restore
    # (перезапись цели из backup); отличается только заголовок и сообщение,
    # умолчание остаётся No (CONFIRM_SEL=1).
    local -i w=56 h=8
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    local title="Применить / Apply"
    local msg="Записать в ${SSHD_WZ_TARGET} и reload? / write and reload?"
    local hint_line
    if [[ "${SSHD_WZ_CONFIRM_MODE:-apply}" == "restore" ]]; then
        title="Восстановить / Restore"
        msg="Восстановить ${SSHD_WZ_RESTORE_FILE##*/} в ${SSHD_WZ_BACKUP_TARGET}?"
        hint_line="Цель будет перезаписана; валидация sshd -t с откатом / target will be overwritten; sshd -t validated with rollback"
    else
        hint_line=""
    fi
    tui::box "${by}" "${bx}" "${w}" "${h}" "${title}" "${SSHD_WZ_ST_BOX_CYAN}"
    sshd_wz::fill_interior "${bx}" "${by}" "${w}" "${h}"
    tui::put $(( by + 2 )) $(( bx + 2 )) "${msg:0:$(( w - 4 ))}" ""
    # All hint lines clamp to the interior width (w-4): tui::put clips at the
    # screen edge, not the modal, so an unclamped long string would clobber the
    # right border. The BACKUP: prefix is 8 chars, hence w-12 for the path.
    # Все строки подсказки обрезаются до interior ширины (w-4): tui::put
    # обрезает по краю экрана, а не модалки, поэтому длинная строка затёрла бы
    # правую рамку. Префикс BACKUP: — 8 символов, отсюда w-12 для пути.
    if [[ "${SSHD_WZ_CONFIRM_MODE:-apply}" == "restore" ]]; then
        tui::put $(( by + 3 )) $(( bx + 2 )) "${hint_line:0:$(( w - 4 ))}" "${SSHD_WZ_ST_DIM}"
    elif is::not_empty "${SSHD_WZ_BACKUP_HINT}"; then
        tui::put $(( by + 3 )) $(( bx + 2 )) "BACKUP: ${SSHD_WZ_BACKUP_HINT:0:$(( w - 12 ))}" "${SSHD_WZ_ST_DIM}"
    else
        tui::put $(( by + 3 )) $(( bx + 2 )) "(файла для backup нет / no file to back up)" "${SSHD_WZ_ST_DIM}"
    fi
    # Yes defaults to nothing selected (CONFIRM_SEL=1 = No); Left/Right/TAB
    # toggle, Enter commits.
    # Yes по умолчанию не выбран (CONFIRM_SEL=1 = No); Left/Right/TAB
    # переключают, Enter подтверждает.
    local -i yes_col=$(( bx + 8 )) no_col=$(( bx + 26 ))
    if (( SSHD_WZ_CONFIRM_SEL == 0 )); then
        tui::put $(( by + 5 )) "${yes_col}" "[ Yes ]" "${SSHD_WZ_ST_OK}"
        tui::put $(( by + 5 )) "${no_col}" "[ No ]" ""
    else
        tui::put $(( by + 5 )) "${yes_col}" "[ Yes ]" ""
        tui::put $(( by + 5 )) "${no_col}" "[ No ]" "${SSHD_WZ_ST_RED}"
    fi
}

# @private Apply the rendered config to the chosen target (dropin or main).
#   Opens the result modal with the actual outcome; module stderr is contained
#   and folded into the journal error entry.
# @description Применить отрендеренный конфиг к выбранной цели (dropin или
#   main). Открывает модалку результата с фактическим итогом; stderr модуля
#   удерживается и попадает в запись об ошибке в журнале.
sshd_wz::do_apply() {
    # Close the confirm modal BEFORE opening the result (same contract as
    # do_save): the result's parent-frame snapshot must be the base frame,
    # not the confirm modal's pixels. Callers normally close first; the guard
    # keeps a direct call with no modal open a no-op.
    # Закрыть модалку подтверждения ДО открытия результата (тот же контракт,
    # что у do_save): снимок родительского кадра результата — базовый кадр, а
    # не пиксели модалки подтверждения. Вызывающий обычно закрывает сам;
    # страховка делает прямой вызов без модалки no-op.
    if [[ "$(tui::modal::top)" == "confirm" ]]; then
        sshd_wz::modal_close
    fi
    local target
    if [[ "${SSHD_WZ_TARGET}" == "main" ]]; then
        target="${BS_SSHD_MAIN}"
    else
        target="${BS_SSHD_DIR}/${BS_SSHD_DROPIN}"
    fi
    # Dry-run: показываем план, ничего не пишем и не перезагружаем (спека
    # §6.5). Модульный install под dry-run сам ничего не делает, поэтому план
    # формируется визардом без вызова модуля — журнал и модалка правдивы.
    # Dry-run: show the plan, write and reload nothing (spec §6.5). The module
    # install is a no-op under dry-run, so the plan is built by the wizard
    # without calling the module — journal and modal stay truthful.
    if (( ${BS_SSHD_DRY_RUN:-0} == 1 )); then
        sshd_wz::result_set "dry-run: план применения показан, файл не записан / apply plan shown, file not written" "${SSHD_WZ_ST_DESC}" "Dry-run"
        sshd_wz::result_add "Цель / target: ${target}"
        [[ -n "${SSHD_WZ_BACKUP_HINT}" ]] && sshd_wz::result_add "Backup: ${SSHD_WZ_BACKUP_HINT}"
        sshd_wz::result_add "Файлы не записаны, reload не выполнялся / files not written, no reload performed"
        steplog::info "apply: ${target} (dry-run, no write, no reload)"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # local + присваивание раздельно: иначе статус mktemp маскируется / split
    # local and assignment: otherwise mktemp's exit status is masked
    local tmpf
    if ! tmpf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-wizard.XXXXXX.conf")"; then
        sshd_wz::result_set "write-failed: mktemp не удался / mktemp failed" "${SSHD_WZ_ST_RED}" "Ошибка / Error"
        steplog::error "apply: mktemp failed"
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # Contain module stderr (install/install_main may eprint dry-run notes or
    # sshd -t rejections); the captured text joins the journal error entry.
    # Удержать stderr модуля (install/install_main могут печатать dry-run-
    # заметки или отклонения sshd -t); захваченный текст попадает в запись об
    # ошибке в журнале.
    local rc=0 errf="${tmpf}.err" note=""
    sshd_wz::render_config > "${tmpf}" 2>"${errf}" || rc=$?
    if (( rc == 0 )); then
        if [[ "${SSHD_WZ_TARGET}" == "main" ]]; then
            sshd::install_main "${tmpf}" 2>"${errf}" || rc=$?
        else
            sshd::install "${tmpf}" 2>"${errf}" || rc=$?
        fi
    fi
    if [[ -s "${errf}" ]]; then
        note="$(sshd_wz::__err_line "${errf}")"
    fi
    rm -f -- "${errf}" "${tmpf}"
    # Маппинг итога в именованные состояния (спека §6.5): dependency-missing /
    # validation-failed / write-failed / success / reload-failed.
    # Map the outcome to named states (spec §6.5): dependency-missing /
    # validation-failed / write-failed / success / reload-failed.
    if (( rc != 0 )); then
        case "${rc}" in
            "${LIB_ERROR_DEPENDENCY_MISSING}")
                sshd_wz::result_set "dependency-missing: ${BS_SSHD_BIN} не найден / not found" "${SSHD_WZ_ST_RED}" "Применение заблокировано / Apply blocked"
                sshd_wz::result_add "Цель не изменена / target untouched: ${target}"
                steplog::error "apply: dependency missing; target untouched"
                ;;
            "${LIB_ERROR_INVALID_INPUT}")
                sshd_wz::result_set "validation-failed: конфиг отклонён sshd -t / config rejected by sshd -t" "${SSHD_WZ_ST_RED}" "Применение отклонено / Apply rejected"
                [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
                sshd_wz::result_add "Цель не изменена / target untouched: ${target}"
                steplog::error "apply: validation failed${note:+: ${note}}"
                ;;
            *)
                sshd_wz::result_set "write-failed: не удалось записать ${target} (rc=${rc}) / could not write" "${SSHD_WZ_ST_RED}" "Ошибка применения / Apply error"
                [[ -n "${note}" ]] && sshd_wz::result_add "${note}"
                steplog::error "apply: ${target} failed rc=${rc}${note:+: ${note}}"
                ;;
        esac
        sshd_wz::modal_open result sshd_wz::modal_result_draw
        return 0
    fi
    # Успех записи: reload-статус решает, success это или reload-failed.
    # Write succeeded: the reload status decides success vs reload-failed.
    case "${SSHD_LAST_RELOAD_STATUS:-}" in
        0)
            sshd_wz::result_set "success: записано ${target}; reload подтверждён / written; reload confirmed" "${SSHD_WZ_ST_OK}" "Применено / Applied"
            [[ -n "${SSHD_WZ_BACKUP_HINT}" ]] && sshd_wz::result_add "Backup: ${SSHD_WZ_BACKUP_HINT}"
            steplog::ok "apply: ${target}; reload ok"
            ;;
        *)
            sshd_wz::result_set "reload-failed: записано ${target}, reload не подтверждён / written, reload not confirmed" "${SSHD_WZ_ST_DESC}" "Частичный результат / Partial"
            [[ -n "${SSHD_WZ_BACKUP_HINT}" ]] && sshd_wz::result_add "Backup: ${SSHD_WZ_BACKUP_HINT}"
            sshd_wz::result_add "Конфиг записан, но systemctl reload не удался — проверьте сервис вручную."
            sshd_wz::result_add "Config written, but systemctl reload failed — check the service manually."
            steplog::warn "apply: ${target}; reload failed (status=${SSHD_LAST_RELOAD_STATUS:-unset})"
            ;;
    esac
    sshd_wz::modal_open result sshd_wz::modal_result_draw
    return 0
}

sshd_wz::handle_confirm_key() {
    # Mode-aware (spec §6.5): Yes commits apply (do_apply) or restore
    # (do_restore_commit) depending on SSHD_WZ_CONFIRM_MODE; Esc/No is always
    # a no-op that just closes the modal.
    # Учитывает режим (спека §6.5): Yes применяет apply (do_apply) или
    # restore (do_restore_commit) в зависимости от SSHD_WZ_CONFIRM_MODE;
    # Esc/No — всегда no-op, просто закрывает модалку.
    local -i do_it=0
    case "${TUI_KEY}" in
        ENTER)
            (( SSHD_WZ_CONFIRM_SEL == 0 )) && do_it=1
            ;;
        ESC|n|N|н|Н)
            sshd_wz::modal_close
            ;;
        LEFT|RIGHT|TAB)
            SSHD_WZ_CONFIRM_SEL=$(( 1 - SSHD_WZ_CONFIRM_SEL ))
            ;;
        y|Y|д|Д)
            do_it=1
            ;;
        *) : ;;
    esac
    if (( do_it == 1 )); then
        sshd_wz::modal_close
        if [[ "${SSHD_WZ_CONFIRM_MODE:-apply}" == "restore" ]]; then
            sshd_wz::do_restore_commit
        else
            sshd_wz::do_apply
        fi
    fi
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
    SSHD_WZ_MATCH_ERR=""
    sshd_wz::modal_open matchcrit sshd_wz::modal_match_draw
    return 0
}

sshd_wz::modal_match_draw() {
    local -i w=64 h=7
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "Match критерии / criteria" "${SSHD_WZ_ST_BOX_CYAN}"
    sshd_wz::fill_interior "${bx}" "${by}" "${w}" "${h}"
    tui::put $(( by + 1 )) $(( bx + 2 )) "напр. / e.g. User alice · Group sftponly · Address 10.0.0.0/8" "${SSHD_WZ_ST_DIM}"
    tui::input $(( by + 2 )) $(( bx + 2 )) $(( w - 4 )) "${SSHD_WZ_MATCH_VALUE}" "${SSHD_WZ_MATCH_CURSOR}"
    if is::not_empty "${SSHD_WZ_MATCH_ERR}"; then
        # Clamp to interior width like the edit modal does. Error row sits one
        # above the footer (by+h-3); footer on by+h-2 — the last interior row,
        # never the border (spec §6.1).
        # Обрезаем по interior ширине как в edit-модалке. Строка ошибки на
        # строку выше футера (by+h-3); футер на by+h-2 — последняя interior
        # строка, никогда не рамка (спека §6.1).
        tui::put $(( by + h - 3 )) $(( bx + 2 )) "${SSHD_WZ_MATCH_ERR:0:$(( w - 4 ))}" "${SSHD_WZ_ST_RED}"
    fi
    tui::put $(( by + h - 2 )) $(( bx + 2 )) "Enter — OK · Esc — назад / back" "${SSHD_WZ_ST_DIM}"
}

sshd_wz::handle_match_key() {
    case "${TUI_KEY}" in
        ENTER)
            if is::empty "${SSHD_WZ_MATCH_VALUE}"; then
                # Empty input: keep current criteria, just close (no-op).
                sshd_wz::modal_close
                return 0
            fi
            # Validate criteria against the match grammar BEFORE committing:
            # a bad "keyword=value" or unknown keyword would otherwise only
            # surface at apply time. One subshell fork per keypress is fine.
            local err rc=0
            err="$(sshd::validate Match "${SSHD_WZ_MATCH_VALUE}" 2>&1 >/dev/null)" || rc=$?
            if (( rc == 0 )); then
                SSHD_WZ_MATCH_CRITERIA="${SSHD_WZ_MATCH_VALUE}"
                SSHD_WZ_MATCH_ERR=""
                sshd_wz::drop_render
                sshd_wz::modal_close
            else
                # Modal stays open, SSHD_WZ_MATCH_CRITERIA untouched.
                SSHD_WZ_MATCH_ERR="${err:-Недопустимые критерии Match / invalid Match criteria}"
            fi
            ;;
        ESC) sshd_wz::modal_close ;;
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
        # I открывает read-only монитор состояния sshd (спека 2026-12-30).
        # I opens the read-only sshd state monitor (spec 2026-12-30).
        I|i|ш|Ш) _sshd_wz_log "handle_view_key: I -> open_monitor"; sshd_wz::open_monitor ;;
        A|a) sshd_wz::apply ;;
        P|p) sshd_wz::cycle_profile; sshd_wz::draw_title; sshd_wz::paint_params_rows; sshd_wz::update_desc ;;
        # E открывает preview во внешнем $EDITOR (Vim/Nano/...). Главный
        # цикл после handle_view_key делает tui::quit + exec EDITOR_RESOLVED
        # SSHD_WZ_EDITOR_FILE + tui::init + paint_all; правки в файле
        # сохраняются в SSHD_WZ_EDITOR_FILE для возможного override.
        # Спека §6.6: провал выбора программы показывает результат с
        # подсказкой и НЕ завершает визард (rc 1 от open_editor гасится).
        # Spec §6.6: a pick failure shows a result modal with a hint and does
        # NOT end the wizard (open_editor's rc 1 is absorbed here).
        E|e) _sshd_wz_log "handle_view_key: E -> open_editor"; sshd_wz::open_editor || sshd_wz::__missing_program_result "editor" ;;
        # O открывает preview во внешнем $PAGER (less/more) — read-only.
        # O вместо Pg: tui::key_read не выдаёт "Pg" (только PGUP/PGDN для
        # прокрутки), P занята циклом профиля; O свободна в главном виде —
        # кириллическая о|О в ветке UP это другой code point, коллизии нет.
        # O (not Pg): tui::key_read never emits "Pg" (only PGUP/PGDN for
        # scrolling) and P is taken by the profile cycle; O is free in the
        # main view — Cyrillic о|О in the UP arm is a different code point.
        O|o) _sshd_wz_log "handle_view_key: O -> open_pager"; sshd_wz::open_pager || sshd_wz::__missing_program_result "pager" ;;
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
        '?') sshd_wz::modal_open help sshd_wz::draw_help ;;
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
                io::streams::print 'BS sshd wizard — собирает sshd_config (drop-in или main).'
                io::streams::print 'Клавиши: ← меню · → параметры · ↑↓ выбор · Enter правка · T цель'
                io::streams::print '         P профиль (смена профиля) · M match · C критерии · V preview · I монитор · A apply'
                io::streams::print '         S save · B backups · R reset · U undo · ? справка · q выход'
                io::streams::print 'Внешние программы (alt-screen выключается на время вызова):'
                io::streams::print '         E — $EDITOR — открыть preview в редакторе и вернуться'
                io::streams::print '         O — $PAGER — открыть preview в пейджере (read-only)'
                io::streams::print 'Диагностический трейс: --verbose (или BS_DEBUG_TUI=1)'
                io::streams::printf '       логи пишутся в %s (переопределяется SSHD_WZ_DEBUG_LOG).\n' "${SSHD_WZ_DEBUG_LOG}"
                io::streams::printf 'Журнал шагов / Step log: %s\n' "${SSHD_WZ_LOG}"
                return 0
                ;;
            --dry-run) BS_SSHD_DRY_RUN=1 ;;
            -v|--verbose|verbose) _sshd_wz_enable_verbose ;;
        esac
    done
    # Step journal (spec §7): always written, --verbose only mirrors it to
    # stderr. Init BEFORE tui::init so tui::init chains the existing EXIT trap
    # (tui::quit first, then the steplog hooks + flush); terminal restore is
    # registered as a steplog hook, not as a second standalone trap.
    # Журнал шагов (спека §7): пишется всегда, --verbose лишь дублирует его в
    # stderr. Инициализируем ДО tui::init, чтобы tui::init дополнил
    # существующий EXIT-trap (сначала tui::quit, затем хуки steplog + flush);
    # восстановление терминала регистрируется хуком steplog, а не вторым
    # самостоятельным trap.
    steplog::init "${SSHD_WZ_LOG}" "${SSHD_WZ_VERBOSE}"
    steplog::on_exit sshd_wz::__restore
    steplog::step "wizard start; pid=$$; dry-run=${BS_SSHD_DRY_RUN:-0}; args: $*"
    # Announce the trace file on the normal screen (stderr), before the
    # alt-screen takes over, so the operator knows where the log goes.
    if [[ "${BS_DEBUG_TUI:-0}" = "1" ]]; then
        io::streams::printf 'Диагностический трейс → %s\nDiagnostic trace → %s\n' \
            "${SSHD_WZ_DEBUG_LOG}" "${SSHD_WZ_DEBUG_LOG}" >&2
    fi
    _sshd_wz_log "main: enter; pid=$$; args=$*"
    utils::attempt sshd::init
    steplog::info "sshd::init finished"
    _sshd_wz_log "main: sshd::init done; BS_SSHD_DRY_RUN=${BS_SSHD_DRY_RUN:-0}"
    sshd_wz::load_sections
    sshd_wz::load_names
    _sshd_wz_log "main: sections=${#SSHD_WZ_SECTIONS[@]}; names=${#SSHD_WZ_NAMES[@]} (first section=${SSHD_WZ_SECTION})"
    tui::init
    _sshd_wz_log "main: tui::init done; TUI_COLS=$TUI_COLS TUI_LINES=$TUI_LINES TUI_TRUECOLOR=$TUI_TRUECOLOR"
    # Start in the fallback screen when the terminal is < 80x20 (spec §6.1);
    # the full layout would collapse into artifacts there.
    # Стартуем в запасном экране, если терминал < 80x20 (спека §6.1); полный
    # layout там коллапсирует в артефакты.
    if sshd_wz::__too_small; then
        SSHD_WZ_FALLBACK_ON=1
        sshd_wz::draw_fallback
    else
        sshd_wz::paint_all
    fi
    local running=1 top_before iteration=0
    while (( running )); do
        # `(( iteration++ ))` returns 1 when the pre-increment value is 0,
        # which kills the wizard on its very first iteration under `set -e`
        # (bs run / the entry point enables strict mode). Assign instead.
        iteration=$(( iteration + 1 ))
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
                _sshd_wz_log "iter=#${iteration}: size ${_sz_cols_before}x${_sz_lines_before} -> ${TUI_COLS}x${TUI_LINES}"
                # Physical clear: handle_resize wipes buffers + LAST but not the
                # screen, and render (FULL=1) covers only rows 0..TUI_LINES-1 —
                # on a shrink, rows beyond the new height would keep stale
                # pixels. One clear per real resize is effectively free.
                # Физическая очистка: handle_resize стирает буферы + LAST, но не
                # экран, а render (FULL=1) покрывает только строки
                # 0..TUI_LINES-1 — при уменьшении строки за новой высотой
                # сохранят устаревшие пиксели. Одна очистка на реальный resize
                # стоит практически ничего.
                tui::clear_screen
                # Frame snapshots carry stale dimensions: drop them so a later
                # modal_close repaints the base from scratch (spec §6.2).
                # Снимки кадров имеют устаревшие размеры: сбрасываем их, чтобы
                # позднейший modal_close перерисовал базу с нуля (спека §6.2).
                sshd_wz::__rebase_frames
                if sshd_wz::__too_small; then
                    # Enter fallback: drop every open modal (the fallback screen
                    # replaces the whole UI; modal::draw_all must find an empty
                    # stack) and show the single fallback frame.
                    # Переход в fallback: сбросить все открытые модалки
                    # (запасной экран заменяет весь UI; modal::draw_all должен
                    # найти пустой стек) и показать один запасной кадр.
                    while [[ -n "${TUI_MODAL_TOP}" ]]; do
                        tui::modal::close
                    done
                    SSHD_WZ_FALLBACK_ON=1
                    sshd_wz::draw_fallback
                else
                    # Leaving fallback (or a plain resize): repaint the base.
                    # The physical clear above already blanked the screen.
                    # Выход из fallback (или обычный resize): перерисовать базу.
                    # Физическая очистка выше уже обнулила экран.
                    SSHD_WZ_FALLBACK_ON=0
                    sshd_wz::paint_all
                fi
            fi
            TUI_RESIZED=0
        fi
        tui::modal::draw_all
        tui::render
        tui::key_read
        if [[ "${TUI_KEY}" == "EOF" ]]; then
            _sshd_wz_log "iter=#${iteration}: EOF on stdin; leaving"
            running=0
            continue
        fi

        if (( SSHD_WZ_FALLBACK_ON == 1 )); then
            # Fallback screen: only q/Q (and EOF above) leave; every other key
            # is ignored — the full layout is not drawn and no modal may open
            # over it (spec §6.1). Resize is handled at the loop top.
            # Запасной экран: только q/Q (и EOF выше) выходят; остальные клавиши
            # игнорируются — полный layout не рисуется, модалки поверх него не
            # открываются (спека §6.1). Resize обрабатывается в начале цикла.
            case "${TUI_KEY}" in
                q|Q|й|Й) _sshd_wz_log "iter=#${iteration}: q in fallback; leaving"; running=0 ;;
                *) : ;;
            esac
            continue
        fi

        top_before="${TUI_MODAL_TOP}"
        # One aggregated line per iteration (spec §7): the per-iteration
        # loop-top/post-key/invoke traces were per-keypress noise (each forked
        # date). Event-level logs (resize, q, EOF, editor/pager exec) remain.
        # Одна агрегированная строка на итерацию (спека §7): трейсы
        # loop-top/post-key/invoke на каждой итерации были шумом на каждое
        # нажатие (каждый форкал date). Событийные логи (resize, q, EOF,
        # запуск редактора/пейджера) остаются.
        _sshd_wz_log "iter=#${iteration}: dispatch; key=$TUI_KEY top_before='${top_before}' TUI_ACTIVE=${TUI_ACTIVE:-0}"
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
        elif [[ "${top_before}" == "preview" ]]; then
            # Spec §6.4: preview scrolls with ↑↓/PgUp/PgDown/Home/End; only
            # this branch consumes those keys, the generic branch stays a
            # close-only fallback for any future modal.
            # Спека §6.4: preview скролится ↑↓/PgUp/PgDown/Home/End; только
            # эта ветка потребляет эти клавиши, generic-ветка остаётся
            # close-only fallback для будущих модалок.
            sshd_wz::handle_preview_key
        elif [[ "${top_before}" == "monitor" ]]; then
            # Spec 2026-12-30: the monitor scrolls with the same keys as the
            # preview and re-probes only on R; this branch consumes them.
            # Спека 2026-12-30: монитор скролится теми же клавишами, что и
            # превью, и пробует заново только по R; эту ветку они
            # потребляются здесь.
            sshd_wz::handle_monitor_key
        elif is::not_empty "${top_before}"; then
            case "${TUI_KEY}" in
                ENTER|ESC|q|Q) sshd_wz::modal_close ;;
                *) : ;;
            esac
        else
            sshd_wz::handle_view_key || running=0
        fi
        # После E / O визард ставит SSHD_WZ_EDITOR_FILE или SSHD_WZ_PAGER_FILE
        # и выставляет EDITOR_RESOLVED / PAGER_RESOLVED. Здесь мы
        # «выпрыгиваем» из TUI: tui::quit восстанавливает терминал,
        # exec … запускает внешнюю программу с временным файлом, после
        # возврата делаем tui::init + paint_all и продолжаем. Сам ключ
        # выбора (Yes/no подтверждение правки) намеренно оставлен на
        # следующую итерацию: для первой версии — только просмотр.
        sshd_wz::maybe_invoke_editor_pager
        # No repaint here on modal close (spec §6.3): sshd_wz::modal_close
        # restores the parent frame snapshot and marks the rows dirty, so the
        # next render re-emits exactly what changed. The old drain_next +
        # paint_all block is gone — draining remains only after external
        # programs (maybe_invoke_editor_pager).
        # Здесь нет перерисовки при закрытии модалки (спека §6.3):
        # sshd_wz::modal_close восстанавливает снимок родительского кадра и
        # помечает строки dirty, поэтому следующий render выведет ровно
        # изменившееся. Старый блок drain_next + paint_all удалён — drain
        # остался только после внешних программ (maybe_invoke_editor_pager).
    done
    steplog::info "wizard exit; iterations=${iteration}"
    _sshd_wz_log "main: loop done; running=$running"
    tui::quit
    _sshd_wz_log "main: tui::quit done; bye"
}

if bs::is_main; then
    main "$@"
fi
