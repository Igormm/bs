#!/usr/bin/env bs
# shellcheck shell=bash
# examples/svcview.sh — systemd services and TCP connections, human view
# examples/svcview.sh — systemd-сервисы и TCP-подключения, вид для человека
#
# Read-only wrapper over systemctl and ss that turns noisy dumps into short
# human-readable lines: unit states decoded (active/running → «работает /
# running»), TCP states decoded (ESTAB → «установлено / established»),
# well-known ports annotated (22 → ssh), processes extracted from the ss
# process field. Views: CLI tables (services / connections / show), a live
# watch loop and a full-screen TUI. Everything degrades honestly («нет
# данных / no data»), nothing is ever written or changed.
#
# Обёртка только для чтения над systemctl и ss: вместо шумных дампов —
# короткие человекочитаемые строки: состояния юнитов расшифрованы
# (active/running → «работает / running»), TCP-состояния расшифрованы
# (ESTAB → «установлено / established»), известные порты подписаны
# (22 → ssh), процессы вынуты из поля process у ss. Виды: CLI-таблицы
# (services / connections / show), живой watch-цикл и полноэкранный TUI.
# Всё честно деградирует («нет данных / no data»), ничего не пишется.
#
# Run / Запуск:
#   bs run examples/svcview.sh                        # TUI / TUI
#   bs run examples/svcview.sh services [pattern]     # список сервисов / services
#   bs run examples/svcview.sh connections            # TCP-подключения / connections
#   bs run examples/svcview.sh show <unit>            # детали юнита / unit details
#   bs run examples/svcview.sh watch [sec]            # живой цикл / live loop

load "lib/tui/tui"
load "lib/io/streams"

# svcview::decode_unit_state — systemctl state → «человек / human» (ru / en).
# @param $1 {str} состояние юнита (active, inactive, failed, ...)
# @returns расшифровка; неизвестное состояние — как есть
svcview::decode_unit_state() {
  case "${1-}" in
    active)              echo "работает / running" ;;
    running)             echo "работает / running" ;;
    exited)              echo "отработал / exited" ;;
    dead|inactive)       echo "остановлен / stopped" ;;
    activating)          echo "запускается / starting" ;;
    deactivating)        echo "останавливается / stopping" ;;
    reloading)           echo "перезагружается / reloading" ;;
    failed)              echo "ошибка / failed" ;;
    error)               echo "ошибка / failed" ;;
    masked)              echo "заблокирован / masked" ;;
    enabled-runtime)     echo "включен (runtime) / enabled (runtime)" ;;
    enabled)             echo "включен / enabled" ;;
    disabled)            echo "выключен / disabled" ;;
    static)              echo "статический / static" ;;
    not-found)           echo "не найден / not-found" ;;
    maintained|maintained-medium) echo "обслуживается / maintained" ;;
    linked)              echo "связан / linked" ;;
    transitive|"")       echo "" ;;
    *)                   echo "${1-}" ;;
  esac
}

# svcview::decode_tcp_state — код состояния ss → «человек / human» (ru / en).
# svcview::decode_tcp_state — ss state code → «человек / human» (ru / en).
svcview::decode_tcp_state() {
  case "${1-}" in
    ESTAB|established)   echo "установлено / estab" ;;
    LISTEN|listening)    echo "слушает / listen" ;;
    SYN-SENT|syn-sent)   echo "ждёт ответа / syn-sent" ;;
    SYN-RECV|syn-recv)   echo "входящее / syn-recv" ;;
    TIME-WAIT|time-wait) echo "хвост / time-wait" ;;
    CLOSE-WAIT|close-wait) echo "хвост / close-wait" ;;
    FIN-WAIT-1|fin-wait-1) echo "закрытие / fin-wait-1" ;;
    FIN-WAIT-2|fin-wait-2) echo "закрытие / fin-wait-2" ;;
    CLOSING|closing)     echo "закрытие / closing" ;;
    LAST-ACK|last-ack)   echo "закрытие / last-ack" ;;
    CLOSED|closed)       echo "закрыт / closed" ;;
    "")                  echo "" ;;
    *)                   echo "${1-}" ;;
  esac
}

