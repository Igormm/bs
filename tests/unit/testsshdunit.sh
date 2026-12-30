#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testsshdunit.sh — Unit tests for lib/system/sshd
# tests/unit/testsshdunit.sh — Модульные тесты для lib/system/sshd

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"
# `bs run` uses BS_ROOT pointing at the *installed* copy of the framework
# by default; redirect loader to the working tree so tests see in-repo
# edits to lib/system/sshd.sh.
export BS_ROOT="${BS_PROJECT_ROOT}"

load "lib/system/sshd"

main() {
    print_header "SSHd Unit Tests / Модульные тесты sshd"
    testframework::init

    # Подставной systemctl: тесты не должны перезагружать настоящий sshd
    # (у root это реальный reload, у обычного пользователя — запрос polkit)
    # Fake systemctl: tests must not reload the real sshd (a real reload for
    # root, a polkit prompt for a regular user)
    local fake_bin
    fake_bin="$(mktemp -d)"
    printf '#!/bin/sh\nexit 0\n' > "${fake_bin}/systemctl"
    chmod +x "${fake_bin}/systemctl"
    export PATH="${fake_bin}:${PATH}"

    testframework::section "catalog shape / форма каталога"
    local name meta fields
    for name in "${SSHD_PARAM_ORDER[@]}"; do
        meta="${SSHD_PARAMS[$name]:-}"
        testframework::assert_true "-n '${meta}'" "meta present: ${name}"
        fields="$(awk -F'|' '{print NF}' <<< "${meta}")"
        testframework::assert_true "fields -ge 4" "${fields}>=4 fields: ${name}"
        testframework::assert_true "-n '${SSHD_TIPS[$name]:-}'" "tip present: ${name}"
        testframework::assert_command "LC_ALL=C grep -q '[^ -~]' <<< \"\${SSHD_TIPS[${name}]}\"" "tip non-ascii/cyrillic: ${name}"
    done

    testframework::section "param_list / список параметров"
    local count filtered
    count="$(sshd::param_list | wc -l)"
    testframework::assert_equal "${#SSHD_PARAM_ORDER[@]}" "${count}" "all params listed"
    filtered="$(sshd::param_list Network)"
    testframework::assert_true "-n '${filtered}'" "Network filter non-empty"
    testframework::assert_command "! printf '%s' '${filtered}' | grep -q 'Authentication'" "Network filter excludes others"

    testframework::section "param_type / param_desc"
    testframework::assert_equal "bool" "$(sshd::param_type PasswordAuthentication)" "bool type"
    testframework::assert_equal "port" "$(sshd::param_type Port)" "port type"
    local desc
    desc="$(sshd::param_desc PasswordAuthentication)"
    testframework::assert_equal "2" "$(printf '%s\n' "${desc}" | wc -l)" "desc is two lines"
    local rc=0; sshd::param_type no_such_param >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_ARGS}" "${rc}" "unknown param → invalid args"

    testframework::section "param_default / param_recommended"
    testframework::assert_equal "22" "$(sshd::param_default Port)" "Port default 22"
    testframework::assert_equal "no" "$(sshd::param_recommended PasswordAuthentication)" "pw recommended no"

    testframework::section "param_rule / правило валидации"
    testframework::assert_equal "port|||reject" "$(sshd::param_rule Port)" "Port rule verbatim"
    testframework::assert_equal "match|||reject" "$(sshd::param_rule Match)" "Match rule verbatim"
    testframework::assert_equal "" "$(sshd::param_rule NoSuchParam)" "unknown param → empty rule"
    # Каждый параметр каталога имеет корректное правило из 4 полей; Match живёт
    # только в SSHD_RULES (это строка критериев, а не запись SSHD_PARAMS).
    # Every catalog param carries a well-formed 4-field rule; Match lives in
    # SSHD_RULES only (it is a criteria line, not an SSHD_PARAMS entry).
    testframework::assert_equal "${#SSHD_PARAM_ORDER[@]}" "${#SSHD_PARAMS[@]}" "PARAMS keys == PARAM_ORDER size"
    local rp rfields
    for rp in "${!SSHD_PARAMS[@]}"; do
        rfields="$(sshd::param_rule "${rp}" | awk -F'|' '{print NF}')"
        testframework::assert_equal "4" "${rfields}" "rule has 4 fields: ${rp}"
    done

    testframework::section "validate / валидация значений"
    local vrc=0
    sshd::validate PasswordAuthentication yes || vrc=$?
    testframework::assert_equal "0" "${vrc}" "bool yes ok"
    vrc=0; sshd::validate PasswordAuthentication maybe || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "bool maybe rejected"

    vrc=0; sshd::validate Port 65535 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "port 65535 ok"
    vrc=0; sshd::validate Port 70000 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "port 70000 rejected"
    vrc=0; sshd::validate Port "22;rm -rf /" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "port injection rejected"

    vrc=0; sshd::validate PermitRootLogin prohibit-password || vrc=$?
    testframework::assert_equal "0" "${vrc}" "enum ok"
    vrc=0; sshd::validate PermitRootLogin root || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "enum bad rejected"
    vrc=0; sshd::validate AddressFamily "any,inet" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "enum comma multi-value rejected"
    vrc=0; sshd::validate Port 08 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "port 08 valid (no octal misparse)"

    # Регрессия регистра: upstream parse_multistate/parse_flag и log_*_number
    # сравнивают через strcasecmp → bool/enum-параметры регистронезависимы.
    # Единственное исключение — PermitTunnel (strcmp по tunmode_desc).
    # Case regression: upstream parse_multistate/parse_flag and log_*_number
    # compare via strcasecmp → bool/enum params are case-insensitive. The only
    # exception is PermitTunnel (strcmp over tunmode_desc).
    vrc=0; sshd::validate PasswordAuthentication YES || vrc=$?
    testframework::assert_equal "0" "${vrc}" "bool YES accepted (strcasecmp)"
    vrc=0; sshd::validate PasswordAuthentication No || vrc=$?
    testframework::assert_equal "0" "${vrc}" "bool No accepted (strcasecmp)"
    vrc=0; sshd::validate LogLevel debug || vrc=$?
    testframework::assert_equal "0" "${vrc}" "LogLevel debug accepted"
    vrc=0; sshd::validate LogLevel Debug || vrc=$?
    testframework::assert_equal "0" "${vrc}" "LogLevel Debug accepted"
    vrc=0; sshd::validate LogLevel quiet || vrc=$?
    testframework::assert_equal "0" "${vrc}" "LogLevel quiet accepted"
    vrc=0; sshd::validate SyslogFacility auth || vrc=$?
    testframework::assert_equal "0" "${vrc}" "SyslogFacility auth accepted"
    vrc=0; sshd::validate SyslogFacility local0 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "SyslogFacility local0 accepted"
    vrc=0; sshd::validate PermitRootLogin Yes || vrc=$?
    testframework::assert_equal "0" "${vrc}" "PermitRootLogin Yes accepted"
    vrc=0; sshd::validate PermitRootLogin NO || vrc=$?
    testframework::assert_equal "0" "${vrc}" "PermitRootLogin NO accepted"
    vrc=0; sshd::validate PermitRootLogin Prohibit-Password || vrc=$?
    testframework::assert_equal "0" "${vrc}" "PermitRootLogin Prohibit-Password accepted"
    vrc=0; sshd::validate GatewayPorts ClientSpecified || vrc=$?
    testframework::assert_equal "0" "${vrc}" "GatewayPorts ClientSpecified accepted"
    vrc=0; sshd::validate AddressFamily INET || vrc=$?
    testframework::assert_equal "0" "${vrc}" "AddressFamily INET accepted"
    vrc=0; sshd::validate AllowTcpForwarding LOCAL || vrc=$?
    testframework::assert_equal "0" "${vrc}" "AllowTcpForwarding LOCAL accepted"
    vrc=0; sshd::validate Compression DELAYED || vrc=$?
    testframework::assert_equal "0" "${vrc}" "Compression DELAYED accepted"
    vrc=0; sshd::validate PermitTunnel point-to-point || vrc=$?
    testframework::assert_equal "0" "${vrc}" "PermitTunnel point-to-point accepted"
    # PermitTunnel — единственный case-sensitive параметр (strcmp upstream).
    # PermitTunnel is the only case-sensitive param (upstream strcmp).
    vrc=0; sshd::validate PermitTunnel POINT-TO-POINT || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "PermitTunnel POINT-TO-POINT rejected (strcmp)"

    # pattern-list: пробел — разделитель шаблонов, запятая — нет
    # pattern-list: space separates patterns, comma does not
    vrc=0; sshd::validate AllowUsers "alice bob" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "userlist space ok (two patterns)"
    vrc=0; sshd::validate AllowUsers "alice,bob" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "userlist comma rejected"

    vrc=0; sshd::validate Ciphers "aes256-ctr,chacha20-poly1305@openssh.com" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "ciphers ok"
    vrc=0; sshd::validate Ciphers "aes256-ctr,"$'\n'"PermitRootLogin yes" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "newline injection rejected"

    vrc=0; sshd::validate Subsystem internal-sftp || vrc=$?
    testframework::assert_equal "0" "${vrc}" "path internal-sftp ok"
    vrc=0; sshd::validate ChrootDirectory "%h" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "string %h ok"
    vrc=0; sshd::validate LoginGraceTime 30 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "time 30 ok"
    vrc=0; sshd::validate LoginGraceTime "1h30" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "time multi-part 1h30 ok"
    vrc=0; sshd::validate LoginGraceTime "1x" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "time bad unit rejected"

    testframework::section "profiles / профили"
    local out
    out="$(sshd::profile basic)"
    testframework::assert_command "printf '%s' '${out}' | grep -q '^PubkeyAuthentication=yes$'" "basic pubkey"
    testframework::assert_command "printf '%s' '${out}' | grep -q '^PasswordAuthentication=no$'" "basic no password"
    out="$(sshd::profile strict)"
    testframework::assert_command "printf '%s' '${out}' | grep -q '^PermitRootLogin=no$'" "strict root no"
    testframework::assert_command "printf '%s' '${out}' | grep -q '^AllowTcpForwarding=no$'" "strict no tcp fwd"
    out="$(sshd::profile paranoid)"
    testframework::assert_command "printf '%s' '${out}' | grep -q '^AddressFamily=inet$'" "paranoid inet"
    testframework::assert_command "printf '%s' '${out}' | grep -q '^Ciphers='" "paranoid ciphers"
    local prc=0; sshd::profile no_such >/dev/null 2>&1 || prc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_ARGS}" "${prc}" "unknown profile rejected"

    testframework::section "render / рендер конфига"
    local rendered
    rendered="$(printf 'PasswordAuthentication=no\nPort=2222\n' | sshd::render)"
    testframework::assert_command "printf '%s' '${rendered}' | grep -qF '${SSHD_MARK_BEGIN}'" "begin marker"
    testframework::assert_command "printf '%s' '${rendered}' | grep -qF '${SSHD_MARK_END}'" "end marker"
    testframework::assert_command "printf '%s' '${rendered}' | grep -q '^Port 2222$'" "port rendered"
    testframework::assert_command "printf '%s' '${rendered}' | grep -q '^PasswordAuthentication no$'" "pw rendered"
    local port_line pw_line
    port_line="$(printf '%s\n' "${rendered}" | grep -n '^Port ' | cut -d: -f1)"
    pw_line="$(printf '%s\n' "${rendered}" | grep -n '^PasswordAuthentication ' | cut -d: -f1)"
    testframework::assert_true "port_line -lt pw_line" "catalog order (Port before Password…)"

    # без -q: grep -q закрывает pipe, sshd::render получает SIGPIPE, а pipefail делает FAIL
    # no -q: grep -q closes the pipe, sshd::render gets SIGPIPE, and pipefail turns it into FAIL
    testframework::assert_command "printf 'Subsystem=internal-sftp\n' | sshd::render | grep '^Subsystem sftp internal-sftp$' >/dev/null" "Subsystem rendered as 'Subsystem sftp …'"
    vrc=0; sshd::validate AuthenticationMethods publickey,password || vrc=$?
    testframework::assert_equal "0" "${vrc}" "AuthenticationMethods accepts comma list"

    rendered="$(printf 'AllowUsers=\nPort=22\n' | sshd::render)"
    testframework::assert_command "! printf '%s' '${rendered}' | grep -q 'AllowUsers '" "empty value skipped"

    rendered="$(printf '@match Group sftponly\nChrootDirectory=%%h\nForceCommand=internal-sftp\n\n' | sshd::render)"
    testframework::assert_command "printf '%s' '${rendered}' | grep -q '^Match Group sftponly$'" "match header"
    testframework::assert_command "printf '%s' '${rendered}' | grep -q '^    ChrootDirectory %h$'" "match indented directive"

    testframework::section "new catalog params / новые параметры каталога"
    # Каждое из 12 новых параметров: meta 4 поля, tip кириллица, validate по типу.
    # For each of 12 new params: 4-field meta, cyrillic tip, type-specific validate.
    local -a new_params=(
        MaxStartups TCPKeepAlive ClientAliveInterval ClientAliveCountMax Compression
        ChallengeResponseAuthentication UseDNS
        PermitOpen PermitListen DisableForwarding
        Banner PrintMotd
    )
    local p meta fields vrc
    for p in "${new_params[@]}"; do
        meta="${SSHD_PARAMS[$p]:-}"
        testframework::assert_true "-n '${meta}'" "new param in catalog: ${p}"
        fields="$(awk -F'|' '{print NF}' <<< "${meta}")"
        testframework::assert_true "fields -ge 4" "${fields}>=4 fields: ${p}"
        testframework::assert_true "-n '${SSHD_TIPS[$p]:-}'" "tip present: ${p}"
        testframework::assert_command "LC_ALL=C grep -q '[^ -~]' <<< \"\${SSHD_TIPS[${p}]}\"" "tip non-ascii/cyrillic: ${p}"
    done

    # Display section exists and is between Logging and Cryptography.
    local -i display_idx=-1
    local i
    for i in "${!SSHD_SECTIONS[@]}"; do
        [[ "${SSHD_SECTIONS[$i]}" == "Display" ]] && display_idx="$i"
    done
    testframework::assert_true "display_idx -ge 0" "Display section is declared"

    # MaxStartups validator: accepts colon-ints shape, rejects text injection.
    vrc=0; sshd::validate MaxStartups 10:30:60 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "MaxStartups: 10:30:60 accepted"
    vrc=0; sshd::validate MaxStartups 10:30:100 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "MaxStartups: full shape accepted"
    vrc=0; sshd::validate MaxStartups 10 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "MaxStartups: single value accepted"
    vrc=0; sshd::validate MaxStartups "abc" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups: text injection rejected"
    vrc=0; sshd::validate MaxStartups "10:abc:60" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups: non-numeric rejected"

    # Banner validator: absolute path, no space injection.
    vrc=0; sshd::validate Banner /etc/issue.net || vrc=$?
    testframework::assert_equal "0" "${vrc}" "Banner: absolute path accepted"
    vrc=0; sshd::validate Banner "/etc/issue with spaces" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Banner: path with space rejected"
    vrc=0; sshd::validate Banner "evil;cmd" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Banner: shell-meta rejected"

    # Render: new params appear in the catalog-sorted order.
    rendered="$(printf 'Port=22\nMaxStartups=10:30:60\nBanner=/etc/issue.net\n' | sshd::render)"
    testframework::assert_command "printf '%s' '${rendered}' | grep -q '^MaxStartups 10:30:60$'" "MaxStartups rendered"
    testframework::assert_command "printf '%s' '${rendered}' | grep -q '^Banner /etc/issue.net$'" "Banner rendered"
    local port_line max_line
    port_line="$(printf '%s\n' "${rendered}" | grep -n '^Port ' | cut -d: -f1)"
    max_line="$(printf '%s\n' "${rendered}" | grep -n '^MaxStartups ' | cut -d: -f1)"
    testframework::assert_true "port_line -lt max_line" "catalog order: Port before MaxStartups"

    testframework::section "validator regressions / регрессии валидатора"
    # MaxStartups: мастер строже вышестоящего — ровно 1 или 3 части, start>0,
    # rate 1..100, full>start строго. Ubuntu-патченный парсер принимает и
    # 4-частную форму, но каталог мастерa её не поддерживает.
    # MaxStartups: the wizard is stricter than upstream — exactly 1 or 3 parts,
    # start>0, rate 1..100, full>start strictly. The Ubuntu-patched parser also
    # accepts a 4-part form, but the wizard catalog does not support it.
    vrc=0; sshd::validate MaxStartups 010:030:060 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "MaxStartups leading zeros ok"
    vrc=0; sshd::validate MaxStartups 10:100:200 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "MaxStartups rate 100 ok"
    vrc=0; sshd::validate MaxStartups 10:30:10 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups full==start rejected"
    vrc=0; sshd::validate MaxStartups 10:30 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups two-part rejected"
    vrc=0; sshd::validate MaxStartups 10:30:60:90 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups four-part rejected (Ubuntu accepts, wizard stricter)"
    vrc=0; sshd::validate MaxStartups 0:30:60 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups start=0 rejected"
    vrc=0; sshd::validate MaxStartups 10:0:60 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups rate 0 rejected"
    vrc=0; sshd::validate MaxStartups 10:101:200 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups rate 101 rejected"
    vrc=0; sshd::validate MaxStartups 000 || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups all-zeros rejected"
    vrc=0; sshd::validate MaxStartups default || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "MaxStartups 'default' rejected"

    # Match: форму keyword=value отвергаем с подсказкой; регистр ключевых слов
    # не важен; invalid-user сочетается свободно; пустой элемент адреса — отказ.
    # Match: the keyword=value form is rejected with a hint; keyword case does
    # not matter; invalid-user combines freely; an empty address element fails.
    vrc=0; sshd::validate Match "User=alice" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Match keyword=value rejected"
    vrc=0; sshd::validate Match "user=alice" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Match keyword=value lowercase rejected"
    vrc=0; sshd::validate Match "invalid-user User alice" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "Match invalid-user combines"
    vrc=0; sshd::validate Match "all User alice" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Match 'all' must be alone"
    vrc=0; sshd::validate Match "# only comment" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Match comment-only → zero attributes"
    vrc=0; sshd::validate Match "Address 10.0.0.1,," || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Match empty address element rejected"
    vrc=0; sshd::validate Match "Address !*" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "Match negated wildcard ok"
    vrc=0; sshd::validate Match "LocalPort 0" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "Match LocalPort 0 ok"
    vrc=0; sshd::validate Match "LocalPort 65536" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Match LocalPort 65536 rejected"

    # algorithm-list: внутренний пробел и одиночный префикс отвергаются.
    # algorithm-list: internal whitespace and a lone prefix are rejected.
    vrc=0; sshd::validate Ciphers "aes256-ctr, chacha20-poly1305@openssh.com" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Ciphers internal space rejected"
    vrc=0; sshd::validate Ciphers "+" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "Ciphers lone '+' rejected"
    vrc=0; sshd::validate Ciphers "-" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "Ciphers leading '-' accepted as-is"

    # PermitOpen/PermitListen: слэш, голые скобки и пустой порт отвергаются;
    # PermitListen допускает голый порт, PermitOpen требует явное двоеточие.
    # PermitOpen/PermitListen: slash, bare brackets and an empty port are
    # rejected; PermitListen allows a bare port, PermitOpen requires a colon.
    vrc=0; sshd::validate PermitOpen "10.0.0.1/24" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "PermitOpen slash rejected"
    vrc=0; sshd::validate PermitOpen "[::1]" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "PermitOpen bare [::1] rejected"
    vrc=0; sshd::validate PermitOpen "host:" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "PermitOpen empty port rejected"
    vrc=0; sshd::validate PermitOpen "10.0.0.1" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "PermitOpen bare host rejected"
    vrc=0; sshd::validate PermitOpen ":22" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "PermitOpen empty host with port ok"
    vrc=0; sshd::validate PermitListen "22/80" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "PermitListen slash rejected"
    vrc=0; sshd::validate PermitListen "22" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "PermitListen bare port ok"
    vrc=0; sshd::validate PermitListen "*" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "PermitListen star ok"

    # auth-methods: имена чувствительны к регистру; 'any' — только единственный.
    # auth-methods: names are case-sensitive; 'any' is valid only as the sole token.
    vrc=0; sshd::validate AuthenticationMethods PUBLICKEY || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "AuthenticationMethods case-sensitive"
    vrc=0; sshd::validate AuthenticationMethods "any publickey" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "AuthenticationMethods 'any' must be alone"
    vrc=0; sshd::validate AuthenticationMethods "password:keyboard-interactive" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "AuthenticationMethods colon form ok"

    # Мастер строже: deprecated-алиас without-password у PermitRootLogin и
    # true/false/transport/all у TCPKeepAlive не предлагаются (ман 10.2
    # документирует только yes/no).
    # The wizard is stricter: the deprecated without-password alias for
    # PermitRootLogin and true/false/transport/all for TCPKeepAlive are not
    # offered (the 10.2 man page documents yes/no only).
    vrc=0; sshd::validate PermitRootLogin without-password || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "PermitRootLogin without-password rejected (wizard-stricter)"
    vrc=0; sshd::validate TCPKeepAlive true || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "TCPKeepAlive true rejected (wizard-stricter)"

    # IFS-независимость: bs_shell_strict ставит IFS=$'\n\t' без пробела —
    # валидаторы с разбиением по пробелу обязаны работать при любом IFS.
    # IFS-independence: bs_shell_strict sets IFS=$'\n\t' without a space — the
    # whitespace-splitting validators must work under any IFS.
    local old_ifs="$IFS"
    IFS=$'\n\t'
    vrc=0; sshd::validate AllowUsers "alice bob" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "IFS regression: pattern-list space-split"
    vrc=0; sshd::validate PermitOpen "a:22 b:80" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "IFS regression: PermitOpen multi-token"
    vrc=0; sshd::validate ListenAddress "10.0.0.1 rdomain 5" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "IFS regression: ListenAddress rdomain"
    vrc=0; sshd::validate Match "User alice" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "IFS regression: Match tokens"
    IFS="${old_ifs}"

    # Целостность каталога: default и recommended каждого параметра проходят
    # собственный валидатор (ловит дрейф каталога и правил).
    # Catalog integrity: every param's default and recommended pass their own
    # validator (catches catalog/rule drift).
    local cp cv crrc=0
    for cp in "${SSHD_PARAM_ORDER[@]}"; do
        cv="$(sshd::param_default "${cp}")"
        crrc=0; sshd::validate "${cp}" "${cv}" >/dev/null 2>&1 || crrc=$?
        testframework::assert_equal "0" "${crrc}" "default passes validator: ${cp}"
        cv="$(sshd::param_recommended "${cp}")"
        crrc=0; sshd::validate "${cp}" "${cv}" >/dev/null 2>&1 || crrc=$?
        testframework::assert_equal "0" "${crrc}" "recommended passes validator: ${cp}"
    done


    testframework::section "test/backup/install/revert / установка"
    local tmp; tmp="$(mktemp -d)"
    export BS_SSHD_DIR="${tmp}" BS_SSHD_DROPIN="99-bs.conf"
    export BS_SSHD_BIN="${tmp}/sshd-fake" BS_SSHD_SERVICE="sshd"

    cat > "${BS_SSHD_BIN}" <<'EOF'
