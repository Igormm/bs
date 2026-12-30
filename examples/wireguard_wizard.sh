#!/usr/bin/env bs
# shellcheck shell=bash
# @shell bash4 — TUI-визард использует bash-конструкции визард-движка: [[ ]], массивы, nameref
# @shell bash4 — the TUI wizard uses the wizard engine's bash constructs: [[ ]], arrays, namerefs
# examples/wireguard_wizard.sh — interactive TUI wizard: WireGuard VPN server,
# peers, client configs with QR, backups, plus a live read-only monitor
# examples/wireguard_wizard.sh — интерактивный TUI-визард: сервер WireGuard VPN,
# пиры, клиентские конфиги с QR, бэкапы и живой read-only монитор
#
# Run / Запуск:
#   sudo bs run examples/wireguard_wizard.sh
#   sudo bs run examples/wireguard_wizard.sh --iface wg1 --port 51821
#   bs run examples/wireguard_wizard.sh --monitor
#
# Keys / Клавиши: стрелки, 1-9, Enter, q — отмена.
# Приватные ключи не печатаются и не попадают в журнал.
#
# Monitor keys / Клавиши монитора (--monitor): r — refresh / обновить,
# ↑↓ (или j/k) — прокрутка / scroll, Space — пауза / pause, q — выход / quit.
# Монитор только читает состояние и ничего не меняет.
# The monitor only reads state and never changes anything.
#
# @depends lib/ui/wizard, lib/ui/steplog, lib/ui/presentation,
#   lib/integration/wireguard

load "lib/ui/presentation"
load "lib/ui/steplog"
load "lib/ui/wizard"
load "lib/integration/wireguard"

# @global WGV_MODE — WireGuard wizard: server|peer|client|backup (category: state)
# @global WGV_MODE — Визард WireGuard: server|peer|client|backup (категория: state)
declare -g WGV_MODE=""
# @global WGV_IFACE — WireGuard wizard: interface name (category: state)
# @global WGV_IFACE — Визард WireGuard: имя интерфейса (категория: state)
declare -g WGV_IFACE=""
# @global WGV_PORT — WireGuard wizard: listen port (category: state)
# @global WGV_PORT — Визард WireGuard: порт прослушивания (категория: state)
declare -g WGV_PORT=""
# @global WGV_ADDRESS — WireGuard wizard: server address CIDR (category: state)
# @global WGV_ADDRESS — Визард WireGuard: адрес сервера CIDR (категория: state)
declare -g WGV_ADDRESS=""
# @global WGV_DNS — WireGuard wizard: DNS servers (category: state)
# @global WGV_DNS — Визард WireGuard: DNS-серверы (категория: state)
declare -g WGV_DNS=""
# @global WGV_WAN — WireGuard wizard: WAN interface (category: state)
# @global WGV_WAN — Визард WireGuard: WAN-интерфейс (категория: state)
declare -g WGV_WAN=""
# @global WGV_START — WireGuard wizard: start interface after setup (category: state)
# @global WGV_START — Визард WireGuard: запустить интерфейс после настройки (категория: state)
declare -g WGV_START=0
# @global WGV_AUTOSTART — WireGuard wizard: enable autostart (category: state)
# @global WGV_AUTOSTART — Визард WireGuard: включить автозапуск (категория: state)
declare -g WGV_AUTOSTART=0
# @global WGV_FIRST_CLIENT — WireGuard wizard: create a first client config (category: state)
# @global WGV_FIRST_CLIENT — Визард WireGuard: создать первый клиентский конфиг (категория: state)
declare -g WGV_FIRST_CLIENT=0
# @global WGV_RESTART — WireGuard wizard: restart interface after peer change (category: state)
# @global WGV_RESTART — Визард WireGuard: перезапустить интерфейс после изменения пира (категория: state)
declare -g WGV_RESTART=0
# @global WGV_PEER_KEY — WireGuard wizard: peer public key, never logged (category: state)
# @global WGV_PEER_KEY — Визард WireGuard: публичный ключ пира, не пишется в журнал (категория: state)
declare -g WGV_PEER_KEY=""
# @global WGV_PEER_IPS — WireGuard wizard: peer allowed IPs (category: state)
# @global WGV_PEER_IPS — Визард WireGuard: allowed IPs пира (категория: state)
declare -g WGV_PEER_IPS=""
# @global WGV_PEER_EP — WireGuard wizard: peer endpoint (category: state)
# @global WGV_PEER_EP — Визард WireGuard: endpoint пира (категория: state)
declare -g WGV_PEER_EP=""
# @global WGV_PEER_KA — WireGuard wizard: peer persistent keepalive (category: state)
# @global WGV_PEER_KA — Визард WireGuard: persistent keepalive пира (категория: state)
declare -g WGV_PEER_KA=""
# @global WGV_CLIENT_NAME — WireGuard wizard: client name (category: state)
# @global WGV_CLIENT_NAME — Визард WireGuard: имя клиента (категория: state)
declare -g WGV_CLIENT_NAME=""
# @global WGV_CLIENT_EP — WireGuard wizard: client endpoint (category: state)
# @global WGV_CLIENT_EP — Визард WireGuard: endpoint клиента (категория: state)
declare -g WGV_CLIENT_EP=""
# @global WGV_CLIENT_IPS — WireGuard wizard: client allowed IPs (category: state)
# @global WGV_CLIENT_IPS — Визард WireGuard: allowed IPs клиента (категория: state)
declare -g WGV_CLIENT_IPS=""
# @global WGV_CLIENT_QR — WireGuard wizard: render client QR code (category: state)
# @global WGV_CLIENT_QR — Визард WireGuard: показать QR-код клиента (категория: state)
declare -g WGV_CLIENT_QR=0
# @global WGV_CLIENT_PUBKEY — WireGuard wizard: client public key buffer (category: state)
# @global WGV_CLIENT_PUBKEY — Визард WireGuard: буфер публичного ключа клиента (категория: state)
declare -g WGV_CLIENT_PUBKEY=""
# @global WGV_CLIENT_IFACE — WireGuard wizard: server interface for the client (category: state)
# @global WGV_CLIENT_IFACE — Визард WireGuard: интерфейс сервера для клиента (категория: state)
declare -g WGV_CLIENT_IFACE=""
# @global WGV_CLIENT_SERVER_PUB — WireGuard wizard: server public key for the client (category: state)
# @global WGV_CLIENT_SERVER_PUB — Визард WireGuard: публичный ключ сервера для клиента (категория: state)
declare -g WGV_CLIENT_SERVER_PUB=""
# @global BACKUP_PATH — WireGuard wizard: created backup path (category: state)
# @global BACKUP_PATH — Визард WireGuard: путь созданной резервной копии (категория: state)
declare -g BACKUP_PATH=""
# @global WGV_VERBOSE — WireGuard wizard: verbose log flag (category: state)
# @global WGV_VERBOSE — Визард WireGuard: флаг подробного журнала (категория: state)
declare -g WGV_VERBOSE=0
# @global WGV_DRY_RUN — WireGuard wizard: print actions only (category: state)
# @global WGV_DRY_RUN — Визард WireGuard: только показать действия (категория: state)
declare -g WGV_DRY_RUN=0
# @global WGV_MONITOR — WireGuard wizard: read-only monitor mode (category: state)
# @global WGV_MONITOR — Визард WireGuard: режим read-only монитора (категория: state)
declare -g WGV_MONITOR=0
# @global WGV_MONITOR_INTERVAL — WireGuard wizard: monitor auto-refresh seconds (category: state)
# @global WGV_MONITOR_INTERVAL — Визард WireGuard: интервал автообновления монитора, сек (категория: state)
declare -g WGV_MONITOR_INTERVAL=5
# @global WGV_MONITOR_LINES — WireGuard wizard: monitor frame lines (category: state)
# @global WGV_MONITOR_LINES — Визард WireGuard: строки кадра монитора (категория: state)
declare -ga WGV_MONITOR_LINES=()
# @global WGV_MONITOR_OFFSET — WireGuard wizard: monitor scroll offset (category: state)
# @global WGV_MONITOR_OFFSET — Визард WireGuard: offset прокрутки монитора (категория: state)
declare -g WGV_MONITOR_OFFSET=0

