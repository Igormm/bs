#!/usr/bin/env bs
# shellcheck shell=bash
# tests/e2e/testwizardclie2e.sh — E2E-тесты CLI-поверхностей четырёх визардов
# tests/e2e/testwizardclie2e.sh — E2E tests for the CLI surfaces of four wizards
#
# Description:
#   Запускает визарды sshd/fail2ban/bootloader/locale как подпроцессы через
#   bs run: флаги --help/--print/--diagnose/--save/--load/--apply --dry-run,
#   коды выхода (0 — успех; 2 — нет TTY; 1 — root-required и пин EOF) и
#   загрузку под настоящим pty с выходом по q. pty-кейсы пропускаются, если
#   нет script(1)/timeout(1). Харнесс: tests/tui_pty.sh.
#
#   Runs the sshd/fail2ban/bootloader/locale wizards as subprocesses through
#   bs run: --help/--print/--diagnose/--save/--load/--apply --dry-run flags,
#   exit codes (0 — success; 2 — no TTY; 1 — root-required and the EOF pin)
#   and boot under a real pty with q-quit. pty cases skip without
#   script(1)/timeout(1). Harness: tests/tui_pty.sh.
#
# @author BS E2E Test Suite
# @since 2026-12-28
# @version 1.0.0

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

# shellcheck source=tests/tui_pty.sh
source "${BS_PROJECT_ROOT}/tests/tui_pty.sh"

WORK_DIR=""

setup_workdir() {
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bs-wizard-cli-e2e.XXXXXX")"
    mkdir -p "${WORK_DIR}/home"
    return 0
}

cleanup_workdir() {
    if [[ -n "${WORK_DIR}" && -d "${WORK_DIR}" ]]; then
        rm -rf -- "${WORK_DIR}"
    fi
    return 0
}
trap cleanup_workdir EXIT

# Код возврата и лог последнего запуска визарда / Exit code and log of the
# last wizard run.
RUN_RC=0
RUN_LOG=""

# @private
# Запустить визард как подпроцесс через bs run; stdin — /dev/null.
# Код возврата — в RUN_RC, объединённый stdout+stderr — в RUN_LOG.
# HOME/XDG изолированы в рабочем каталоге, Hyprland-детект выключен;
# timeout(1) — страховка от зависания, если он есть.
# Run a wizard as a subprocess through bs run; stdin is /dev/null. The exit
# code lands in RUN_RC, combined stdout+stderr in RUN_LOG. HOME/XDG are
# sandboxed inside WORK_DIR and Hyprland detection is off; timeout(1) is a
# hang guard when available.
# @param $1 wizard script name under examples/ / имя скрипта визарда в examples/
# @param $2 base name for the log file / базовое имя файла лога
# @param $@ wizard flags / флаги визарда
run_wizard() {
    local -r wizard="$1"
    local -r log_name="$2"
    shift 2
    RUN_LOG="${WORK_DIR}/${log_name}.log"
    local rc=0
    local -a pre=()
    if command -v timeout >/dev/null 2>&1; then
        pre=(timeout 30)
    fi
    env -u BS_ROOT -u BS_INITIALIZED \
        HOME="${WORK_DIR}/home" \
        XDG_CONFIG_HOME="${WORK_DIR}/home/xdg" \
        BS_KEYBOARD_NO_HYPRLAND=1 \
        ${pre[@]+"${pre[@]}"} \
        bash "${BS_PROJECT_ROOT}/bs" run "${BS_PROJECT_ROOT}/examples/${wizard}" "$@" \
        </dev/null >"${RUN_LOG}" 2>&1 || rc=$?
    RUN_RC="${rc}"
    return 0
}

# @private
# Проверка: RUN_LOG содержит подстроку (буквально).
# Check: RUN_LOG contains the literal substring.
assert_log_contains() {
    local -r needle="$1" name="$2"
    local ok=false
    grep -qF -- "${needle}" "${RUN_LOG}" && ok=true
    testframework::assert_true "${ok}" "${name}"
}

# --- sshd -------------------------------------------------------------------

# --help печатает баннер и выходит с кодом 0.
# --help prints the banner and exits 0.
test_sshd_help() {
    run_wizard sshd_wizard.sh sshd-help --help
    testframework::assert_equal "0" "${RUN_RC}" "sshd --help: rc 0"
    assert_log_contains "BS sshd wizard" "sshd --help: usage banner"
    return 0
}