#!/bin/bash
file="${!#}"
if grep -q BAD "${file}"; then echo "bad config" >&2; exit 1; fi
exit 0
EOF
    chmod +x "${BS_SSHD_BIN}"

    printf 'Port 2222\n' > "${tmp}/good.conf"
    local trc=0; sshd::test "${tmp}/good.conf" || trc=$?
    testframework::assert_equal "0" "${trc}" "fake sshd accepts good"

    printf 'BAD directive\n' > "${tmp}/bad.conf"
    trc=0; sshd::test "${tmp}/bad.conf" || trc=$?
    testframework::assert_equal "1" "${trc}" "fake sshd rejects bad"

    local old_bin="${BS_SSHD_BIN}"; BS_SSHD_BIN="no-such-sshd-xyz"
    trc=0; sshd::test "${tmp}/good.conf" 2>/dev/null || trc=$?
    testframework::assert_equal "${LIB_ERROR_DEPENDENCY_MISSING}" "${trc}" "missing sshd → dependency missing"

    local irc=0
    irc=0; sshd::install "${tmp}/good.conf" 2>/dev/null || irc=$?
    testframework::assert_equal "${LIB_ERROR_DEPENDENCY_MISSING}" "${irc}" "install with missing sshd → dependency missing"
    BS_SSHD_BIN="${old_bin}"

    irc=0; sshd::install "${tmp}/good.conf" || irc=$?
    testframework::assert_equal "0" "${irc}" "install good ok"
    testframework::assert_file_exists "${tmp}/99-bs.conf" "target written"
    testframework::assert_command "grep -q '^Port 2222$' '${tmp}/99-bs.conf'" "installed content"

    printf 'Port 2200\n' > "${tmp}/good2.conf"
    sshd::install "${tmp}/good2.conf" || irc=$?
    testframework::assert_command "ls '${tmp}/99-bs.conf.bak.'* >/dev/null 2>&1" "backup created on overwrite"

    irc=0; sshd::install "${tmp}/bad.conf" 2>/dev/null || irc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${irc}" "bad source rejected"
    testframework::assert_command "grep -q '^Port 2200$' '${tmp}/99-bs.conf'" "target unchanged after bad source"

    local rrc=0; sshd::revert "${tmp}/99-bs.conf" >/dev/null || rrc=$?
    testframework::assert_equal "0" "${rrc}" "revert ok"

    rrc=0; sshd::revert "${tmp}/never-existed.conf" 2>/dev/null || rrc=$?
    testframework::assert_equal "${LIB_ERROR_FILE_NOT_FOUND}" "${rrc}" "revert without backup → file not found"

    rm -f "${tmp}/99-bs.conf"
    export BS_SSHD_DRY_RUN=1
    sshd::install "${tmp}/good.conf" || irc=$?
    testframework::assert_true "! -f '${tmp}/99-bs.conf'" "dry-run writes nothing"
    export BS_SSHD_DRY_RUN=0

    if (( EUID != 0 )); then
        local ro="${tmp}/ro"; mkdir -p "${ro}"; chmod 500 "${ro}"
        irc=0; sshd::install "${tmp}/good.conf" "${ro}/99-bs.conf" 2>/dev/null || irc=$?
        testframework::assert_equal "${LIB_ERROR_PERMISSION_DENIED}" "${irc}" "non-writable dir → permission denied"
        chmod 700 "${ro}"
    fi

    rm -rf "${tmp}"

    testframework::section "hostkeys filter / фильтр hostkeys"
    # Орэкун (live-система, OpenSSH 10.2): `sshd -t -f` на синтаксически
    # валидном конфиге может завершиться ненулевым кодом с единственным
    # stderr-строкой «no hostkeys available» — артефакт окружения (ключи
    # хоста недоступны вызывающему), а не ошибка конфига. sshd::test обязан
    # принимать это; смешанные и молчаливые провалы пробрасывают rc как есть.
    # Oracle (live system, OpenSSH 10.2): `sshd -t -f` on a syntactically
    # valid config may exit non-zero with «no hostkeys available» as the only
    # stderr line — an environment artifact (host keys unreadable by the
    # caller), not a config error. sshd::test must accept that; mixed and
    # silent failures propagate rc unchanged.
    local hkt; hkt="$(mktemp -d)"
    printf 'Port 22\n' > "${hkt}/x.conf"
    export BS_SSHD_BIN="${hkt}/sshd-hostkeys" BS_SSHD_SERVICE="sshd"
    local hrc=0

    cat > "${BS_SSHD_BIN}" <<'EOF'
