#!/usr/bin/env bs
# shellcheck shell=bash
# @shell bash4 — нужны bash-массивы и `[[ ]]` для резолвинга / needs bash arrays and [[ ]] for picking
#
# lib/util/pager.sh — Pick a usable pager so a long file can be read interactively
# lib/util/pager.sh — Подобрать работающий пейджер, чтобы длинный файл можно было читать
#
# Some BS tools (sshd wizard preview, `bs config diff`, …) want to dump a
# big output to a pager that supports scroll-back. naively `exec $PAGER file`
# fails when $PAGER is empty or points at a missing binary; this module
# resolves that question once, with a documented fallback chain.
#
# Usage / Использование:
#   load "lib/util/pager"
#   if pager::pick; then
#       tui::quit
#       exec "${PAGER_RESOLVED}" "${file}"
#   fi
#
# Order of preference / Порядок предпочтения:
#   1. ${PAGER} — non-empty and `command -v`-able
#   2. less     — present on most systems; supports -R (ANSI) and -F (one-screen)
#   3. more     — POSIX-mandatory baseline
#
# On success PAGER_RESOLVED is set; on failure it stays empty and rc=1.
#
# @depends core/utils

# Source Guard / Защита от повторной загрузки
bs::guard "PAGER" || return 0

# Dependencies / Зависимости
bs::source_relative "../../core/utils.sh"

# @global PAGER_RESOLVED — pager chosen by pager::pick, "" if none (category: env)
# @global PAGER_RESOLVED — выбранный пейджер, "" если ничего нет (категория: env)
declare -g PAGER_RESOLVED=""

# @description Resolve which pager to use; success ⇒ PAGER_RESOLVED set.
# @description Подобрать подходящий пейджер; при успехе PAGER_RESOLVED установлен.
#   Порядок: $PAGER → less → more. Если ничего — return 1.
# @stdout nothing
# @exit 0 on success, 1 if PAGER_RESOLVED ends up empty
pager::pick() {
    local candidate
    # Пользовательский $PAGER: пропускаем пустой/ненаходимый, не даём ему
    # тихо упасть в «программа не найдена».
    # User-supplied $PAGER: skip when empty or not resolvable on PATH
    if [[ -n "${PAGER-}" ]] && command -v "${PAGER}" >/dev/null 2>&1; then
        PAGER_RESOLVED="${PAGER}"
        return 0
    fi
    # Fallback chain: less (most user-friendly, handles ANSI via -R) → more
    # (POSIX-mandatory baseline).
    for candidate in less more; do
        if command -v "${candidate}" >/dev/null 2>&1; then
            PAGER_RESOLVED="${candidate}"
            return 0
        fi
    done
    PAGER_RESOLVED=""
    return 1
}