# @private Usage / Справка
wgv::help() {
    printf 'Usage: sudo bs run examples/wireguard_wizard.sh [options]\n'
    printf '       bs run examples/wireguard_wizard.sh --monitor\n\n'
    printf 'Что это / What is this:\n'
    printf '  Ставит и настраивает WireGuard VPN: сервер, пиры, клиентские\n'
    printf '  конфиги с QR-кодом, резервные копии. Плюс живой read-only монитор.\n'
    printf '  Sets up WireGuard VPN: server, peers, client configs with QR,\n'
    printf '  backups. Plus a live read-only monitor.\n\n'
    printf 'Режимы / Modes:\n'
    printf '  server — интерфейс, ключи, запуск, автозапуск, первый клиент\n'
    printf '  peer   — добавить пир в существующий интерфейс\n'
    printf '  client — клиентский конфиг + QR для телефона\n'
    printf '  backup — резервная копия конфигурации интерфейса\n\n'
    printf 'Опции / Options:\n'
    printf '  --mode server|peer|client|backup  пропустить меню / skip the menu\n'
    printf '  --iface NAME                      имя интерфейса / interface name\n'
    printf '  --port N                          порт прослушивания / listen port\n'
    printf '  --address CIDR                    адрес сервера / server address\n'
    printf '  --dns LIST                        DNS-серверы / DNS servers\n'
    printf '  --client NAME                     имя клиента / client name\n'
    printf '  --endpoint HOST:PORT              endpoint клиента / client endpoint\n'
    printf '  --monitor                         живой монитор состояния (read-only) / read-only state monitor\n'
    printf '  --monitor-interval N              интервал обновления монитора, сек / monitor refresh seconds\n'
    printf '  --dry-run                         показать действия / print actions only\n'
    printf '  --verbose                         журнал в stderr / log to stderr\n'
    printf '  -h, --help                        эта справка / this help\n\n'
    printf 'Безопасность / Security:\n'
    printf '  Приватные ключи: %s (0600), не печатаются и не логируются.\n' "${WIREGUARD_KEY_DIR}"
    printf '  Private keys live in %s (0600); never printed or logged.\n' "${WIREGUARD_KEY_DIR}"
    printf '  --monitor только читает: файлы (presence + режимы), wg show,\n'
    printf '  systemctl; ничего не меняет и не печатает секретов.\n'
    printf '  --monitor only reads: files (presence + modes), wg show,\n'
    printf '  systemctl; it changes nothing and prints no secrets.\n'
    printf '  Журнал / Log: %s/wireguard_wizard.log\n' "${TMPDIR:-/tmp}"
}

# @private Fatal framed error / Фатальная ошибка в рамке
# @param $1 Message / Сообщение
wgv::fail() {
    steplog::error "${1}"
    wizard::fail "${1}"
}

# @private Cancel / Отмена
# @param $1 Step / Шаг
wgv::cancel() {
    steplog::warn "Отменено / Cancelled: ${1}"
    wizard::__restore
    printf '\n'
    presentation::warning "Отменено / Cancelled"
    presentation::info "Остановился на шаге / Stopped at: ${1}"
    presentation::info "Журнал / Log: ${STEPLOG_FILE}"
    exit 0
}

# @private Step start marker / Маркер начала шага
# @param $1 Text / Текст
wgv::step_go() {
    printf '  '
    wizard::__sgr 36
    printf '▶'
    wizard::__sgr_reset
    printf ' %s\n' "$1"
    steplog::step "$1"
}

# @private Step success marker / Маркер успеха шага
# @param $1 Text / Текст
wgv::step_ok() {
    printf '  '
    wizard::__sgr 32
    printf '✓'
    wizard::__sgr_reset
    printf ' %s\n' "$1"
    steplog::ok "$1"
}

# @private Run a mutating step (dry-run aware); on failure show the log path.
# @private Выполнить мутирующий шаг (учитывает dry-run); при ошибке — путь к журналу.
# @param $1 Description / Описание
# @param $@ Command / Команда
wgv::run() {
    local -r desc="${1:?step description required}"
    shift
    if (( WGV_DRY_RUN == 1 )); then
        wgv::step_go "[dry-run] ${desc}"
        wgv::step_ok "[dry-run] пропуск / skipped"
        return 0
    fi
    wgv::step_go "${desc}"
    local rc=0
    "$@" || rc=$?
    if (( rc != 0 )); then
        wgv::fail "Шаг не выполнен / Step failed: ${desc}
  Код / Code: ${rc}
  Журнал / Log: ${STEPLOG_FILE}"
    fi
    wgv::step_ok "${desc}"
}

