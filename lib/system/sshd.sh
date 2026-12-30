#!/usr/bin/env bs
# shellcheck shell=bash
# lib/system/sshd.sh — server-side sshd config: parameter catalog with Russian
# tips, validation, hardening profiles, rendering, safe install with rollback
# lib/system/sshd.sh — серверный конфиг sshd: каталог параметров с русскими
# подсказками, валидация, профили, рендер, безопасная установка с откатом
#
# @depends core/lang, core/const, lib/io/streams
# @tier gnu-linux
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], arithmetic command (( )), array, local/declare flags / needs bash constructs: double-bracket [[ ]], arithmetic command (( )), array, local/declare flags

# Source Guard / Защита от повторной загрузки
bs::guard "LIB_SYSTEM_SSHD" || return 0

# Dependencies / Зависимости
bs::source_relative "../../core/lang.sh" "../../core/const.sh" "../io/streams.sh"

# @global SSHD_MARK_BEGIN — Sshd: managed-block begin marker (category: constant)
# @global SSHD_MARK_BEGIN — Sshd: маркер начала управляемого блока (категория: constant)
readonly SSHD_MARK_BEGIN="# BEGIN bs-sshd"
# @global SSHD_MARK_END — Sshd: managed-block end marker (category: constant)
# @global SSHD_MARK_END — Sshd: маркер конца управляемого блока (категория: constant)
readonly SSHD_MARK_END="# END bs-sshd"

# @global SSHD_SECTIONS — Sshd: ordered section names (category: constant)
# @global SSHD_SECTIONS — Sshd: упорядоченные имена секций (категория: constant)
declare -ga SSHD_SECTIONS=("Network" "Authentication" "Access Control" \
    "Forwarding" "Logging" "Display" "Cryptography" "SFTP" "Match")

# @global SSHD_PARAM_ORDER — Sshd: ordered catalog keys (category: constant)
# @global SSHD_PARAM_ORDER — Sshd: упорядоченные ключи каталога (категория: constant)
declare -ga SSHD_PARAM_ORDER=(Port ListenAddress AddressFamily LoginGraceTime \
    MaxStartups TCPKeepAlive ClientAliveInterval ClientAliveCountMax Compression \
    PermitRootLogin PasswordAuthentication PubkeyAuthentication \
    PermitEmptyPasswords KbdInteractiveAuthentication \
    ChallengeResponseAuthentication UseDNS AuthenticationMethods \
    MaxAuthTries MaxSessions AllowUsers AllowGroups DenyUsers DenyGroups \
    X11Forwarding AllowTcpForwarding AllowAgentForwarding GatewayPorts \
    PermitTunnel PermitOpen PermitListen DisableForwarding \
    SyslogFacility LogLevel Banner PrintMotd \
    Ciphers MACs KexAlgorithms HostKeyAlgorithms UsePAM \
    Subsystem ChrootDirectory ForceCommand PermitTTY)

# @global SSHD_PARAMS — Sshd: section|type|default|recommended|presets per param (category: constant)
# @global SSHD_PARAMS — Sshd: section|type|default|recommended|presets на параметр (категория: constant)
#   The 5th pipe-separated field is "name1:hint1|name2:hint2|..." and is used
#   by the wizard to show common values inline in input modals (presets row).
declare -gA SSHD_PARAMS=(
    [Port]='Network|port|22|22|2222:custom / 8022:web / 443:tls'
    [ListenAddress]='Network|addr|0.0.0.0|0.0.0.0|*:all / 127.0.0.1:loopback / 0.0.0.0:any'
    [AddressFamily]='Network|enum:any,inet,inet6|any|inet'
    [LoginGraceTime]='Network|time|120|30|60:medium / 15:strict'
    [MaxStartups]='Network|colon-ints|10:30:100|10:30:60|10:30:60:moderate / 5:10:30:strict'
    [PermitRootLogin]='Authentication|enum:yes,no,prohibit-password,forced-commands-only|prohibit-password|no|prohibit-password:recommended / no:strictest / forced-commands-only:scripts only'
    [PasswordAuthentication]='Authentication|bool|yes|no|no:keys only / yes:legacy OK'
    [PubkeyAuthentication]='Authentication|bool|yes|yes'
    [PermitEmptyPasswords]='Authentication|bool|no|no|no:never'
    [KbdInteractiveAuthentication]='Authentication|bool|yes|no|no:PAM off'
    [AuthenticationMethods]='Authentication|csv||publickey|publickey:keys only / publickey,password:keys + fallback / password:legacy only'
    [MaxAuthTries]='Authentication|int|6|3'
    [MaxSessions]='Authentication|int|10|5'
    [AllowUsers]='Access Control|userlist|||alice:example / @admins:NIS group'
    [AllowGroups]='Access Control|grouplist|||sshusers:NIS / wheel:admin'
    [X11Forwarding]='Forwarding|bool|no|no'
    [AllowTcpForwarding]='Forwarding|enum:yes,no,all,local,remote|yes|no'
    [Compression]='Network|enum:no,yes,delayed|delayed|no|delayed:on-demand / no:less CPU'
    [Banner]='Display|path|/etc/issue.net|/etc/issue.net|/etc/issue.net:default / /etc/banner:traditional / none:disabled'
    [LogLevel]='Logging|enum:QUIET,FATAL,ERROR,INFO,VERBOSE,DEBUG,DEBUG1,DEBUG2,DEBUG3|INFO|VERBOSE'
    [SyslogFacility]='Logging|enum:AUTH,DAEMON,USER,AUTHPRIV,LOCAL0,LOCAL1,LOCAL2,LOCAL3,LOCAL4,LOCAL5,LOCAL6,LOCAL7|AUTH|AUTH'
    [Ciphers]='Cryptography|csv||chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr'
    [MACs]='Cryptography|csv||hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-64-etm@openssh.com'
    [ChrootDirectory]='Match|string||%h|%h:user home / /home/%u:per user / /var/sftp:jailed chroot'
    [ForceCommand]='Match|string||internal-sftp|internal-sftp:SFTP-only / /bin/false:no shell / accept-and-lock:debug'

    [DenyUsers]='Access Control|userlist||'
    [DenyGroups]='Access Control|grouplist||'
    [AllowAgentForwarding]='Forwarding|bool|yes|no'
    [GatewayPorts]='Forwarding|enum:no,yes,clientspecified|no|no|no:not exposed / clientspecified:client decides / yes:exposed'
    [PermitTunnel]='Forwarding|enum:yes,no,point-to-point,ethernet|no|no'
    [KexAlgorithms]='Cryptography|csv||curve25519-sha256,curve25519-sha256@libssh.org,diffie-hellman-group-exchange-sha256'
    [HostKeyAlgorithms]='Cryptography|csv||'
    [UsePAM]='Cryptography|bool|yes|yes'
    [Subsystem]='SFTP|path|internal-sftp|internal-sftp'
    [PermitTTY]='Match|bool|yes|no'
    [ClientAliveInterval]='Network|time|0|0'
    [ClientAliveCountMax]='Network|int|3|2'
    [TCPKeepAlive]='Network|bool|yes|no|no:no probe / yes:probe by default'
    [ChallengeResponseAuthentication]='Authentication|bool|yes|no'
    [UseDNS]='Authentication|bool|yes|no'
    [PermitOpen]='Forwarding|enum:any,none|any|none'
    [PermitListen]='Forwarding|enum:any,none|any|none'
    [DisableForwarding]='Forwarding|bool|no|no'
    [PrintMotd]='Display|bool|yes|no'
)

# @global SSHD_RULES — Sshd: per-param validation grammar, bounds and empty
#   policy in "grammar|min|max|empty_policy" form (category: constant)
# @global SSHD_RULES — Sshd: грамматика валидации, границы и политика пустого
#   значения на параметр в форме "grammar|min|max|empty_policy" (категория: constant)
#   Grammar picks one closed rule set (see sshd::validate); min/max stay empty
#   when the grammar has no numeric bounds of its own; empty_policy is either
#   "reject" (empty input is an error) or "unset" (empty means the directive is
#   omitted and validate accepts it). Params without an entry here fall back to
#   the legacy SSHD_PARAMS type field.
declare -gA SSHD_RULES=(
    # Network
    [Port]='port|||reject'
    [ListenAddress]='listen|||reject'
    [AddressFamily]='enum|||reject'
    [LoginGraceTime]='time|||reject'
    [MaxStartups]='maxstartups|||reject'
    [TCPKeepAlive]='bool|||reject'
    [ClientAliveInterval]='time|||reject'
    [ClientAliveCountMax]='uint|||reject'
    [Compression]='enum|||reject'
    # Authentication
    [PermitRootLogin]='enum|||reject'
    [PasswordAuthentication]='bool|||reject'
    [PubkeyAuthentication]='bool|||reject'
    [PermitEmptyPasswords]='bool|||reject'
    [KbdInteractiveAuthentication]='bool|||reject'
    [AuthenticationMethods]='auth-methods|||unset'
    [MaxAuthTries]='uint|||reject'
    [MaxSessions]='uint|||reject'
    [UseDNS]='bool|||reject'
    [ChallengeResponseAuthentication]='bool|||reject'
    # Access Control
    [AllowUsers]='pattern-list|||unset'
    [AllowGroups]='pattern-list|||unset'
    [DenyUsers]='pattern-list|||unset'
    [DenyGroups]='pattern-list|||unset'
    # Forwarding
    [X11Forwarding]='bool|||reject'
    [AllowTcpForwarding]='enum|||reject'
    [AllowAgentForwarding]='bool|||reject'
    [GatewayPorts]='enum|||reject'
    [PermitTunnel]='enum|||reject'
    [PermitOpen]='forward-open|||reject'
    [PermitListen]='forward-listen|||reject'
    [DisableForwarding]='bool|||reject'
    # Logging / Display
    [SyslogFacility]='enum|||reject'
    [LogLevel]='enum|||reject'
    [Banner]='path-token|||reject'
    [PrintMotd]='bool|||reject'
    # Cryptography
    [Ciphers]='algorithm-list|||unset'
    [MACs]='algorithm-list|||unset'
    [KexAlgorithms]='algorithm-list|||unset'
    [HostKeyAlgorithms]='algorithm-list|||unset'
    [UsePAM]='bool|||reject'
    # Match-scoped / SFTP
    [Subsystem]='path-token|||reject'
    [ChrootDirectory]='path-token|||unset'
    [ForceCommand]='command|||unset'
    [PermitTTY]='bool|||reject'
    # Not a catalog param: Match criteria line of the wizard's Match modal.
    [Match]='match|||reject'
)

# @global SSHD_LAST_RELOAD_STATUS — Sshd: result of the last sshd::reload:
#   unset = no reload attempted, 0 = reload succeeded, other = actual error
#   code (category: variable)
# @global SSHD_LAST_RELOAD_STATUS — Sshd: результат последнего sshd::reload:
#   unset = reload не выполнялся, 0 = reload прошёл успешно, иначе фактический
#   код ошибки (категория: variable)
declare -g SSHD_LAST_RELOAD_STATUS=""

