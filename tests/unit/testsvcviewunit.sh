#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testsvcviewunit.sh — decode/collect/CLI tests for examples/svcview.sh
# tests/unit/testsvcviewunit.sh — тесты расшифровки/сбора/CLI для examples/svcview.sh

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"
# `bs run` defaults BS_ROOT to the installed bs copy; the example's
# `load "lib/tui/tui"` must observe in-repo code. Override.
export BS_ROOT="${BS_PROJECT_ROOT}"

# Manual source: svcview::main must NOT run (bs::is_main is false here).
source "${BS_PROJECT_ROOT}/examples/svcview.sh"

# ── fake bin farm ────────────────────────────────────────────────────────
# Hermetic systemctl/ss mocks: fixed list-units/show output and fixed ss
# output (listening with and without a process field, one established).
# Герметичные моки systemctl/ss: фиксированные выводы list-units/show и ss.
setup_farm() {
    FARM_DIR="$(mktemp -d)"
    mkdir -p "${FARM_DIR}/bin"
    cat > "${FARM_DIR}/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
    list-units)
        printf 'sshd.service loaded active running OpenBSD Secure shell server\n'
        printf 'cron.service loaded active running Regular background program processing daemon\n'
        printf 'foo.service not-found inactive dead foo.service\n'
        ;;
    show)
        case "$2" in
            ssh.service)
                printf 'Id=ssh.service\n'
                printf 'Description=OpenBSD Secure shell server\n'
                printf 'LoadState=loaded\n'
                printf 'ActiveState=active\n'
                printf 'SubState=running\n'
                printf 'UnitFileState=enabled\n'
                printf 'MainPID=1234\n'
                printf 'BogusKey=must-not-appear\n'
                ;;
            gone.service) exit 1 ;;
            *) ;; # unknown unit: empty output → НЕТ ЮНИТА / no unit
        esac
        ;;
esac
MOCK
    cat > "${FARM_DIR}/bin/ss" <<'MOCK'
#!/usr/bin/env bash
if [[ "$1" == "-Htlnp" ]]; then
    # слушающие: State Recv-Q Send-Q Local Peer [Process] / listening cols
    printf 'LISTEN 0 4096 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=999,fd=3))\n'
    printf 'LISTEN 0 511 127.0.0.53:53 0.0.0.0:* \n'
elif [[ "$1" == "-Htnp" && "$2" == "state" ]]; then
    # установленные: Recv-Q Send-Q Local Peer [Process] (без State) / estab cols
    printf '0 0 10.0.0.2:22 10.0.0.5:51000 users:(("sshd",pid=1000,fd=4))\n'
fi
MOCK
    chmod +x "${FARM_DIR}/bin/"*
    FARM_PREV_PATH="${PATH}"
    export PATH="${FARM_DIR}/bin:${PATH}"
}

teardown_farm() {
    export PATH="${FARM_PREV_PATH}"
    rm -rf "${FARM_DIR}"
}