#!/bin/bash
echo "sshd: no hostkeys available -- exiting." >&2
exit 1
EOF
    chmod +x "${BS_SSHD_BIN}"
    hrc=0; sshd::test "${hkt}/x.conf" 2>/dev/null || hrc=$?
    testframework::assert_equal "0" "${hrc}" "hostkeys-only stderr is accepted"

    # Смешанный stderr (реальная ошибка + hostkeys-строка) — провал с rc.
    # Mixed stderr (real error + hostkeys line) fails with the original rc.
    cat > "${BS_SSHD_BIN}" <<'EOF'
#!/bin/bash
echo "/etc/ssh/sshd_config line 3: Badly formatted port number" >&2
echo "sshd: no hostkeys available -- exiting." >&2
exit 255
EOF
    hrc=0; sshd::test "${hkt}/x.conf" 2>/dev/null || hrc=$?
    testframework::assert_equal "255" "${hrc}" "mixed stderr propagates rc"

    # Пустой stderr при ненулевом rc — провал без фильтрации.
    # Empty stderr with non-zero rc fails without filtering.
    cat > "${BS_SSHD_BIN}" <<'EOF'
#!/bin/bash
exit 3
EOF
    hrc=0; sshd::test "${hkt}/x.conf" 2>/dev/null || hrc=$?
    testframework::assert_equal "3" "${hrc}" "silent failure propagates rc"

    # Успех не зависит от stderr: rc=0 при hostkeys-шуме остаётся успехом.
    # Success is stderr-independent: rc=0 with hostkeys noise stays success.
    cat > "${BS_SSHD_BIN}" <<'EOF'