# @global SSHD_TIPS — Sshd: two-line Russian tip per param (category: constant)
# @global SSHD_TIPS — Sshd: двухстрочная русская подсказка на параметр (категория: constant)
declare -gA SSHD_TIPS=(
    [Port]=$'Сетевой порт sshd; 22 — стандарт, смена порта убирает часть шума ботов из логов.\nНе защита, а снижение шума; настраивайте firewall отдельно.'
    [ListenAddress]=$'На каких адресах слушать; 0.0.0.0 — все интерфейсы.\nСузьте до внешнего адреса, если сервер смотрит в несколько сетей.'
    [AddressFamily]=$'Семейство адресов: any/inet/inet6.\ninet отключает IPv6 — меньше поверхности, если IPv6 не нужен.'
    [LoginGraceTime]=$'Сколько секунд даётся на аутентификацию.\nКороче — быстрее рвутся «висящие» попытки входа.'
    [PermitRootLogin]=$'Разрешить вход root напрямую по SSH.\nno — самое строгое, prohibit-password — только по ключу.'
    [PasswordAuthentication]=$'Вход по паролю.\nno оставляет только ключи и закрывает перебор паролей.'
    [PubkeyAuthentication]=$'Вход по SSH-ключам; основной безопасный способ.\nДержите yes, если не используете только внешние методы входа.'
    [PermitEmptyPasswords]=$'Пустые пароли.\nno обязательно: пустой пароль — фактически вход без пароля.'
    [KbdInteractiveAuthentication]=$'Интерактивная аутентификация (PAM, OTP).\nno закрывает лишний путь, если PAM-вход не нужен.'
    [AuthenticationMethods]=$'Какие методы обязательны и в каком порядке.\npublickey требует ключ; можно комбинировать publickey,password.'
    [MaxAuthTries]=$'Сколько попыток аутентификации на соединение.\n3-5 заметно замедляет перебор паролей.'
    [MaxSessions]=$'Сколько сессий в одном SSH-соединении.\nМеньше — меньше возможностей для злоупотребления мультиплексированием.'
    [AllowUsers]=$'Белый список пользователей (через пробел).\nВсё, что не указано, не сможет войти — самый прямой контроль доступа.'
    [AllowGroups]=$'Белый список групп (через пробел).\nУдобнее списка пользователей при большой команде.'
    [DenyUsers]=$'Чёрный список пользователей (через пробел).\nИспользуйте, когда проще запретить несколько имён, чем перечислять разрешённые.'
    [DenyGroups]=$'Чёрный список групп (через пробел).\nДополняет белые списки, если часть групп входить не должна.'
    [X11Forwarding]=$'Проброс X11-графики через SSH.\nno закрывает лишний канал; включайте только при реальной необходимости.'
    [AllowTcpForwarding]=$'Проброс TCP-портов через соединение.\nno мешает использовать сервер как туннель — частая причина ужесточения.'
    [AllowAgentForwarding]=$'Проброс ssh-agent.\nno не даёт чужому процессу на сервере использовать ваши ключи.'
    [GatewayPorts]=$'Разрешить проброс портов не только на localhost.\nno безопаснее: туннели не открываются наружу.'
    [PermitTunnel]=$'Разрешить tun/tap-туннели (VPN через SSH).\nno закрывает превращение SSH в VPN.'
    [SyslogFacility]=$'Категория syslog для логов sshd.\nAUTH/AUTHPRIV удобны для отдельного разбора ssh-событий.'
    [LogLevel]=$'Подробность логов.\nVERBOSE фиксирует отпечатки ключей и помогает разбирать входы.'
    [Ciphers]=$'Разрешённые шифры (через запятую).\nСписок короче — только современные AEAD-шифры.'
    [MACs]=$'Разрешённые коды аутентификации сообщений.\nETM-варианты (…-etm) предпочтительнее.'
    [KexAlgorithms]=$'Алгоритмы обмена ключами.\nОставьте современные (curve25519, group-exchange-sha256).'
    [HostKeyAlgorithms]=$'Алгоритмы подписи ключа хоста.\nПусто — значение по умолчанию; заполняйте только при требованиях политики.'
    [UsePAM]=$'Использовать PAM для сессий и аутентификации.\nyes нужен для большинства дистрибутивов и управления ограничениями.'
    [Subsystem]=$'Определение подсистемы sftp.\ninternal-sftp не требует отдельного бинарника и поддерживает chroot.'
    [ChrootDirectory]=$'Каталог-тюрьма внутри Match-блока.\n%h — домашний каталог; требует владельца root и прав 755.'
    [ForceCommand]=$'Принудительная команда внутри Match.\ninternal-sftp превращает доступ в чистый SFTP-доступ.'
    [PermitTTY]=$'Выдавать ли псевдотерминал внутри Match.\nno для SFTP-тюрьмы: терминал не нужен.'
    [MaxStartups]=$'Старт:рейт:фул — лимиты неаутентифицированных соединений.\n10:30:60 — мягче дефолта, защищает от переполнения на пиках.'
    [TCPKeepAlive]=$'Отправлять TCP-пакеты для проверки «жив ли клиент».\nno экономит трафик и сразу отлавливает мёртвые сессии.'
    [ClientAliveInterval]=$'Интервал секунд бездействия, после которого sshd спрашивает клиента «ты тут?».\n0 (по умолчанию) — не проверять; 300 — разумно.'
    [ClientAliveCountMax]=$'Сколько «ты тут?» подряд без ответа — потом разрыв.\n2-3 для большинства, 0 — отключает проверки вообще.'
    [Compression]=$'Включить ли сжатие SSH-сессии.\ndelayed ждёт запроса клиента; no часто безопаснее по CPU.'
    [ChallengeResponseAuthentication]=$'PAM-вызовы (kbd-interactive).\nno для серверов с ключами — лишний путь атаки.'
    [UseDNS]=$'Резолвить имя клиента при подключении.\nno отключает обратный DNS — экономит секунды и не светит имя.'
    [PermitOpen]=$'Какие tcp-порты клиент может пробрасывать через -L/-R.\nnone жёстко запрещает туннель; any снимает ограничения.'
    [PermitListen]=$'Какие серверные порты клиент может экспортировать через -R.\nnone жёстко запрещает; any разрешает -R на любом порту.'
    [DisableForwarding]=$'Отключить все виды проброса одной директивой.\nno обходит AllowTcpForwarding и подобные, удобно для SFTP-тюрьмы.'
    [Banner]=$'Файл-баннер перед запросом пароля или ключа.\n/etc/issue.net — стандартное место; none отключает баннер, пустое значение не допускается.'
    [PrintMotd]=$'Печатать /etc/motd после входа.\nno отключает лишний вывод; motd удобнее делать отдельным механизмом.'
)

# @description List catalog entries as TSV; optional section filter.
# @description Вывести записи каталога как TSV; опциональный фильтр по секции.
# @param $1 [optional] Section / Секция
# @stdout name<TAB>section<TAB>type<TAB>default<TAB>recommended
sshd::param_list() {
    local -r filter="${1:-}"
    local name section
    for name in "${SSHD_PARAM_ORDER[@]}"; do
        section="${SSHD_PARAMS[$name]%%|*}"
        if is::not_empty "${filter}" && [[ "${section}" != "${filter}" ]]; then
            continue
        fi
        io::streams::printf '%s\t%s\n' "${name}" "${SSHD_PARAMS[$name]}"
    done
}

# @description Parameter type / Тип параметра
# @param $1 Param name / Имя параметра
# @stdout type / тип
sshd::param_type() {
    local -r name="${1:?param name required}"
    local -r meta="${SSHD_PARAMS[$name]:-}"
    is::empty "${meta}" && return "${LIB_ERROR_INVALID_ARGS}"
    local rest="${meta#*|}"
    io::streams::print "${rest%%|*}"
}

# @description Validation rule for a param: "grammar|min|max|empty_policy"
#   (see SSHD_RULES). Empty string when the param has no rule entry — callers
#   then fall back to the legacy SSHD_PARAMS type field.
# @description Правило валидации параметра: «грамматика|min|max|empty_policy»
#   (см. SSHD_RULES). Пустая строка, если записи о правиле нет — вызывающий
#   код тогда откатывается к legacy-полю type в SSHD_PARAMS.
# @param $1 Param name / Имя параметра
# @stdout rule / правило
sshd::param_rule() {
    local -r name="${1:?param name required}"
    io::streams::print "${SSHD_RULES[${name}]:-}"
}

# @description Two-line Russian tip / Двухстрочная русская подсказка
# @param $1 Param name / Имя параметра
# @stdout tip / подсказка
sshd::param_desc() {
    local -r name="${1:?param name required}"
    local -r tip="${SSHD_TIPS[$name]:-}"
    is::empty "${tip}" && return "${LIB_ERROR_INVALID_ARGS}"
    io::streams::print "${tip}"
}

# @description Default value / Значение по умолчанию
# @param $1 Param name / Имя параметра
# @stdout value / значение
sshd::param_default() {
    local -r name="${1:?param name required}"
    local -r meta="${SSHD_PARAMS[$name]:-}"
    is::empty "${meta}" && return "${LIB_ERROR_INVALID_ARGS}"
    local rest="${meta#*|*|}"
    io::streams::print "${rest%%|*}"
}

# @description Recommended value / Рекомендуемое значение
# @param $1 Param name / Имя параметра
# @stdout value / значение
sshd::param_recommended() {
    local -r name="${1:?param name required}"
    local -r meta="${SSHD_PARAMS[$name]:-}"
    is::empty "${meta}" && return "${LIB_ERROR_INVALID_ARGS}"
    # Strip section|type| then strip default| to leave recommended (4th field).
    local rest="${meta#*|*|}"
    rest="${rest#*|}"
    io::streams::print "${rest%%|*}"
}

# @description Preset hints for input modals ("name:hint|name:hint|...").
#   5th pipe-separated field in SSHD_PARAMS. May be empty if no presets
#   were registered for this key. Returned verbatim, no parsing.
# @description Подсказки пресетов для модалки ввода ("name:hint|...").
#   5-е pipe-разделённое поле в SSHD_PARAMS. Пустая строка, если пресетов
#   нет. Отдаётся как есть, без разбора.
# @param $1 Param name / Имя параметра
# @stdout presets / пресеты
sshd::param_presets() {
    local -r name="${1:?param name required}"
    local -r meta="${SSHD_PARAMS[$name]:-}"
    is::empty "${meta}" && return 0
    local rest="${meta#*|*|}"
    rest="${rest#*|}"
    rest="${rest#*|}"
    io::streams::print "${rest}"
}

# @private Print the single bilingual rejection reason for NAME and return
#   LIB_ERROR_INVALID_INPUT. One reason line per rejected value, repo stderr
#   convention ("ru / en").
# @private Напечатать единственную двуязычную причину отклонения NAME и вернуть
#   LIB_ERROR_INVALID_INPUT. Одна строка причины на отклонённое значение,
#   конвенция stderr репозитория («ru / en»).
sshd::__reject() {
    io::streams::eprint "sshd: ${1}: ${2}"
    return "${LIB_ERROR_INVALID_INPUT}"
}

# @private Digits-only shape check; the uint grammar is shape-only, there is
#   no numeric cap here.
# @private Проверка формы «только цифры»; грамматика uint не накладывает
#   числового предела.
sshd::__is_uint() {
    [[ "$1" =~ ^[0-9]+$ ]]
}

# @private Strip leading zeros; the result is empty for an all-zero number.
#   Caller must have shape-checked digits first.
# @private Убрать ведущие нули; результат пуст для числа из одних нулей.
#   Вызывающий обязан сначала проверить форму «только цифры».
sshd::__strip_leading_zeros() {
    local -r p="$1"
    io::streams::printn "${p#"${p%%[!0]*}"}"
}