# @private Parse CLI options / Разобрать опции CLI
# @param $@ Arguments / Аргументы
# @returns 0 ok; 2 bad input; 3 help requested / 0 ок; 2 ошибка ввода; 3 запрошена справка
wgv::parse_args() {
    while (( $# > 0 )); do
        case "${1}" in
            -h|--help) return 3 ;;
            --dry-run) WGV_DRY_RUN=1 ;;
            --verbose|verbose) WGV_VERBOSE=1 ;;
            --mode)
                [[ -n "${2:-}" ]] || { printf 'wireguard_wizard: --mode needs a value\n' >&2; return 2; }
                WGV_MODE="${2}"
                shift
                ;;
            --mode=*) WGV_MODE="${1#*=}" ;;
            --iface)
                [[ -n "${2:-}" ]] || { printf 'wireguard_wizard: --iface needs a value\n' >&2; return 2; }
                WGV_IFACE="${2}"
                shift
                ;;
            --iface=*) WGV_IFACE="${1#*=}" ;;
            --port)
                [[ -n "${2:-}" ]] || { printf 'wireguard_wizard: --port needs a value\n' >&2; return 2; }
                WGV_PORT="${2}"
                shift
                ;;
            --port=*) WGV_PORT="${1#*=}" ;;
            --address)
                [[ -n "${2:-}" ]] || { printf 'wireguard_wizard: --address needs a value\n' >&2; return 2; }
                WGV_ADDRESS="${2}"
                shift
                ;;
            --address=*) WGV_ADDRESS="${1#*=}" ;;
            --dns)
                [[ -n "${2:-}" ]] || { printf 'wireguard_wizard: --dns needs a value\n' >&2; return 2; }
                WGV_DNS="${2}"
                shift
                ;;
            --dns=*) WGV_DNS="${1#*=}" ;;
            --client)
                [[ -n "${2:-}" ]] || { printf 'wireguard_wizard: --client needs a value\n' >&2; return 2; }
                WGV_CLIENT_NAME="${2}"
                shift
                ;;
            --client=*) WGV_CLIENT_NAME="${1#*=}" ;;
            --endpoint)
                [[ -n "${2:-}" ]] || { printf 'wireguard_wizard: --endpoint needs a value\n' >&2; return 2; }
                WGV_CLIENT_EP="${2}"
                shift
                ;;
            --endpoint=*) WGV_CLIENT_EP="${1#*=}" ;;
            --monitor) WGV_MONITOR=1 ;;
            --monitor-interval)
                [[ -n "${2:-}" && "${2}" =~ ^[1-9][0-9]*$ ]] \
                    || { printf 'wireguard_wizard: --monitor-interval needs a positive integer\n' >&2; return 2; }
                WGV_MONITOR_INTERVAL="${2}"
                shift
                ;;
            --monitor-interval=*)
                [[ "${1#*=}" =~ ^[1-9][0-9]*$ ]] \
                    || { printf 'wireguard_wizard: --monitor-interval needs a positive integer\n' >&2; return 2; }
                WGV_MONITOR_INTERVAL="${1#*=}"
                ;;
            --) shift; break ;;
            *) printf 'wireguard_wizard: unknown option: %s\n' "${1}" >&2; return 2 ;;
        esac
        shift
    done
    case "${WGV_MODE}" in
        ""|server|peer|client|backup) ;;
        *) printf 'wireguard_wizard: --mode must be server|peer|client|backup\n' >&2; return 2 ;;
    esac
    return 0
}

# ============================================================================
# Wizard flow / Поток визарда
# ============================================================================

# @private Validate an interface name / Проверить имя интерфейса
# @param $1 Name / Имя
# @returns 0 valid / 0 валидно
wgv::valid_iface() {
    [[ "${1}" =~ ^[A-Za-z0-9_.@+-]{1,15}$ ]]
}

# @private Validate a TCP/UDP port / Проверить порт
# @param $1 Port / Порт
# @returns 0 valid / 0 валидно
wgv::valid_port() {
    [[ "${1}" =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

# @private Validate an IPv4 CIDR / Проверить IPv4 CIDR
# @param $1 CIDR / CIDR
# @returns 0 valid / 0 валидно
wgv::valid_cidr() {
    local -r cidr="${1}"
    [[ "${cidr}" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}/[0-9]{1,2}$ ]] || return 1
    local -r addr="${cidr%%/*}" pref="${cidr##*/}"
    (( pref >= 0 && pref <= 32 )) || return 1
    local octet
    local IFS='.'
    for octet in ${addr}; do
        (( 10#$octet <= 255 )) || return 1
    done
    return 0
}

# @private Validate a WireGuard public key (44-char base64) / Проверить публичный ключ WireGuard
# @param $1 Key / Ключ
# @returns 0 valid / 0 валидно
wgv::valid_pubkey() {
    [[ "${1}" =~ ^[A-Za-z0-9+/]{43}=$ ]]
}

# @private Ask for a valid interface name (loops) / Спросить имя интерфейса (в цикле)
wgv::ask_iface() {
    while :; do
        wizard::ask_input WGV_IFACE "Имя интерфейса / Interface name" "${1:-wg0}" \
            "wg-quick: буквы, цифры, . _ @ + -, до 15 символов / up to 15 chars"
        [[ "${WGV_IFACE}" == "q" ]] && wgv::cancel "имя интерфейса / interface name"
        wgv::valid_iface "${WGV_IFACE}" && return 0
        presentation::warning "Недопустимое имя интерфейса / Invalid interface name: ${WGV_IFACE}"
    done
}

# @private Ask for a valid port (loops) / Спросить порт (в цикле)
wgv::ask_port() {
    while :; do
        wizard::ask_input WGV_PORT "Порт прослушивания / Listen port" "${1:-${WIREGUARD_DEFAULT_PORT}}" \
            "UDP-порт на сервере, 1-65535 / UDP port on the server"
        [[ "${WGV_PORT}" == "q" ]] && wgv::cancel "порт / port"
        wgv::valid_port "${WGV_PORT}" && return 0
        presentation::warning "Недопустимый порт / Invalid port: ${WGV_PORT}"
    done
}

# @private Ask for a valid CIDR (loops) / Спросить CIDR (в цикле)
# @param $1 Output variable / Выходная переменная (nameref target name)
# @param $2 Prompt / Приглашение
# @param $3 Default / Значение по умолчанию
wgv::ask_cidr() {
    local -n __wgv_cidr_out="${1}"
    local -r prompt="${2}" default="${3}"
    local __wgv_cidr_ans=""
    while :; do
        wizard::ask_input __wgv_cidr_ans "${prompt}" "${default}" "IPv4 CIDR, например 10.66.0.1/24"
        [[ "${__wgv_cidr_ans}" == "q" ]] && wgv::cancel "CIDR"
        wgv::valid_cidr "${__wgv_cidr_ans}" && { __wgv_cidr_out="${__wgv_cidr_ans}"; return 0; }
        presentation::warning "Недопустимый CIDR / Invalid CIDR: ${__wgv_cidr_ans}"
    done
}

# @private Ask for a valid public key (loops) / Спросить публичный ключ (в цикле)
wgv::ask_pubkey() {
    local -n __wgv_key_out="${1}"
    local -r prompt="${2}"
    local __wgv_key_ans=""
    while :; do
        wizard::ask_input __wgv_key_ans "${prompt}" "" "База64 из 44 символов, публичный ключ пира / peer public key"
        [[ "${__wgv_key_ans}" == "q" ]] && wgv::cancel "публичный ключ / public key"
        wgv::valid_pubkey "${__wgv_key_ans}" && { __wgv_key_out="${__wgv_key_ans}"; return 0; }
        presentation::warning "Не похоже на публичный ключ WireGuard / Not a WireGuard public key: ${__wgv_key_ans}"
    done
}

# @private Choose wizard mode / Выбрать режим визарда
wgv::choose_mode() {
    if [[ -n "${WGV_MODE}" ]]; then
        return 0
    fi
    local pick=0
    wizard::menu pick "Что настраиваем? / What to set up?" "" \
        "Сервер — интерфейс, ключи, запуск, автозапуск / Server — interface, keys, start, autostart" \
        "Пир — добавить клиента в интерфейс / Peer — add a client to an interface" \
        "Клиент — конфиг + QR для телефона / Client — config + QR for a phone" \
        "Бэкап — копия конфигурации / Backup — copy a configuration"
    if (( pick == 99 )); then
        wgv::cancel "выбор режима / mode choice"
    fi
    case "${pick}" in
        0) WGV_MODE="server" ;;
        1) WGV_MODE="peer" ;;
        2) WGV_MODE="client" ;;
        3) WGV_MODE="backup" ;;
    esac
}

