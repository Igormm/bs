#!/usr/bin/env bs
# shellcheck shell=bash
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], regex =~, local / needs bash constructs: double-bracket [[ ]], regex =~, local
#
# lib/util/journal.sh — NDJSON-журнал действий инструментов (только дозапись)
# lib/util/journal.sh — an NDJSON journal of tool actions (append-only)
#
# ЗАЧЕМ / WHY
#   Скриптам и визардам нужен след своих действий: не строка syslog, а
#   структурированный файл в каталоге состояния пользователя (XDG), а не
#   рядом со скриптом. У каждого инструмента свой <tool>.jsonl; одна
#   строка — одно действие (NDJSON), читается jq/cat/grep без магии.
#   BS scripts and wizards should leave a trace of what they did: not a
#   syslog line, but a structured file in the user's state directory
#   (XDG), not next to the script. Each tool gets its own <tool>.jsonl;
#   one line — one action (NDJSON), readable with jq/cat/grep, no magic.
#
# ХРАНЕНИЕ / STORAGE
#   Каталог: ${BS_JOURNAL_DIR} (полное переопределение) или
#   ${XDG_STATE_HOME:-${HOME}/.local/state}/bs/journal — та же конвенция,
#   что у core/cache.sh и lib/network/vpn/store.sh. Только дозапись (>>),
#   по одной строке на journal::log; ротация — забота внешнего инструмента.
#   Directory: ${BS_JOURNAL_DIR} (full override) or
#   ${XDG_STATE_HOME:-${HOME}/.local/state}/bs/journal — the same
#   convention as core/cache.sh and lib/network/vpn/store.sh. Append-only
#   (>>), one line per journal::log; rotation is an external tool's job.
#
# Использование / Usage:
#   load "lib/util/journal"
#   journal::log deploy start "server01" "v2.1.0" 0
#   journal::tail deploy 5
#
# @depends core/lang, core/logger

# Source Guard / Защита от повторной загрузки
bs::guard "UTIL_JOURNAL" || return 0

# Dependencies / Зависимости
bs::source_relative "../../core/lang.sh" "../../core/logger.sh"

# @private
# @description Effective journal directory: $BS_JOURNAL_DIR when set, else
#   the XDG state location. With neither XDG_STATE_HOME nor HOME the current
#   directory is used, so the path is always absolute and writable-by-owner.
# @description Эффективный каталог журнала: $BS_JOURNAL_DIR, иначе XDG-state.
#   Без XDG_STATE_HOME и HOME используется текущий каталог — путь всегда
#   абсолютный и доступный владельцу.
# @stdout the directory path / путь каталога
journal::__default_dir() {
    printf '%s\n' \
        "${BS_JOURNAL_DIR:-${XDG_STATE_HOME:-${HOME:-${PWD}}/.local/state}/bs/journal}"
}