#!/bin/bash
echo "sshd: no hostkeys available -- exiting." >&2
exit 0
EOF
    hrc=0; sshd::test "${hkt}/x.conf" 2>/dev/null || hrc=$?
    testframework::assert_equal "0" "${hrc}" "rc=0 with hostkeys noise stays success"

    rm -rf "${hkt}"
    export BS_SSHD_BIN="/bin/true"

    testframework::section "install_main / managed block"
    local mt; mt="$(mktemp -d)"
    export BS_SSHD_MAIN="${mt}/sshd_config"
    export BS_SSHD_BIN="${mt}/sshd-fake"
    cat > "${BS_SSHD_BIN}" <<'EOF'
#!/bin/bash
file="${!#}"
grep -q BAD "${file}" && exit 1
exit 0
EOF
    chmod +x "${BS_SSHD_BIN}"
    printf 'Include /etc/ssh/sshd_config.d/*.conf\n' > "${BS_SSHD_MAIN}"
    printf '%s\nPort 2222\n%s\n' "${SSHD_MARK_BEGIN}" "${SSHD_MARK_END}" > "${mt}/block.conf"
    local mrc=0; sshd::install_main "${mt}/block.conf" || mrc=$?
    testframework::assert_equal "0" "${mrc}" "install_main ok"
    testframework::assert_command "grep -q '^Include ' '${BS_SSHD_MAIN}'" "preexisting line preserved"
    testframework::assert_command "grep -q '^Port 2222$' '${BS_SSHD_MAIN}'" "block content inserted"
    testframework::assert_equal "1" "$(grep -cF "${SSHD_MARK_BEGIN}" "${BS_SSHD_MAIN}")" "single begin marker"
    sshd::install_main "${mt}/block.conf" || true
    testframework::assert_equal "1" "$(grep -cF "${SSHD_MARK_BEGIN}" "${BS_SSHD_MAIN}")" "no duplicate block"

    # sshd takes the FIRST value and a Match lasts to the next Match/EOF:
    # global parameters must precede the old lines, our Match goes last
    # sshd берёт ПЕРВОЕ значение, а Match действует до следующего Match/EOF:
    # общие параметры идут перед старыми строками, наш Match — в конце
    printf 'X11Forwarding yes\nMatch User bob\n    AllowTcpForwarding yes\n' > "${BS_SSHD_MAIN}"
    chmod 644 "${BS_SSHD_MAIN}"
    printf '%s\nX11Forwarding no\n\nMatch Group sftp\n    ForceCommand internal-sftp\n%s\n' \
        "${SSHD_MARK_BEGIN}" "${SSHD_MARK_END}" > "${mt}/block2.conf"
    mrc=0; sshd::install_main "${mt}/block2.conf" || mrc=$?
    testframework::assert_equal "0" "${mrc}" "install_main with a Match section ok"
    local ln_block ln_old ln_foreign ln_ours
    ln_block="$(grep -n '^X11Forwarding no$' "${BS_SSHD_MAIN}" | cut -d: -f1)"
    ln_old="$(grep -n '^X11Forwarding yes$' "${BS_SSHD_MAIN}" | cut -d: -f1)"
    ln_foreign="$(grep -n '^Match User bob$' "${BS_SSHD_MAIN}" | cut -d: -f1)"
    ln_ours="$(grep -n '^Match Group sftp$' "${BS_SSHD_MAIN}" | cut -d: -f1)"
    testframework::assert_true "${ln_block} -lt ${ln_old}" "global block parameters precede the old lines"
    testframework::assert_true "${ln_ours} -gt ${ln_foreign}" "our Match section goes after the foreign Match"
    testframework::assert_equal "2" "$(grep -cF "${SSHD_MARK_BEGIN}" "${BS_SSHD_MAIN}")" "global part and Match part are both marked"
    sshd::install_main "${mt}/block2.conf" || true
    testframework::assert_equal "2" "$(grep -cF "${SSHD_MARK_BEGIN}" "${BS_SSHD_MAIN}")" "a rerun replaces the blocks, no duplicates"
    testframework::assert_equal "644" "$(stat -c %a "${BS_SSHD_MAIN}")" "main config mode is preserved"
    rm -rf "${mt}"

    testframework::section "addr validation / валидация адресов"
    # Грамматика listen валидирует только синтаксис: хосты не проверяются
    # (sshd резолвит при разборе; DNS-ошибки — средовые, финальный гейт — sshd -t).
    # The listen grammar validates syntax only: hosts are not checked (sshd
    # resolves at parse time; DNS errors are environmental, final gate is sshd -t).
    vrc=0; sshd::validate ListenAddress 192.168.0.1 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "ipv4 ok"
    vrc=0; sshd::validate ListenAddress 999.1.1.1 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "bare host accepted (no octet check)"
    vrc=0; sshd::validate ListenAddress ::1 || vrc=$?
    testframework::assert_equal "0" "${vrc}" "ipv6 loopback ok"
    vrc=0; sshd::validate ListenAddress deadbeef || vrc=$?
    testframework::assert_equal "0" "${vrc}" "colon-less bare host accepted"
    # ≥2 двоеточий → вся строка берётся как голый IPv6-текст / >=2 colons →
    # the whole string is taken as a bare IPv6 text
    vrc=0; sshd::validate ListenAddress :::: || vrc=$?
    testframework::assert_equal "0" "${vrc}" "multi-colon bare string accepted"
    # синтаксические отклонения / syntactic rejects
    vrc=0; sshd::validate ListenAddress "10.0.0.1/24" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "slash rejected"
    vrc=0; sshd::validate ListenAddress ":22" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "empty host rejected"
    vrc=0; sshd::validate ListenAddress "host:" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "empty port rejected"
    vrc=0; sshd::validate ListenAddress "[::1]x" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "junk after ] rejected"
    vrc=0; sshd::validate ListenAddress "[::1" || vrc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${vrc}" "unbalanced [ rejected"
    # синтаксический приём / syntactic accepts
    vrc=0; sshd::validate ListenAddress "[::1]:22" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "bracketed ipv6 with port ok"
    vrc=0; sshd::validate ListenAddress "10.0.0.1 rdomain 5" || vrc=$?
    testframework::assert_equal "0" "${vrc}" "rdomain form ok"

    testframework::section "install rollback / откат после установки"
    local rb; rb="$(mktemp -d)"
    export BS_SSHD_DIR="${rb}" BS_SSHD_DROPIN="99-bs.conf"
    # Фейк принимает источник, но отвергает установленную цель / fake accepts
    # the source but rejects the installed target
    cat > "${rb}/sshd-fake" <<'EOF'
#!/bin/bash
file="${!#}"
case "${file}" in
  */99-bs.conf) echo "target rejected" >&2; exit 1 ;;
