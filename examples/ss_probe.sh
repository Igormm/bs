#!/usr/bin/env bs
# examples/ss_probe.sh — development probe for the sshd wizard monitor's
# sessions block: prints the raw `ss -Htnp state established` output (the
# process column is root-only), the ps session rows (pid + lstart), and the
# correlated monitor block where the session IP column is filled from `ss`
# by the session pid. Under sudo the sshd rows gain the process column and
# the IP column stops being «—»; without root the degradation is honest.
#
# Зонд для разработки блока сессий монитора визарда sshd: печатает сырой
# вывод `ss -Htnp state established` (колонка процессов — только под root),
# ps-строки сессий (pid + lstart) и уже скоррелированный блок монитора, где
# колонка IP сессии берётся из `ss` по pid сессии. Под sudo у строк sshd
# появляется процессная колонка и IP перестаёт быть «—»; без root деградация
# честная.
#
# Run / Запуск:
#   BS_ROOT=<repo> bs run examples/ss_probe.sh          # non-root: IP → «—»
#   sudo BS_ROOT=<repo> bs run examples/ss_probe.sh     # root: IP correlated
set -euo pipefail

readonly PROBE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${PROBE_DIR}/sshd_wizard.sh"

echo "== 1. Raw ss -Htnp state established (process column = root only) =="
ss -Htnp state established 2>/dev/null | head -8
echo

echo "== 2. ps session rows (pid + lstart) =="
LC_ALL=C ps -eo user=,pid=,lstart=,args= 2>/dev/null | grep 'sshd-session:.*@pts' | head -8
echo

echo "== 3. Monitor sessions block (ip correlated via ss pid) =="
declare -ga SSHD_WZ_MONITOR_LINES=()
sshd_wz::__monitor_collect_sessions
printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}"