# EOF на stdin. Под bs run (строгий режим bs::strict) shell завершается с rc=1
# на упавшем read внутри tui::key_read (lib/tui/tui.sh): retry/EOF-логика
# недостижима под set -e, а собственный EOF-страж визарда (examples/sshd_wizard.sh,
# «EOF on stdin; leaving») не срабатывает вовсе. Это известный баг —
# контракт docblock tui::key_read («report a real EOF so the caller can leave
# cleanly») противоречит поведению. ПИН текущего поведения; после фикса —
# обновить ожидание на 0.
#
# EOF on stdin. Under bs run (strict bs::strict mode) the shell exits rc=1 on
# the failed read inside tui::key_read (lib/tui/tui.sh): the retry/EOF logic
# is unreachable under set -e, and the wizard's own EOF guard
# (examples/sshd_wizard.sh, «EOF on stdin; leaving») never fires. This is a
# known bug — the tui::key_read docblock contract («report a real EOF so the
# caller can leave cleanly») contradicts the behaviour. PIN of current
# behaviour; after the fix — update the expectation to 0.
test_sshd_eof_pin() {
    run_wizard sshd_wizard.sh sshd-eof
    testframework::assert_equal "1" "${RUN_RC}" \
        "sshd EOF: rc 1 — PIN of known tui::key_read errexit bug (0 expected after fix)"
    return 0
}

# --- fail2ban ---------------------------------------------------------------

# --help печатает баннер и выходит с кодом 0.
# --help prints the banner and exits 0.
test_fail2ban_help() {
    run_wizard fail2ban_wizard.sh f2b-help --help
    testframework::assert_equal "0" "${RUN_RC}" "fail2ban --help: rc 0"
    assert_log_contains "BS fail2ban wizard" "fail2ban --help: usage banner"
    return 0
}

# EOF на stdin — тот же баг tui::key_read/set -e, что и у sshd (см. выше);
# кроме того, у fail2ban вообще нет EOF-ветки в главном цикле
# (examples/fail2ban_wizard.sh), так что чистый EOF крутил бы цикл вечно.
# ПИН текущего поведения; после фикса — обновить ожидание на 0.
#
# EOF on stdin — the same tui::key_read/set -e bug as sshd (see above);
# moreover fail2ban has no EOF branch at all in its main loop
# (examples/fail2ban_wizard.sh), so a clean EOF would spin the loop forever.
# PIN of current behaviour; after the fix — update the expectation to 0.
test_fail2ban_eof_pin() {
    run_wizard fail2ban_wizard.sh f2b-eof
    testframework::assert_equal "1" "${RUN_RC}" \
        "fail2ban EOF: rc 1 — PIN of known tui::key_read errexit bug (0 expected after fix)"
    return 0
}

# --- locale ------------------------------------------------------------------

# --help печатает Usage и выходит с кодом 0.
# --help prints Usage and exits 0.
test_locale_help() {
    run_wizard locale_wizard.sh loc-help --help
    testframework::assert_equal "0" "${RUN_RC}" "locale --help: rc 0"
    assert_log_contains "Usage" "locale --help: usage banner"
    return 0
}

# Без TTY и без действий — код 2 и двуязычная подсказка.
# No TTY and no action — code 2 and a bilingual hint.
test_locale_notty_noaction() {
    run_wizard locale_wizard.sh loc-notty
    testframework::assert_equal "2" "${RUN_RC}" "locale no-TTY no-action: rc 2"
    assert_log_contains "no TTY" "locale no-TTY: bilingual hint"
    return 0
}

# --diagnose печатает диагностику клавиатуры и выходит с кодом 0.
# --diagnose prints the keyboard diagnostics and exits 0.
test_locale_diagnose() {
    run_wizard locale_wizard.sh loc-diag --diagnose
    testframework::assert_equal "0" "${RUN_RC}" "locale --diagnose: rc 0"
    assert_log_contains "Диагностика" "locale --diagnose: diagnostics banner"
    return 0
}

# --print с явными --layout/--toggle печатает settings+commands, rc 0.
# --print with explicit --layout/--toggle prints settings+commands, rc 0.
test_locale_print_flags() {
    run_wizard locale_wizard.sh loc-print --layout us,ru --toggle alt_shift --print
    testframework::assert_equal "0" "${RUN_RC}" "locale --print: rc 0"
    assert_log_contains "layout=us,ru" "locale --print: layout echoed"
    assert_log_contains "grp:alt_shift_toggle" "locale --print: toggle option rendered"
    return 0
}