esac
exit 0
EOF
    chmod +x "${rb}/sshd-fake"
    export BS_SSHD_BIN="${rb}/sshd-fake"
    printf 'Port 2200\n' > "${rb}/99-bs.conf"
    printf 'Port 2222\n' > "${rb}/good.conf"
    local brc=0; sshd::install "${rb}/good.conf" 2>/dev/null || brc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${brc}" "post-install rejection reported"
    testframework::assert_command "grep -q '^Port 2200$' '${rb}/99-bs.conf'" "backup restored over failed target"
    testframework::assert_command "ls '${rb}/99-bs.conf.bak.'* >/dev/null 2>&1" "backup kept after rollback"
    testframework::assert_command "! compgen -G '${rb}/99-bs.conf.tmp.*' >/dev/null" "no leftover temp file"
    # Ветка без backup: цель удаляется / no-backup branch: target removed
    rm -f "${rb}/99-bs.conf" "${rb}/99-bs.conf.bak."*
    brc=0; sshd::install "${rb}/good.conf" 2>/dev/null || brc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${brc}" "fresh install rejection reported"
    testframework::assert_true "! -f '${rb}/99-bs.conf'" "failed fresh target removed"
    rm -rf "${rb}"

    testframework::section "revert newest / откат на новейший backup"
    local rv; rv="$(mktemp -d)"
    printf 'Port 1\n' > "${rv}/c.bak.20200101000000"
    printf 'Port 2\n' > "${rv}/c.bak.20240101000000"
    printf 'Port 9\n' > "${rv}/c"
    sshd::revert "${rv}/c" >/dev/null
    testframework::assert_command "grep -q '^Port 2$' '${rv}/c'" "revert picks newest backup"
    # nullglob вызывающего сохраняется / caller's nullglob is preserved
    local ng
    shopt -s nullglob
    sshd::revert "${rv}/c" >/dev/null
    shopt -q nullglob && ng=on || ng=off
    testframework::assert_equal "on" "${ng}" "nullglob stays ON after revert"
    shopt -u nullglob
    sshd::revert "${rv}/c" >/dev/null
    shopt -q nullglob && ng=on || ng=off
    testframework::assert_equal "off" "${ng}" "nullglob stays OFF after revert"

    testframework::section "backup collision / коллизия backup"
    printf 'x\n' > "${rv}/f"
    local b1 b2
    b1="$(sshd::backup "${rv}/f")"
    b2="$(sshd::backup "${rv}/f")"
    testframework::assert_true "'${b1}' != '${b2}'" "two backups in one second get distinct names"
    testframework::assert_file_exists "${b2}" "second backup exists"
    rm -rf "${rv}"

    testframework::section "list_backups / список backup'ов"
    local bt; bt="$(mktemp -d)"
    export BS_SSHD_DIR="${bt}"
    local target="${BS_SSHD_DIR}/conf"
    printf 'old\n' > "${target}"
    printf 'newest-20261203120000\n' > "${target}.bak.20261203120000"
    printf 'mid-20261203110000\n'   > "${target}.bak.20261203110000"
    printf 'oldest-20261203100000\n' > "${target}.bak.20261203100000"
    local list; list="$(sshd::list_backups "${target}")"
    # Capture strips trailing \n; count internal lines via grep.
    testframework::assert_equal "3" "$(printf '%s\n' "${list}" | grep -c .)" "list_backups yields 3 entries"
    testframework::assert_command "printf '%s' '${list}' | grep -q '20261203120000'" "list contains most recent backup"
    testframework::assert_command "printf '%s' '${list}' | grep -q '20261203100000'" "list contains oldest backup"
    # Sort newest first: most-recent line number must be smaller than oldest.
    local newest_line oldest_line
    newest_line="$(printf '%s\n' "${list}" | grep -n '20261203120000' | cut -d: -f1)"
    oldest_line="$(printf '%s\n' "${list}" | grep -n '20261203100000' | cut -d: -f1)"
    testframework::assert_true "newest_line -lt oldest_line" "list sorted newest first"
    rm -rf "${bt}"

    # list empty for no backups
    local bf; bf="$(mktemp -d)"
    testframework::assert_equal "" "$(sshd::list_backups "${bf}/nope.conf")" "list yields empty for no backups"
    rm -rf "${bf}"

    testframework::section "restore_backup / восстановление"
    local br; br="$(mktemp -d)"
    local rtarget="${br}/sshd_config"
    local rbackup="${br}/sshd_config.bak.20261203120000"
    printf 'old\n' > "${rtarget}"
    printf 'recovered\n' > "${rbackup}"
    export BS_SSHD_BIN="/bin/true" BS_SSHD_DRY_RUN=0
    irc=0; sshd::restore_backup "${rtarget}" "${rbackup}" 2>/dev/null || irc=$?
    testframework::assert_equal "0" "${irc}" "restore_backup accepts /bin/true validator"
    testframework::assert_command "grep -q 'recovered' '${rtarget}'" "target overwritten by backup"
    # Pre-restore temp file should be cleaned up (no .sshd-restore-pre.* left behind).
    testframework::assert_equal "" "$(compgen -G "${br}/.sshd-restore-pre.*" || true)" "pre-restore temp cleaned up"
    rm -rf "${br}"

    # Roll-back on validation failure
    local br2; br2="$(mktemp -d)"
    local rtarget2="${br2}/sshd_config"
    local rbackup2="${br2}/sshd_config.bak.20261203120000"
    printf 'old content\n' > "${rtarget2}"
    printf 'NEW BAD FAIL fail\n' > "${rbackup2}"
    # Fake sshd: positional args are -t -f <file>; the test file is the LAST one.
    cat > "${br2}/sshd-fake" <<'EOF'
