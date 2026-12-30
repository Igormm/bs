#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testlocalewizardunit.sh — CLI contract of examples/locale_wizard.sh
# tests/unit/testlocalewizardunit.sh — CLI-контракт examples/locale_wizard.sh
#
# Проверяет неинтерактивные режимы мастера: --print, --dry-run, --save/--load,
# нормализацию раскладок, слияние --toggle с --options, коды возврата на ошибках
# и отсутствие падения без HOME. TUI здесь не запускается.
# Covers the non-interactive wizard modes: --print, --dry-run, --save/--load,
# layout normalisation, --toggle merged into --options, exit codes for bad
# input, and not crashing without HOME. No TUI is started.

set -euo pipefail

TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly TEST_SCRIPT_DIR
BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
readonly BS_PROJECT_ROOT

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

ORIG_PATH="${PATH}"
SANDBOX=""
WIZ_CMD=("${BS_PROJECT_ROOT}/bs" "${BS_PROJECT_ROOT}/examples/locale_wizard.sh")

sandbox_new() {
    SANDBOX="$(mktemp -d)"
    mkdir -p "${SANDBOX}/bin" "${SANDBOX}/xdg" "${SANDBOX}/home"
    cat > "${SANDBOX}/bin/localectl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "status" ]]; then
    printf '   System Locale: LANG=en_US.UTF-8\n'
    printf '      X11 Layout: us,ru\n'
    printf '       X11 Model: pc105\n'
    printf '     X11 Variant: n/a\n'
    printf '     X11 Options: grp:alt_shift_toggle\n'
fi
printf 'localectl %s\n' "$*" >> "${WIZ_TEST_CALLS}"
exit 0
EOF
    chmod +x "${SANDBOX}/bin/localectl"
    export WIZ_TEST_CALLS="${SANDBOX}/calls"
    : > "${WIZ_TEST_CALLS}"
    export PATH="${SANDBOX}/bin:${ORIG_PATH}"
    export XDG_CONFIG_HOME="${SANDBOX}/xdg"
    export HOME="${SANDBOX}/home"
    # Isolate the tests from the host compositor: the wizard would otherwise
    # read and even apply the real Hyprland keymap / Изоляция от композитора
    # хоста: иначе визард читал бы и применял настоящую раскладку Hyprland
    export BS_KEYBOARD_NO_HYPRLAND=1
}

sandbox_drop() {
    export PATH="${ORIG_PATH}"
    rm -rf "${SANDBOX:?}"
}

# run_wiz <args...> → sets OUT, ERR, RC (read by assert_command via eval)
run_wiz() {
    RC=0
    # shellcheck disable=SC2034 # OUT/ERR are read by testframework::assert_command
    OUT="$(cd "${BS_PROJECT_ROOT}" && "${WIZ_CMD[@]}" "$@" 2>"${SANDBOX}/err")" || RC=$?
    # shellcheck disable=SC2034
    ERR="$(cat "${SANDBOX}/err")"
}