# @private Ask server settings / Спросить настройки сервера
wgv::ask_server() {
    wgv::ask_iface "${WGV_IFACE:-wg0}"
    wgv::ask_port "${WGV_PORT}"
    wgv::ask_cidr WGV_ADDRESS "Адрес сервера (подсеть VPN) / Server address (VPN subnet)" "${WGV_ADDRESS:-10.66.0.1/24}"
    wizard::ask_input WGV_DNS "DNS-серверы / DNS servers" "${WGV_DNS:-1.1.1.1,8.8.8.8}" "Через запятую / comma-separated"
    [[ "${WGV_DNS}" == "q" ]] && wgv::cancel "DNS"
    wizard::ask_input WGV_WAN "WAN-интерфейс (пусто — авто) / WAN interface (empty = auto)" "${WGV_WAN}" "Для NAT/MASQUERADE / for NAT/MASQUERADE"
    [[ "${WGV_WAN}" == "q" ]] && wgv::cancel "WAN"

    local ans="n"
    wizard::yn ans "Запустить интерфейс сразу? / Start the interface now?" ""
    [[ "${ans}" == "q" ]] && wgv::cancel "запуск / start"
    [[ "${ans}" == "y" ]] && WGV_START=1

    ans="n"
    wizard::yn ans "Включить автозапуск при загрузке? / Enable autostart on boot?" "systemctl enable wg-quick@${WGV_IFACE}"
    [[ "${ans}" == "q" ]] && wgv::cancel "автозапуск / autostart"
    [[ "${ans}" == "y" ]] && WGV_AUTOSTART=1

    ans="n"
    wizard::yn ans "Создать первый клиентский конфиг? / Create a first client config?" "Конфиг + QR для телефона / config + QR for a phone"
    [[ "${ans}" == "q" ]] && wgv::cancel "клиент / client"
    [[ "${ans}" == "y" ]] && WGV_FIRST_CLIENT=1
}

# @private Ask peer settings / Спросить настройки пира
wgv::ask_peer() {
    wgv::ask_iface "${WGV_IFACE:-wg0}"
    wgv::ask_pubkey WGV_PEER_KEY "Публичный ключ пира / Peer public key"
    wizard::ask_input WGV_PEER_IPS "Allowed IPs пира / Peer allowed IPs" "${WGV_PEER_IPS:-10.66.0.2/32}" "Свободный адрес из подсети VPN / a free address from the VPN subnet"
    [[ "${WGV_PEER_IPS}" == "q" ]] && wgv::cancel "allowed IPs"
    wizard::ask_input WGV_PEER_EP "Endpoint пира (пусто — не задавать) / Peer endpoint (empty = none)" "${WGV_PEER_EP}" "host:port, например 203.0.113.10:51820"
    [[ "${WGV_PEER_EP}" == "q" ]] && wgv::cancel "endpoint"
    wizard::ask_input WGV_PEER_KA "PersistentKeepalive, сек / PersistentKeepalive, s" "${WGV_PEER_KA:-${WIREGUARD_DEFAULT_KEEPALIVE}}" "0 — выключить / 0 = off"
    [[ "${WGV_PEER_KA}" == "q" ]] && wgv::cancel "keepalive"

    local ans="n"
    wizard::yn ans "Перезапустить интерфейс после добавления? / Restart the interface afterwards?" "Иначе изменения подхватятся при следующем перезапуске / otherwise changes apply on next restart"
    [[ "${ans}" == "q" ]] && wgv::cancel "перезапуск / restart"
    [[ "${ans}" == "y" ]] && WGV_RESTART=1
}

# @private Ask client settings / Спросить настройки клиента
wgv::ask_client() {
    # интерфейс сервера для клиента / server interface for the client
    wgv::ask_iface "${WGV_IFACE}"
    WGV_CLIENT_IFACE="${WGV_IFACE}"
    wizard::ask_input WGV_CLIENT_NAME "Имя клиента / Client name" "${WGV_CLIENT_NAME:-phone}" "Файл конфига: <имя>_client.conf / config file: <name>_client.conf"
    [[ "${WGV_CLIENT_NAME}" == "q" ]] && wgv::cancel "имя клиента / client name"

    local -r pub_file="${WIREGUARD_KEY_DIR}/${WGV_CLIENT_IFACE}_public.key"
    local server_pub=""
    if is::file "${pub_file}"; then
        server_pub="$(utils::quiet_err cat "${pub_file}")"
    fi
    if is::empty "${server_pub}"; then
        wgv::ask_pubkey WGV_CLIENT_SERVER_PUB "Публичный ключ сервера / Server public key"
    else
        WGV_CLIENT_SERVER_PUB="${server_pub}"
    fi

    local ep_default="${WGV_CLIENT_EP}"
    if is::empty "${ep_default}" && (( WGV_DRY_RUN == 0 )); then
        ep_default="$(utils::quiet_err wireguard::get_public_ip)"
    fi
    wizard::ask_input WGV_CLIENT_EP "Endpoint сервера / Server endpoint" "${ep_default}" "host:port — публичный адрес и порт сервера / public address and port"
    [[ "${WGV_CLIENT_EP}" == "q" ]] && wgv::cancel "endpoint"

    wizard::ask_input WGV_CLIENT_IPS "Allowed IPs клиента / Client allowed IPs" "${WGV_CLIENT_IPS:-0.0.0.0/0}" "0.0.0.0/0 — весь трафик через VPN / all traffic through the VPN"
    [[ "${WGV_CLIENT_IPS}" == "q" ]] && wgv::cancel "allowed IPs"

    local ans="n"
    if utils::has qrencode; then
        wizard::yn ans "Показать QR-код в терминале? / Show a QR code in the terminal?" "Для телефона: wg Quick / for phones: wg Quick"
        [[ "${ans}" == "q" ]] && wgv::cancel "QR"
        [[ "${ans}" == "y" ]] && WGV_CLIENT_QR=1
    else
        presentation::warning "qrencode не найден — QR пропущен / qrencode not found — QR skipped"
    fi
}

# @private Ask backup target / Спросить, что бэкапить
wgv::ask_backup() {
    wgv::ask_iface "${WGV_IFACE:-wg0}"
}

# @private Server summary text / Текст сводки сервера
# @returns Summary / Сводка
wgv::server_summary() {
    printf 'Сервер / Server\n'
    printf '  интерфейс / interface: %s\n' "${WGV_IFACE}"
    printf '  адрес / address:       %s\n' "${WGV_ADDRESS}"
    printf '  порт / port:           %s\n' "${WGV_PORT}"
    printf '  DNS:                   %s\n' "${WGV_DNS}"
    printf '  WAN:                   %s\n' "${WGV_WAN:-авто / auto}"
    printf '  запуск / start:        %s\n' "$(( WGV_START == 1 )) && echo да / yes || echo нет / no"
    printf '  автозапуск / autostart: %s\n' "$(( WGV_AUTOSTART == 1 )) && echo да / yes || echo нет / no"
    (( WGV_FIRST_CLIENT == 1 )) && printf '  первый клиент / first client: да / yes\n'
    return 0
}