# @private
# @description Validate a tool name: safe as a file name component
#   (letters/digits/dot/underscore/dash, must start with a letter or digit).
# @description Проверить имя инструмента: безопасное имя файла
#   (буквы/цифры/точка/подчёркивание/дефис, начало — буква или цифра).
# @param $1 candidate tool name
# @return 0 when valid, 1 otherwise
journal::__valid_tool() {
    [[ "${1:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# @private
# @description Escape a string for embedding in a JSON value: backslash and
#   double quote are escaped, CR/LF/TAB become spaces so the result stays a
#   single NDJSON line. Other control characters are passed through as-is.
# @description Экранировать строку для JSON-значения: backslash и кавычки
#   экранируются, CR/LF/TAB становятся пробелами — строка остаётся одной
#   строкой NDJSON. Прочие управляющие символы проходят как есть.
# @param $1 raw string
# @stdout the escaped string / экранированная строка
journal::__json() {
    local s="${1-}"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\r'/ }"
    s="${s//$'\n'/ }"
    s="${s//$'\t'/ }"
    printf '%s' "${s}"
}

# @description The journal directory in effect (see STORAGE above).
# @description Эффективный каталог журнала (см. «ХРАНЕНИЕ» выше).
# @stdout the directory path / путь каталога
journal::dir() {
    journal::__default_dir
}

# @description Path of one tool's journal file, creating nothing.
# @description Путь файла журнала одного инструмента, ничего не создавая.
# @param $1 tool name (letters/digits/./_/-, must start alphanumeric)
# @stdout «<dir>/<tool>.jsonl»
# @exit E_SUCCESS, or E_INVALID for a malformed tool name
journal::path() {
    local -r tool="${1:-}"
    if ! journal::__valid_tool "${tool}"; then
        log::warn "journal::path: invalid tool name \"${tool}\""
        return "${E_INVALID}"
    fi
    printf '%s/%s.jsonl\n' "$(journal::dir)" "${tool}"
}

# @description Append one action to the tool's journal (NDJSON line:
#   ts/tool/action/target/detail/rc). The directory is created on demand;
#   the call never kills the caller — on failure it warns and returns a code.
# @description Дописать одно действие в журнал инструмента (строка NDJSON:
#   ts/tool/action/target/detail/rc). Каталог создаётся по требованию; при
#   сбое — предупреждение и код, вызывающий не падает.
# @param $1 tool name, $2 action, $3 [target], $4 [detail], $5 [rc, default 0]
# @exit E_SUCCESS, or E_INVALID (bad tool/action/rc), E_ERROR (mkdir/write)
journal::log() {
    local -r tool="${1:-}" action="${2:-}" target="${3-}" detail="${4-}"
    local -r rc="${5-0}"
    if ! journal::__valid_tool "${tool}"; then
        log::warn "journal::log: invalid tool name \"${tool}\""
        return "${E_INVALID}"
    fi
    if is::empty "${action}"; then
        log::warn "journal::log: action is required"
        return "${E_INVALID}"
    fi
    if [[ ! "${rc}" =~ ^-?[0-9]+$ ]]; then
        log::warn "journal::log: rc must be an integer, got \"${rc}\""
        return "${E_INVALID}"
    fi

    local file
    file="$(journal::path "${tool}")" || return "${E_INVALID}"
    local -r dir="${file%/*}"
    if ! mkdir -p "${dir}" 2>/dev/null; then
        log::warn "journal::log: cannot create journal directory \"${dir}\""
        return "${E_ERROR}"
    fi

    local ts
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || ts=""
    if ! printf '{"ts":"%s","tool":"%s","action":"%s","target":"%s","detail":"%s","rc":%s}\n' \
        "$(journal::__json "${ts}")" \
        "$(journal::__json "${tool}")" \
        "$(journal::__json "${action}")" \
        "$(journal::__json "${target}")" \
        "$(journal::__json "${detail}")" \
        "${rc}" >> "${file}" 2>/dev/null; then
        log::warn "journal::log: cannot write to \"${file}\""
        return "${E_ERROR}"
    fi
    return "${E_SUCCESS}"
}

# @description Print the last N lines of the tool's journal (default 20).
#   A missing journal is not an error: empty output, E_SUCCESS.
# @description Напечатать последние N строк журнала инструмента (по
#   умолчанию 20). Отсутствующий журнал — не ошибка: пусто и E_SUCCESS.
# @param $1 tool name, $2 [lines, default 20]
# @stdout the last N NDJSON lines, oldest first / последние N строк, старые сверху
# @exit E_SUCCESS, or E_INVALID for a malformed tool name
journal::tail() {
    local -r tool="${1:-}"
    local -i n="${2:-20}"
    if ! journal::__valid_tool "${tool}"; then
        log::warn "journal::tail: invalid tool name \"${tool}\""
        return "${E_INVALID}"
    fi
    (( n > 0 )) || n=20
    local file
    file="$(journal::path "${tool}")" || return "${E_INVALID}"
    [[ -f "${file}" ]] || return "${E_SUCCESS}"
    tail -n "${n}" -- "${file}"
}