# svcview::port_label — известный порт → подпись / known port → label.
svcview::port_label() {
  case "${1-}" in
    22)   echo "ssh" ;;
    80)   echo "http" ;;
    443)  echo "https" ;;
    53)   echo "dns" ;;
    25)   echo "smtp" ;;
    123)  echo "ntp" ;;
    5353) echo "mdns" ;;
    8080) echo "http-alt" ;;
    3306) echo "mysql" ;;
    5432) echo "postgres" ;;
    631)  echo "cups" ;;
    *)    echo "" ;;
  esac
}
# svcview::collect_services — список сервисов: UNIT|ACTIVE|SUB|DESCRIPTION
svcview::collect_services() {
  local all="${1:-}" out line unit states desc
  # IFS в рантайме BS без пробела — задаём явно для split/join
  # BS runtime IFS lacks space — set it explicitly for split/join
  local IFS=$' \t'
  if ! is::command systemctl; then
    echo "НЕТ SYSTEMCTL|no systemctl"
    return 0
  fi
  out="$(systemctl list-units --type=service --all --no-legend --plain 2>/dev/null)"
  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    local -a states
    read -ra states <<< "${line}"
    # без --all прячем отсутствующие юниты / hide not-found units unless --all
    if [[ -z "${all}" && "${states[1]-}" == "not-found" ]]; then
      continue
    fi
    unit="${states[0]-}"
    desc=""
    (( ${#states[@]} > 4 )) && desc="${states[*]:4}"
    printf '%s|%s|%s|%s\n' \
      "${unit}" \
      "${states[2]-}" "${states[3]-}" "${desc}"
  done <<< "${out}"
}

# svcview::collect_connections — TCP: PEER|STATE|PROCESS (установленные + слушающие)
# svcview::collect_connections — TCP: PEER|STATE|PROCESS (established + listening)
svcview::collect_connections() {
  if ! is::command ss; then
    echo "НЕТ SS|no ss"
    return 0
  fi
  local line proc peer port pstate
  # IFS в рантайме BS без пробела — задаём явно для split/join
  # BS runtime IFS lacks space — set it explicitly for split/join
  local IFS=$' \t'
  # слушающие / listening: поля State Recv-Q Send-Q Local Peer [Process]
  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    local -a g
    read -ra g <<< "${line}"
    # у слушающих важны локальный адрес и порт / local addr:port matters
    peer="${g[3]-?}"
    port="${peer##*:}"
    proc="$(svcview::port_label "${port}")"
    # процесс не виден (не root / чужой сокет) — честное «—» /
    # process invisible (not root / foreign socket) — honest «—»
    [[ -n "${proc}" ]] || proc="—"
    # процесс виден только root'у (или свои сокеты) / root-only process info
    if (( ${#g[@]} > 5 )); then
      proc="${g[*]:5}"
      if [[ "${proc}" == *\"* ]]; then
        proc="${proc#*\"}"
        proc="${proc%%\"*}"
      else
        proc="—"
      fi
    fi
    printf '%s|%s|%s\n' "${peer}" "LISTEN" "${proc}"
  done < <(ss -Htlnp 2>/dev/null)
  # установленные / established: с фильтром state колонки
  # Recv-Q Send-Q Local Peer [Process] (без State)
  # established: with a state filter the columns are
  # Recv-Q Send-Q Local Peer [Process] (no State)
  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    local -a f
    read -ra f <<< "${line}"
    pstate="ESTAB"
    peer="${f[3]-?}"
    proc=""
    if (( ${#f[@]} > 4 )); then
      proc="${f[*]:4}"
      if [[ "${proc}" == *\"* ]]; then
        proc="${proc#*\"}"
        proc="${proc%%\"*}"
      fi
    fi
    [[ -n "${proc}" ]] || proc="—"
    printf '%s|%s|%s\n' "${peer}" "${pstate}" "${proc}"
  done < <(ss -Htnp state established 2>/dev/null)
}

# svcview::collect_show — детали юнита через systemctl show (ключ=значение)
svcview::collect_show() {
  local unit="${1-}" out key val
  if ! is::command systemctl; then
    echo "НЕТ SYSTEMCTL|no systemctl"
    return 0
  fi
  if [[ -z "${unit}" ]] || ! out="$(systemctl show "${unit}" 2>/dev/null)" || [[ -z "${out}" ]]; then
    echo "НЕТ ЮНИТА|no unit"
    return 1
  fi
  printf '%s\n' "${out}" | while IFS='=' read -r key val; do
    case "${key}" in
      Id|Names|Description|LoadState|ActiveState|SubState|UnitFileState|MainPID|FragmentPath|ExecMainStatus|ActiveEnterTimestamp|TasksMax|MemoryCurrent)
        printf '%s=%s\n' "${key}" "${val}" ;;
    esac
  done
}

# svcview::fmt_line — одна строка списка в человекочитаемый вид (CLI)
svcview::fmt_line() {
  local row="${1-}" kind="${2:-svc}" unit state sub desc peer proc
  if [[ "${kind}" == "svc" ]]; then
    IFS='|' read -r unit state sub desc <<< "${row}"
    printf '  %-38s %-22s %-12s %s\n' "${unit}" \
      "$(svcview::decode_unit_state "${state}")" "${sub}" "${desc}"
  else
    # conn-строка: PEER|STATE|PROCESS / conn row: PEER|STATE|PROCESS
    IFS='|' read -r peer state proc <<< "${row}"
    printf '  %-44s %-20s %s\n' "${peer}" \
      "$(svcview::decode_tcp_state "${state}")" "${proc}"
  fi
}
# svcview::cmd_services — CLI: список сервисов / services list
svcview::cmd_services() {
  local pattern="${1:-}" row first=1
  printf 'Сервисы (systemctl) / services\n\n'
  if ! is::command systemctl; then
    printf '  нет данных: systemctl недоступен / no data: systemctl missing\n'
    return 0
  fi
  while IFS= read -r row; do
    [[ "${row}" == "НЕТ SYSTEMCTL|no systemctl" ]] && {
      printf '  нет данных: systemctl недоступен / no data: systemctl missing\n'
      return 0
    }
    if [[ -n "${pattern}" ]] && [[ "${row}" != *"${pattern}"* ]]; then
      continue
    fi
    first=0
    svcview::fmt_line "${row}" "svc"
  done < <(svcview::collect_services "--all")
  (( first )) && printf '  (пусто) / (empty)\n'
  return 0
}

# svcview::cmd_connections — CLI: TCP-подключения / TCP connections
svcview::cmd_connections() {
  local row listen=() estab=() first=1
  if ! is::command ss; then
    printf 'нет данных: ss недоступен / no data: ss missing\n'
    return 0
  fi
  while IFS= read -r row; do
    [[ -n "${row}" ]] || continue
    if [[ "${row}" == *"|LISTEN|"* ]]; then
      listen+=("${row}")
    else
      estab+=("${row}")
    fi
  done < <(svcview::collect_connections)

  printf 'TCP-подключения (ss) / connections\n\n'
  printf '  Установлено / established:\n'
  for row in "${estab[@]-}"; do
    [[ -n "${row}" ]] || continue
    svcview::fmt_line "${row}" "conn"
    first=0
  done
  (( first )) && printf '    (нет) / (none)\n'

  printf '\n  Слушает / listening:\n'
  first=1
  for row in "${listen[@]-}"; do
    [[ -n "${row}" ]] || continue
    svcview::fmt_line "${row}" "conn"
    first=0
  done
  (( first )) && printf '    (нет) / (none)\n'
  printf '\n  Источник / source: ss -Htn, ss -Htln\n'
  return 0
}

# svcview::cmd_show — CLI: детали юнита / unit details
svcview::cmd_show() {
  local unit="${1-}" row
  if ! is::command systemctl; then
    printf 'нет данных: systemctl недоступен / no data: systemctl missing\n'
    return 0
  fi
  printf 'Юнит / unit: %s\n\n' "${unit:-?}"
  while IFS= read -r row; do
    case "${row}" in
      НЕТ*|"") continue ;;
    esac
    printf '  %-22s %s\n' "${row%%=*}" "${row#*=}"
  done < <(svcview::collect_show "${unit:-}")
  return 0
}

# svcview::cmd_watch — живой цикл (CLI): обновляется каждые N секунд
svcview::cmd_watch() {
  local sec="${1:-2}" n=0
  if ! io::streams::is_tty 1; then
    printf 'watch требует терминал / watch needs a tty\n' >&2
    return 1
  fi
  while :; do
    printf '\033[H\033[2J'
    printf 'svcview watch · %s · refresh %ss · Ctrl-C для выхода / to quit\n\n' \
      "$(date +%H:%M:%S)" "${sec}"
    svcview::cmd_services "" | head -20
    printf '\n'
    svcview::cmd_connections | head -25
    (( n += 1 ))
    sleep "${sec}"
  done
}
# ── TUI ──────────────────────────────────────────────────────────────────

declare -a SVCVIEW_SVCS=()
declare -a SVCVIEW_CONNS=()
declare -i SVCVIEW_VIEW=0        # 0=сервисы/services 1=подключения/connections
declare -i SVCVIEW_SELECT=0
declare -i SVCVIEW_ALL=0         # 1=показывать все юниты / show all units
declare -g SVCVIEW_MODAL_UNIT="" # юнит для модалки деталей / unit for details modal

# svcview::tui::refresh — перечитать данные / reload data
svcview::tui::refresh() {
  SVCVIEW_SVCS=()
  SVCVIEW_CONNS=()
  local row all=""
  # Strict-safe: `set -e` активен в точке входа — никаких хвостовых
  # `(( cond )) && ...`, возвращающих 1 (убьют цикл через EXIT-ловушку).
  # Strict-safe: `set -e` is active at the entry point — no trailing
  # `(( cond )) && ...` returning 1 (would kill the loop via the EXIT trap).
  if (( SVCVIEW_ALL == 1 )); then all="--all"; fi
  while IFS= read -r row; do
    if [[ -n "${row}" && "${row}" != "НЕТ SYSTEMCTL|no systemctl" ]]; then
      SVCVIEW_SVCS+=("${row}")
    fi
  done < <(svcview::collect_services "${all}")
  while IFS= read -r row; do
    if [[ -n "${row}" && "${row}" != "НЕТ SS|no ss" ]]; then
      SVCVIEW_CONNS+=("${row}")
    fi
  done < <(svcview::collect_connections)
  if (( SVCVIEW_SELECT > 0 )) && (( SVCVIEW_SELECT >= $(svcview::tui::list_len) )); then
    SVCVIEW_SELECT=0
  fi
  return 0
}

# svcview::tui::list_len — сколько строк в текущем виде / rows in current view
svcview::tui::list_len() {
  if (( SVCVIEW_VIEW == 0 )); then echo "${#SVCVIEW_SVCS[@]}"; else echo "${#SVCVIEW_CONNS[@]}"; fi
}

# svcview::tui::modal_unit — модалка: детали юнита / modal: unit details
# Рисует по глобальному SVCVIEW_MODAL_UNIT (draw_all зовёт без аргументов).
svcview::tui::modal_unit() {
  local unit="${SVCVIEW_MODAL_UNIT}" rows=() line val st
  local -i i=0 h
  while IFS= read -r line; do rows+=("${line}"); done < <(svcview::collect_show "${unit}")
  (( ${#rows[@]} == 0 )) && rows=("нет данных / no data")
  st="$(tui::style bold yellow)"
  h=$(( ${#rows[@]} + 5 ))
  (( h > TUI_LINES - 2 )) && h=$(( TUI_LINES - 2 ))
  tui::box 3 4 74 "${h}" "Юнит / unit: ${unit}" "${st}"
  # Залить внутренность, чтобы список не просвечивал / mask the list behind
  tui::fill 4 5 72 $(( h - 2 )) " "
  for line in "${rows[@]}"; do
    (( i >= h - 4 )) && break
    val="${line#*=}"
    (( ${#val} > 44 )) && val="${val:0:44}"
    tui::put $(( 5 + i )) 6 "${line%%=*}" "$(tui::style dim)"
    tui::put $(( 5 + i )) 32 "${val}" ""
    (( i += 1 ))
  done
  tui::put $(( 5 + i + 1 )) 6 "ESC — закрыть / close" "$(tui::style dim)"
}

# svcview::tui::modal_help — модалка: помощь / modal: help
svcview::tui::modal_help() {
  local st
  st="$(tui::style bold magenta)"
  tui::box 5 5 66 11 "Помощь / help" "${st}"
  # Залить внутренность, чтобы список не просвечивал / mask the list behind
  tui::fill 6 6 64 9 " "
  tui::put 7 8 "↑↓ — выбор / move" ""
  tui::put 8 8 "Tab — вид: сервисы ↔ подключения / switch view" ""
  tui::put 9 8 "Enter — детали юнита / unit details" ""
  tui::put 10 8 "r — обновить / refresh · a — все юниты / all units" ""
  tui::put 11 8 "q — выход / quit" ""
  tui::put 13 8 "Только чтение / read-only: ничего не меняется" "$(tui::style dim)"
}

# svcview::tui::draw — один кадр / one frame
svcview::tui::draw() {
  local st_box st_sel st_head line
  st_head="$(tui::style bold white)"
  tui::titlebar "  svcview · systemd + ss · ${TUI_COLS}x${TUI_LINES}" "${st_head}"

  # строка вида / view line
  local view_line
  if (( SVCVIEW_VIEW == 0 )); then
    view_line="▸ сервисы / services (${#SVCVIEW_SVCS[@]})    подключения / connections (${#SVCVIEW_CONNS[@]})"
  else
    view_line="сервисы / services (${#SVCVIEW_SVCS[@]})    ▸ подключения / connections (${#SVCVIEW_CONNS[@]})"
  fi
  tui::put 2 2 "${view_line}   [Tab — переключить / switch]" "${st_head}"

  st_box="$(tui::style bold cyan)"
  tui::box 3 1 $(( TUI_COLS - 2 )) $(( TUI_LINES - 5 )) " " "${st_box}"

  local -i vis=$(( TUI_LINES - 7 )) offset=0
  local total row unit state sub desc peer proc
  total="$(svcview::tui::list_len)"
  (( SVCVIEW_SELECT < offset )) && offset=${SVCVIEW_SELECT}
  (( SVCVIEW_SELECT >= offset + vis )) && offset=$(( SVCVIEW_SELECT - vis + 1 ))
  local -i i idx
  for (( i = 0; i < vis; i++ )); do
    idx=$(( offset + i ))
    (( idx >= total )) && break
    if (( SVCVIEW_VIEW == 0 )); then
      row="${SVCVIEW_SVCS[${idx}]}"
      IFS='|' read -r unit state sub desc <<< "${row}"
      printf -v line '%-38s %-22s %-10s %s' "${unit}" \
        "$(svcview::decode_unit_state "${state}")" "${sub}" "${desc}"
    else
      row="${SVCVIEW_CONNS[${idx}]}"
      IFS='|' read -r peer state proc <<< "${row}"
      printf -v line '%-44s %-20s %s' "${peer}" \
        "$(svcview::decode_tcp_state "${state}")" "${proc}"
    fi
    if (( idx == SVCVIEW_SELECT )); then
      st_sel="$(tui::style reverse cyan)"
      tui::put $(( 4 + i )) 3 "▸ ${line:0:$(( TUI_COLS - 6 ))}" "${st_sel}"
    else
      tui::put $(( 4 + i )) 3 "  ${line:0:$(( TUI_COLS - 6 ))}" ""
    fi
  done
  (( total == 0 )) && tui::put 5 3 "нет данных / no data" "$(tui::style dim)"
  tui::scrollbar 4 $(( TUI_LINES - 4 )) "${total}" "${offset}" "${vis}"
  tui::statusbar "↑↓ выбор / move · Tab вид / view · Enter детали / details · r обновить / refresh · a все / all · ? help · q выход / quit"
}

# svcview::tui::main — TUI: главный цикл / TUI main loop
svcview::tui::main() {
  tui::init
  svcview::tui::refresh
  local top total unit
  while :; do
    utils::quiet_err tui::handle_resize
    tui::buf::clear
    svcview::tui::draw
    tui::modal::draw_all
    tui::render
    tui::key_read
    [[ "${TUI_KEY}" == "EOF" ]] && break
    top="$(tui::modal::top)"
    if [[ -n "${top}" ]]; then
      case "${TUI_KEY}" in
        ESC|q|Q|й|Й) tui::modal::close ;;
      esac
      continue
    fi
    total="$(svcview::tui::list_len)"
    case "${TUI_KEY}" in
      q|Q|й|Й) break ;;
      UP|k|K|ц|Ц) (( SVCVIEW_SELECT > 0 )) && SVCVIEW_SELECT=$(( SVCVIEW_SELECT - 1 )) ;;
      DOWN|j|J|о|О) (( SVCVIEW_SELECT < total - 1 )) && SVCVIEW_SELECT=$(( SVCVIEW_SELECT + 1 )) ;;
      TAB|RIGHT|LEFT) SVCVIEW_VIEW=$(( 1 - SVCVIEW_VIEW )); SVCVIEW_SELECT=0 ;;
      r|R|к|К) svcview::tui::refresh ;;
      a|A|ф|Ф) SVCVIEW_ALL=$(( 1 - SVCVIEW_ALL )); svcview::tui::refresh ;;
      ENTER)
        if (( SVCVIEW_VIEW == 0 && ${#SVCVIEW_SVCS[@]} > 0 )); then
          IFS='|' read -r unit _ _ _ <<< "${SVCVIEW_SVCS[${SVCVIEW_SELECT}]}"
          SVCVIEW_MODAL_UNIT="${unit}"
          tui::modal::open "unit" svcview::tui::modal_unit
        fi
        ;;
      "?"|"/") tui::modal::open "help" svcview::tui::modal_help ;;
    esac
  done
  tui::quit
}

svcview::main() {
  case "${1:-tui}" in
    services)    svcview::cmd_services "${2:-}" ;;
    connections) svcview::cmd_connections ;;
    show)        svcview::cmd_show "${2:-}" ;;
    watch)       svcview::cmd_watch "${2:-2}" ;;
    tui|"")      svcview::tui::main ;;
    -h|--help|help)
      printf 'Использование / usage: svcview [services [pattern] | connections | show <unit> | watch [sec] | (tui)]\n'
      ;;
    *)
      printf 'Неизвестная команда / unknown command: %s\n' "${1-}" >&2
      return 2
      ;;
  esac
}

# Запуск при исполнении или через `bs run` (source'ит скрипт),
# пропуск при ручном source (для тестов).
# Run when executed or via `bs run` (which sources); skip on manual source.
if bs::is_main; then
  svcview::main "$@"
fi