#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testkeyboardunit.sh — unit tests for system::keyboard:: (lib/system/keyboard)
# tests/unit/testkeyboardunit.sh — юнит-тесты system::keyboard:: (lib/system/keyboard)
#
# Проверяет однопроходное чтение (current), применение целиком (apply) со списком
# раскладок, режимы persist/now/both, готовые наборы и то, что apply не делает
# лишних вызовов localectl (скорость).
# Covers one-pass reading (current), whole-keymap apply with layout lists,
# persist/now/both modes, presets, and that apply makes no extra localectl calls.

set -euo pipefail

TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly TEST_SCRIPT_DIR
BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
readonly BS_PROJECT_ROOT

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

SANDBOX=""
ORIG_PATH="${PATH}"
REAL_CHMOD="$(command -v chmod)"

fake_localectl() {
    cat > "${SANDBOX}/bin/localectl" <<'EOF'
#!/usr/bin/env bash
printf 'localectl %s\n' "$*" >> "${BS_TEST_CALLS}"
if [[ "${1:-}" == "status" ]]; then
    printf '   System Locale: LANG=en_US.UTF-8\n'
    printf '      X11 Layout: us,ru\n'
    printf '       X11 Model: pc105\n'
    printf '     X11 Variant: n/a\n'
    printf '     X11 Options: grp:alt_shift_toggle\n'
fi
exit 0
EOF
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/localectl"
    export BS_TEST_CALLS="${SANDBOX}/calls"
}

fake_tool() {
    local -r name="$1" body="$2"
    printf '#!/usr/bin/env bash\nprintf "%s %%s\\n" "$*" >> "%s/%s.calls"\n%s\n' \
        "${name}" "${SANDBOX}" "${name}" "${body}" > "${SANDBOX}/bin/${name}"
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/${name}"
}

sandbox_new() {
    SANDBOX="$(mktemp -d)"
    mkdir -p "${SANDBOX}/bin"
    # Never touch the real compositor from a unit test: the Hyprland backend is
    # covered by testkeyboardhyprlandunit.sh with a fake hyprctl / Не трогаем
    # настоящий композитор из юнит-теста: бэкенд Hyprland покрыт
    # testkeyboardhyprlandunit.sh с поддельным hyprctl
    export BS_KEYBOARD_NO_HYPRLAND=1
    : > "${SANDBOX}/calls"
    local tool real
    for tool in bash sh cat cp mv rm mkdir chmod grep sed head tail cut tr wc dirname basename mktemp date uname id ls readlink stat awk touch sort env tput ln sleep find; do
        real="$(PATH="${ORIG_PATH}" command -v "${tool}" 2>/dev/null)" || continue
        ln -sf "${real}" "${SANDBOX}/bin/${tool}"
    done
    export PATH="${SANDBOX}/bin"
}

sandbox_drop() {
    export PATH="${ORIG_PATH}"
    rm -rf "${SANDBOX:?}"
}

load "lib/system/keyboard"