# @private Peer summary text / Текст сводки пира
# @returns Summary / Сводка
wgv::peer_summary() {
    printf 'Пир / Peer → интерфейс / interface %s\n' "${WGV_IFACE}"
    printf '  pubkey:       %s…\n' "${WGV_PEER_KEY:0:10}"
    printf '  allowed IPs:  %s\n' "${WGV_PEER_IPS}"
    printf '  endpoint:     %s\n' "${WGV_PEER_EP:-—}"
    printf '  keepalive:    %s с / s\n' "${WGV_PEER_KA}"
    printf '  перезапуск / restart: %s\n' "$(( WGV_RESTART == 1 )) && echo да / yes || echo нет / no"
    return 0
}

# @private Client summary text / Текст сводки клиента
# @returns Summary / Сводка
wgv::client_summary() {
    printf 'Клиент / Client: %s\n' "${WGV_CLIENT_NAME}"
    printf '  сервер / server:   %s\n' "${WGV_CLIENT_IFACE:-?}"
    printf '  endpoint:          %s\n' "${WGV_CLIENT_EP}"
    printf '  allowed IPs:       %s\n' "${WGV_CLIENT_IPS}"
    printf '  конфиг / config:   %s/%s_client.conf\n' "${WIREGUARD_CONFIG_DIR}" "${WGV_CLIENT_NAME}"
    (( WGV_CLIENT_QR == 1 )) && printf '  QR-код:           да / yes\n'
    return 0
}

# @private Apply server settings / Применить настройки сервера
wgv::apply_server() {
    wgv::run "Инициализация модуля / module init" wireguard::init
    wgv::run "Конфиг интерфейса ${WGV_IFACE} / interface config" \
        wireguard::create_interface "${WGV_IFACE}" "${WGV_ADDRESS}" "${WGV_PORT}" "${WGV_DNS}" "${WGV_WAN}"
    if (( WGV_START == 1 )); then
        wgv::run "Запуск интерфейса ${WGV_IFACE} / start interface" wireguard::start_interface "${WGV_IFACE}"
    fi
    if (( WGV_AUTOSTART == 1 )); then
        wgv::run "Автозапуск ${WGV_IFACE} / autostart" wireguard::enable_autostart "${WGV_IFACE}"
    fi
    if (( WGV_FIRST_CLIENT == 1 )); then
        wgv::ask_client
        wgv::apply_client
    fi
}

# @private Apply peer settings / Применить настройки пира
wgv::apply_peer() {
    wgv::run "Инициализация модуля / module init" wireguard::init
    wgv::run "Добавление пира в ${WGV_IFACE} / add peer to ${WGV_IFACE}" \
        wireguard::add_peer "${WGV_IFACE}" "${WGV_PEER_KEY}" "${WGV_PEER_IPS}" "${WGV_PEER_EP}" "${WGV_PEER_KA}"
    if (( WGV_RESTART == 1 )); then
        wgv::run "Остановка интерфейса / stop interface" wireguard::stop_interface "${WGV_IFACE}"
        wgv::run "Запуск интерфейса / start interface" wireguard::start_interface "${WGV_IFACE}"
    fi
}

# @private Apply client settings / Применить настройки клиента
wgv::apply_client() {
    wgv::run "Инициализация модуля / module init" wireguard::init
    wgv::step_go "Клиентский конфиг ${WGV_CLIENT_NAME} / client config"
    if (( WGV_DRY_RUN == 1 )); then
        wgv::step_ok "[dry-run] пропуск / skipped"
        return 0
    fi
    local rc=0
    WGV_CLIENT_PUBKEY="$(wireguard::create_client_config \
        "${WGV_CLIENT_NAME}" "${WGV_CLIENT_SERVER_PUB}" "${WGV_CLIENT_EP}" "${WGV_CLIENT_IPS}")" || rc=$?
    if (( rc != 0 )); then
        wgv::fail "Не удалось создать клиентский конфиг / failed to create the client config
  Код / Code: ${rc}
  Журнал / Log: ${STEPLOG_FILE}"
    fi
    wgv::step_ok "Клиентский конфиг ${WGV_CLIENT_NAME} / client config"
    if (( WGV_CLIENT_QR == 1 )) && utils::has qrencode; then
        wgv::step_go "QR-код клиента / client QR"
        wireguard::generate_qr "${WGV_CLIENT_NAME}_client"
        wgv::step_ok "QR-код клиента / client QR"
    fi
}

# @private Apply backup / Применить бэкап
wgv::apply_backup() {
    wgv::run "Инициализация модуля / module init" wireguard::init
    wgv::step_go "Резервная копия ${WGV_IFACE} / backup of ${WGV_IFACE}"
    if (( WGV_DRY_RUN == 1 )); then
        wgv::step_ok "[dry-run] пропуск / skipped"
        return 0
    fi
    local rc=0 path=""
    path="$(wireguard::backup_config "${WGV_IFACE}")" || rc=$?
    if (( rc != 0 )) || is::empty "${path}"; then
        wgv::fail "Не удалось сделать резервную копию / backup failed
  Код / Code: ${rc}
  Журнал / Log: ${STEPLOG_FILE}"
    fi
    wgv::step_ok "Резервная копия / backup: ${path}"
    BACKUP_PATH="${path}"
}

# @private Final message after a server run / Финальное сообщение после сервера
wgv::final_server() {
    printf '\n'
    presentation::success "Готово / Done"
    presentation::info "Конфиг / Config: ${WIREGUARD_CONFIG_DIR}/${WGV_IFACE}.conf"
    if [[ -n "${WGV_CLIENT_PUBKEY}" ]]; then
        presentation::info "Клиентский конфиг / Client config: ${WIREGUARD_CONFIG_DIR}/${WGV_CLIENT_NAME}_client.conf"
    fi
    presentation::info "Монитор / Monitor: bs run examples/wireguard_wizard.sh --monitor"
    presentation::info "Журнал / Log: ${STEPLOG_FILE}"
}

# @private Final message after a client run / Финальное сообщение после клиента
wgv::final_client() {
    printf '\n'
    presentation::success "Готово / Done"
    presentation::info "Конфиг / Config: ${WIREGUARD_CONFIG_DIR}/${WGV_CLIENT_NAME}_client.conf"
    if [[ -n "${WGV_CLIENT_PUBKEY}" ]]; then
        presentation::info "Публичный ключ клиента / Client public key: ${WGV_CLIENT_PUBKEY}"
    fi
    presentation::info "Скопируй конфиг на телефон и отсканируй QR / copy the config to a phone and scan the QR"
    presentation::info "Журнал / Log: ${STEPLOG_FILE}"
}