# --save пишет профиль, --load --print читает его обратно (round-trip).
# --save writes a profile, --load --print reads it back (round-trip).
test_locale_save_load_roundtrip() {
    local -r conf="${WORK_DIR}/home/kb.conf"
    run_wizard locale_wizard.sh loc-save --layout us,ru --toggle alt_shift --save "${conf}"
    testframework::assert_equal "0" "${RUN_RC}" "locale --save: rc 0"
    testframework::assert_file_exists "${conf}" "locale --save: profile file written"

    run_wizard locale_wizard.sh loc-load --load "${conf}" --print
    testframework::assert_equal "0" "${RUN_RC}" "locale --load --print: rc 0"
    assert_log_contains "layout=us,ru" "locale --load: layout round-trips"
    assert_log_contains "grp:alt_shift_toggle" "locale --load: toggle option round-trips"
    return 0
}

# --apply --dry-run печатает команды без применения, rc 0.
# --apply --dry-run prints the commands without applying them, rc 0.
test_locale_apply_dryrun() {
    run_wizard locale_wizard.sh loc-applydry --layout us,ru --toggle win_space --apply --dry-run
    testframework::assert_equal "0" "${RUN_RC}" "locale --apply --dry-run: rc 0"
    assert_log_contains "grp:win_space_toggle" "locale --apply --dry-run: command shows the toggle"
    return 0
}

# --- bootloader ---------------------------------------------------------------

# Не-root: guard в main() (examples/bootloader_wizard.sh) печатает
# «root required» и выходит с кодом 1. Под root guard не проверяется — skip.
# Non-root: the guard in main() (examples/bootloader_wizard.sh) prints
# «root required» and exits 1. Under root the guard is not exercised — skip.
test_bootloader_root_guard() {
    if testframework::is_root; then
        testframework::skip "bootloader root guard" "tests run as root — the guard is not exercised"
        return 0
    fi
    run_wizard bootloader_wizard.sh boot-guard
    testframework::assert_equal "1" "${RUN_RC}" "bootloader non-root: rc 1"
    assert_log_contains "root required" "bootloader non-root: bilingual guard message"
    return 0
}

# --- pty-загрузка / pty boot ---------------------------------------------------

# Визард под настоящим pty: рисуется заголовок, q завершает с rc 0.
# (Контраст с EOF-пином выше: чистый выход по клавише работает, EOF — нет.)
# Wizard under a real pty: the header renders, q exits with rc 0.
# (Contrast with the EOF pin above: a clean key-based exit works, EOF does not.)
test_sshd_pty_boot_quit() {
    if ! tui_pty::available; then
        testframework::skip "sshd wizard pty boot" "script(1) or timeout(1) not available"
        return 0
    fi
    local -r out="${WORK_DIR}/sshd-pty.out"
    local rc=0
    printf 'q' > "${WORK_DIR}/pty-keys"
    tui_pty::run "${BS_PROJECT_ROOT}/examples/sshd_wizard.sh" "${WORK_DIR}/pty-keys" 24 80 15 "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "sshd pty boot: exits on q (rc 0)"
    local ok=false
    grep -qF "BS sshd wizard" <<<"$(tui_pty::plain "${out}")" && ok=true
    testframework::assert_true "${ok}" "sshd pty boot: header rendered"
    return 0
}

# То же для fail2ban.
# Same for fail2ban.
test_fail2ban_pty_boot_quit() {
    if ! tui_pty::available; then
        testframework::skip "fail2ban wizard pty boot" "script(1) or timeout(1) not available"
        return 0
    fi
    local -r out="${WORK_DIR}/f2b-pty.out"
    local rc=0
    printf 'q' > "${WORK_DIR}/pty-keys"
    tui_pty::run "${BS_PROJECT_ROOT}/examples/fail2ban_wizard.sh" "${WORK_DIR}/pty-keys" 24 80 15 "${out}" || rc=$?
    testframework::assert_equal "0" "${rc}" "fail2ban pty boot: exits on q (rc 0)"
    local ok=false
    grep -qF "BS fail2ban wizard" <<<"$(tui_pty::plain "${out}")" && ok=true
    testframework::assert_true "${ok}" "fail2ban pty boot: header rendered"
    return 0
}

main() {
    testframework::init
    setup_workdir

    testframework::section "Wizard CLI surfaces / CLI-поверхности визардов"

    test_sshd_help
    test_sshd_eof_pin
    test_fail2ban_help
    test_fail2ban_eof_pin
    test_locale_help
    test_locale_notty_noaction
    test_locale_diagnose
    test_locale_print_flags
    test_locale_save_load_roundtrip
    test_locale_apply_dryrun
    test_bootloader_root_guard

    testframework::section "Wizard boot via pty / Загрузка визардов через pty"

    test_sshd_pty_boot_quit
    test_fail2ban_pty_boot_quit

    testframework::summary
}

main "$@"