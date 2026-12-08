#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testkeyboardhyprlandunit.sh — Hyprland backend of lib/system/keyboard
# tests/unit/testkeyboardhyprlandunit.sh — бэкенд Hyprland в lib/system/keyboard
#
# Проверяет определение сессии и конфига, чтение живых опций, живую смену через
# keyword (legacy) и eval (Lua), откат при несовпадении readback, сохранение в
# hyprland.conf/hyprland.lua с резервной копией и apply без localectl/setxkbmap.
# Все вызовы hyprctl подменены: настоящий композитор не трогается.
# Covers session/config detection, live option reads, live apply through keyword
# (legacy) and eval (Lua), readback mismatch, saving into hyprland.conf and
# hyprland.lua with a backup, and apply with no localectl/setxkbmap at all.
# Every hyprctl call is faked: the real compositor is never touched.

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

# Stateful hyprctl: keyword writes the option files, getoption reads them back,
# eval parses the kb_* assignments out of the Lua chunk / hyprctl с состоянием:
# keyword пишет файлы опций, getoption читает их, eval разбирает присваивания
# kb_* из Lua-куска
fake_hyprctl() {
    cat > "${SANDBOX}/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
printf 'hyprctl %s\n' "$*" >> "${BS_TEST_CALLS}"
state="${BS_TEST_HYPR_STATE}"
case "${1:-}" in
    getoption)
        opt="${2#input:}"
        val=""
        [[ -f "${state}.${opt}" ]] && val="$(cat "${state}.${opt}")"
        printf 'str: %s\nset: true\n' "${val}"
        ;;
    keyword)
        if [[ "${BS_TEST_HYPR_PARSER:-conf}" == "lua" ]]; then
            printf "keyword can't work with non-legacy parsers. Use eval.\n"
            exit 0
        fi
        opt="${2#input:}"
        printf '%s' "${3:-}" > "${state}.${opt}"
        printf 'ok\n'
        ;;
    eval)
        chunk="${2:-}"
        for opt in kb_layout kb_model kb_variant kb_options; do
            if [[ "${chunk}" == *"${opt}"* ]]; then
                v="$(printf '%s' "${chunk}" | sed -n "s/.*${opt} = \"\([^\"]*\)\".*/\1/p")"
                printf '%s' "${v}" > "${state}.${opt}"
            fi
        done
        printf 'ok\n'
        ;;
    reload)
        printf 'ok\n'
        ;;
esac
exit 0
EOF
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/hyprctl"
}

sandbox_new() {
    sandbox_drop_quiet
    SANDBOX="$(mktemp -d)"
    mkdir -p "${SANDBOX}/bin" "${SANDBOX}/xdg/hypr"
    : > "${SANDBOX}/calls"
    local tool real
    for tool in bash sh cat cp mv rm mkdir chmod grep sed head tail cut tr wc dirname basename mktemp date uname id ls readlink stat awk touch sort env tput ln sleep find; do
        real="$(PATH="${ORIG_PATH}" command -v "${tool}" 2>/dev/null)" || continue
        ln -sf "${real}" "${SANDBOX}/bin/${tool}"
    done
    export PATH="${SANDBOX}/bin"
    export BS_TEST_CALLS="${SANDBOX}/calls"
    export BS_TEST_HYPR_STATE="${SANDBOX}/state"
    export BS_TEST_HYPR_PARSER="conf"
    export XDG_CONFIG_HOME="${SANDBOX}/xdg"
    export HYPRLAND_INSTANCE_SIGNATURE="unit-test"
    export XDG_CURRENT_DESKTOP="Hyprland"
    unset BS_KEYBOARD_NO_HYPRLAND || true
    fake_hyprctl
    printf 'us' > "${BS_TEST_HYPR_STATE}.kb_layout"
    printf 'pc105' > "${BS_TEST_HYPR_STATE}.kb_model"
    : > "${BS_TEST_HYPR_STATE}.kb_variant"
    : > "${BS_TEST_HYPR_STATE}.kb_options"
}

sandbox_drop_quiet() {
    export PATH="${ORIG_PATH}"
    if [[ -n "${SANDBOX}" && -d "${SANDBOX}" ]]; then rm -rf "${SANDBOX}"; fi
    SANDBOX=""
}

write_lua() {
    cat > "${XDG_CONFIG_HOME}/hypr/hyprland.lua" <<'EOF'
hl.config({
    input = {
        kb_layout  = "us",
        kb_variant = "",
        kb_model   = "",
        kb_options = "",
        kb_rules   = "",

        touchpad = {
            natural_scroll = false,
        },
    },
})

hl.config({
    misc = {
        disable_hyprland_logo = false,
    },
})
EOF
}

