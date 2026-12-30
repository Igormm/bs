#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testwireguardwizardunit.sh — unit tests for examples/wireguard_wizard.sh
# tests/unit/testwireguardwizardunit.sh — модульные тесты examples/wireguard_wizard.sh

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

SANDBOX=""
ORIG_PATH="${PATH}"

sandbox_new() {
    SANDBOX="$(mktemp -d)"
    mkdir -p "${SANDBOX}/bin" "${SANDBOX}/tmp" \
        "${SANDBOX}/etc/wireguard/keys" "${SANDBOX}/backups"

    # Фейковый wg: show <iface> dump — две пировские строки (табы),
    # show <iface> — up только для FAKE_WG_UP, иначе rc 1.
    # Fake wg: show <iface> dump — two peer rows (tabs),
    # show <iface> — up only for FAKE_WG_UP, otherwise rc 1.
    cat > "${SANDBOX}/bin/wg" <<'EOF'
#!/bin/bash
if [[ "${1-}" == "show" ]]; then
    iface="${2-}"
    if [[ "${3-}" == "dump" ]]; then
        [[ "${iface}" == "${FAKE_WG_UP:-}" ]] || exit 1
        printf 'public-key\tpreshared-key\tendpoint\tallowed-ips\tlatest-handshake\treceived\ttransmitted\tpersistent-keepalive\tfwmark\n'
        printf '%s\t(none)\t192.0.2.10:51820\t10.66.0.2/32\t%s\t1048576\t2097152\t25\toff\n' \
            "${FAKE_PEER1:-FAKEPEER1KEYAAAABASE64AAAAAAAAAAAAAAAAAAAAAAAA=}" \
            "${FAKE_HS1:-$(( $(date +%s) - 60 ))}"
        printf '%s\t(none)\t\t10.66.0.3/32\t0\t0\t0\t0\toff\n' \
            "${FAKE_PEER2:-FAKEPEER2KEYBBBBBASE64BBBBBBBBBBBBBBBBBBBBBBBB=}"
        exit 0
    fi
    [[ "${iface}" == "${FAKE_WG_UP:-}" ]] && exit 0
    exit 1
fi
exit 1
EOF
    chmod +x "${SANDBOX}/bin/wg"

    # Фейковый systemctl: is-enabled wg-quick@<x> → FAKE_AUTOSTART.
    # Fake systemctl: is-enabled wg-quick@<x> → FAKE_AUTOSTART.
    cat > "${SANDBOX}/bin/systemctl" <<'EOF'
#!/bin/bash
if [[ "${1-}" == "is-enabled" && "${2-}" == wg-quick@* ]]; then
    printf '%s\n' "${FAKE_AUTOSTART:-disabled}"
    exit 0
fi
exit 1
EOF
    chmod +x "${SANDBOX}/bin/systemctl"

    export PATH="${SANDBOX}/bin:${ORIG_PATH}"
    export TMPDIR="${SANDBOX}/tmp"
    # Каталоги модуля — через env-хуки ДО загрузки визарда (readonly в модуле).
    # Module directories — via env hooks BEFORE the wizard loads (readonly).
    export BS_WIREGUARD_CONFIG_DIR="${SANDBOX}/etc/wireguard"
    export BS_WIREGUARD_BACKUP_DIR="${SANDBOX}/backups"
    export FAKE_WG_UP=""
    export FAKE_HS1=""
    export FAKE_AUTOSTART="disabled"
}

sandbox_drop() {
    export PATH="${ORIG_PATH}"
    rm -rf "${SANDBOX:?}"
}

load_wizard() {
    unset BASH_EXECUTION_STRING
    # shellcheck source=/dev/null
    source "${BS_PROJECT_ROOT}/examples/wireguard_wizard.sh"
}