main() {
    print_header "keyboard apply/current Unit Tests / Юнит-тесты apply/current"
    testframework::init

    local rc=0

    testframework::section "current: одно чтение / one status read"
    sandbox_new
    fake_localectl
    testframework::assert_equal \
        "us,ru|pc105||grp:alt_shift_toggle" \
        "$(system::keyboard::current)" \
        "current returns four pipe-separated fields"
    testframework::assert_equal "1" "$(grep -c '^localectl status' "${BS_TEST_CALLS}")" \
        "current reads status once"

    testframework::section "apply persist: 2 localectl calls, console = first layout"
    : > "${BS_TEST_CALLS}"
    system::keyboard::apply "us,ru" "pc105" "" "grp:alt_shift_toggle" persist
    testframework::assert_equal "2" "$(grep -c '^localectl' "${BS_TEST_CALLS}")" \
        "apply makes exactly two localectl calls (no extra status)"
    testframework::assert_command \
        "grep -qF 'localectl set-keymap us' '${BS_TEST_CALLS}'" \
        "console keymap gets the first layout only"
    testframework::assert_command \
        "grep -qF 'localectl set-x11-keymap us,ru pc105  grp:alt_shift_toggle' '${BS_TEST_CALLS}'" \
        "X11 gets the full layout list"

    testframework::section "apply now: live setxkbmap + loadkeys, no persistent write"
    fake_tool setxkbmap 'exit 0'
    fake_tool loadkeys 'exit 0'
    : > "${BS_TEST_CALLS}"
    system::keyboard::apply "us,ru" "pc105" "" "grp:alt_shift_toggle" now
    testframework::assert_equal "0" "$(grep -c '^localectl' "${BS_TEST_CALLS}")" \
        "now mode does not touch localectl"
    testframework::assert_command \
        "grep -qF 'setxkbmap -layout us,ru -model pc105 -option grp:alt_shift_toggle' '${SANDBOX}/setxkbmap.calls'" \
        "setxkbmap gets layouts and options"
    testframework::assert_command \
        "grep -qF 'loadkeys us' '${SANDBOX}/loadkeys.calls'" \
        "loadkeys gets the first layout"

    testframework::section "apply both: persist + live / сохранение и сессия"
    : > "${BS_TEST_CALLS}"
    : > "${SANDBOX}/setxkbmap.calls"
    : > "${SANDBOX}/loadkeys.calls"
    system::keyboard::apply "us,ru" "pc105" "" "grp:alt_shift_toggle" both
    testframework::assert_equal "2" "$(grep -c '^localectl' "${BS_TEST_CALLS}")" \
        "both persists via localectl"
    testframework::assert_equal "1" "$(grep -c . "${SANDBOX}/setxkbmap.calls")" \
        "both also applies live"

    testframework::section "validation / проверки"
    rc=0; system::keyboard::apply "us ru" "pc105" "" "" persist >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "space in layout rejected"
    rc=0; system::keyboard::apply "us,ru" "pc105" "" "" bogus >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "unknown mode rejected"
    rc=0; system::keyboard::apply "us,ru" "pc105" "" "" persist >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "valid apply succeeds"

    testframework::section "current: запасной setxkbmap / setxkbmap fallback"
    sandbox_drop
    sandbox_new
    fake_tool setxkbmap 'if [[ "${1:-}" == "-query" ]]; then
    printf "rules:      evdev\n"
    printf "model:      pc105\n"
    printf "layout:     us,ru\n"
    printf "variant:    \n"
    printf "options:    grp:win_space_toggle\n"
fi
exit 0'
    testframework::assert_equal \
        "us,ru|pc105||grp:win_space_toggle" \
        "$(system::keyboard::current)" \
        "current falls back to setxkbmap -query"

    testframework::section "apply persist: без localectl — live fallback / no backend"
    fake_tool loadkeys 'exit 0'
    : > "${SANDBOX}/setxkbmap.calls"
    : > "${SANDBOX}/loadkeys.calls"
    rc=0
    system::keyboard::apply "us" "pc105" "" "" persist >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "persist falls back to a live apply"
    testframework::assert_command \
        "grep -qF 'setxkbmap -layout us -model pc105' '${SANDBOX}/setxkbmap.calls'" \
        "fallback used setxkbmap"
    testframework::assert_command \
        "grep -qF 'loadkeys us' '${SANDBOX}/loadkeys.calls'" \
        "fallback also changed the console (not loadkeys-only)"

    testframework::section "apply persist: localectl падает — live fallback / broken backend"
    sandbox_drop
    sandbox_new
    cat > "${SANDBOX}/bin/localectl" <<'EOF'
#!/usr/bin/env bash
printf 'localectl %s\n' "$*" >> "${BS_TEST_CALLS}"
if [[ "${1:-}" == "status" ]]; then
    printf '      X11 Layout: us\n'
    exit 0
fi
exit 1
EOF
    chmod +x "${SANDBOX}/bin/localectl"
    export BS_TEST_CALLS="${SANDBOX}/calls"
    fake_tool setxkbmap 'exit 0'
    fake_tool loadkeys 'exit 0'
    : > "${SANDBOX}/setxkbmap.calls"
    : > "${SANDBOX}/loadkeys.calls"
    rc=0
    system::keyboard::apply "us,ru" "pc105" "" "grp:alt_shift_toggle" persist >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "a failing localectl does not abort the whole apply"
    testframework::assert_command \
        "grep -qF 'setxkbmap -layout us,ru' '${SANDBOX}/setxkbmap.calls'" \
        "X11 is still applied live"
    testframework::assert_command \
        "grep -qF 'loadkeys us' '${SANDBOX}/loadkeys.calls'" \
        "console is still applied live"

    testframework::section "presets / готовые наборы"
    local presets
    presets="$(system::keyboard::presets)"
    testframework::assert_equal "6" "$(grep -c . <<< "${presets}")" "six presets"
    testframework::assert_command \
        "grep -q $'^us_ru_alt\\ten+ru · Alt+Shift\\tus,ru\\t\\tgrp:alt_shift_toggle$' <<< \"\$(system::keyboard::presets)\"" \
        "us+ru Alt+Shift preset is complete"
    testframework::assert_command \
        "grep -q $'^dvorak\\tDvorak (US)\\tus\\tdvorak\\t$' <<< \"\$(system::keyboard::presets)\"" \
        "dvorak preset is complete"

    sandbox_drop
    testframework::summary
}

main "$@"