main() {
    print_header "locale_wizard CLI Unit Tests / Юнит-тесты CLI locale_wizard"
    testframework::init

    testframework::section "print: текущая раскладка / detected layout"
    sandbox_new
    run_wiz --print
    testframework::assert_equal "0" "${RC}" "--print exits 0"
    testframework::assert_command "grep -qx 'layout=us,ru' <<< \"\${OUT}\"" "--print shows detected layout"

    testframework::section "layout: ' us  ru ' нормализуется в us,ru"
    run_wiz --layout " us  ru " --print
    testframework::assert_command "grep -qx 'layout=us,ru' <<< \"\${OUT}\"" "spaces collapse to a comma list"

    testframework::section "toggle: слияние с --options / merge"
    run_wiz --options ctrl:swapcaps --toggle win_space --print
    testframework::assert_command \
        "grep -qx 'options=ctrl:swapcaps,grp:win_space_toggle' <<< \"\${OUT}\"" \
        "toggle is appended to existing options"
    run_wiz --options ctrl:swapcaps --toggle none --print
    testframework::assert_command "grep -qx 'options=ctrl:swapcaps' <<< \"\${OUT}\"" \
        "none removes only the group option"

    testframework::section "save/load: профиль / profile round-trip"
    local profile="${SANDBOX}/kb.conf"
    run_wiz --layout us,ru --toggle alt_shift --save "${profile}"
    testframework::assert_equal "0" "${RC}" "--save exits 0"
    testframework::assert_file_exists "${profile}"
    run_wiz --load "${profile}" --print
    testframework::assert_command "grep -qx 'layout=us,ru' <<< \"\${OUT}\"" "load restores the saved layout"
    testframework::assert_command "grep -qx 'options=grp:alt_shift_toggle' <<< \"\${OUT}\"" "load restores options"

    testframework::section "ошибки / error exit codes"
    run_wiz --load "${SANDBOX}/missing.conf" --print
    testframework::assert_equal "1" "${RC}" "missing profile exits 1"
    testframework::assert_command "grep -q 'No profile' <<< \"\${ERR}\"" "missing profile is reported on stderr"
    run_wiz --toggle bogus --print
    testframework::assert_equal "2" "${RC}" "unknown toggle exits 2"
    run_wiz --layout "" --print
    testframework::assert_equal "2" "${RC}" "empty layout exits 2"

    printf 'layout=\nmodel=pc105\n' > "${SANDBOX}/bad.conf"
    run_wiz --load "${SANDBOX}/bad.conf" --print
    testframework::assert_equal "1" "${RC}" "profile without layouts exits 1"

    RC=0
    ( cd "${BS_PROJECT_ROOT}" && "${WIZ_CMD[@]}" </dev/null ) >"${SANDBOX}/tty.out" 2>"${SANDBOX}/tty.err" || RC=$?
    testframework::assert_equal "2" "${RC}" "TUI without a TTY exits 2 instead of hanging"
    testframework::assert_command "grep -q 'no TTY' '${SANDBOX}/tty.err'" "no-TTY hint is printed"

    testframework::section "dry-run: ничего не меняет / changes nothing"
    : > "${WIZ_TEST_CALLS}"
    run_wiz --layout us,ru --toggle alt_shift --dry-run
    testframework::assert_equal "0" "${RC}" "--dry-run exits 0"
    testframework::assert_command "grep -q 'set-x11-keymap us,ru' <<< \"\${OUT}\"" "dry-run prints the commands"
    testframework::assert_equal "0" "$(grep -c 'set-x11-keymap' "${WIZ_TEST_CALLS}" || true)" \
        "dry-run does not run localectl"

    testframework::section "без HOME / no HOME"
    ( unset HOME XDG_CONFIG_HOME; cd "${BS_PROJECT_ROOT}" && "${WIZ_CMD[@]}" --print ) \
        >"${SANDBOX}/nohome.out" 2>"${SANDBOX}/nohome.err" || RC=$?
    testframework::assert_equal "0" "${RC}" "no HOME does not crash"
    testframework::assert_command "grep -qx 'layout=us,ru' '${SANDBOX}/nohome.out'" "no HOME still prints a config"

    testframework::section "список раскладок и клавиша / layout list and switch"
    # shellcheck disable=SC2034 # read by assert_command via eval
    lists="$(
        # shellcheck disable=SC1090
        source "${BS_PROJECT_ROOT}/examples/locale_wizard.sh"
        LAYOUT="us"; OPTIONS=""
        wiz::layout_add ru;  printf 'add=%s\n' "${LAYOUT}"
        wiz::layout_add us;  printf 'dup=%s\n' "${LAYOUT}"
        wiz::layout_toggle us; printf 'del=%s\n' "${LAYOUT}"
        wiz::layout_toggle ru || printf 'guard=kept\n'
        OPTIONS="ctrl:swapcaps"
        wiz::toggle_by_name alt_shift; printf 'on=%s\n' "${OPTIONS}"
        wiz::toggle_by_name alt_shift; printf 'idem=%s\n' "${OPTIONS}"
        printf 'id=%s\n' "$(wiz::toggle_id)"
        wiz::toggle_by_name none; printf 'off=%s\n' "${OPTIONS}"
    )"
    testframework::assert_command "grep -qx 'add=us,ru' <<< \"\${lists}\"" "layout_add appends"
    testframework::assert_command "grep -qx 'dup=us,ru' <<< \"\${lists}\"" "duplicate layout is ignored"
    testframework::assert_command "grep -qx 'del=ru' <<< \"\${lists}\"" "layout_toggle removes"
    testframework::assert_command "grep -qx 'guard=kept' <<< \"\${lists}\"" "the last layout cannot be removed"
    testframework::assert_command "grep -qx 'on=ctrl:swapcaps,grp:alt_shift_toggle' <<< \"\${lists}\"" "switch key is merged with other options"
    testframework::assert_command "grep -qx 'idem=ctrl:swapcaps,grp:alt_shift_toggle' <<< \"\${lists}\"" "switch key is idempotent"
    testframework::assert_command "grep -qx 'id=alt_shift' <<< \"\${lists}\"" "switch key is detected back"
    testframework::assert_command "grep -qx 'off=ctrl:swapcaps' <<< \"\${lists}\"" "none removes only the group option"

    testframework::section "язык интерфейса / UI language follows locale"
    local i18n
    # shellcheck disable=SC2034 # read by assert_command via eval
    i18n="$(
        # shellcheck disable=SC1090
        source "${BS_PROJECT_ROOT}/examples/locale_wizard.sh"
        wiz::detect_current
        printf 'detected_base=%s\n' "${BASE}"
        localectl() { :; }
        export LANG=ru_RU.UTF-8
        wiz::detect_current
        printf 'lang_base=%s\n' "${BASE}"
        BASE="ru_RU"; wiz::lang_detect
        printf 'ru_steps=%s\n' "$(wiz::tr steps)"
        printf 'ru_action=%s\n' "$(wiz::review_label 1)"
        printf 'ru_field=%s\n' "$(wiz::field_label "Switch key")"
        BASE="en_US"; wiz::lang_detect
        printf 'en_steps=%s\n' "$(wiz::tr steps)"
        printf 'en_action=%s\n' "$(wiz::review_label 1)"
    )"
    testframework::assert_command "grep -qx 'detected_base=en_US' <<< \"\${i18n}\"" "wizard starts from the system locale (localectl)"
    testframework::assert_command "grep -qx 'lang_base=ru_RU' <<< \"\${i18n}\"" "without localectl it follows LANG"
    testframework::assert_command "grep -qx 'ru_steps=Шаги' <<< \"\${i18n}\"" "ru locale gives Russian labels"
    testframework::assert_command "grep -qx 'ru_action=Применить сейчас (эта сессия)' <<< \"\${i18n}\"" "review actions are translated"
    testframework::assert_command "grep -qx 'ru_field=Переключение' <<< \"\${i18n}\"" "keyboard fields are translated"
    testframework::assert_command "grep -qx 'en_steps=Steps' <<< \"\${i18n}\"" "en locale gives English labels"
    testframework::assert_command "grep -qx 'en_action=Apply keyboard now (this session)' <<< \"\${i18n}\"" "English actions intact"

    testframework::section "кодировка и кириллица / encoding guard"
    local enc
    # shellcheck disable=SC2034
    enc="$(
        # shellcheck disable=SC1090
        source "${BS_PROJECT_ROOT}/examples/locale_wizard.sh"
        BASE="ru_RU"
        ENCODING="UTF-8";     wiz::encoding_ok && printf 'ru_utf8=ok\n'
        ENCODING="KOI8-R";    wiz::encoding_ok && printf 'ru_koi8=ok\n'
        ENCODING="CP1251";    wiz::encoding_ok && printf 'ru_cp1251=ok\n'
        ENCODING="ISO-8859-1"; wiz::encoding_ok || printf 'ru_latin1=bad\n'
        BASE="en_US"; ENCODING="ISO-8859-1"; wiz::encoding_ok && printf 'en_latin1=ok\n'
    )"
    testframework::assert_command "grep -qx 'ru_utf8=ok' <<< \"\${enc}\"" "UTF-8 works for Russian"
    testframework::assert_command "grep -qx 'ru_koi8=ok' <<< \"\${enc}\"" "KOI8-R works for Russian"
    testframework::assert_command "grep -qx 'ru_cp1251=ok' <<< \"\${enc}\"" "CP1251 works for Russian"
    testframework::assert_command "grep -qx 'ru_latin1=bad' <<< \"\${enc}\"" "ISO-8859-1 cannot show Cyrillic"
    testframework::assert_command "grep -qx 'en_latin1=ok' <<< \"\${enc}\"" "Latin locales keep any encoding"

    testframework::section "диагностика / diagnostics mode"
    run_wiz --diagnose
    testframework::assert_equal "0" "${RC}" "--diagnose exits 0"
    testframework::assert_command "grep -q 'Keyboard diagnostics' <<< \"\${OUT}\"" "diagnostic header"
    testframework::assert_command "grep -q '^Tier / Ярус' <<< \"\${OUT}\"" "tier section present"
    testframework::assert_command "grep -q 'compositor/hyprland' <<< \"\${OUT}\"" "tier lookup line present"
    testframework::assert_command "grep -q 'Physical keyboards' <<< \"\${OUT}\"" "device list present"
    testframework::assert_command "grep -q 'Hyprland ignores localectl' <<< \"\${OUT}\"" "Hyprland explanation present"
    testframework::assert_command "grep -q 'kb_layout = us,ru' <<< \"\${OUT}\"" "config snippet uses selected layouts"
    testframework::assert_command "grep -q 'hyprctl keyword input:kb_options' <<< \"\${OUT}\"" "live commands present"

    testframework::section "модуль не загружен / missing module: clear error, not crash"
    # When the example is invoked through `bash` instead of `./bs`, the
    # `load "lib/system/keyboard"` line at the top never runs and
    # `system::keyboard::current` is undefined. wiz::detect_current must
    # fail loudly with a bilingual hint instead of calling an undefined
    # function (which would print `command not found` on the calling line
    # and leave the user guessing).
    local miss
    # shellcheck disable=SC2034 # read by assert_command via eval
    miss="$(
        # shellcheck disable=SC1090
        source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
        source "${BS_PROJECT_ROOT}/examples/locale_wizard.sh"
        # Simulate lib/system/keyboard not loaded
        unset -f system::keyboard::current
        # A per-run file in the sandbox, not a fixed /tmp path: a stale
        # /tmp/miss_err left by another user blocked the redirect under root
        # (EACCES), leaking an error into the log and leaving stale content
        # that broke the hint assertions below.
        # Файл в песочнице на каждый прогон, не фиксированный путь /tmp:
        # устаревший /tmp/miss_err, оставленный другим пользователем, под
        # root блокировал редирект (EACCES), ронял ошибку в лог и оставлял
        # устаревшее содержимое, ломая проверки подсказок ниже.
        rc=0
        wiz::detect_current >/dev/null 2>"${SANDBOX}/miss_err" || rc=$?
        printf 'rc=%d\n' "${rc}"
        cat "${SANDBOX}/miss_err"
    )"
    testframework::assert_command "grep -qx 'rc=1' <<< \"\${miss}\"" \
        "missing keyboard module: wiz::detect_current exits 1"
    testframework::assert_command "grep -q 'lib/system/keyboard is not loaded' <<< \"\${miss}\"" \
        "missing keyboard module: English hint is printed"
    testframework::assert_command "grep -q 'lib/system/keyboard не загружен' <<< \"\${miss}\"" \
        "missing keyboard module: Russian hint is printed"
    testframework::assert_command "grep -q 'bash or sh' <<< \"\${miss}\"" \
        "missing keyboard module: hint points to the wrong launcher"

    # Locale module missing: same behavior. wiz::detect_current must still
    # get to its own guard (after the keyboard check passes).
    # shellcheck disable=SC2034
    miss="$(
        # shellcheck disable=SC1090
        source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
        source "${BS_PROJECT_ROOT}/examples/locale_wizard.sh"
        # Keyboard module IS loaded; only locale is missing
        unset -f system::locale::current
        rc=0
        wiz::detect_current >/dev/null 2>"${SANDBOX}/miss_err" || rc=$?
        printf 'rc=%d\n' "${rc}"
        cat "${SANDBOX}/miss_err"
    )"
    testframework::assert_command "grep -qx 'rc=1' <<< \"\${miss}\"" \
        "missing locale module: wiz::detect_current exits 1"
    testframework::assert_command "grep -q 'lib/system/locale is not loaded' <<< \"\${miss}\"" \
        "missing locale module: English hint is printed"
    testframework::assert_command "grep -q 'lib/system/locale не загружен' <<< \"\${miss}\"" \
        "missing locale module: Russian hint is printed"

    if ! testframework::is_root; then
        testframework::section "не root: --apply отказывает / non-root refuses"
        run_wiz --layout us,ru --toggle alt_shift --apply
        testframework::assert_equal "1" "${RC}" "persist apply without root exits 1"
        testframework::assert_command "grep -q 'needs root' <<< \"\${ERR}\"" "root requirement is explained"
    fi

    sandbox_drop
    testframework::summary
}

main "$@"