write_conf() {
    cat > "${XDG_CONFIG_HOME}/hypr/hyprland.conf" <<'EOF'
input {
    kb_layout = us
    kb_model = pc105
    touchpad {
        natural_scroll = true
    }
}

misc {
    kb_layout = should_not_change
}
EOF
}

load "lib/system/keyboard"

main() {
    print_header "keyboard Hyprland Unit Tests / Юнит-тесты бэкенда Hyprland"
    testframework::init

    local rc=0 out=""

    testframework::section "сессия и kill-switch / session detection"
    sandbox_new
    testframework::assert_command "system::keyboard::hyprland::session" "Hyprland session is detected"
    rc=0; ( export BS_KEYBOARD_NO_HYPRLAND=1; system::keyboard::hyprland::session ) || rc=$?
    testframework::assert_equal "1" "${rc}" "BS_KEYBOARD_NO_HYPRLAND=1 disables the backend"
    rc=0; ( unset HYPRLAND_INSTANCE_SIGNATURE; XDG_CURRENT_DESKTOP="KDE"; system::keyboard::hyprland::session ) || rc=$?
    testframework::assert_equal "1" "${rc}" "no Hyprland session, no backend"
    rm -f "${SANDBOX}/bin/hyprctl"
    testframework::assert_command "! system::keyboard::hyprland::session" "without hyprctl there is no live backend"

    testframework::section "поиск конфига / config file detection"
    sandbox_new
    rc=0; system::keyboard::hyprland::config_file || rc=$?
    testframework::assert_equal "1" "${rc}" "no config yet, nothing to save"
    write_lua
    testframework::assert_equal "${XDG_CONFIG_HOME}/hypr/hyprland.lua" \
        "$(system::keyboard::hyprland::config_file)" "Lua config is found"
    write_conf
    testframework::assert_equal "${XDG_CONFIG_HOME}/hypr/hyprland.conf" \
        "$(system::keyboard::hyprland::config_file)" "legacy config wins when both exist"

    testframework::section "current: живые значения / live values"
    sandbox_new
    printf 'us,ru' > "${BS_TEST_HYPR_STATE}.kb_layout"
    printf 'grp:alt_shift_toggle' > "${BS_TEST_HYPR_STATE}.kb_options"
    testframework::assert_equal "us,ru|pc105||grp:alt_shift_toggle" \
        "$(system::keyboard::hyprland::current)" "four pipe-separated fields from hyprctl"
    testframework::assert_equal "us,ru|pc105||grp:alt_shift_toggle" \
        "$(system::keyboard::current)" "system::keyboard::current prefers the compositor"

    testframework::section "live: legacy keyword"
    sandbox_new
    testframework::assert_command \
        "system::keyboard::hyprland::live 'us,ru' 'pc105' '' 'grp:alt_shift_toggle'" \
        "legacy live apply succeeds"
    testframework::assert_command \
        "grep -qF 'hyprctl keyword input:kb_options grp:alt_shift_toggle' '${BS_TEST_CALLS}'" \
        "options go through hyprctl keyword"
    testframework::assert_equal "0" "$(grep -c 'hyprctl eval' "${BS_TEST_CALLS}" || true)" \
        "legacy parser never uses eval"

    testframework::section "live: Lua eval"
    sandbox_new
    export BS_TEST_HYPR_PARSER="lua"
    testframework::assert_command \
        "system::keyboard::hyprland::live 'us,ru' 'pc105' '' 'grp:win_space_toggle'" \
        "Lua live apply succeeds"
    testframework::assert_command "grep -q 'hyprctl eval' '${BS_TEST_CALLS}'" \
        "Lua parser falls back to hyprctl eval"
    testframework::assert_equal "us,ru" "$(cat "${BS_TEST_HYPR_STATE}.kb_layout")" \
        "eval really set the layout"
    testframework::assert_equal "grp:win_space_toggle" "$(cat "${BS_TEST_HYPR_STATE}.kb_options")" \
        "eval really set the options"
    rc=0
    system::keyboard::hyprland::live 'us,ru' 'pc105' '' 'grp:caps_toggle"; os.execute("id")' >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "quotes in options are rejected, not interpolated"

    testframework::section "live: readback mismatch / раскладка не применилась"
    sandbox_new
    printf 'zz' > "${BS_TEST_HYPR_STATE}.kb_layout"
    rc=0; system::keyboard::hyprland::live 'us,ru' 'pc105' '' '' >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "matching readback returns success"
    cat > "${SANDBOX}/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    getoption) printf 'str: zz\nset: true\n' ;;
    *) printf 'ok\n' ;;