main() {
    print_header "WireGuard wizard unit tests / Модульные тесты визарда WireGuard"
    testframework::init
    sandbox_new

    testframework::section "parse and help / разбор аргументов и справка"
    load_wizard
    testframework::assert_equal "" "${WGV_MODE}" "source does not run main"
    testframework::assert_equal "3" "$(wgv::parse_args --help; printf '%s' "$?")" "help returns 3"
    testframework::assert_equal "2" "$(wgv::parse_args --mode bad; printf '%s' "$?")" "bad mode returns 2"
    testframework::assert_equal "2" "$(wgv::parse_args --mode; printf '%s' "$?")" "missing mode value"
    testframework::assert_equal "2" "$(wgv::parse_args --bogus; printf '%s' "$?")" "unknown option returns 2"
    WGV_MODE="" WGV_IFACE="" WGV_PORT="" WGV_DRY_RUN=0 WGV_VERBOSE=0
    wgv::parse_args --mode server --iface wg9 --port 51999 --dry-run --verbose
    testframework::assert_equal "server" "${WGV_MODE}" "mode parsed"
    testframework::assert_equal "wg9" "${WGV_IFACE}" "iface parsed"
    testframework::assert_equal "51999" "${WGV_PORT}" "port parsed"
    testframework::assert_equal "1" "${WGV_DRY_RUN}" "dry-run flag"
    testframework::assert_equal "1" "${WGV_VERBOSE}" "verbose flag"
    WGV_DRY_RUN=0 WGV_VERBOSE=0
    wgv::parse_args --monitor --monitor-interval 7
    testframework::assert_equal "1" "${WGV_MONITOR}" "monitor flag parsed"
    testframework::assert_equal "7" "${WGV_MONITOR_INTERVAL}" "monitor interval parsed"
    testframework::assert_equal "2" "$(wgv::parse_args --monitor-interval abc; printf '%s' "$?")" "bad monitor interval rejected"
    testframework::assert_equal "2" "$(wgv::parse_args --monitor-interval 0; printf '%s' "$?")" "zero monitor interval rejected"
    WGV_MONITOR=0 WGV_MONITOR_INTERVAL=5
    testframework::assert_command "wgv::help | grep -qF -- '--monitor'" "help mentions monitor"
    testframework::assert_command "wgv::help | grep -qF 'read-only'" "help marks monitor read-only"

    testframework::section "validators / валидаторы"
    testframework::assert_command "wgv::valid_iface wg0" "iface wg0 valid"
    testframework::assert_command "wgv::valid_iface wg-quick0" "iface with dash valid"
    testframework::assert_false "( wgv::valid_iface 'bad iface!' ) >/dev/null 2>&1" "iface with space rejected"
    testframework::assert_false "( wgv::valid_iface abcdefghijklmnop ) >/dev/null 2>&1" "16-char iface rejected"
    testframework::assert_command "wgv::valid_port 51820" "port 51820 valid"
    testframework::assert_command "wgv::valid_port 65535" "port 65535 valid"
    testframework::assert_false "( wgv::valid_port 0 ) >/dev/null 2>&1" "port 0 rejected"
    testframework::assert_false "( wgv::valid_port 65536 ) >/dev/null 2>&1" "port 65536 rejected"
    testframework::assert_false "( wgv::valid_port abc ) >/dev/null 2>&1" "port abc rejected"
    testframework::assert_command "wgv::valid_cidr 10.66.0.1/24" "cidr valid"
    testframework::assert_false "( wgv::valid_cidr 10.66.0.256/24 ) >/dev/null 2>&1" "cidr octet 256 rejected"
    testframework::assert_false "( wgv::valid_cidr 10.66.0.1/33 ) >/dev/null 2>&1" "cidr prefix 33 rejected"
    testframework::assert_false "( wgv::valid_cidr abc ) >/dev/null 2>&1" "cidr garbage rejected"
    testframework::assert_command "wgv::valid_pubkey AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" "44-char pubkey valid"
    testframework::assert_false "( wgv::valid_pubkey short ) >/dev/null 2>&1" "short pubkey rejected"

    testframework::section "main help does not start a log / help не создаёт журнал"
    local log="${TMPDIR}/wireguard_wizard.log"
    rm -f "${log}"
    local rc=0
    ( wgv::main --help ) >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "main --help exits 0"
    testframework::assert_true "! -e '${log}'" "help creates no log"
    rc=0
    ( wgv::main --mode bad ) >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "2" "${rc}" "main bad mode exits 2"
    testframework::assert_true "! -e '${log}'" "bad args create no log"

    testframework::section "monitor collect on empty state / сбор монитора на пустом состоянии"
    wgv::monitor_collect
    testframework::assert_equal "0" "$?" "collect succeeds on empty state"
    local mon_lines
    mon_lines="$(printf '%s\n' "${WGV_MONITOR_LINES[@]}")"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'WIREGUARD'" "header collected"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'read-only'" "read-only note collected"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'инструменты / tools'" "tools section collected"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'нет / missing'" "missing dirs reported"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'интерфейсов нет / no interfaces'" "no-interfaces note collected"

    testframework::section "monitor collect with interfaces and peers / сбор с интерфейсом и пирами"
    local conf="${BS_WIREGUARD_CONFIG_DIR}/wg9.conf"
    printf '[Interface]\nAddress = 10.66.0.1/24\nListenPort = 51820\nPrivateKey = SUPER-SECRET-PRIVATE-KEY-MATERIAL\n' > "${conf}"
    chmod 600 "${conf}"
    printf '%s' 'FAKEPUBKEYSERVER1111111111111111111111111111=' > "${WIREGUARD_KEY_DIR}/wg9_public.key"
    chmod 644 "${WIREGUARD_KEY_DIR}/wg9_public.key"
    export FAKE_WG_UP="wg9"
    export FAKE_AUTOSTART="enabled"
    wgv::monitor_collect
    mon_lines="$(printf '%s\n' "${WGV_MONITOR_LINES[@]}")"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'wg9 · режим / mode 600'" "interface header with mode"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF '10.66.0.1/24'" "address parsed from config"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF '51820'" "port parsed from config"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'FAKEPUBKEYSERV'" "server public key shown"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'статус / status: поднят'" "up status parsed from fake wg"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'FAKEPEER1K…'" "peer 1 short key shown"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF '10.66.0.2/32'" "peer allowed ips shown"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF '1MiB'" "peer rx bytes formatted"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF '2MiB'" "peer tx bytes formatted"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF '●'" "fresh handshake dot drawn"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'никогда / never'" "zero handshake shown as never"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'autostart: включён'" "autostart parsed from fake systemctl"
    testframework::assert_command "! printf '%s' '${mon_lines}' | grep -qF 'SUPER-SECRET-PRIVATE-KEY-MATERIAL'" "private key never collected"

    testframework::section "monitor render is read-only and secret-free / рендер только читает и не печатает секретов"
    local client_conf="${BS_WIREGUARD_CONFIG_DIR}/phone_client.conf"
    printf '[Interface]\nPrivateKey = SUPER-SECRET-CLIENT-KEY-MATERIAL\n' > "${client_conf}"
    chmod 600 "${client_conf}"
    wgv::monitor_collect
    local mon_out=""
    mon_out="$( wgv::monitor_render 2>&1 )" || true
    testframework::assert_command "printf '%s' '${mon_out}' | grep -qF 'phone_client.conf'" "client config listed"
    testframework::assert_command "printf '%s' '${mon_out}' | grep -qF 'mode 600'" "client config mode shown"
    testframework::assert_command "! printf '%s' '${mon_out}' | grep -qF 'SUPER-SECRET-CLIENT-KEY-MATERIAL'" "render never prints client private key"
    testframework::assert_command "! printf '%s' '${mon_out}' | grep -qF 'SUPER-SECRET-PRIVATE-KEY-MATERIAL'" "render never prints server private key"
    chmod 644 "${client_conf}"
    wgv::monitor_collect
    mon_lines="$(printf '%s\n' "${WGV_MONITOR_LINES[@]}")"
    testframework::assert_command "printf '%s' '${mon_lines}' | grep -qF 'секрет читается не только владельцем'" "loose client config mode warned"
    chmod 600 "${client_conf}"

    testframework::section "monitor emit prefixes / префиксы отрисовки"
    testframework::assert_command "wgv::monitor_emit '++ ok' 0 | grep -q '●'" "++ emits dot"
    testframework::assert_command "wgv::monitor_emit '!! bad' 0 | grep -q '✗'" "!! emits cross"
    testframework::assert_command "wgv::monitor_emit '@@ warn' 0 | grep -q '▲'" "@@ emits triangle"
    testframework::assert_command "wgv::monitor_emit '## head' 0 | grep -q '▐'" "## emits bar"

    testframework::section "monitor one-shot on non-TTY / разовый дамп не в TTY"
    local mon_rc=0
    mon_out="$( wgv::monitor_main 2>&1 )" || mon_rc=$?
    testframework::assert_equal "0" "${mon_rc}" "monitor_main exits 0 without a TTY"
    testframework::assert_command "printf '%s' '${mon_out}' | grep -qF 'WIREGUARD'" "one-shot dump printed"

    sandbox_drop
    testframework::summary
}

main "$@"