# @private Main / Главная функция
# @param $@ Arguments / Аргументы
wgv::main() {
    local parse=0
    wgv::parse_args "$@" || parse=$?
    if (( parse == 3 )); then
        wgv::help
        exit 0
    fi
    if (( parse != 0 )); then
        wgv::help >&2
        exit 2
    fi

    # --monitor: read-only state monitor instead of the wizard flow.
    # --monitor: read-only монитор состояния вместо потока визарда.
    if (( WGV_MONITOR == 1 )); then
        wgv::monitor_main
        exit $?
    fi

    if (( EUID != 0 )); then
        wizard::fail "Нужен root / root required
  Запусти / Run: sudo bs run examples/wireguard_wizard.sh
  Монитор доступен без root: --monitor / the monitor works without root: --monitor"
        exit 1
    fi

    steplog::init "${TMPDIR:-/tmp}/wireguard_wizard.log" "${WGV_VERBOSE}"
    steplog::on_exit wizard::__restore
    signal::on INT wizard::__restore

    wizard::__enter_alt
    if ! wizard::intro "WireGuard — VPN-визард / VPN wizard" \
        "Этот визард настраивает WireGuard VPN: сервер, пиры, клиенты." \
        "This wizard sets up WireGuard VPN: server, peers, clients." \
        "" \
        "server — интерфейс, ключи, запуск, автозапуск / interface, keys, start, autostart" \
        "peer   — добавить клиента в интерфейс / add a client to an interface" \
        "client — конфиг + QR для телефона / config + QR for a phone" \
        "backup — резервная копия / backup" \
        "" \
        "Приватные ключи не печатаются и не логируются." \
        "Private keys are never printed or logged."; then
        wgv::cancel "вступление / intro"
    fi

    wgv::choose_mode
    case "${WGV_MODE}" in
        server) wgv::ask_server ;;
        peer)   wgv::ask_peer ;;
        client) wgv::ask_client ;;
        backup) wgv::ask_backup ;;
    esac

    local summary=""
    case "${WGV_MODE}" in
        server) summary="$(wgv::server_summary)" ;;
        peer)   summary="$(wgv::peer_summary)" ;;
        client) summary="$(wgv::client_summary)" ;;
        backup) summary="Бэкап интерфейса ${WGV_IFACE} / backup of interface ${WGV_IFACE}"$'\n'"  → ${WIREGUARD_BACKUP_DIR}" ;;
    esac
    local confirm="n"
    wizard::yn confirm "Применить? / Apply?" "${summary}"
    if [[ "${confirm}" != "y" ]]; then
        wgv::cancel "подтверждение / confirmation"
    fi

    case "${WGV_MODE}" in
        server) wgv::apply_server; wgv::final_server ;;
        peer)   wgv::apply_peer;   wgv::final_server ;;
        client) wgv::apply_client; wgv::final_client ;;
        backup) wgv::apply_backup
            printf '\n'
            presentation::success "Резервная копия / Backup created"
            presentation::info "Путь / Path: ${BACKUP_PATH}"
            presentation::info "Журнал / Log: ${STEPLOG_FILE}" ;;
    esac
}

# ============================================================================
# Read-only monitor / Read-only монитор
#
# Line prefixes / Префиксы строк (collected, then rendered):
#   ##  section header      / заголовок раздела
#   !!  error / problem     / ошибка / проблема
#   ++  good / present      / хорошо / присутствует
#   @@  warning / degraded  / предупреждение / деградация
#   ~~  dim note            / тусклая заметка
#   ::  data row            / строка данных
#   >>  table row           / строка таблицы
# The monitor never prints private keys or preshared keys.
# Монитор никогда не печатает приватные ключи и preshared-ключи.
# ============================================================================

# @private Stat a file mode portably / Определить режим файла переносимо
# @param $1 Path / Путь
# @returns Mode string or empty / Строка режима или пусто
wgv::__mon_mode() {
    stat -c '%a' "${1}" 2>/dev/null || stat -f '%Lp' "${1}" 2>/dev/null || printf ''
}

# @private Format a byte count human-readably / Форматировать байты по-человечески
# @param $1 Bytes / Байты
# @returns e.g. 1.5MiB / например 1.5MiB
wgv::__mon_fmt_bytes() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b !~ /^[0-9]+$/) { printf "?"; exit }
        split("B KiB MiB GiB TiB", u, " ")
        i = 1
        while (b >= 1024 && i < 5) { b /= 1024; i++ }
        if (i == 1 || b >= 100 || b == int(b)) printf "%d%s", b, u[i]
        else             printf "%.1f%s", b, u[i]
    }'
}

# @private Format an age in seconds, short form / Форматировать возраст в секундах
# @param $1 Seconds / Секунды
# @returns e.g. 3m / например 3m
wgv::__mon_age() {
    local -i d="${1:-0}"
    (( d < 0 )) && d=0
    if (( d < 60 )); then printf '%ds' "${d}"
    elif (( d < 3600 )); then printf '%dm' $(( d / 60 ))
    elif (( d < 86400 )); then printf '%dh' $(( d / 3600 ))
    else printf '%dd' $(( d / 86400 ))
    fi
}

# @private Draw a level bar of width 8 / Нарисовать шкалу уровня шириной 8
# @param $1 Value / Значение
# @param $2 Max / Максимум
# @returns Bar of ▰/▱ / Шкала из ▰/▱
wgv::__mon_bar() {
    awk -v v="${1:-0}" -v m="${2:-0}" 'BEGIN {
        n = 8
        if (m <= 0 || v <= 0) { for (i = 0; i < n; i++) printf "▱"; exit }
        f = int(v * n / m + 0.5)
        if (f > n) f = n
        for (i = 0; i < n; i++) printf (i < f) ? "▰" : "▱"
    }'
}

# @private Collect one section: header / Собрать раздел: заголовок
wgv::__mon_header() {
    WGV_MONITOR_LINES+=("## WIREGUARD · LIVE")
    WGV_MONITOR_LINES+=("~~ read-only: только чтение, ничего не меняет / read-only, changes nothing")
    if (( EUID == 0 )); then
        WGV_MONITOR_LINES+=("++ права / privileges: root — все данные wg доступны / all wg data available")
    else
        WGV_MONITOR_LINES+=("@@ права / privileges: пользователь / user — wg-детали могут требовать root / wg details may need root")
    fi
}