esac
exit 0
EOF
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/hyprctl"
    rc=0; system::keyboard::hyprland::live 'us,ru' 'pc105' '' '' >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "a silent compositor is reported as failure"

    testframework::section "persist: hyprland.lua"
    sandbox_new
    write_lua
    out="$(system::keyboard::hyprland::persist 'us,ru' 'pc105' '' 'grp:alt_shift_toggle')"
    testframework::assert_equal "${XDG_CONFIG_HOME}/hypr/hyprland.lua" "${out}" \
        "persist reports the written file"
    testframework::assert_command \
        "grep -qx '        kb_layout = \"us,ru\",' '${XDG_CONFIG_HOME}/hypr/hyprland.lua'" \
        "layout is rewritten inside the input block"
    testframework::assert_command \
        "grep -qx '        kb_options = \"grp:alt_shift_toggle\",' '${XDG_CONFIG_HOME}/hypr/hyprland.lua'" \
        "options are rewritten"
    testframework::assert_command \
        "grep -q 'kb_rules   = \"\",' '${XDG_CONFIG_HOME}/hypr/hyprland.lua'" \
        "neighbouring keys keep their formatting"
    testframework::assert_command \
        "grep -q 'natural_scroll = false' '${XDG_CONFIG_HOME}/hypr/hyprland.lua'" \
        "nested touchpad block survives"
    testframework::assert_command \
        "grep -q 'disable_hyprland_logo = false' '${XDG_CONFIG_HOME}/hypr/hyprland.lua'" \
        "the rest of the config survives"
    testframework::assert_file_exists "${XDG_CONFIG_HOME}/hypr/hyprland.lua.bs-backup"
    testframework::assert_command \
        "grep -q 'kb_layout  = \"us\",' '${XDG_CONFIG_HOME}/hypr/hyprland.lua.bs-backup'" \
        "the backup keeps the previous content"

    testframework::section "persist: hyprland.conf"
    sandbox_new
    write_conf
    system::keyboard::hyprland::persist 'us,ru,de' 'pc105' '' 'grp:caps_toggle' >/dev/null
    testframework::assert_command \
        "grep -qx '    kb_layout = us,ru,de' '${XDG_CONFIG_HOME}/hypr/hyprland.conf'" \
        "legacy layout is rewritten"
    testframework::assert_command \
        "grep -qx '    kb_variant = ' '${XDG_CONFIG_HOME}/hypr/hyprland.conf'" \
        "missing keys are inserted before the closing brace"
    testframework::assert_command \
        "grep -q 'kb_layout = should_not_change' '${XDG_CONFIG_HOME}/hypr/hyprland.conf'" \
        "kb_layout outside the input block is left alone"
    testframework::assert_command \
        "grep -q 'natural_scroll = true' '${XDG_CONFIG_HOME}/hypr/hyprland.conf'" \
        "nested touchpad block survives in legacy syntax too"

    testframework::section "persist: без конфига и без блока input"
    sandbox_new
    rc=0; system::keyboard::hyprland::persist 'us,ru' 'pc105' '' '' >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "no config file means an explicit failure"
    printf 'misc {\n    vfr = true\n}\n' > "${XDG_CONFIG_HOME}/hypr/hyprland.conf"
    system::keyboard::hyprland::persist 'us,ru' 'pc105' '' 'grp:alt_shift_toggle' >/dev/null
    testframework::assert_command \
        "grep -qx 'input {' '${XDG_CONFIG_HOME}/hypr/hyprland.conf'" \
        "a missing input block is appended"
    testframework::assert_command \
        "grep -q 'vfr = true' '${XDG_CONFIG_HOME}/hypr/hyprland.conf'" \
        "existing content is preserved when appending"

    testframework::section "apply: только Hyprland, без localectl/setxkbmap"
    sandbox_new
    write_lua
    testframework::assert_command \
        "system::keyboard::apply 'us,ru' 'pc105' '' 'grp:alt_shift_toggle' both" \
        "apply succeeds with the Hyprland backend alone"
    testframework::assert_command \
        "grep -qx '        kb_layout = \"us,ru\",' '${XDG_CONFIG_HOME}/hypr/hyprland.lua'" \
        "apply persists into the Lua config"
    testframework::assert_command "grep -q 'hyprctl keyword input:kb_layout us,ru' '${BS_TEST_CALLS}'" \
        "apply also switches the running session"
    rc=0; system::keyboard::apply 'us,ru' 'pc105' '' '' now >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "now mode needs no config file write"
    testframework::assert_equal "us,ru" "$(cat "${BS_TEST_HYPR_STATE}.kb_layout")" \
        "live state matches the requested layout"

    sandbox_drop_quiet
    testframework::summary
}

main "$@"
