#!/usr/bin/env bs
# shellcheck shell=bash
# tests/tui_pty.sh — pty-хрнесс для e2e-тестов TUI-слоя
# tests/tui_pty.sh — pty harness for e2e tests of the TUI layer
#
# Это не тест и не модуль библиотеки: вспомогательный файл, который
# source-ят e2e-тесты (см. tests/e2e/). Запускает приложение в настоящем
# pty через util-linux script(1), подаёт клавиши из файла в stdin и
# записывает всю сессию в файл. Приложение само печатает финальный экран
# между маркерами __TUI_DUMP__/__TUI_DUMP_END__ (см. examples/
# tui_showcase.sh); tui_pty::dump вытаскивает их.
#
# This is not a test and not a library module: a helper sourced by e2e tests
# (see tests/e2e/). It runs the app in a real pty via util-linux script(1),
# feeds keys from a file into stdin, and records the whole session to a file.
# The app prints its final screen between __TUI_DUMP__/__TUI_DUMP_END__
# markers (see examples/tui_showcase.sh); tui_pty::dump extracts them.

# @description True when the harness can work: script(1) and timeout(1) are
#   present. E2E tests skip themselves when this returns non-zero.
# @description True, когда хрнесс может работать: есть script(1) и timeout(1).
#   E2E-тесты пропускаются, когда это возвращает не ноль.
tui_pty::available() {
    command -v script >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1
}

# @description Run a TUI app in a pty and record the session. The app is
#   launched via «<repo root>/bs run»; raw keys are fed to stdin after a
#   0.2s pause. When the keys file is exhausted the pipe closes and script(1)
#   best-effort relays that stdin EOF as a single Ctrl-D (0x04) byte, but the
#   byte can be lost while the app is still booting — tests that need a clean
#   EOF exit must feed Ctrl-D (0x04) explicitly in the keys; timeout remains
#   the safety net for a hung app.
# @description Запустить TUI-приложение в pty и записать сессию.
#   Приложение стартует через «<repo root>/bs run»; сырые клавиши подаются
#   в stdin через паузу 0.2s. Когда файл клавиш исчерпан, pipe закрывается и
#   script(1) по возможности транслирует этот EOF stdin единственным байтом
#   Ctrl-D (0x04), но байт может потеряться, пока приложение ещё грузится, —
#   тестам, которым нужен штатный выход по EOF, следует явно подавать
#   Ctrl-D (0x04) в клавишах; timeout остаётся страховкой от зависшего приложения.
# @param $1 path to the app script / путь к скрипту приложения
# @param $2 file with raw keys / файл с сырыми клавишами
# @param $3 [rows, default 24] строк pty / pty rows
# @param $4 [cols, default 80] колонок pty / pty cols
# @param $5 [timeout seconds, default 10] таймаут, секунд
# @param $6 output file (recorded session) / файл записи сессии
# @return the app rc (script -e), or 124 when timeout kills it
tui_pty::run() {
    local -r app="${1:?app required}"
    local -r keys="${2:?keys file required}"
    local -r rows="${3:-24}" cols="${4:-80}"
    local -r secs="${5:-10}" out="${6:?output file required}"
    local -r root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    (
        sleep 0.2
        cat -- "${keys}"
    ) | timeout "${secs}" script -q -e \
        -c "TERM=xterm-256color stty rows ${rows} cols ${cols} 2>/dev/null; exec env -u BS_ROOT -u BS_INITIALIZED bash '${root}/bs' run '${app}'" \
        "${out}" > /dev/null
}

# @description Print the screen dump recorded between the dump markers.
#   The marker line may carry escape-sequence garbage before it (the app
#   leaves the alt screen right before dumping), so the pattern is not
#   anchored and the marker line itself is skipped.
# @description Напечатать дамп экрана, записанный между маркерами.
#   Строка маркера может нести мусор escape-последовательностей перед собой
#   (приложение выходит из alt-экрана прямо перед дампом), поэтому шаблон
#   не привязан к началу строки, а сама строка маркера пропускается.
# @param $1 output file / файл записи сессии
# @stdout the lines between __TUI_DUMP__ and __TUI_DUMP_END__
tui_pty::dump() {
    awk '/__TUI_DUMP__/{f=1;next} /__TUI_DUMP_END__/{f=0} f' \
        "${1:?output file required}"
}

# @description Print the recorded session with ANSI/CSI sequences stripped —
#   for debugging only; assertions should use tui_pty::dump.
# @description Напечатать записанную сессию с вырезанными ANSI/CSI
#   последовательностями — только для отладки; для проверок используйте
#   tui_pty::dump.
# @param $1 output file / файл записи сессии
tui_pty::plain() {
    sed -e 's/\x1b\[[0-9;?]*[ -\/]*[@-~]//g' \
        -e 's/\x1b[()][A-Za-z0-9]//g' \
        -e 's/\x1b[=>]//g' \
        "${1:?output file required}"
}