# @private Collect one section: tools / Собрать раздел: инструменты
wgv::__mon_tools() {
    local -a tools=(wg wg-quick qrencode openssl systemctl)
    local -a missing=()
    local t
    for t in "${tools[@]}"; do
        utils::has "${t}" || missing+=("${t}")
    done
    if (( ${#missing[@]} == 0 )); then
        WGV_MONITOR_LINES+=("++ инструменты / tools: ${tools[*]} — все на месте / all present")
    else
        WGV_MONITOR_LINES+=("@@ инструменты / tools: нет / missing: ${missing[*]} — разделы без данных / sections degrade to no-data")
    fi
}

# @private Collect one section: directories / Собрать раздел: каталоги
wgv::__mon_dirs() {
    local -a dirs=("${WIREGUARD_CONFIG_DIR}" "${WIREGUARD_KEY_DIR}" "${WIREGUARD_BACKUP_DIR}")
    local d mode n
    for d in "${dirs[@]}"; do
        if [[ ! -d "${d}" ]]; then
            WGV_MONITOR_LINES+=("@@ ${d} — нет / missing (визард ещё не запускался / wizard has not run yet)")
            continue
        fi
        mode="$(wgv::__mon_mode "${d}")"
        n=0
        local f
        shopt -s nullglob
        # n=$(( n + 1 )), не (( n++ )): пост-инкремент из 0 дал бы статус 1
        # n=$(( n + 1 )), not (( n++ )): post-increment from 0 would return status 1
        for f in "${d}"/*; do n=$(( n + 1 )); done
        shopt -u nullglob
        WGV_MONITOR_LINES+=("++ ${d} · режим / mode ${mode:-?} · элементов / entries: ${n}")
    done
}

# @private Collect one section: interfaces + peers / Собрать раздел: интерфейсы + пиры
wgv::__mon_ifaces() {
    local -a confs=()
    local f
    shopt -s nullglob
    for f in "${WIREGUARD_CONFIG_DIR}"/*.conf; do
        [[ "${f}" == *_client.conf ]] && continue
        confs+=("${f}")
    done
    shopt -u nullglob

    if (( ${#confs[@]} == 0 )); then
        WGV_MONITOR_LINES+=("~~ интерфейсов нет / no interfaces — запусти визард / run the wizard")
        return 0
    fi

    local name mode pk now
    now="$(date +%s 2>/dev/null || printf 0)"
    for f in "${confs[@]}"; do
        name="${f##*/}"; name="${name%.conf}"
        mode="$(wgv::__mon_mode "${f}")"
        WGV_MONITOR_LINES+=("## ${name} · режим / mode ${mode:-?} · ${f}")

        if [[ -r "${f}" ]]; then
            local addr port
            addr="$(utils::quiet_err grep -m1 '^Address' "${f}" | cut -d= -f2- | tr -d ' ')"
            port="$(utils::quiet_err grep -m1 '^ListenPort' "${f}" | cut -d= -f2- | tr -d ' ')"
            WGV_MONITOR_LINES+=(":: адрес / address: ${addr:-нет данных / no data} · порт / port: ${port:-нет данных / no data}")
        else
            WGV_MONITOR_LINES+=("@@ конфиг не читается / config unreadable — нет данных / no data (нужен root / root needed)")
        fi

        pk="${WIREGUARD_KEY_DIR}/${name}_public.key"
        if [[ -r "${pk}" ]]; then
            WGV_MONITOR_LINES+=(":: pubkey: $(utils::quiet_err cat "${pk}")")
        else
            WGV_MONITOR_LINES+=("@@ pubkey — нет данных / no data (${pk} недоступен / unreadable)")
        fi

        if ! utils::has wg; then
            WGV_MONITOR_LINES+=("@@ wg нет / wg missing — статус и пиры без данных / status and peers unavailable")
            continue
        fi

        if utils::quiet wg show "${name}" >/dev/null 2>&1; then
            WGV_MONITOR_LINES+=("++ статус / status: поднят / up")
            wgv::__mon_peers "${name}" "${now}"
        else
            WGV_MONITOR_LINES+=("@@ статус / status: не поднят или нет доступа / down or no access")
        fi

        if utils::has systemctl; then
            local enabled
            enabled="$(utils::quiet_err systemctl is-enabled "wg-quick@${name}" 2>/dev/null)"
            case "${enabled}" in
                enabled)  WGV_MONITOR_LINES+=("++ autostart: включён / enabled") ;;
                disabled) WGV_MONITOR_LINES+=("@@ autostart: выключен / disabled") ;;
                *)        WGV_MONITOR_LINES+=("~~ autostart: нет данных / no data (${enabled:-—})") ;;
            esac
        fi
    done
}