# @private Port token: "*" or digits 1..65535. The length guard before 10# is
#   mandatory: 10# wraps to negative on huge digit strings.
# @private Токен порта: «*» или цифры 1..65535. Охрана по длине перед 10#
#   обязательна: 10# переполняется в отрицательные на длинных строках цифр.
sshd::__check_fwd_port() {
    local -r name="$1" port="$2"
    if [[ "${port}" == "*" ]]; then
        return "${E_SUCCESS}"
    fi
    if ! sshd::__is_uint "${port}" || (( ${#port} > 5 )) \
        || (( 10#${port} < 1 || 10#${port} > 65535 )); then
        sshd::__reject "${name}" "порт 1..65535 или * / port 1..65535 or *"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    return "${E_SUCCESS}"
}

# @private bool grammar: yes/no (man-page wording for boolean options),
#   case-insensitive: upstream parse_flag routes every boolean option through
#   parse_multistate, which compares variants with strcasecmp, so YES/No/...
#   are accepted by the real sshd.
# @private Грамматика bool: yes/no (формулировка man page для логических опций),
#   без учёта регистра: вышестоящий parse_flag ведёт каждую логическую опцию
#   через parse_multistate, который сверяет варианты через strcasecmp, поэтому
#   YES/No/... принимает и настоящий sshd.
sshd::__validate_bool() {
    local -r name="$1" value="$2"
    case "${value,,}" in
        yes|no) return "${E_SUCCESS}" ;;
    esac
    sshd::__reject "${name}" "ожидаются yes или no / expected yes or no"
}

# @private uint grammar: shape-only non-negative integer.
# @private Грамматика uint: целое неотрицательное, только форма.
sshd::__validate_uint() {
    local -r name="$1" value="$2"
    sshd::__is_uint "${value}" && return "${E_SUCCESS}"
    sshd::__reject "${name}" "ожидается целое число ≥ 0 / expected an integer ≥ 0"
}

# @private enum grammar: one of the variants from the type=enum:... field.
#   $3 is the type string; empty or non-enum is a schema inconsistency.
#   Case-insensitive except PermitTunnel: upstream parse_multistate (bool
#   flags, AddressFamily, PermitRootLogin, Compression, GatewayPorts,
#   AllowTcpForwarding) and log_level_number/log_facility_number (LogLevel,
#   SyslogFacility) compare with strcasecmp, but PermitTunnel compares
#   tunmode_desc with strcmp, so its variants stay case-sensitive.
# @private Грамматика enum: один из вариантов из поля type=enum:...
#   $3 — строка типа; пустая или не-enum — несогласованность схемы.
#   Без учёта регистра, кроме PermitTunnel: вышестоящий parse_multistate
#   (логические флаги, AddressFamily, PermitRootLogin, Compression,
#   GatewayPorts, AllowTcpForwarding) и log_level_number/log_facility_number
#   (LogLevel, SyslogFacility) сверяют через strcasecmp, а PermitTunnel
#   сравнивает tunmode_desc через strcmp, поэтому его варианты остаются
#   чувствительными к регистру.
sshd::__validate_enum() {
    local -r name="$1" value="$2" ptype="$3"
    if [[ "${ptype}" != enum:* ]]; then
        # Rule says enum but the type field is not: invalid call/schema.
        # Грамматика enum, но поле типа не enum: неверный вызов/схема.
        return "${LIB_ERROR_INVALID_ARGS}"
    fi
    local -r variants="${ptype#enum:}"
    # Запятая — разделитель вариантов, значение с ней матчилось бы как
    # подстрока всего списка / a comma is the variant separator, a value
    # containing one would match the whole list as a substring
    if [[ "${value}" != *,* && ",${variants}," == *",${value},"* ]]; then
        return "${E_SUCCESS}"
    fi
    # Повторная проверка без учёта регистра (см. DocBlock: PermitTunnel —
    # единственное исключение, у вышестоящего strcmp).
    # Case-insensitive retry (see DocBlock: PermitTunnel is the sole
    # exception, upstream compares it with strcmp).
    if [[ "${name}" != "PermitTunnel" ]]; then
        local -r lvalue="${value,,}" lhaystack=",${variants,,},"
        if [[ "${lvalue}" != *,* && "${lhaystack}" == *",${lvalue},"* ]]; then
            return "${E_SUCCESS}"
        fi
    fi
    sshd::__reject "${name}" "один из: ${variants} / one of: ${variants}"
}

# @private port grammar: digits, length >5 is out of range, then 1..65535.
#   Leading zeros are fine ("00022"). The length guard before 10# is mandatory.
# @private Грамматика port: цифры, длина >5 — вне диапазона, затем 1..65535.
#   Ведущие нули допустимы («00022»). Охрана по длине перед 10# обязательна.
sshd::__validate_port() {
    local -r name="$1" value="$2"
    if ! sshd::__is_uint "${value}"; then
        sshd::__reject "${name}" "порт: только цифры / port: digits only"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if (( ${#value} > 5 )) || (( 10#${value} < 1 || 10#${value} > 65535 )); then
        sshd::__reject "${name}" "порт 1..65535 / port 1..65535"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    return "${E_SUCCESS}"
}

# @private time grammar: one or more "number[suffix]" parts (s/m/h/d/w).
#   Upstream convtime is more permissive, but the man page documents only this
#   shape; the catalog stays strict.
# @private Грамматика time: одна или несколько частей «число[суффикс]»
#   (s/m/h/d/w). Вышестоящий convtime мягче, но man page документирует только
#   эту форму; каталог остаётся строгим.
sshd::__validate_time() {
    local -r name="$1" value="$2"
    [[ "${value}" =~ ^([0-9]+[smhdw]?)+$ ]] && return "${E_SUCCESS}"
    sshd::__reject "${name}" "формат времени: 45, 10m, 1h30m / time format: 45, 10m, 1h30m"
}

# @private maxstartups grammar: "N" or "start:rate:full" (1 or 3 parts).
#   One part: integer > 0, no INT_MAX cap. Three parts: start > 0, rate 1..100
#   inclusive, full > start strictly (stricter than upstream, which allows
#   equality). Two-part, 4+-part and "default" are rejected; comparisons are
#   string-based on zero-stripped digits (no 10# overflow on long inputs).
# @private Грамматика maxstartups: «N» или «старт:рейт:фул» (1 или 3 части).
#   Одна часть: целое > 0, предела INT_MAX нет. Три части: старт > 0, рейт
#   1..100 включительно, фул строго больше старта (строже вышестоящего, где
#   разрешено равенство). Две части, 4+ и «default» отклоняются; сравнения
#   строковые по цифрам без ведущих нулей (без переполнения 10#).
sshd::__validate_maxstartups() {
    local -r name="$1" value="$2"
    local -r fmt="формат 10 или 10:30:60 (старт:рейт:фул) / format 10 or 10:30:60 (start:rate:full)"
    local nocols="${value//:/}"
    local -i ncolons=$(( ${#value} - ${#nocols} ))
    if (( ncolons == 0 )); then
        local -r z="$(sshd::__strip_leading_zeros "${value}")"
        if ! sshd::__is_uint "${value}" || [[ -z "${z}" ]]; then
            sshd::__reject "${name}" "${fmt}"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        return "${E_SUCCESS}"
    fi
    if (( ncolons != 2 )); then
        sshd::__reject "${name}" "${fmt}"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    local start rest rate full
    start="${value%%:*}"
    rest="${value#*:}"
    rate="${rest%%:*}"
    full="${rest#*:}"
    local -r start_z="$(sshd::__strip_leading_zeros "${start}")"
    local -r full_z="$(sshd::__strip_leading_zeros "${full}")"
    if ! sshd::__is_uint "${start}" || [[ -z "${start_z}" ]]; then
        sshd::__reject "${name}" "старт должен быть целым > 0 / start must be an integer > 0"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    # Rate: 1..100 inclusive. Compare on zero-stripped digits: string order
    # equals numeric order only at equal length, so guard by length first:
    # >3 digits is out of range; at exactly 3 digits lexicographic order is
    # numeric order; fewer digits are always < 100.
    # Рейт: 1..100 включительно. Сравнение по цифрам без ведущих нулей:
    # строковый порядок равен числовому лишь при равной длине, поэтому
    # сначала охрана по длине: >3 цифр — вне диапазона; ровно 3 цифры —
    # лексикографический порядок = числовому; меньше цифр всегда < 100.
    local -r rate_z="$(sshd::__strip_leading_zeros "${rate}")"
    if ! sshd::__is_uint "${rate}" || [[ -z "${rate_z}" ]] \
        || (( ${#rate_z} > 3 )) || { (( ${#rate_z} == 3 )) && [[ "${rate_z}" > "100" ]]; }; then
        sshd::__reject "${name}" "рейт 1..100 / rate 1..100"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if ! sshd::__is_uint "${full}" || [[ -z "${full_z}" ]]; then
        sshd::__reject "${name}" "фул должен быть целым > 0 / full must be an integer > 0"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if (( ${#full_z} < ${#start_z} )) \
        || { (( ${#full_z} == ${#start_z} )) && [[ ! "${full_z}" > "${start_z}" ]]; }; then
        sshd::__reject "${name}" "фул должен быть больше старта / full must be greater than start"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    return "${E_SUCCESS}"
}

# @private auth-methods grammar (AuthenticationMethods). The dispatcher already
#   trimmed the value (unset policy). Whitespace-split tokens; "any" is valid
#   only as the sole token. Each other token: leading/trailing comma and ",,"
#   create empty elements (fail); comma-split elements are truncated at the
#   first ":" (method:options); the name must be a known method, case-sensitive.
# @private Грамматика auth-methods (AuthenticationMethods). Диспетчер уже
#   обрезал значение (политика unset). Токены через пробел; «any» допустим
#   только единственным токеном. Каждый другой токен: ведущая/хвостовая запятая
#   и «,,» дают пустые элементы (отклонение); элементы режутся по первой «:»
#   (метод:опции); имя должно быть известным методом, регистр важен.
sshd::__validate_auth_methods() {
    local -r name="$1" value="$2"
    # Local IFS: strict-mode callers may set IFS without space (bs::strict
    # uses $'\n\t'); splitting must not depend on the ambient IFS.
    # Локальный IFS: у вызывающего в строгом режиме IFS может быть без пробела
    # (bs::strict использует $'\n\t'); разбиение не должно зависеть от IFS.
    local IFS=$' \t\n'
    local -a toks=()
    read -ra toks <<< "${value}"
    if (( ${#toks[@]} == 0 )); then
        sshd::__reject "${name}" "нужен хотя бы один метод / at least one method is required"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    local -a methods=(none publickey gssapi-with-mic password keyboard-interactive hostbased)
    local -i ntoks=${#toks[@]}
    local tok elem m
    for tok in "${toks[@]}"; do
        if [[ "${tok}" == "any" ]]; then
            # "any" — только единственный токен, в обе стороны / only as the
            # sole token, in both directions
            if (( ntoks != 1 )); then
                sshd::__reject "${name}" "any допустим только единственным значением / any is valid only as the sole value"
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
            continue
        fi
        if [[ "${tok}" == ,* || "${tok}" == *, || "${tok}" == *",,"* ]]; then
            sshd::__reject "${name}" "пустой метод между запятыми / empty method between commas"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        # Split on "," keeping empty elements (strsep semantics), no IFS games.
        # Режем по «,» с сохранением пустых элементов (семантика strsep), без
        # игр с IFS. Без отрицательных индексов — Bash 4.2 их не поддерживает.
        local -a rest_elems=()
        local rest="${tok}"
        while :; do
            if [[ "${rest}" == *,* ]]; then
                rest_elems+=("${rest%%,*}")
                rest="${rest#*,}"
            else
                rest_elems+=("${rest}")
                break
            fi
        done
        for elem in "${rest_elems[@]}"; do
            elem="${elem%%:*}"
            local -i ok=0
            for m in "${methods[@]}"; do
                [[ "${elem}" == "${m}" ]] && { ok=1; break; }
            done
            if (( ok == 0 )); then
                sshd::__reject "${name}" "неизвестный метод «${elem}»; разрешены: ${methods[*]} / unknown method «${elem}»; allowed: ${methods[*]}"
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
        done
    done
    return "${E_SUCCESS}"
}

# @private pattern-list grammar (AllowUsers/AllowGroups/DenyUsers/DenyGroups).
#   Dispatcher trimmed the value (unset policy). Space-separated patterns;
#   "," is not a separator and not a legal pattern char, so "a b" passes while
#   "a,b" fails.
# @private Грамматика pattern-list (AllowUsers/AllowGroups/DenyUsers/DenyGroups).
#   Диспетчер обрезал значение (политика unset). Шаблоны через пробел; «,» не
#   разделитель и не допустимый символ шаблона, поэтому «a b» проходит, а
#   «a,b» — нет.
sshd::__validate_pattern_list() {
    local -r name="$1" value="$2"
    # Local IFS: strict-mode callers may set IFS without space (bs::strict
    # uses $'\n\t'); splitting must not depend on the ambient IFS.
    # Локальный IFS: у вызывающего в строгом режиме IFS может быть без пробела
    # (bs::strict использует $'\n\t'); разбиение не должно зависеть от IFS.
    local IFS=$' \t\n'
    local -a toks=()
    read -ra toks <<< "${value}"
    if (( ${#toks[@]} == 0 )); then
        sshd::__reject "${name}" "нужен хотя бы один шаблон / at least one pattern is required"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    local tok
    for tok in "${toks[@]}"; do
        if [[ ! "${tok}" =~ ^[A-Za-z0-9_.@*!?/-]+$ ]]; then
            sshd::__reject "${name}" "шаблоны вида user, @group, !deny через пробел / patterns like user, @group, !deny separated by spaces"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
    done
    return "${E_SUCCESS}"
}

# @private forward-open / forward-listen grammar (PermitOpen/PermitListen).
#   $3: open|listen. Whitespace-split tokens; "any"/"none" (case-sensitive)
#   are valid only as the first token, other tokens may follow. A token with
#   "/" fails (hpdelim splits on it). Bracketed tokens need "]"; the suffix
#   must be ":port" (end fails for both kinds — bare "[::1]" is "bad port
#   number"). Unbracketed: split at the first ":"; port is "*" or digits
#   1..65535; open requires an explicit colon, listen also allows a bare-port
#   token ("*" or digits). Hosts are never validated (empty host is OK,
#   oracle ":22" passes).
# @private Грамматика forward-open / forward-listen (PermitOpen/PermitListen).
#   $3: open|listen. Токены через пробел; «any»/«none» (регистр важен) допустимы
#   только первым токеном, остальные могут следовать. Токен со «/» отклоняется
#   (hpdelim режет по нему). Скобочный токен требует «]»; суффикс обязан быть
#   «:порт» (конец отклоняется для обоих видов — голое «[::1]» это «bad port
#   number»). Без скобок: разбор по первой «:»; порт — «*» или цифры 1..65535;
#   open требует явное двоеточие, listen допускает и токен-голый-порт («*» или
#   цифры). Хосты не валидируются (пустой хост допустим, оракул «:22» проходит).
sshd::__validate_forward() {
    local -r name="$1" value="$2" kind="$3"
    # Local IFS: strict-mode callers may set IFS without space (bs::strict
    # uses $'\n\t'); splitting must not depend on the ambient IFS.
    # Локальный IFS: у вызывающего в строгом режиме IFS может быть без пробела
    # (bs::strict использует $'\n\t'); разбиение не должно зависеть от IFS.
    local IFS=$' \t\n'
    local -a toks=()
    read -ra toks <<< "${value}"
    if (( ${#toks[@]} == 0 )); then
        sshd::__reject "${name}" "нужен хотя бы один токен / at least one token is required"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    local tok
    local -i idx=0
    for tok in "${toks[@]}"; do
        if [[ "${tok}" == "any" || "${tok}" == "none" ]]; then
            if (( idx > 0 )); then
                sshd::__reject "${name}" "any/none допустимы только первым токеном / any/none are valid only as the first token"
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
            (( idx += 1 ))
            continue
        fi
        if [[ "${tok}" == */* ]]; then
            sshd::__reject "${name}" "слэш в токене не допустим / slash in token is not allowed"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        if [[ "${tok}" == *"["* ]]; then
            if [[ "${tok}" != *"]"* ]]; then
                sshd::__reject "${name}" "парная ] для [ / matching ] for ["
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
            # Plain local, not -r: the loop re-declares it each iteration and
            # readonly would fail on the second bracketed token.
            # Обычный local, не -r: цикл переопределяет его каждую итерацию,
            # readonly упал бы на втором токене с скобками.
            local suffix="${tok#*\]}"
            if [[ -z "${suffix}" ]]; then
                # Голое «[::1]» — "bad port number" для обоих видов / bare
                # "[::1]" is "bad port number" for both kinds
                sshd::__reject "${name}" "после ] ожидается :порт / after ] expect :port"
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
            if [[ "${suffix}" != :* ]]; then
                sshd::__reject "${name}" "после ] ожидается :порт / after ] expect :port"
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
            sshd::__check_fwd_port "${name}" "${suffix#:}" || return "${LIB_ERROR_INVALID_INPUT}"
        elif [[ "${tok}" == *:* ]]; then
            local port="${tok#*:}"
            if [[ -z "${port}" ]]; then
                sshd::__reject "${name}" "пустой порт после : / empty port after :"
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
            sshd::__check_fwd_port "${name}" "${port}" || return "${LIB_ERROR_INVALID_INPUT}"
        elif [[ "${kind}" == "listen" ]]; then
            # Головой токен для listen — порт: "*" или цифры / bare token for
            # listen is a port: "*" or digits
            sshd::__check_fwd_port "${name}" "${tok}" || return "${LIB_ERROR_INVALID_INPUT}"
        else
            # open требует явное двоеточие: голое имя хоста — ошибка / open
            # requires an explicit colon: a bare host name is an error
            sshd::__reject "${name}" "ожидается host:порт / expected host:port"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        (( idx += 1 ))
    done
    return "${E_SUCCESS}"
}

# @private listen grammar (ListenAddress). One token, or three: address plus
#   the literal lowercase "rdomain" and a free-form value. Address token:
#   contains "[" → "]" required, then end is OK ("[::1]" listens on port 0)
#   or ":digits 1..65535" (no "*", no 0); anything else after "]" fails.
#   Without "[": ≥2 colons → accept whole (bare IPv6); 0–1 colons with "/" →
#   fail; exactly 1 colon → split at the first, empty host fails, empty port
#   fails, port digits 1..65535 (length-guarded); 0 colons → bare host OK
#   (never validated).
# @private Грамматика listen (ListenAddress). Один токен или три: адрес плюс
#   литерал «rdomain» (строчные) и произвольное значение. Токен адреса:
#   содержит «[» → обязателен «]», затем конец допустим («[::1]» слушает на
#   порту 0) либо «:цифры 1..65535» (без «*», без 0); всё остальное после «]»
#   — отклонение. Без «[»: ≥2 двоеточий → принимаем целиком (голый IPv6);
#   0–1 двоеточий со «/» → отклонение; ровно 1 двоеточие → разбор по первому,
#   пустой хост — отклонение, пустой порт — отклонение, порт — цифры
#   1..65535 (с охраной длины); 0 двоеточий → голое имя хоста допустимо (не
#   валидируется).
sshd::__validate_listen() {
    local -r name="$1" value="$2"
    # Local IFS: strict-mode callers may set IFS without space (bs::strict
    # uses $'\n\t'); splitting must not depend on the ambient IFS.
    # Локальный IFS: у вызывающего в строгом режиме IFS может быть без пробела
    # (bs::strict использует $'\n\t'); разбиение не должно зависеть от IFS.
    local IFS=$' \t\n'
    local -a toks=()
    read -ra toks <<< "${value}"
    if (( ${#toks[@]} == 0 )); then
        sshd::__reject "${name}" "нужен адрес / an address is required"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if (( ${#toks[@]} != 1 && ${#toks[@]} != 3 )); then
        sshd::__reject "${name}" "формат: адрес или «адрес rdomain N» / format: address or «address rdomain N»"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if (( ${#toks[@]} == 3 )) && [[ "${toks[1]}" != "rdomain" ]]; then
        sshd::__reject "${name}" "второй токен должен быть rdomain / the second token must be rdomain"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    local -r addr="${toks[0]}"
    if [[ "${addr}" == *"["* ]]; then
        if [[ "${addr}" != *"]"* ]]; then
            sshd::__reject "${name}" "парная ] для [ / matching ] for ["
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        local -r suffix="${addr#*\]}"
        if [[ -z "${suffix}" ]]; then
            # «[::1]» без порта — допустимо, слушает порт 0 / "[::1]" without
            # a port is fine, it listens on port 0
            return "${E_SUCCESS}"
        fi
        if [[ "${suffix}" != :* ]]; then
            sshd::__reject "${name}" "после ] ожидается :порт / after ] expect :port"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        local -r port="${suffix#:}"
        # Здесь без «*» и без 0 / no "*" and no 0 here
        if ! sshd::__is_uint "${port}" || (( ${#port} > 5 )) \
            || (( 10#${port} < 1 || 10#${port} > 65535 )); then
            sshd::__reject "${name}" "порт 1..65535 / port 1..65535"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        return "${E_SUCCESS}"
    fi
    local nocols="${addr//:/}"
    local -i ncolons=$(( ${#addr} - ${#nocols} ))
    if (( ncolons >= 2 )); then
        # Голый IPv6 — принимаем как есть / bare IPv6 — accept as-is
        return "${E_SUCCESS}"
    fi
    if [[ "${addr}" == */* ]]; then
        # 0–1 двоеточия и есть «/» — неверная форма address:port / 0–1 colons
        # with "/" is a wrong address:port shape
        sshd::__reject "${name}" "слэш в адресе не допустим / slash in address is not allowed"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if (( ncolons == 0 )); then
        # Голое имя хоста — не валидируем / bare host name — not validated
        return "${E_SUCCESS}"
    fi
    # Ровно одно двоеточие: host:port / exactly one colon: host:port
    local -r host="${addr%%:*}"
    local -r port="${addr#*:}"
    if [[ -z "${host}" ]]; then
        # Пустой хост детерминированно падает на getaddrinfo("") / an empty
        # host fails deterministically in getaddrinfo("")
        sshd::__reject "${name}" "пустой хост перед : / empty host before :"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if [[ -z "${port}" ]]; then
        sshd::__reject "${name}" "пустой порт после : / empty port after :"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if ! sshd::__is_uint "${port}" || (( ${#port} > 5 )) \
        || (( 10#${port} < 1 || 10#${port} > 65535 )); then
        sshd::__reject "${name}" "порт 1..65535 / port 1..65535"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    return "${E_SUCCESS}"
}

# @private match grammar (the wizard's Match criteria line). Space-separated
#   form only; a token containing "=" fails with a hint toward the space form
#   (wizard-stricter, upstream also has keyword=value via strprefix). A token
#   starting with "#" is a comment: parsing stops, the rest is ignored.
#   Keywords are case-insensitive: "all" must be alone; "invalid-user" takes no
#   argument and combines freely; "user"/"group"/"host" take one free-form
#   argument; "address"/"localaddress" take an address list (comma-split keeping
#   empties, one leading "!" stripped, empty element fails); "localport" takes
#   digits 0..65535 (0 is valid); "rdomain"/"version" take free-form arguments.
#   Unknown keyword fails. Zero attributes fail.
# @private Грамматика match (строка критериев Match в мастер). Только форма
#   через пробел; токен со «=» отклоняется с подсказкой про форму через
#   пробел (строже мастера, у вышестоящего есть и keyword=value через strprefix).
#   Токен с «#» в начале — комментарий: разбор останавливается, остаток
#   игнорируется. Ключевые слова без учёта регистра: «all» должен быть один;
#   «invalid-user» не принимает аргумент и свободно сочетается; «user»/«group»/
#   «host» берут один произвольный аргумент; «address»/«localaddress» — список
#   адресов (запор по «,» с сохранением пустых, один ведущий «!» снимается,
#   пустой элемент — отклонение); «localport» — цифры 0..65535 (0 допустим);
#   «rdomain»/«version» — произвольные аргументы. Неизвестное ключевое слово —
#   отклонение. Ноль атрибутов — отклонение.
sshd::__validate_match() {
    local -r name="$1" value="$2"
    # Local IFS: strict-mode callers may set IFS without space (bs::strict
    # uses $'\n\t'); splitting must not depend on the ambient IFS.
    # Локальный IFS: у вызывающего в строгом режиме IFS может быть без пробела
    # (bs::strict использует $'\n\t'); разбиение не должно зависеть от IFS.
    local IFS=$' \t\n'
    local -a toks=()
    read -ra toks <<< "${value}"
    if (( ${#toks[@]} == 0 )); then
        sshd::__reject "${name}" "нужен хотя бы один атрибут / at least one attribute is required"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    # Phase 1: active tokens only; stop at the first "#" comment token.
    # Фаза 1: только активные токены; останавливаемся на первом токене-комментарии «#».
    local -a active=()
    local tok
    local -i i=0
    for (( i = 0; i < ${#toks[@]}; i++ )); do
        tok="${toks[$i]}"
        if [[ "${tok}" == \#* ]]; then
            break
        fi
        if [[ "${tok}" == *=* ]]; then
            sshd::__reject "${name}" "форма keyword=value не поддерживается, пишите через пробел: «Match User alice» / the keyword=value form is not supported, use the space form: «Match User alice»"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        active+=("${tok}")
    done
    if (( ${#active[@]} == 0 )); then
        # «Match # comment» — ноль атрибутов / "Match # comment" — zero attributes
        sshd::__reject "${name}" "нужен хотя бы один атрибут / at least one attribute is required"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    # Phase 2: validate keywords and arguments.
    # Фаза 2: проверка ключевых слов и аргументов.
    local -i nactive=${#active[@]}
    local -i pos=0
    local -i seen_attr=0
    local kw arg lc
    for (( pos = 0; pos < nactive; pos++ )); do
        kw="${active[$pos]}"
        lc="${kw,,}"
        case "${lc}" in
            all)
                # «all» должен быть единственным / "all" must be alone
                if (( seen_attr > 0 || pos + 1 < nactive )); then
                    sshd::__reject "${name}" "all должен быть единственным атрибутом / all must be the only attribute"
                    return "${LIB_ERROR_INVALID_INPUT}"
                fi
                ;;
            invalid-user)
                # Без аргумента, сочетается свободно / no argument, combines freely
                ;;
            user|group|host)
                if (( pos + 1 >= nactive )); then
                    sshd::__reject "${name}" "после ${lc} нужен аргумент / ${lc} requires an argument"
                    return "${LIB_ERROR_INVALID_INPUT}"
                fi
                (( pos += 1 ))
                ;;
            address|localaddress)
                if (( pos + 1 >= nactive )); then
                    sshd::__reject "${name}" "после ${lc} нужен аргумент / ${lc} requires an argument"
                    return "${LIB_ERROR_INVALID_INPUT}"
                fi
                (( pos += 1 ))
                arg="${active[$pos]}"
                # Comma-split keeping empties; strip ONE leading "!"; empty
                # element fails. Non-CIDR strings pass as wildcard patterns.
                # Запор по «,» с сохранением пустых; один ведущий «!» снимается;
                # пустой элемент — отклонение. Не-CIDR строки проходят как
                # шаблоны-подстановки. Без отрицательных индексов (Bash 4.2).
                local -a elems=()
                local rest="${arg}"
                while :; do
                    if [[ "${rest}" == *,* ]]; then
                        elems+=("${rest%%,*}")
                        rest="${rest#*,}"
                    else
                        elems+=("${rest}")
                        break
                    fi
                done
                local elem
                for elem in "${elems[@]}"; do
                    elem="${elem#!}"
                    if [[ -z "${elem}" ]]; then
                        sshd::__reject "${name}" "пустой элемент в списке адресов / empty element in the address list"
                        return "${LIB_ERROR_INVALID_INPUT}"
                    fi
                done
                ;;
            localport)
                if (( pos + 1 >= nactive )); then
                    sshd::__reject "${name}" "после localport нужен аргумент / localport requires an argument"
                    return "${LIB_ERROR_INVALID_INPUT}"
                fi
                (( pos += 1 ))
                arg="${active[$pos]}"
                # Digits 0..65535, 0 valid (a2port strtonum 0..65535); strip
                # leading zeros before the length guard so long zero-padded
                # values still work. All-zeros means 0 — valid, and 10# must
                # not see an empty string.
                # Цифры 0..65535, 0 допустим (a2port: strtonum 0..65535);
                # ведущие нули снимаем до охраны длины, чтобы длинные
                # значения с нулями работали. Все нули — это 0, допустимо;
                # 10# не должен увидеть пустую строку.
                local lp_z
                lp_z="$(sshd::__strip_leading_zeros "${arg}")"
                if ! sshd::__is_uint "${arg}"; then
                    sshd::__reject "${name}" "localport: цифры 0..65535 / localport: digits 0..65535"
                    return "${LIB_ERROR_INVALID_INPUT}"
                fi
                if [[ -n "${lp_z}" ]] && { (( ${#lp_z} > 5 )) || (( 10#${lp_z} > 65535 )); }; then
                    sshd::__reject "${name}" "localport: цифры 0..65535 / localport: digits 0..65535"
                    return "${LIB_ERROR_INVALID_INPUT}"
                fi
                ;;
            rdomain|version)
                # Произвольный аргумент / free-form argument
                if (( pos + 1 >= nactive )); then
                    sshd::__reject "${name}" "после ${lc} нужен аргумент / ${lc} requires an argument"
                    return "${LIB_ERROR_INVALID_INPUT}"
                fi
                (( pos += 1 ))
                ;;
            *)
                sshd::__reject "${name}" "неизвестный атрибут «${kw}» / unknown attribute «${kw}»"
                return "${LIB_ERROR_INVALID_INPUT}"
            esac
        (( seen_attr += 1 ))
    done
    return "${E_SUCCESS}"
}

# @private algorithm-list grammar (Ciphers/MACs/KexAlgorithms/HostKeyAlgorithms).
#   Dispatcher trimmed the value (unset policy). A first character "-" accepts
#   the value as-is; otherwise strip exactly one leading "+"/"^" (empty remainder
#   fails). Internal whitespace fails (upstream: "extra arguments at end of
#   line"). Comma-split tolerates empty elements (skip); each non-empty element
#   must match the algorithm name shape — sshd -t is the final gate.
# @private Грамматика algorithm-list (Ciphers/MACs/KexAlgorithms/HostKeyAlgorithms).
#   Диспетчер обрезал значение (политика unset). Первый символ «-» принимает
#   значение как есть; иначе снимаем ровно один ведущий «+»/«^» (пустой остаток —
#   отклонение). Внутренние пробелы — отклонение (у вышестоящего «extra arguments
#   at end of line»). Запор по «,» допускает пустые элементы (пропуск); каждый
#   непустой элемент обязан соответствовать форме имени алгоритма — финальный
#   гейт всё равно sshd -t.
sshd::__validate_algorithm_list() {
    local -r name="$1" value="$2"
    local -r first="${value:0:1}"
    if [[ "${first}" == "-" ]]; then
        return "${E_SUCCESS}"
    fi
    local body
    case "${value}" in
        # Снимаем ровно один ведущий «+» или «^» / strip exactly one leading
        # "+" or "^"; a lone prefix leaves an empty remainder (rejected below).
        +*) body="${value#+}" ;;
        ^*) body="${value#^}" ;;
        *)  body="${value}" ;;
    esac
    if [[ -z "${body}" ]]; then
        sshd::__reject "${name}" "пустой список алгоритмов / empty algorithm list"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if [[ "${body}" =~ [[:space:]] ]]; then
        # Внутренний пробел — у вышестоящего «extra arguments at end of line» /
        # internal whitespace is "extra arguments at end of line" upstream
        sshd::__reject "${name}" "пробел внутри списка алгоритмов не допустим / whitespace inside the algorithm list is not allowed"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    # Comma-split keeping empties; empty elements are skipped (cipher loop
    # "p && *p != '\0'"). No IFS games, no negative indices (Bash 4.2).
    # Запор по «,» с сохранением пустых; пустые элементы пропускаются (цикл
    # cipher «p && *p != '\0'»). Без игр с IFS и без отрицательных индексов.
    local -a elems=()
    local rest="${body}"
    while :; do
        if [[ "${rest}" == *,* ]]; then
            elems+=("${rest%%,*}")
            rest="${rest#*,}"
        else
            elems+=("${rest}")
            break
        fi
    done
    local elem
    for elem in "${elems[@]}"; do
        [[ -n "${elem}" ]] || continue
        if [[ ! "${elem}" =~ ^[A-Za-z0-9@._][A-Za-z0-9@._-]*$ ]]; then
            sshd::__reject "${name}" "имя алгоритма вида aes256-ctr / algorithm name like aes256-ctr"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
    done
    return "${E_SUCCESS}"
}

# @private path-token grammar (Banner/Subsystem/ChrootDirectory). Shape-only
#   path/token: letters, digits, and ._%/- — no spaces, no control characters
#   (caught globally). sshd -t is the final gate.
# @private Грамматика path-token (Banner/Subsystem/ChrootDirectory). Только
#   форма пути/токена: буквы, цифры и ._%/- — без пробелов, без управляющих
#   символов (ловятся глобально). Финальный гейт — sshd -t.
sshd::__validate_path_token() {
    local -r name="$1" value="$2"
    if [[ ! "${value}" =~ ^[A-Za-z0-9._%/-]+$ ]]; then
        sshd::__reject "${name}" "путь/токен без пробелов / path/token without spaces"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    return "${E_SUCCESS}"
}

# @description Validate a value for a catalog parameter.
# @description Проверить значение параметра каталога.
#   Order: control characters are rejected globally first (\n, \r, \t — a
#   value can never inject a new directive into the rendered config), then the
#   SSHD_RULES grammar of the parameter is applied, one closed rule set per
#   parameter. Parameters without a rule fall back to the legacy SSHD_PARAMS
#   type. Empty-value policy comes from the rule: "unset" trims the value and
#   accepts an empty result (the directive is omitted), "reject" fails on
#   empty. Each rejection prints one bilingual reason line to stderr.
#   Порядок: управляющие символы отклоняются глобально первыми (\n, \r, \t —
#   значение не может внедрить новую директиву в отрендеренный конфиг), затем
#   применяется грамматика SSHD_RULES параметра — один замкнутый набор правил
#   на параметр. Параметры без правила откатываются к legacy-типу из
#   SSHD_PARAMS. Политика пустого значения берётся из правила: «unset» обрезает
#   значение и принимает пустой результат (директива опускается), «reject» —
#   отклоняет пустое. Каждая отклонение печатает одну двуязычную строку причины
#   в stderr.
# @param $1 Param name / Имя параметра
# @param $2 Value / Значение
# @return 0 valid or empty-under-unset; LIB_ERROR_INVALID_INPUT invalid
#   (including empty-under-reject); LIB_ERROR_INVALID_ARGS unknown parameter,
#   unknown type or invalid call.
# @return 0 — допустимо либо пусто при unset; LIB_ERROR_INVALID_INPUT —
#   недопустимо (включая пусто при reject); LIB_ERROR_INVALID_ARGS — неизвестный
#   параметр, неизвестный тип или неверный вызов.
sshd::validate() {
    local -r name="${1:?param name required}"
    local -r raw="${2-}"
    # Управляющие символы — глобально для всех путей / control characters —
    # global for every path
    if [[ "${raw}" == *$'\n'* || "${raw}" == *$'\r'* || "${raw}" == *$'\t'* ]]; then
        sshd::__reject "${name}" "управляющие символы не допустимы / control characters are not allowed"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    local -r rule="${SSHD_RULES[$name]:-}"
    if [[ -n "${rule}" ]]; then
        # Форма правила: grammar|min|max|empty_policy; min/max зарезервированы
        # для числовых грамматик и пусты у всех текущих записей.
        # Rule form: grammar|min|max|empty_policy; min/max are reserved for
        # numeric grammars and empty for every current entry.
        local -r grammar="${rule%%|*}"
        local -r policy="${rule##*|}"
        local val="${raw}"
        if [[ "${policy}" == "unset" ]]; then
            # str::trim здесь не подключён — инлайн-обрезка / str::trim is not
            # sourced here — inline trim
            val="${val#"${val%%[![:space:]]*}"}"
            val="${val%"${val##*[![:space:]]}"}"
            [[ -z "${val}" ]] && return "${E_SUCCESS}"
        elif [[ -z "${val}" ]]; then
            sshd::__reject "${name}" "пустое значение не допускается для этого параметра / empty value is not accepted for this parameter"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
        # Строка типа для схемы-сообщений; пуста для Match, у которого нет
        # записи SSHD_PARAMS. / Type string for schema messages; empty for
        # Match, which has no SSHD_PARAMS entry.
        local ptype=""
        local -r meta="${SSHD_PARAMS[$name]:-}"
        if [[ -n "${meta}" ]]; then
            ptype="${meta#*|}"
            ptype="${ptype%%|*}"
        fi
        # Bare calls are guarded with || rc=$?: under a caller's set -e a bare
        # failing call would abort the shell instead of propagating the code.
        # Голые вызовы под охраной || rc=$?: под set -e вызывающего голой
        # упавший вызов прервал бы шелл вместо передачи кода.
        local -i rc=0
        case "${grammar}" in
            bool)           sshd::__validate_bool "${name}" "${val}" || rc=$? ;;
            uint)           sshd::__validate_uint "${name}" "${val}" || rc=$? ;;
            enum)           sshd::__validate_enum "${name}" "${val}" "${ptype}" || rc=$? ;;
            port)           sshd::__validate_port "${name}" "${val}" || rc=$? ;;
            time)           sshd::__validate_time "${name}" "${val}" || rc=$? ;;
            maxstartups)    sshd::__validate_maxstartups "${name}" "${val}" || rc=$? ;;
            auth-methods)   sshd::__validate_auth_methods "${name}" "${val}" || rc=$? ;;
            pattern-list)   sshd::__validate_pattern_list "${name}" "${val}" || rc=$? ;;
            forward-open)   sshd::__validate_forward "${name}" "${val}" open || rc=$? ;;
            forward-listen) sshd::__validate_forward "${name}" "${val}" listen || rc=$? ;;
            listen)         sshd::__validate_listen "${name}" "${val}" || rc=$? ;;
            match)          sshd::__validate_match "${name}" "${val}" || rc=$? ;;
            algorithm-list) sshd::__validate_algorithm_list "${name}" "${val}" || rc=$? ;;
            path-token)     sshd::__validate_path_token "${name}" "${val}" || rc=$? ;;
            command)        return "${E_SUCCESS}" ;;
            *)              return "${LIB_ERROR_INVALID_ARGS}" ;;
        esac
        return "${rc}"
    fi
    # Нет правила — legacy-откат по полю типа SSHD_PARAMS / no rule — legacy
    # fallback on the SSHD_PARAMS type field
    local ltype
    ltype="$(sshd::param_type "${name}")" || return "${LIB_ERROR_INVALID_ARGS}"
    sshd::__validate_legacy "${ltype}" "${raw}" || return $?
    return "${E_SUCCESS}"
}

# @private Legacy validation by the SSHD_PARAMS type field, kept verbatim for
#   parameters without an SSHD_RULES entry (fallback path of sshd::validate).
#   Rejects control characters is NOT done here — the dispatcher already did.
# @private Legacy-валидация по полю типа SSHD_PARAMS, сохранена дословно для
#   параметров без записи SSHD_RULES (путь отката sshd::validate). Управляющие
#   символы здесь НЕ отклоняются — диспетчер уже сделал это.
sshd::__validate_legacy() {
    local -r type="$1" value="$2"
    local entry
    case "${type}" in
        bool)
            [[ "${value}" == "yes" || "${value}" == "no" ]] || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        int)
            [[ "${value}" =~ ^[0-9]+$ ]] || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        port)
            [[ "${value}" =~ ^[0-9]{1,5}$ ]] || return "${LIB_ERROR_INVALID_INPUT}"
            # 10#: без этого "08" парсился бы как восьмеричное число / without
            # it "08" would parse as octal and spam stderr
            local -i port_num=$(( 10#${value} ))
            (( port_num >= 1 && port_num <= 65535 )) || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        enum:*)
            # Запятая — разделитель вариантов, значение с ней матчилось бы как
            # подстрока всего списка / a comma is the variant separator, a value
            # containing one would match the whole list as a substring
            [[ "${value}" != *,* ]] || return "${LIB_ERROR_INVALID_INPUT}"
            [[ ",${type#enum:}," == *",${value},"* ]] || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        string)
            [[ -n "${value}" && "${value}" =~ ^[A-Za-z0-9._@%/-]+$ ]] || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        userlist|grouplist)
            local IFS=','
            local -a parts=()
            read -ra parts <<< "${value}"
            (( ${#parts[@]} > 0 )) || return "${LIB_ERROR_INVALID_INPUT}"
            for entry in "${parts[@]}"; do
                [[ "${entry}" =~ ^[A-Za-z_][A-Za-z0-9_.@-]*$ ]] || return "${LIB_ERROR_INVALID_INPUT}"
            done
            ;;
        csv)
            [[ -n "${value}" ]] || return "${LIB_ERROR_INVALID_INPUT}"
            local IFS=','
            local -a toks=()
            read -ra toks <<< "${value}"
            for entry in "${toks[@]}"; do
                [[ "${entry}" =~ ^[A-Za-z0-9@._+-]+$ ]] || return "${LIB_ERROR_INVALID_INPUT}"
            done
            ;;
        path)
            [[ "${value}" =~ ^/[^[:space:]]*$ || "${value}" == "internal-sftp" ]] || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        addr)
            # IPv4 с октетами ≤255; IPv6 — hex+двоеточия, минимум одно ":",
            # без ":::". Тонкая форма: финальный гейт всё равно sshd -t /
            # IPv4 with octets ≤255; IPv6 — hex+colons, at least one ":",
            # no ":::". Shape only: sshd -t is the final gate anyway
            if [[ "${value}" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
                local IFS='.'
                local -a octets=()
                read -ra octets <<< "${value}"
                # Без -i: присваивание "08" в integer-переменную само по себе
                # упало бы с octal-ошибкой / no -i: assigning "08" into an
                # integer variable would itself fail with an octal error
                local octet
                for octet in "${octets[@]}"; do
                    (( 10#${octet} <= 255 )) || return "${LIB_ERROR_INVALID_INPUT}"
                done
            elif [[ "${value}" != "*" && ( "${value}" != *:* || ! "${value}" =~ ^[0-9A-Fa-f:]+$ || "${value}" == *:::* ) ]]; then
                return "${LIB_ERROR_INVALID_INPUT}"
            fi
            ;;
        time)
            [[ "${value}" =~ ^[0-9]+[smhd]?$ ]] || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        colon-ints)
            # Двоеточие-разделённые положительные целые (до 4-х частей):
            # 10:30:100 — формат MaxStartups и подобных / 10:30:100.
            [[ "${value}" =~ ^[0-9]+(:[0-9]+){0,3}$ ]] || return "${LIB_ERROR_INVALID_INPUT}"
            ;;
        *)
            return "${LIB_ERROR_INVALID_ARGS}"
            ;;
    esac
    return "${E_SUCCESS}"
}

# @description Hardening profile as name=value lines. strict extends basic,
# paranoid extends strict (later lines win on consume).
# @description Профиль ужесточения как строки name=value. strict включает
# basic, paranoid включает strict (при потреблении побеждают поздние строки).
# @param $1 Profile name / Имя профиля
# @stdout name=value lines / строки name=value
sshd::profile() {
    local -r name="${1:?profile name required}"
    case "${name}" in
        basic)
            cat <<'EOF'
PubkeyAuthentication=yes
PasswordAuthentication=no
PermitRootLogin=prohibit-password
X11Forwarding=no
MaxAuthTries=5
LoginGraceTime=60
EOF
            ;;
        strict)
            sshd::profile basic
            cat <<'EOF'
PermitRootLogin=no
AllowTcpForwarding=no
AllowAgentForwarding=no
PermitEmptyPasswords=no
KbdInteractiveAuthentication=no
MaxAuthTries=3
LoginGraceTime=30
LogLevel=VERBOSE
AuthenticationMethods=publickey
EOF
            ;;
        paranoid)
            sshd::profile strict
            cat <<'EOF'
AddressFamily=inet
GatewayPorts=no
PermitTunnel=no
MaxSessions=3
SyslogFacility=AUTHPRIV
Ciphers=chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr
MACs=hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-64-etm@openssh.com
KexAlgorithms=curve25519-sha256,curve25519-sha256@libssh.org,diffie-hellman-group-exchange-sha256
EOF
            ;;
        *)
            return "${LIB_ERROR_INVALID_ARGS}"
            ;;
    esac
}

# @description Render a config from stdin; parameters are ordered by the
# catalog, Match blocks are emitted verbatim and indented.
# @description Отрендерить конфиг из stdin; параметры упорядочены по
# каталогу, Match-блоки выводятся дословно с отступом.
#   Grammar / Грамматика:
#     name=value        main parameter / основной параметр
#     @match C          open Match block with criteria C / открыть Match-блок
#     <blank>           close the current Match block / закрыть Match-блок
# @stdin name=value lines / строки name=value
# @stdout config text / текст конфига
sshd::render() {
    local -A main=()
    local -a blocks=()
    local -i in_match=0
    local line
    while IFS= read -r line || is::not_empty "${line}"; do
        if [[ "${line}" == "@match "* ]]; then
            in_match=1
            blocks+=("Match ${line#@match }")
            continue
        fi
        if is::empty "${line}"; then
            if (( in_match )); then blocks+=(""); in_match=0; fi
            continue
        fi
        if (( in_match )); then
            blocks+=("    ${line/=/ }")
        else
            main["${line%%=*}"]="${line#*=}"
        fi
    done

    io::streams::print "# Managed by BS sshd wizard / Сгенерировано визардом BS"
    io::streams::print "${SSHD_MARK_BEGIN}"
    local name value section last_section=""
    for name in "${SSHD_PARAM_ORDER[@]}"; do
        value="${main[$name]:-}"
        is::empty "${value}" && continue
        section="${SSHD_PARAMS[$name]%%|*}"
        [[ "${section}" == "Match" ]] && continue
        if [[ "${section}" != "${last_section}" ]]; then
            io::streams::printf '\n# --- %s ---\n' "${section}"
            last_section="${section}"
        fi
        if [[ "${name}" == "Subsystem" ]]; then
            io::streams::printf 'Subsystem sftp %s\n' "${value}"
        else
            io::streams::printf '%s %s\n' "${name}" "${value}"
        fi
    done
    if (( ${#blocks[@]} > 0 )); then
        io::streams::printf '\n'
        local b
        for b in "${blocks[@]}"; do io::streams::print "${b}"; done
    fi
    io::streams::print "${SSHD_MARK_END}"
}

# @global BS_SSHD_DIR — Sshd: drop-in config dir (category: hook)
# @global BS_SSHD_DIR — Sshd: каталог drop-in конфигов (категория: hook)
declare -g BS_SSHD_DIR="/etc/ssh/sshd_config.d"
# @global BS_SSHD_MAIN — Sshd: main sshd config path (category: hook)
# @global BS_SSHD_MAIN — Sshd: путь к основному конфигу sshd (категория: hook)
declare -g BS_SSHD_MAIN="/etc/ssh/sshd_config"
# @global BS_SSHD_BIN — Sshd: sshd binary or test mock (category: hook)
# @global BS_SSHD_BIN — Sshd: бинарник sshd или мок для тестов (категория: hook)
declare -g BS_SSHD_BIN="sshd"
# @global BS_SSHD_SERVICE — Sshd: systemd service name (category: hook)
# @global BS_SSHD_SERVICE — Sshd: имя systemd-сервиса (категория: hook)
declare -g BS_SSHD_SERVICE="sshd"
# @global BS_SSHD_DRY_RUN — Sshd: 1 = no writes/reload (category: hook)
# @global BS_SSHD_DRY_RUN — Sshd: 1 = без записи и reload (категория: hook)
declare -g BS_SSHD_DRY_RUN=0
# @global BS_SSHD_DROPIN — Sshd: drop-in file name (category: hook)
# @global BS_SSHD_DROPIN — Sshd: имя drop-in файла (категория: hook)
declare -g BS_SSHD_DROPIN="99-bs.conf"

# @description Report missing optional runtime pieces (never fails).
# @description Сообщить об отсутствующих необязательных частях (не падает).
sshd::init() {
    is::command "${BS_SSHD_BIN}" || io::streams::eprint "sshd не найден / not found: ${BS_SSHD_BIN}"
    is::dir "${BS_SSHD_DIR}" || io::streams::eprint "каталог / dir отсутствует / missing: ${BS_SSHD_DIR}"
    return "${E_SUCCESS}"
}

# @description Validate a config file with `sshd -t`. A non-zero exit whose
#   stderr contains ONLY the "no hostkeys available -- exiting." message is
#   treated as a pass: that message is about host key material (e.g. keys
#   unreadable by the calling user), not about the config — the config itself
#   parsed fine. Mixed errors still fail with the original exit code.
# @description Проверить конфиг через `sshd -t`. Ненулевой код выхода, чей
#   stderr содержит ТОЛЬКО сообщение "no hostkeys available -- exiting.",
#   считается успехом: это сообщение о материалах ключей хоста (например
#   ключи недоступны вызывающему пользователю), а не о конфиге — сам конфиг
#   распарсен исправно. Смешанные ошибки по-прежнему провал с исходным кодом.
# @param $1 Config file / Файл конфига
# @return sshd exit code; LIB_ERROR_DEPENDENCY_MISSING if sshd absent
sshd::test() {
    local -r file="${1:?config file required}"
    is::file "${file}" || return "${LIB_ERROR_FILE_NOT_FOUND}"
    if ! is::command "${BS_SSHD_BIN}"; then
        return "${LIB_ERROR_DEPENDENCY_MISSING}"
    fi
    # stderr захватывается в файл (не $()): код выхода sshd нужен вызывающему
    # как есть, а подпроцесс потерял бы side effects.
    # stderr is captured to a file (not $()): the sshd exit code is needed
    # as-is by the caller, and a subshell would lose side effects.
    local errf rc=0
    errf="$(mktemp "${TMPDIR:-/tmp}/bs-sshd-test.XXXXXX")" || return "${LIB_ERROR_FILE_OPERATION}"
    "${BS_SSHD_BIN}" -t -f "${file}" 2>"${errf}" || rc=$?
    if (( rc != 0 )) && [[ -s "${errf}" ]]; then
        local -i bad=0
        local line
        while IFS= read -r line || [[ -n "${line}" ]]; do
            line="${line#"${line%%[![:space:]]*}"}"
            line="${line%"${line##*[![:space:]]}"}"
            [[ -z "${line}" ]] && continue
            [[ "${line}" == *"no hostkeys available"* ]] || bad=1
        done < "${errf}"
        (( bad == 0 )) && rc=0
    fi
    rm -f -- "${errf}"
    return "${rc}"
}

# @description Copy a file to `<file>.bak.<timestamp>`; print the backup path.
# @description Скопировать файл в `<file>.bak.<timestamp>`; вывести путь копии.
# @param $1 File / Файл
# @stdout Backup path / Путь копии
sshd::backup() {
    local -r file="${1:?file required}"
    is::file "${file}" || return "${LIB_ERROR_FILE_NOT_FOUND}"
    # Разрешение по секундам: два backup подряд не должны молча перезаписать
    # друг друга / second resolution: two backups in a row must not silently
    # overwrite each other
    local -r base="${file}.bak.$(date +%Y%m%d%H%M%S)"
    local dest="${base}"
    local -i n=1
    while [[ -e "${dest}" ]]; do
        dest="${base}.${n}"
        (( n += 1 ))
    done
    cp -a -- "${file}" "${dest}" || return "${LIB_ERROR_FILE_OPERATION}"
    io::streams::print "${dest}"
}

# @description Reload the sshd service (systemctl), honoring dry-run. Records
#   the outcome in SSHD_LAST_RELOAD_STATUS: left unset on dry-run (no reload
#   attempted), 0 on success, the actual error code otherwise (e.g.
#   LIB_ERROR_DEPENDENCY_MISSING when systemctl is absent). A caller that
#   needs the status must call this directly, not via $(...) — the global is
#   assigned in the caller's shell only on a direct call.
# @description Перезагрузить сервис sshd (systemctl), с учётом dry-run.
#   Результат записывается в SSHD_LAST_RELOAD_STATUS: при dry-run не задан
#   (reload не выполнялся), 0 при успехе, иначе фактический код ошибки
#   (например LIB_ERROR_DEPENDENCY_MISSING, если systemctl отсутствует).
#   Вызывающему, которому нужен статус, нельзя вызывать это через $(...) —
#   глобальная присваивается в шелле вызывающего только при прямом вызове.
# @return 0 ok; LIB_ERROR_DEPENDENCY_MISSING if systemctl absent
# @return 0 — успех; LIB_ERROR_DEPENDENCY_MISSING — systemctl отсутствует
sshd::reload() {
    if (( BS_SSHD_DRY_RUN == 1 )); then
        io::streams::eprint "dry-run: systemctl reload ${BS_SSHD_SERVICE}"
        return "${E_SUCCESS}"
    fi
    local -i rc=0
    if ! is::command systemctl; then
        rc="${LIB_ERROR_DEPENDENCY_MISSING}"
    else
        systemctl reload "${BS_SSHD_SERVICE}" >/dev/null 2>&1 || rc=$?
    fi
    SSHD_LAST_RELOAD_STATUS="${rc}"
    return "${rc}"
}

# @description Save a rendered config to a user-selected path. No
#   reload, no sshd -t validation: the path is arbitrary so the caller
#   accepted whatever they asked for. Existing target gets a backup.
# @description Сохранить отрендеренный конфиг в указанный пользователем
#   путь. Без reload, без sshd -t: путь произвольный, вызывающий
#   принимает то, что попросил. Существующий файл — backup.
# @param $1 Source file / Файл-источник
# @param $2 Target file / Целевой файл
# @stdout Backup path if a backup was made / Путь копии, если backup создан
# @return E_SUCCESS / LIB_ERROR_*
sshd::save_to_file() {
    local -r src="${1:?source file required}"
    local -r target="${2:?target file required}"
    is::file "${src}" || return "${LIB_ERROR_FILE_NOT_FOUND}"
    if (( BS_SSHD_DRY_RUN == 1 )); then
        io::streams::eprint "dry-run: save ${src} -> ${target}"
        return "${E_SUCCESS}"
    fi
    local -r dir="$(dirname -- "${target}")"
    if ! is::dir "${dir}"; then
        mkdir -p -- "${dir}" 2>/dev/null || return "${LIB_ERROR_PERMISSION_DENIED}"
    fi
    is::writable "${dir}" || return "${LIB_ERROR_PERMISSION_DENIED}"
    local backup=""
    if is::file "${target}"; then
        backup="$(sshd::backup "${target}")" || return $?
    fi
    cp -a -- "${src}" "${target}" || return "${LIB_ERROR_FILE_OPERATION}"
    [[ -n "${backup}" ]] && io::streams::print "${backup}"
    return "${E_SUCCESS}"
}

# @description Print the path the next backup of <target> would land at,
#   or stay silent if no backup would happen (target missing). Used by
#   the wizard UI to reveal the backup chain before applying.
# @description Напечатать путь, который получит backup при save/install
#   целевого файла. Тишина, если backup не будет (файл не существует).
# @param $1 Target file / Целевой файл
# @stdout Backup path / Путь копии
sshd::next_backup() {
    local -r target="${1:?target file required}"
    is::file "${target}" || return 0
    io::streams::print "${target}.bak.$(date +%Y%m%d%H%M%S)"
}

# @description List backups of <target> — every file in the same directory
#   whose name starts with <target>.bak. May be empty if there are none.
#   Output is one path per line, newest first (lexicographic; the timestamp
#   in the suffix sorts correctly because it's YYYYMMDDHHMMSS).
# @description Перечислить backup'ы <target> — файлы <target>.bak.* в том
#   же каталоге. Вывод — путь в строку, новейшие первыми.
# @param $1 Target file / Целевой файл
# @stdout Backup paths / Пути
sshd::list_backups() {
    local -r target="${1:?target file required}"
    local -r dir="$(dirname -- "${target}")"
    is::dir "${dir}" || return 0
    local -a files=()
    local f
    # Use globbing; the .bak.* suffix is predictable and avoids parsing
    # awk for ls output.
    for f in "${dir}/$(basename -- "${target}")".bak.* "${dir}/$(basename -- "${target}")".bak.*.*; do
        [[ -f "${f}" ]] && files+=("${f}")
    done
    if (( ${#files[@]} == 0 )); then return 0; fi
    # Sort reverse: newest first (timestamp at end of name).
    io::streams::print "$(
        for f in "${files[@]}"; do
            io::streams::print "${f}"
        done | sort -r
    )"
    return 0
}

# @description Restore a specific backup over <target>. Validates the
#   backup file exists, that <target>'s directory is writable, and that
#   sshd -t accepts the restored content. On sshd -t failure, rolls back:
#   either the pre-restore state if the file existed, or removes the new
#   file if it didn't.
# @description Восстановить указанный backup в <target>. Проверяет, что
#   backup существует, каталог <target> доступен на запись, и что sshd -t
#   принимает содержимое после восстановления. При ошибке валидации — откат.
# @param $1 Target file / Целевой файл
# @param $2 Backup file / Файл backup
# @return E_SUCCESS / LIB_ERROR_*
sshd::restore_backup() {
    local -r target="${1:?target file required}"
    local -r backup="${2:?backup file required}"
    is::file "${backup}" || return "${LIB_ERROR_FILE_NOT_FOUND}"
    local -r dir="$(dirname -- "${target}")"
    if ! is::dir "${dir}"; then mkdir -p -- "${dir}" 2>/dev/null || return "${LIB_ERROR_PERMISSION_DENIED}"; fi
    is::writable "${dir}" || return "${LIB_ERROR_PERMISSION_DENIED}"
    # Снимок pre-restore target so we can roll back if sshd -t rejects.
    local pre_restore=""
    if is::file "${target}"; then
        pre_restore="$(mktemp "${dir}/.sshd-restore-pre.XXXXXX")" || return "${LIB_ERROR_FILE_OPERATION}"
        cp -a -- "${target}" "${pre_restore}" || return "${LIB_ERROR_FILE_OPERATION}"
    fi
    cp -a -- "${backup}" "${target}" || {
        [[ -n "${pre_restore}" ]] && cp -a -- "${pre_restore}" "${target}" && rm -f -- "${pre_restore}"
        return "${LIB_ERROR_FILE_OPERATION}"
    }
    # Валидация через sshd::test, чтобы фильтр hostkeys-only quirk жил в одном
    # месте, а бинарник не вызывался напрямую.
    # Validation goes through sshd::test so the hostkeys-only quirk filter
    # lives in one place instead of calling the binary directly.
    if is::command "${BS_SSHD_BIN}"; then
        local -i trc=0
        sshd::test "${target}" >/dev/null 2>&1 || trc=$?
        if (( trc != 0 )); then
            if [[ -n "${pre_restore}" ]]; then
                cp -a -- "${pre_restore}" "${target}" && rm -f -- "${pre_restore}"
            else
                rm -f -- "${target}"
            fi
            io::streams::eprint "sshd -t отклонил / rejected restored: ${target}"
            return "${LIB_ERROR_INVALID_INPUT}"
        fi
    fi
    [[ -n "${pre_restore}" ]] && rm -f -- "${pre_restore}"
    return "${E_SUCCESS}"
}

# @description Install a rendered config as a drop-in: ensure dir, back up an
# existing target, validate, atomically replace, validate again, reload; on
# any validation failure restore the backup (or remove the new file).
# @description Установить конфиг как drop-in: каталог, backup существующего,
# валидация, атомарная замена, повторная валидация, reload; при провале —
# восстановить backup (или удалить новый файл).
# @param $1 Source file / Файл-источник
# @param $2 [optional] Target / Цель (default dir/dropin)
# @return E_SUCCESS / LIB_ERROR_*
sshd::install() {
    local -r src="${1:?source file required}"
    local -r target="${2:-${BS_SSHD_DIR}/${BS_SSHD_DROPIN}}"
    is::file "${src}" || return "${LIB_ERROR_FILE_NOT_FOUND}"
    if (( BS_SSHD_DRY_RUN == 1 )); then
        io::streams::eprint "dry-run: install ${src} -> ${target}"
        return "${E_SUCCESS}"
    fi
    is::command "${BS_SSHD_BIN}" || return "${LIB_ERROR_DEPENDENCY_MISSING}"
    local -r dir="$(dirname -- "${target}")"
    if ! is::dir "${dir}"; then
        mkdir -p -- "${dir}" 2>/dev/null || return "${LIB_ERROR_PERMISSION_DENIED}"
    fi
    is::writable "${dir}" || return "${LIB_ERROR_PERMISSION_DENIED}"

    local backup=""
    if is::file "${target}"; then
        backup="$(sshd::backup "${target}")" || return $?
    fi

    if ! sshd::test "${src}" >/dev/null 2>&1; then
        io::streams::eprint "sshd -t отклонил / rejected: ${src}"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi

    local tmp
    tmp="$(mktemp "${target}.tmp.XXXXXX")" || return "${LIB_ERROR_FILE_OPERATION}"
    if ! cp -f -- "${src}" "${tmp}" || ! mv -f -- "${tmp}" "${target}"; then
        rm -f -- "${tmp}"
        return "${LIB_ERROR_FILE_OPERATION}"
    fi

    if ! sshd::test "${target}" >/dev/null 2>&1; then
        io::streams::eprint "sshd -t отклонил / rejected after install: ${target}"
        if is::not_empty "${backup}"; then
            cp -f -- "${backup}" "${target}"
        else
            rm -f -- "${target}"
        fi
        return "${LIB_ERROR_INVALID_INPUT}"
    fi

    sshd::reload || io::streams::eprint "warning: reload ${BS_SSHD_SERVICE} failed / не удалось"
    return "${E_SUCCESS}"
}

# @description Restore the newest `<target>.bak.*` over the target.
# @description Восстановить новейший `<target>.bak.*` поверх цели.
# @param $1 Target / Цель
# @stdout Restored backup path / Путь восстановленной копии
sshd::revert() {
    local -r target="${1:?target required}"
    local -a baks=()
    local f
    # Без shopt: несовпавший шаблон остаётся буквальным — пропускаем его по -e
    # No shopt: an unmatched pattern stays literal — skipped by -e
    for f in "${target}".bak.*; do
        [[ -e "${f}" ]] || continue
        baks+=("${f}")
    done
    if (( ${#baks[@]} == 0 )); then
        return "${LIB_ERROR_FILE_NOT_FOUND}"
    fi
    local latest="${baks[0]}"
    for f in "${baks[@]}"; do
        [[ "${f}" > "${latest}" ]] && latest="${f}"
    done
    cp -f -- "${latest}" "${target}" || return "${LIB_ERROR_FILE_OPERATION}"
    io::streams::print "${latest}"
}

# @description Install a rendered config as a managed block inside the main
# config: strip any previous block between the markers, append the new one,
# validate with sshd -t, and roll back on failure.
# @description Установить конфиг управляемым блоком в основной конфиг:
# удалить прежний блок между маркерами, добавить новый, проверить sshd -t и
# откатиться при неудаче.
# @param $1 Source file (with markers) / Файл-источник (с маркерами)
# @return E_SUCCESS / LIB_ERROR_*
sshd::install_main() {
    local -r src="${1:?source file required}"
    is::file "${src}" || return "${LIB_ERROR_FILE_NOT_FOUND}"
    if (( BS_SSHD_DRY_RUN == 1 )); then
        io::streams::eprint "dry-run: install main block ${src} -> ${BS_SSHD_MAIN}"
        return "${E_SUCCESS}"
    fi
    is::command "${BS_SSHD_BIN}" || return "${LIB_ERROR_DEPENDENCY_MISSING}"
    is::writable "$(dirname -- "${BS_SSHD_MAIN}")" || return "${LIB_ERROR_PERMISSION_DENIED}"
    local backup=""
    if is::file "${BS_SSHD_MAIN}"; then
        backup="$(sshd::backup "${BS_SSHD_MAIN}")" || return $?
    fi
    local tmp
    tmp="$(mktemp "${BS_SSHD_MAIN}.bs.XXXXXX")" || return "${LIB_ERROR_FILE_OPERATION}"
    # sshd берёт ПЕРВОЕ значение директивы, а Match действует до следующего
    # Match или конца файла. Поэтому общие параметры блока идут В НАЧАЛО файла
    # (иначе их перекроют более ранние строки или поглотит чужой Match), а
    # собственные Match-секции блока — в конец (иначе они захватят остаток).
    # sshd uses the FIRST value of a directive, and a Match applies until the
    # next Match or the end of the file. So the block's global parameters go
    # to the TOP of the file (otherwise earlier lines override them or a
    # foreign Match swallows them) and the block's own Match sections go to
    # the END (otherwise they would capture the rest of the file).
    local line in_match=0 has_begin=0
    local -a head_lines=() match_lines=()
    while IFS= read -r line || is::not_empty "${line}"; do
        if [[ "${line}" == "${SSHD_MARK_BEGIN}" ]]; then
            has_begin=1
            continue
        fi
        if [[ "${line}" == "${SSHD_MARK_END}" ]]; then
            continue
        fi
        if (( in_match == 0 )) && [[ "${line}" =~ ^[[:space:]]*Match[[:space:]] ]]; then
            in_match=1
        fi
        if (( in_match == 1 )); then
            match_lines+=("${line}")
        else
            head_lines+=("${line}")
        fi
    done < "${src}"
    {
        if (( has_begin == 1 )); then io::streams::print "${SSHD_MARK_BEGIN}"; fi
        if (( ${#head_lines[@]} > 0 )); then io::streams::printf '%s\n' "${head_lines[@]}"; fi
        if (( has_begin == 1 )); then io::streams::print "${SSHD_MARK_END}"; fi
    } > "${tmp}"
    if is::file "${BS_SSHD_MAIN}"; then
        # awk должен отработать: молчаливый провал чтения дал бы конфиг только
        # из нашего блока / awk must succeed: a silent read failure would leave
        # a config with only our managed block
        if ! awk -v b="${SSHD_MARK_BEGIN}" -v e="${SSHD_MARK_END}" '
            $0 == b {skip=1; next}
            $0 == e {skip=0; next}
            !skip   {print}
        ' "${BS_SSHD_MAIN}" >> "${tmp}" 2>/dev/null; then
            rm -f -- "${tmp}"
            return "${LIB_ERROR_FILE_OPERATION}"
        fi
        # Права основного конфига не должны меняться (mktemp даёт 0600)
        # The main config's mode must not change (mktemp gives 0600)
        utils::ignore chmod --reference="${BS_SSHD_MAIN}" -- "${tmp}"
    fi
    if (( ${#match_lines[@]} > 0 )); then
        {
            io::streams::printf '\n'
            if (( has_begin == 1 )); then io::streams::print "${SSHD_MARK_BEGIN}"; fi
            io::streams::printf '%s\n' "${match_lines[@]}"
            if (( has_begin == 1 )); then io::streams::print "${SSHD_MARK_END}"; fi
        } >> "${tmp}"
    fi
    if ! sshd::test "${tmp}" >/dev/null 2>&1; then
        rm -f -- "${tmp}"
        return "${LIB_ERROR_INVALID_INPUT}"
    fi
    if ! mv -f -- "${tmp}" "${BS_SSHD_MAIN}"; then
        rm -f -- "${tmp}"
        return "${LIB_ERROR_FILE_OPERATION}"
    fi
    sshd::reload || io::streams::eprint "warning: reload ${BS_SSHD_SERVICE} failed / не удалось"
    return "${E_SUCCESS}"
}