main() {
    print_header "Svcview Unit Tests / Тесты svcview"
    testframework::init

    testframework::section "decode_unit_state / расшифровка состояний юнитов"
    testframework::assert_equal "работает / running" "$(svcview::decode_unit_state active)" "active decodes"
    testframework::assert_equal "работает / running" "$(svcview::decode_unit_state running)" "running decodes"
    testframework::assert_equal "остановлен / stopped" "$(svcview::decode_unit_state dead)" "dead decodes"
    testframework::assert_equal "ошибка / failed" "$(svcview::decode_unit_state failed)" "failed decodes"
    testframework::assert_equal "не найден / not-found" "$(svcview::decode_unit_state not-found)" "not-found decodes"
    testframework::assert_equal "" "$(svcview::decode_unit_state "")" "empty state decodes to empty"
    testframework::assert_equal "weird-state" "$(svcview::decode_unit_state weird-state)" "unknown state passes through"

    testframework::section "decode_tcp_state / расшифровка состояний ss"
    testframework::assert_equal "установлено / estab" "$(svcview::decode_tcp_state ESTAB)" "ESTAB decodes"
    testframework::assert_equal "слушает / listen" "$(svcview::decode_tcp_state LISTEN)" "LISTEN decodes"
    testframework::assert_equal "хвост / time-wait" "$(svcview::decode_tcp_state TIME-WAIT)" "TIME-WAIT decodes"
    testframework::assert_equal "???" "$(svcview::decode_tcp_state "???")" "unknown tcp state passes through"

    testframework::section "port_label / подпись известных портов"
    testframework::assert_equal "ssh" "$(svcview::port_label 22)" "22 → ssh"
    testframework::assert_equal "https" "$(svcview::port_label 443)" "443 → https"
    testframework::assert_equal "dns" "$(svcview::port_label 53)" "53 → dns"
    testframework::assert_equal "" "$(svcview::port_label 9999)" "unknown port → empty"
    testframework::assert_equal "" "$(svcview::port_label "")" "empty port → empty"

    testframework::section "fmt_line / человекочитаемая строка"
    local line
    line="$(svcview::fmt_line "sshd.service|active|running|OpenBSD ssh" "svc")"
    testframework::assert_true "'${line}' == *'sshd.service'*" "svc line has unit"
    testframework::assert_true "'${line}' == *'работает / running'*" "svc line has decoded state"
    line="$(svcview::fmt_line "0.0.0.0:22|LISTEN|sshd" "conn")"
    testframework::assert_true "'${line}' == *'0.0.0.0:22'*" "conn line has peer"
    testframework::assert_true "'${line}' == *'слушает / listen'*" "conn line has decoded state"
    testframework::assert_true "'${line}' == *'sshd'*" "conn line has process"

    setup_farm
    # Hermetic farm is active from here on. / Дальше работает герметичная ферма.

    testframework::section "collect_services / сбор сервисов"
    local out rc
    out="$(svcview::collect_services "")"
    rc=$?
    testframework::assert_equal "0" "${rc}" "collect_services rc=0"
    testframework::assert_true "'${out}' == *'sshd.service|active|running|OpenBSD Secure shell server'*" "svc row: unit|active|sub|desc"
    testframework::assert_true "'${out}' == *'Regular background program processing daemon'*" "multi-word description kept intact"
    testframework::assert_command "! printf '%s' \"\${out}\" | grep -q 'foo.service'" "not-found unit hidden without --all"
    out="$(svcview::collect_services "--all")"
    testframework::assert_command "printf '%s' \"\$(svcview::collect_services --all)\" | grep -q 'foo.service|inactive|dead'" "not-found unit kept with --all"

    testframework::section "collect_connections / сбор подключений"
    out="$(svcview::collect_connections)"
    testframework::assert_true "'${out}' == *'0.0.0.0:22|LISTEN|sshd'*" "listening row: peer|LISTEN|process from ss field"
    testframework::assert_true "'${out}' == *'127.0.0.53:53|LISTEN|dns'*" "process-less listening row falls back to port label"
    testframework::assert_true "'${out}' == *'10.0.0.5:51000|ESTAB|sshd'*" "established row: peer|ESTAB|process"

    testframework::section "collect_show / детали юнита"
    out="$(svcview::collect_show "ssh.service")"
    testframework::assert_true "'${out}' == *'Id=ssh.service'*" "show: Id kept"
    testframework::assert_true "'${out}' == *'ActiveState=active'*" "show: ActiveState kept"
    testframework::assert_command "! printf '%s' \"\$(svcview::collect_show ssh.service)\" | grep -q BogusKey" "show: non-curated keys filtered out"
    rc=0
    out="$(svcview::collect_show "" 2>/dev/null)" || rc=$?
    testframework::assert_equal "1" "${rc}" "show: empty unit rc=1"
    testframework::assert_equal "НЕТ ЮНИТА|no unit" "${out}" "show: empty unit reports no unit"
    rc=0
    out="$(svcview::collect_show "gone.service" 2>/dev/null)" || rc=$?
    testframework::assert_equal "1" "${rc}" "show: failing systemctl rc=1"
    testframework::assert_equal "НЕТ ЮНИТА|no unit" "${out}" "show: failing systemctl reports no unit"

    testframework::section "cmd_services / CLI-список сервисов"
    out="$(svcview::cmd_services "")"
    testframework::assert_true "'${out}' == *'Сервисы (systemctl) / services'*" "services: header printed"
    testframework::assert_true "'${out}' == *'sshd.service'*" "services: unit listed"
    testframework::assert_true "'${out}' == *'работает / running'*" "services: state decoded"
    testframework::assert_true "'${out}' == *'остановлен'*" "services: not-found unit shown via --all, decoded"
    out="$(svcview::cmd_services "cron")"
    testframework::assert_command "printf '%s' \"\$(svcview::cmd_services cron)\" | grep -q 'cron.service'" "services: pattern keeps matching row"
    testframework::assert_command "! printf '%s' \"\$(svcview::cmd_services cron)\" | grep -q 'sshd.service'" "services: pattern drops other rows"

    testframework::section "cmd_connections / CLI-подключения"
    out="$(svcview::cmd_connections)"
    testframework::assert_true "'${out}' == *'Установлено / established'*" "connections: established section"
    testframework::assert_true "'${out}' == *'Слушает / listening'*" "connections: listening section"
    testframework::assert_true "'${out}' == *'10.0.0.5:51000'*" "connections: established peer listed"
    testframework::assert_true "'${out}' == *'0.0.0.0:22'*" "connections: listening peer listed"
    testframework::assert_true "'${out}' == *'установлено / estab'*" "connections: tcp state decoded"

    testframework::section "cmd_show / CLI-детали юнита"
    out="$(svcview::cmd_show "ssh.service")"
    testframework::assert_true "'${out}' == *'Юнит / unit: ssh.service'*" "show cmd: header with unit"
    testframework::assert_true "'${out}' == *'MainPID'*" "show cmd: curated key printed"
    testframework::assert_command "! printf '%s' \"\$(svcview::cmd_show ssh.service)\" | grep -q BogusKey" "show cmd: non-curated key absent"

    testframework::section "tui refresh / обновление TUI-данных"
    SVCVIEW_ALL=0
    SVCVIEW_SELECT=0
    SVCVIEW_VIEW=0
    SVCVIEW_SVCS=()
    SVCVIEW_CONNS=()
    svcview::tui::refresh
    testframework::assert_equal "2" "${#SVCVIEW_SVCS[@]}" "refresh: services loaded (not-found hidden)"
    testframework::assert_equal "3" "${#SVCVIEW_CONNS[@]}" "refresh: connections loaded"
    testframework::assert_equal "2" "$(svcview::tui::list_len)" "list_len: services view"
    SVCVIEW_VIEW=1
    testframework::assert_equal "3" "$(svcview::tui::list_len)" "list_len: connections view"
    SVCVIEW_VIEW=0
    # selection beyond the new list length is clamped, not left dangling
    # выбор за пределами списка усекается, а не остаётся висячим
    SVCVIEW_SELECT=99
    svcview::tui::refresh
    testframework::assert_equal "0" "${SVCVIEW_SELECT}" "refresh: out-of-range selection clamped to 0"

    teardown_farm

    testframework::section "degradation / деградация без systemctl и ss"
    # PATH narrowed to a dir with only a bash symlink: neither systemctl nor
    # ss resolves; every collector and cmd must degrade honestly, rc=0.
    # PATH сужен до каталога с одним симлинком bash: ни systemctl, ни ss не
    # находятся; каждый коллектор и команда честно деградируют, rc=0.
    local dbin
    dbin="$(mktemp -d)"
    mkdir -p "${dbin}"
    ln -s "$(command -v bash)" "${dbin}/bash"
    local prev_path_noss="${PATH}"
    export PATH="${dbin}"
    rc=0
    out="$(svcview::collect_services "" 2>/dev/null)" || rc=$?
    testframework::assert_equal "0" "${rc}" "no systemctl: collect rc=0"
    testframework::assert_equal "НЕТ SYSTEMCTL|no systemctl" "${out}" "no systemctl: collect marker"
    rc=0
    out="$(svcview::collect_connections 2>/dev/null)" || rc=$?
    testframework::assert_equal "0" "${rc}" "no ss: collect rc=0"
    testframework::assert_equal "НЕТ SS|no ss" "${out}" "no ss: collect marker"
    out="$(svcview::cmd_services "" 2>/dev/null)"
    testframework::assert_true "'${out}' == *'нет данных: systemctl недоступен'*" "no systemctl: cmd_services honest note"
    out="$(svcview::cmd_connections 2>/dev/null)"
    testframework::assert_true "'${out}' == *'ss недоступен'*" "no ss: cmd_connections honest note"
    out="$(svcview::cmd_show "ssh.service" 2>/dev/null)"
    testframework::assert_true "'${out}' == *'systemctl недоступен'*" "no systemctl: cmd_show honest note"
    # TUI refresh must survive a missing-tools host without crashing
    # (errexit-safe) and leave empty lists.
    # TUI-refresh переживает хост без инструментов без падения (errexit-safe).
    SVCVIEW_ALL=0
    SVCVIEW_SELECT=0
    SVCVIEW_SVCS=()
    SVCVIEW_CONNS=()
    svcview::tui::refresh
    testframework::assert_equal "0" "${#SVCVIEW_SVCS[@]}" "no systemctl: refresh leaves empty svc list"
    testframework::assert_equal "0" "${#SVCVIEW_CONNS[@]}" "no ss: refresh leaves empty conn list"
    export PATH="${prev_path_noss}"
    rm -rf "${dbin}"

    testframework::section "main dispatch / диспетчер команд"
    rc=0
    out="$(svcview::main "bogus-command" 2>/dev/null)" || rc=$?
    testframework::assert_equal "2" "${rc}" "unknown command rc=2"
    out="$(svcview::main "help")"
    testframework::assert_true "'${out}' == *'Использование / usage'*" "help prints usage"

    testframework::summary
}

main "$@"