# @private Collect peers of one running interface from wg dump / Собрать пиры интерфейса из wg dump
# @param $1 Interface / Интерфейс
# @param $2 Now epoch / Сейчас, epoch
wgv::__mon_peers() {
    local -r name="${1}" now="${2}"
    local -a rows=()
    local pk _psk ep allowed hs rx tx ka _fw
    local -i max=0
    while IFS=$'\t' read -r pk _psk ep allowed hs rx tx ka _fw; do
        [[ -n "${pk}" ]] || continue
        [[ "${pk}" == "public-key" ]] && continue
        [[ "${rx}" =~ ^[0-9]+$ ]] || rx=0
        [[ "${tx}" =~ ^[0-9]+$ ]] || tx=0
        (( rx > max )) && max=${rx}
        (( tx > max )) && max=${tx}
        rows+=("${pk}"$'\t'"${ep}"$'\t'"${allowed}"$'\t'"${hs}"$'\t'"${rx}"$'\t'"${tx}"$'\t'"${ka}")
    done < <(wg show "${name}" dump 2>/dev/null | tail -n +2)

    if (( ${#rows[@]} == 0 )); then
        WGV_MONITOR_LINES+=("~~ пиров нет / no peers")
        return 0
    fi

    local row dot short hsdisp bar_rx bar_tx age ts
    for row in "${rows[@]}"; do
        IFS=$'\t' read -r pk ep allowed hs rx tx ka <<< "${row}"
        short="${pk:0:10}…"
        # wg dump отдаёт latest-handshake в epoch-секундах; 0 = никогда
        # wg dump reports latest-handshake in epoch seconds; 0 = never
        if [[ -z "${hs}" || "${hs}" == "0" ]]; then
            dot="○"; hsdisp="никогда / never"
        elif [[ ! "${hs}" =~ ^[0-9]+$ ]] || (( hs > now )); then
            dot="◐"; hsdisp="нет данных / no data"
        else
            age=$(( now - hs ))
            if (( age < 180 )); then dot="●"; elif (( age < 900 )); then dot="◐"; else dot="○"; fi
            hsdisp="$(wgv::__mon_age "${age}")"
            hsdisp="${hsdisp} назад / ago"
        fi
        bar_rx="$(wgv::__mon_bar "${rx}" "${max}")"
        bar_tx="$(wgv::__mon_bar "${tx}" "${max}")"
        WGV_MONITOR_LINES+=(">> ${dot} ${short} ep:${ep:-—} ips:${allowed} ↓$(wgv::__mon_fmt_bytes "${rx}") ${bar_rx} ↑$(wgv::__mon_fmt_bytes "${tx}") ${bar_tx} hs:${hsdisp} ka:${ka:-?}s")
    done
}

# @private Collect one section: client configs / Собрать раздел: клиентские конфиги
wgv::__mon_clients() {
    local -a confs=()
    local f
    shopt -s nullglob
    for f in "${WIREGUARD_CONFIG_DIR}"/*_client.conf; do
        confs+=("${f}")
    done
    shopt -u nullglob

    if (( ${#confs[@]} == 0 )); then
        WGV_MONITOR_LINES+=("~~ клиентских конфигов нет / no client configs — режим «Клиент» визарда / wizard mode Client")
        return 0
    fi
    WGV_MONITOR_LINES+=("++ клиентские конфиги / client configs: ${#confs[@]}")
    local mode
    for f in "${confs[@]}"; do
        mode="$(wgv::__mon_mode "${f}")"
        if [[ "${mode}" == "600" ]]; then
            WGV_MONITOR_LINES+=(":: ${f##*/} · режим / mode ${mode} — ок / ok")
        else
            WGV_MONITOR_LINES+=("@@ ${f##*/} · режим / mode ${mode:-?} — секрет читается не только владельцем / secret readable beyond owner")
        fi
    done
}

# @private Collect all monitor sections / Собрать все разделы монитора
wgv::monitor_collect() {
    WGV_MONITOR_LINES=()
    wgv::__mon_header
    wgv::__mon_tools
    wgv::__mon_dirs
    wgv::__mon_ifaces
    wgv::__mon_clients
}

# @private Render one collected line with its prefix styling.
# @private Отрисовать одну собранную строку с её префиксным стилем.
# @param $1 Line / Строка
# @param $2 [optional] Width limit (0 = no limit) / [опц.] Ограничение ширины (0 = без лимита)
wgv::monitor_emit() {
    local -r line="${1}" width="${2:-0}"
    local style="" body=""
    case "${line}" in
        "## "*) style="1;36"; body="▐ ${line#\#\# }" ;;
        "!! "*) style="1;31"; body="✗ ${line#\!\! }" ;;
        "++ "*) style="32";   body="● ${line#\+\+ }" ;;
        "@@ "*) style="1;33"; body="▲ ${line#\@\@ }" ;;
        "~~ "*) style="2";    body="· ${line#\~\~ }" ;;
        ":: "*)
            wizard::__sgr '2'
            printf '  ┊ '
            wizard::__sgr_reset
            if (( width > 0 )); then
                printf '%s\n' "${line#\:\: }" | cut -c "1-$(( width - 4 ))"
            else
                printf '%s\n' "${line#\:\: }"
            fi
            return 0 ;;
        ">> "*) body="${line#\>\> }" ;;
        *)      body="${line}" ;;
    esac
    if (( width > 0 )) && (( ${#body} > width )); then
        body="${body:0:width}"
    fi
    if [[ -n "${style}" ]]; then
        wizard::__sgr "${style}"
        printf '%s\n' "${body}"
        wizard::__sgr_reset
    else
        printf '%s\n' "${body}"
    fi
    return 0
}

# @private Render collected lines to stdout with prefix styling.
# @private Отрисовать собранные строки в stdout с префиксными стилями.
wgv::monitor_render() {
    local line
    for line in ${WGV_MONITOR_LINES[@]+"${WGV_MONITOR_LINES[@]}"}; do
        wgv::monitor_emit "${line}" 0
    done
    return 0
}

# @private Restore the terminal on Ctrl-C inside the monitor loop.
# @private Восстановить терминал по Ctrl-C в цикле монитора.
wgv::monitor_cleanup() {
    wizard::__restore
    exit 130
}

# @private Draw one full-screen monitor frame (alternate buffer already
#   entered). Args: scroll offset, pause flag. Clamps the offset and
#   truncates rows to the terminal width.
# @private Нарисовать один полноэкранный кадр монитора (альтернативный
#   буфер уже вошёл). Аргументы: offset прокрутки, флаг паузы. Обрезает
#   offset и усекает строки до ширины терминала.
wgv::monitor_draw() {
    local -r off_in="${1:-0}" pause="${2:-0}"
    wizard::__term_size
    local -i w=${__WIZ_COLS} h=${__WIZ_LINES}
    local -i total=${#WGV_MONITOR_LINES[@]} vis=$(( h - 3 )) maxoff=0 off=${off_in}
    (( vis < 5 )) && vis=10
    (( total > vis )) && maxoff=$(( total - vis ))
    (( off > maxoff )) && off=${maxoff}
    (( off < 0 )) && off=0
    WGV_MONITOR_OFFSET=${off}
    local state="auto ${WGV_MONITOR_INTERVAL}s"
    (( pause == 1 )) && state="пауза / paused"
    wizard::__esc '2J'
    # 2J чистит экран, но не двигает курсор: без H кадры «едут» вниз
    # при каждой перерисовке. H прижимает каждый кадр к началу экрана.
    # 2J clears the screen but not the cursor: without H frames drift
    # downward on every redraw. H pins each frame to the top.
    wizard::__esc 'H'
    wizard::__sgr '1;36'
    # Хост, время и режим автообновления — в заголовке, чтобы футер с
    # клавишами гарантированно не переносился (даже на 80 колонках).
    # Host, time and refresh mode live in the title so the key footer
    # never wraps, even at 80 columns.
    printf '◆ WIREGUARD · LIVE MONITOR · %s · %s · %s\n' \
        "$(hostname 2>/dev/null || printf '?')" \
        "$(date +%H:%M:%S 2>/dev/null || printf '?')" \
        "${state}"
    wizard::__sgr_reset
    local -i i drawn=0
    local line
    for (( i = off; i < off + vis && i < total; i++ )); do
        line="${WGV_MONITOR_LINES[$i]}"
        wgv::monitor_emit "${line}" $(( w - 2 ))
        drawn=$(( drawn + 1 ))
    done
    local -r first=$(( off + 1 )) last=$(( off + drawn ))
    wizard::__sgr '2'
    # Короткая bilingual-подсказка, чтобы не переноситься даже на 80 колонках;
    # режим auto/пауза уже показан в заголовке.
    # Short bilingual hint so the footer never wraps even at 80 columns;
    # the auto/paused mode is already shown in the title.
    printf '%s\n' "${first}–${last} / ${total} · r · ↑↓/jk — прокрутка/scroll · Space — пауза/pause · q — выход/quit"
    wizard::__sgr_reset
    return 0
}

# @public Monitor entry point: one-shot text dump when stdout or stdin is
#   not a TTY (scripts, tests, logs), otherwise a full-screen refresh loop
#   in the alternate buffer. Read-only end to end.
# @public Точка входа монитора: разовый текстовый дамп, когда stdout или
#   stdin не является TTY (скрипты, тесты, логи), иначе полноэкранный цикл
#   обновления в альтернативном буфере. Read-only от начала до конца.
wgv::monitor_main() {
    wgv::monitor_collect
    if [[ ! -t 1 || ! -t 0 ]]; then
        wgv::monitor_render
        return 0
    fi
    signal::on INT wgv::monitor_cleanup
    signal::on TERM wgv::monitor_cleanup
    wizard::__enter_alt
    local key="" seq="" pause=0 off=0
    while :; do
        wgv::monitor_draw "${off}" "${pause}"
        if (( pause == 1 )); then
            IFS= read -rsn1 key || key="q"
        else
            # Таймаут = автообновление: пересобираем данные, а не только
            # часы. Pause замораживает и данные, и отсчёт.
            # Timeout = auto-refresh: re-collect data, not just the clock.
            # Pause freezes both data and the countdown.
            IFS= read -rsn1 -t "${WGV_MONITOR_INTERVAL}" key || {
                key=""
                wgv::monitor_collect
            }
        fi
        case "${key}" in
            $'\e')
                IFS= read -rsn2 -t 0.1 seq || seq=""
                case "${seq}" in
                    '[A') (( off > 0 )) && off=$(( off - 1 )) ;;
                    '[B') off=$(( off + 1 )) ;;
                esac
                ;;
            q|Q|й|Й) break ;;
            r|R|к|К) wgv::monitor_collect; off=0 ;;
            ' ') (( pause == 0 )) && pause=1 || pause=0 ;;
            k|K|л|Л) (( off > 0 )) && off=$(( off - 1 )) ;;
            j|J|о|О) off=$(( off + 1 )) ;;
        esac
    done
    wizard::__restore
    return 0
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]] || [[ -n "${BASH_EXECUTION_STRING:-}" ]]; then
    wgv::main "$@"
fi