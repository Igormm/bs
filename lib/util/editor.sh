#!/usr/bin/env bs
# shellcheck shell=bash
# @shell bash4 — нужны bash-массивы и `[[ ]]` для резолвинга / needs bash arrays and [[ ]] for picking
#
# lib/util/editor.sh — Pick a usable interactive editor for the user
# lib/util/editor.sh — Подобрать удобный интерактивный редактор для пользователя
#
# Some BS tools (sshd wizard, `bs config edit`, …) want to drop the user
# into the system's preferred editor and resume a TUI on the way back. naively
# `exec $EDITOR file` rarely works: $EDITOR may be empty, may point to a
# command that is not installed, or several env vars may compete
# ($VISUAL > $EDITOR). This module resolves that question once, with a
# documented fallback chain, so all callers behave the same way.
#
# Usage / Использование:
#   load "lib/util/editor"
#   if editor::pick; then
#       tui::quit
#       exec "${EDITOR_RESOLVED}" "${file}"
#   else
#       printf 'No editor installed (set \$EDITOR or install nano/vi).\n' >&2
#       return 1
#   fi
#
# Order of preference / Порядок предпочтения:
#   1. ${VISUAL} — non-empty and `command -v`-able
#   2. ${EDITOR} — non-empty and `command -v`-able
#   3. nano    — if present in PATH
#   4. vi      — almost always present on POSIX systems
#
# Once `editor::pick` succeeds, the chosen command is exported as
# `EDITOR_RESOLVED` so subsequent code (e.g. `editor::invoke`) can `exec` it
# without re-resolving. On failure EDITOR_RESOLVED is empty and the exit
# status is 1.
#
# @depends core/utils

# Source Guard / Защита от повторной загрузки
bs::guard "EDITOR" || return 0

# Dependencies / Зависимости
bs::source_relative "../../core/utils.sh"

# @global EDITOR_RESOLVED — editor chosen by editor::pick, "" if none (category: env)
# @global EDITOR_RESOLVED — резолвнутый редактор, "" если ничего нет (категория: env)
declare -g EDITOR_RESOLVED=""

# @description Resolve which interactive editor to use; success ⇒ EDITOR_RESOLVED set.
# @description Подобрать, какой интерактивный редактор использовать; на успех EDITOR_RESOLVED
#   установлен. Порядок: $VISUAL → $EDITOR → nano → vi. Если ни один не доступен — return 1.
# @stdout nothing
# @exit 0 on success, 1 if EDITOR_RESOLVED ends up empty
editor::pick() {
    local candidate
    # Пользовательский выбор: пустая или не найденная в PATH переменная пропускается
    # Honoured only if command -v resolves it — never silently fall back when the
    # user picked something that is actually missing.
    for candidate in "${VISUAL-}" "${EDITOR-}"; do
        if [[ -n "${candidate}" ]] && command -v "${candidate}" >/dev/null 2>&1; then
            EDITOR_RESOLVED="${candidate}"
            return 0
        fi
    done
    # Известные фолбэки — даже если $EDITOR указывает на несуществующее, мы даём
    # пользователю реальный редактор вместо «программа не найдена».
    # Fallbacks are common, widely-installed editors; either will do.
    for candidate in nano vi; do
        if command -v "${candidate}" >/dev/null 2>&1; then
            EDITOR_RESOLVED="${candidate}"
            return 0
        fi
    done
    EDITOR_RESOLVED=""
    return 1
}