#!/usr/bin/env bash
last="${@: -1}"
if grep -q "FAIL" "${last}"; then exit 1; fi
exit 0
EOF
    chmod +x "${br2}/sshd-fake"
    export BS_SSHD_BIN="${br2}/sshd-fake" BS_SSHD_DRY_RUN=0
    irc=0; sshd::restore_backup "${rtarget2}" "${rbackup2}" 2>/dev/null || irc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${irc}" "restore_backup rejects failing validation"
    testframework::assert_command "grep -q 'old content' '${rtarget2}'" "target rolled back to pre-restore after validation failure"
    rm -rf "${br2}"

    testframework::section "install_main failure / провалы install_main"
    local mf; mf="$(mktemp -d)"
    export BS_SSHD_MAIN="${mf}/sshd_config"
    # Фейк отвергает временный файл блока / fake rejects the block temp file
    cat > "${mf}/sshd-fake" <<'EOF'
#!/bin/bash
file="${!#}"
case "${file}" in
  *.bs.*) exit 1 ;;
esac
exit 0
EOF
    chmod +x "${mf}/sshd-fake"
    export BS_SSHD_BIN="${mf}/sshd-fake"
    printf 'Port 2200\n' > "${BS_SSHD_MAIN}"
    printf '%s\nPort 2222\n%s\n' "${SSHD_MARK_BEGIN}" "${SSHD_MARK_END}" > "${mf}/block.conf"
    local frc=0; sshd::install_main "${mf}/block.conf" 2>/dev/null || frc=$?
    testframework::assert_equal "${LIB_ERROR_INVALID_INPUT}" "${frc}" "install_main rejects failing block"
    testframework::assert_command "grep -q '^Port 2200$' '${BS_SSHD_MAIN}'" "main config unchanged after failed block"
    testframework::assert_command "! compgen -G '${mf}/sshd_config.bs.*' >/dev/null" "block temp file cleaned"
    if (( EUID != 0 )); then
        chmod 000 "${BS_SSHD_MAIN}"
        frc=0; sshd::install_main "${mf}/block.conf" 2>/dev/null || frc=$?
        testframework::assert_equal "${LIB_ERROR_FILE_OPERATION}" "${frc}" "unreadable main → file operation error"
        chmod 600 "${BS_SSHD_MAIN}"
    fi
    rm -rf "${mf}"

    testframework::section "reload/init"
    export BS_SSHD_DRY_RUN=1
    local rout; rout="$(sshd::reload 2>&1)"
    testframework::assert_true "'${rout}' == dry-run:*" "reload honors dry-run"
    export BS_SSHD_DRY_RUN=0
    sshd::init >/dev/null 2>&1
    testframework::assert_equal "0" "$?" "init returns success"

    rm -rf "${fake_bin}"
    testframework::summary
}

main "$@"
