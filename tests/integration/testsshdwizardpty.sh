#!/usr/bin/env bs
# shellcheck shell=bash
# tests/integration/testsshdwizardpty.sh — PTY integration tests for
# examples/sshd_wizard.sh (design spec §9.3).
#
# Каждый сценарий поднимает настоящий мастер в изолированной tmux-сессии
# (отдельный сокет, временные HOME/TMPDIR, герметичная PATH-ферма с мок-sshd,
# запуск с --dry-run) и управляет им через настоящий PTY. Никаких подменённых
# draw/read, реальной записи в /etc/ssh, настоящего systemctl или root-тестов.
# Синхронизация — только по deadline (опрос capture-pane), без фиксированных
# sleep; на хосте без tmux весь файл честно пропускается.
#
# Each scenario boots a real wizard in an isolated tmux session (own socket,
# temp HOME/TMPDIR, hermetic PATH farm with a mock sshd, --dry-run) and drives
# it through a real PTY. No mocked draw/read, no real /etc/ssh writes, no real
# systemctl, no root. Sync is deadline-driven (capture-pane polling), never
# fixed sleeps; on a tmux-less host the whole file skips honestly.
#
# Запуск / Run:  bs run tests/integration/testsshdwizardpty.sh
# (runalltests.sh обнаруживает tests/integration автоматически)

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

# shellcheck source=/dev/null
source "${TEST_SCRIPT_DIR}/../testframework.sh"

# ---------------------------------------------------------------------------
# Состояние песочницы / Sandbox state
# ---------------------------------------------------------------------------
WORK=""        # корень песочницы (mktemp -d) / sandbox root
TMUX_SOCK=""   # изолированный сокет tmux / isolated tmux socket
TMUX_BIN=""    # абсолютный путь к tmux / absolute tmux path
INSTANCE_N=0   # счётчик экземпляров мастера / wizard instance counter
SESS=""        # имя текущей tmux-сессии / current tmux session name
JOURNAL=""     # журнал шагов текущего экземпляра / current instance journal
DBG=""         # debug-трейс текущего экземпляра / current instance debug trace

# ---------------------------------------------------------------------------
# Очистка: сервер tmux + песочница. Срабатывает и на успех, и на fail-fast
# assert под set -e (EXIT-трап гарантированно исполняется).
# Cleanup: tmux server + sandbox. Runs on success AND on a fail-fast assert
# under set -e (the EXIT trap is guaranteed to fire).
# ---------------------------------------------------------------------------
cleanup() {
    exec 3>&- 2>/dev/null || true
    if [[ -n "${TMUX_SOCK}" && -S "${TMUX_SOCK}" ]]; then
        "${TMUX_BIN:-tmux}" -S "${TMUX_SOCK}" kill-server 2>/dev/null || true
    fi
    if [[ -n "${WORK}" && -d "${WORK}" ]]; then
        rm -rf -- "${WORK}" 2>/dev/null || true
    fi
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Подготовка песочницы / Sandbox setup
# ---------------------------------------------------------------------------
setup_env() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/bs-sshd-wz-pty.XXXXXX")"
    TMUX_SOCK="${WORK}/tmux.sock"
    TMUX_BIN="$(command -v tmux)"
    mkdir -p "${WORK}/bin" "${WORK}/tmp" "${WORK}/home" "${WORK}/editors" "${WORK}/logs" "${WORK}/dropin"
    chmod 700 "${WORK}/home" "${WORK}/tmp"
    # Фикстуры монитора (S7): authorized_keys с 3 короткими ключами (+1 строка
    # комментария — доказательство, что comments пропускаются при подсчёте) и
    # публичный ключ хоста в drop-in. Читает их только монитор, для остальных
    # сценариев файлы инертны.
    # Monitor fixtures (S7): authorized_keys with 3 short keys (+1 comment line
    # — proves comments are skipped when counting) and a host public key in the
    # drop-in dir. Only the monitor reads them; inert for the other scenarios.
    mkdir -p "${WORK}/home/.ssh"
    printf '%s\n' '# fixture: three keys below' \
        'ssh-ed25519 AAAAMOCKKEY1 alice@example' \
        'ssh-ed25519 AAAAMOCKKEY2 bob@example' \
        'ssh-ed25519 AAAAMOCKKEY3 carol@example' \
        > "${WORK}/home/.ssh/authorized_keys"
    printf '%s\n' 'ssh-ed25519 AAAAMOCKHOSTKEY root@ptymock' \
        > "${WORK}/dropin/ssh_host_ed25519_key.pub"
}

# PATH-ферма: только перечисленные команды (симлинки на хост-копии). Гарантирует,
# что в панеля нет ни настоящего sshd/systemctl, ни nano/vi — сценарии детерминированы.
# Хостовые sshd/systemctl/who/ssh-keygen намеренно НЕ симлинкуются: в тот же
# каталог build_mocks кладёт их мок-версии (монитор, сценарий 7).
# PATH farm: only the listed commands (symlinks to host copies). Guarantees the
# panes have no real sshd/systemctl and no nano/vi — scenarios stay deterministic.
# Host sshd/systemctl/who/ssh-keygen are deliberately NOT symlinked: build_mocks
# puts their mock versions into the same directory (monitor, scenario 7).
build_path_farm() {
    local cmd link missing=0
    # Набор покрывает ядро bs (dirname/basename/readlink/find/...), TUI (tput/stty)
    # и утилиты сценариев. Специально НЕТ: sshd, systemctl, nano, vi, vim.
    for cmd in bash sh env stty sleep date mktemp rm rmdir mkdir chmod cmp cp mv cat sed grep head tail tr awk sort wc diff tput \
        dirname basename readlink find touch cut uniq ps id kill stat column fold clear reset which ls paste seq xargs; do
        link="$(command -v "${cmd}" 2>/dev/null || true)"
        if [[ -z "${link}" ]]; then
            echo "FAIL: host command unavailable for PATH farm: ${cmd}" >&2
            missing=1
            continue
        fi
        ln -s "${link}" "${WORK}/bin/${cmd}"
    done
    (( missing == 0 )) || exit 1
}

# Моки: sshd (-V → версия в stderr, -T → дамп Effective config в stdout,
# прочие аргументы — rc=0 в тишине: валидация проходит) и редакторы для
# сценария 5 (вне PATH-фермы, передаются абсолютным путём через EDITOR).
# Для монитора (сценарий 7) добавляются who/systemctl/ssh-keygen — они
# резолвятся по PATH панели, поэтому живут в той же ферме.
# Mocks: sshd (-V → version on stderr, -T → Effective config dump on stdout,
# any other args — silent rc=0: validation passes) and the scenario-5 editors
# (outside the PATH farm, passed via the absolute EDITOR path). The monitor
# (scenario 7) adds who/systemctl/ssh-keygen — the pane resolves them via
# PATH, so they live in the same farm.
build_mocks() {
    # -T отдаёт 32 строки: 2 реальных + 30 filler'а (usepam 3..32). Секция 4
    # монитора показывает только whitelist-ключи (filler'ы на счёт строк не
    # влияют), но дамп всё равно нужен: полнота прокрутки (29 собранных строк
    # > 27 видимых при 100x30) и live-карта port=22/usepam=32.
    # -T returns 32 lines: 2 real + 30 filler (usepam 3..32). Monitor section 4
    # shows only whitelist keys (the filler does not affect the line count),
    # but the dump is still needed: full scrolling (29 collected lines > 27
    # visible at 100x30) and the live map port=22/usepam=32.
    printf '%s\n' '#!/usr/bin/env sh' 'case "$1" in' \
        '    -V) echo "OpenSSH_9.6p1 PTY-mock" >&2 ;;' \
        '    -T) printf "port 22\npubkeyauthentication yes\n"; n=3; while [ "$n" -le 32 ]; do printf "usepam %s\n" "$n"; n=$(( n + 1 )); done ;;' \
        '    *) exit 0 ;;' \
        'esac' > "${WORK}/bin/sshd"
    printf '%s\n' '#!/usr/bin/env sh' 'echo "mockuser pts/0 2026-12-30 10:00 (192.0.2.1)"' > "${WORK}/bin/who"
    printf '%s\n' '#!/usr/bin/env sh' 'echo active' > "${WORK}/bin/systemctl"
    printf '%s\n' '#!/usr/bin/env sh' 'echo "256 SHA256:PTYMOCKFP ${3:-} (ED25519)"' > "${WORK}/bin/ssh-keygen"
    chmod +x "${WORK}/bin/sshd" "${WORK}/bin/who" "${WORK}/bin/systemctl" "${WORK}/bin/ssh-keygen"
    printf '%s\n' '#!/usr/bin/env sh' 'exit 0' > "${WORK}/editors/mock-ed-ok"
    printf '%s\n' '#!/usr/bin/env sh' 'exit 1' > "${WORK}/editors/mock-ed-bad"
    chmod +x "${WORK}/editors/mock-ed-ok" "${WORK}/editors/mock-ed-bad"
}

# ---------------------------------------------------------------------------
# Генерация wrapper/launcher для экземпляра мастера / Instance wrapper/launcher
# ---------------------------------------------------------------------------
# Wrapper: поднимает ядро bs, грузит мастер, затем переводит его на герметичную
# песочницу. Хуки BS_SSHD_* модуля — обычные глобалы, выставляемые во время
# source, поэтому перезаписываются ПОСЛЕ source (тот же приём, что в unit-тестах).
# Исключение — SSHD_WZ_LOG/SSHD_WZ_DEBUG_LOG: мастер фиксирует TUI_TRACE_LOG из
# SSHD_WZ_DEBUG_LOG ВО ВРЕМЯ source, поэтому они выставляются ДО source. Иначе
# трейс падает в общий /tmp-дефолт, который под root может быть не записываем,
# и ошибки редиректа течут в alt-screen, ломая панель.
# Wrapper: boots the bs kernel, loads the wizard, then points it at the hermetic
# sandbox. The module's BS_SSHD_* hooks are plain globals set at source time, so
# they are reassigned AFTER sourcing (same pattern as the unit tests). Exception:
# SSHD_WZ_LOG/SSHD_WZ_DEBUG_LOG — the wizard pins TUI_TRACE_LOG from
# SSHD_WZ_DEBUG_LOG AT SOURCE TIME, so they are set BEFORE sourcing. Otherwise
# the trace falls back to the shared /tmp default, which may be unwritable under
# root, and redirection errors leak into the alt-screen (breaking the pane).
build_wrapper() { # $1=n $2=journal $3=debug-log ${4:-live}: "live"=main без --dry-run
    local n="$1" journal="$2" dbg="$3" live="${4:-}"
    {
        printf '%s\n' '#!/usr/bin/env bash'
        printf '%s\n' "# Wrapper for PTY test instance ${n} (generated)."
        printf '%s\n' "export BS_ROOT='${BS_PROJECT_ROOT}'"
        printf '%s\n' 'unset BS_INITIALIZED'
        printf '%s\n' "# shellcheck source=/dev/null"
        printf '%s\n' "source '${BS_PROJECT_ROOT}/bootstrap/init.sh'"
        printf '%s\n' 'bs::strict'
        # Журнал и debug-трейс — ДО source: мастер фиксирует TUI_TRACE_LOG из
        # SSHD_WZ_DEBUG_LOG во время source (см. комментарий выше).
        # Journal and debug trace — BEFORE source: the wizard pins
        # TUI_TRACE_LOG from SSHD_WZ_DEBUG_LOG at source time (see above).
        printf '%s\n' "SSHD_WZ_LOG='${journal}'"
        printf '%s\n' "SSHD_WZ_DEBUG_LOG='${dbg}'"
        printf '%s\n' "# shellcheck source=/dev/null"
        printf '%s\n' "source '${BS_PROJECT_ROOT}/examples/sshd_wizard.sh'"
        printf '%s\n' "BS_SSHD_DIR='${WORK}/dropin'"
        printf '%s\n' "BS_SSHD_MAIN='${WORK}/sshd_config'"
        printf '%s\n' "BS_SSHD_BIN='${WORK}/bin/sshd'"
        printf '%s\n' "BS_SSHD_SERVICE='sshd'"
        printf '%s\n' "BS_SSHD_DROPIN='99-bs.conf'"
        # Монитор (сценарий 7): корень authorized_keys — только песочница,
        # никогда реальные /root и /home хоста.
        # Monitor (scenario 7): the authorized_keys root — sandbox only,
        # never the host's real /root or /home.
        printf '%s\n' "SSHD_WZ_MONITOR_AUTH_ROOTS='${WORK}/home/.ssh/authorized_keys*'"
        # live-инстанс (сценарий backup): main без --dry-run — apply/restore
        # пишут в песочницу по-настоящему. Все пути — только ${WORK}.
        # live instance (backup scenario): main without --dry-run — apply/restore
        # really write into the sandbox. All paths are ${WORK}-only.
        if [[ "${live}" == "live" ]]; then
            printf '%s\n' 'main'
        else
            printf '%s\n' 'main --dry-run'
        fi
    } > "${WORK}/wrapper${n}.sh"
    chmod +x "${WORK}/wrapper${n}.sh"
}

# Launcher: герметичное окружение панели (PATH-ферма, HOME/TMPDIR, EDITOR,
# PAGER), cd в песочницу (путь сохранения по умолчанию относителен CWD) и
# exec wrapper. Для сценария FIFO-EOF добавляется перенаправление stdin из FIFO.
# Launcher: hermetic pane env (PATH farm, HOME/TMPDIR, EDITOR, PAGER), cd into
# the sandbox (the default save path is relative to CWD) and exec the wrapper.
# The FIFO-EOF scenario adds a stdin redirection from the FIFO.
build_launcher() { # $1=n $2=editor-path(""=none) $3=fifo(""=none) ${4:-pager-path}(""=none)
    local n="$1" editor="${2:-}" fifo="${3:-}" pager="${4:-}" redir=""
    [[ -n "${fifo}" ]] && redir=" < '${fifo}'"
    {
        printf '%s\n' '#!/usr/bin/env bash'
        printf '%s\n' "# Launcher for PTY test instance ${n} (generated)."
        printf '%s\n' "export PATH='${WORK}/bin'"
        printf '%s\n' "export HOME='${WORK}/home'"
        printf '%s\n' "export TMPDIR='${WORK}/tmp'"
        printf '%s\n' 'export BS_SILENT=1'
        printf '%s\n' 'export BS_DEBUG_TUI=1'
        if [[ -n "${editor}" ]]; then
            printf '%s\n' "export EDITOR='${editor}'"
            printf '%s\n' 'unset VISUAL'
        else
            printf '%s\n' 'unset EDITOR VISUAL'
        fi
        # PAGER: явный мок (сценарий пейджера) либо unset — PAGER хоста не
        # должен протекать в панель через окружение tmux-сервера.
        # PAGER: an explicit mock (pager scenario) or unset — the host's PAGER
        # must not leak into the pane through the tmux server's environment.
        if [[ -n "${pager}" ]]; then
            printf '%s\n' "export PAGER='${pager}'"
        else
            printf '%s\n' 'unset PAGER'
        fi
        printf '%s\n' "cd '${WORK}' || exit 90"
        printf '%s\n' "exec '${TEST_BASH}' '${WORK}/wrapper${n}.sh'${redir}"
    } > "${WORK}/launcher${n}.sh"
    chmod +x "${WORK}/launcher${n}.sh"
}

# ---------------------------------------------------------------------------
# Жизненный цикл экземпляра / Instance lifecycle
# ---------------------------------------------------------------------------
# Один экземпляр = одна свежая tmux-сессия (уникальное имя wzN). По умолчанию
# запуск с --dry-run: мастер не пишет в реальные пути; live-инстанс (аргумент
# "live") пишет только в песочницу ${WORK} (сценарий backup). remain-on-exit
# ставится до первых send-keys, чтобы мёртвая панель сохранялась для
# постмортем-ассертов.
# One instance = one fresh tmux session (unique wzN name). Default: launched
# with --dry-run — the wizard never writes to real paths; a live instance
# (argument "live") writes into the ${WORK} sandbox only (backup scenario).
# remain-on-exit is set before the first send-keys so the dead pane survives
# for post-mortem asserts.
start_instance() { # $1=editor-path(""=none) $2=fifo(""=none) ${3:-1}=wait-title(0/1) ${4:-pager-path}(""=none) ${5:-live}(""=dry-run, "live"=main без --dry-run)
    INSTANCE_N=$(( INSTANCE_N + 1 ))
    SESS="wz${INSTANCE_N}"
    JOURNAL="${WORK}/logs/journal${INSTANCE_N}.log"
    DBG="${WORK}/logs/debug${INSTANCE_N}.log"
    build_wrapper "${INSTANCE_N}" "${JOURNAL}" "${DBG}" "${5:-}"
    build_launcher "${INSTANCE_N}" "${1:-}" "${2:-}" "${4:-}"
    "${TMUX_BIN}" -S "${TMUX_SOCK}" new-session -d -s "${SESS}" -x 100 -y 30 "${WORK}/launcher${INSTANCE_N}.sh"
    "${TMUX_BIN}" -S "${TMUX_SOCK}" set-window-option -t "${SESS}" remain-on-exit on
    if [[ "${3:-1}" == "1" ]]; then
        # Тайтлбар означает: wrapper засорсил всё, steplog::init отработал, TUI на месте.
        # The titlebar means: the wrapper sourced everything, steplog::init ran, TUI is up.
        wait_for_text "${SESS}" "BS sshd wizard" 20
    fi
}

kill_instance() {
    "${TMUX_BIN}" -S "${TMUX_SOCK}" kill-session -t "${SESS}" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Панельные хелперы / Pane helpers
# ---------------------------------------------------------------------------
pane_capture() { # $1=sess → видимое содержимое панели (пусто, если сессии нет)
    "${TMUX_BIN}" -S "${TMUX_SOCK}" capture-pane -p -t "$1" 2>/dev/null || true
}

pane_is_dead() { # $1=sess → true, когда процесс панели завершился (исчезнувшая сессия = dead)
    local state
    state="$("${TMUX_BIN}" -S "${TMUX_SOCK}" list-panes -t "$1" -F '#{?pane_dead,dead,alive}' 2>/dev/null || true)"
    [[ -z "${state}" || "${state}" == "dead" ]]
}

pane_dead_status() { # $1=sess → exit-status мёртвой панели (пусто для signal-killed)
    "${TMUX_BIN}" -S "${TMUX_SOCK}" list-panes -t "$1" -F '#{?pane_dead,#{pane_dead_status},}' 2>/dev/null || true
}

key() { # $1=sess, остальные аргументы — keys для tmux send-keys
    "${TMUX_BIN}" -S "${TMUX_SOCK}" send-keys -t "$1" "${@:2}"
}

# ---------------------------------------------------------------------------
# Хелперы ожидания (deadline-driven, без фиксированных sleeps для синхронизации)
# Wait helpers (deadline-driven, no fixed sleeps for synchronization)
# ---------------------------------------------------------------------------
wait_for_text() { # $1=sess $2=text ${3:-deadline}=15
    local sess="$1" text="$2" deadline="${3:-15}"
    local -i start=$SECONDS
    while (( SECONDS - start < deadline )); do
        if pane_capture "${sess}" | grep -qF -- "${text}"; then
            return 0
        fi
        sleep 0.1
    done
    echo "FAIL: timeout waiting for '${text}' in pane '${sess}'" >&2
    pane_capture "${sess}" >&2
    return 1
}

wait_no_text() { # $1=sess $2=text ${3:-deadline}=15
    local sess="$1" text="$2" deadline="${3:-15}"
    local -i start=$SECONDS
    while (( SECONDS - start < deadline )); do
        if ! pane_capture "${sess}" | grep -qF -- "${text}"; then
            return 0
        fi
        sleep 0.1
    done
    echo "FAIL: timeout waiting for '${text}' to leave pane '${sess}'" >&2
    pane_capture "${sess}" >&2
    return 1
}

wait_for_dead() { # $1=sess ${2:-deadline}=15
    local sess="$1" deadline="${2:-15}"
    local -i start=$SECONDS
    while (( SECONDS - start < deadline )); do
        pane_is_dead "${sess}" && return 0
        sleep 0.1
    done
    echo "FAIL: timeout waiting for pane '${sess}' to die" >&2
    return 1
}

# poke_until_text: SIGWINCH сам по себе не прерывает заблокированный read,
# поэтому resize «будится» клавишей. Повторные Escape дёргаются по deadline,
# пока нужный текст не появится (гонки доставки сигнала не ловим фикс-снами).
# poke_until_text: SIGWINCH alone does not interrupt the blocked read, so a
# resize must be woken with a key. Escape pokes are retried on a deadline until
# the text shows up (we never race signal delivery with fixed sleeps).
poke_until_text() { # $1=sess $2=text ${3:-deadline}=10
    local sess="$1" text="$2" deadline="${3:-10}"
    local -i start=$SECONDS
    while (( SECONDS - start < deadline )); do
        if pane_capture "${sess}" | grep -qF -- "${text}"; then
            return 0
        fi
        key "${sess}" Escape
        sleep 0.2
    done
    echo "FAIL: timeout poking pane '${sess}' for '${text}'" >&2
    pane_capture "${sess}" >&2
    return 1
}

wait_for_file_text() { # $1=file $2=text ${3:-deadline}=10
    local file="$1" text="$2" deadline="${3:-10}"
    local -i start=$SECONDS
    while (( SECONDS - start < deadline )); do
        if [[ -f "${file}" ]] && grep -qF -- "${text}" "${file}"; then
            return 0
        fi
        sleep 0.1
    done
    echo "FAIL: timeout waiting for '${text}' in file '${file}'" >&2
    [[ -f "${file}" ]] && cat "${file}" >&2
    return 1
}

# dispatch_keys: ключи в порядке диспетчеризации из debug-трекса (постмортем).
# dispatch_keys: keys in dispatch order from the debug trace (post-mortem).
dispatch_keys() { # $1=debug-log
    sed -n 's/.*dispatch; key=\([^ ]*\) .*/\1/p' "$1" 2>/dev/null | paste -sd' ' -
}

# assert_no_temp_leak: в TMPDIR панели не должно оставаться временных файлов
# мастера (save/edit cleaned on every branch, проверенное поведение).
# assert_no_temp_leak: the pane TMPDIR must hold no leftover wizard temp files
# (save/edit are cleaned on every branch — verified behaviour).
assert_no_temp_leak() { # $1=label
    local n
    n="$(find "${WORK}/tmp" -maxdepth 1 \( -name 'bs-sshd-wizard.*' -o -name 'sshd-wz-edit.*' \) 2>/dev/null | wc -l || true)"
    testframework::assert_equal "0" "${n}" "no temp files leak (${1})"
}

# ---------------------------------------------------------------------------
# Сценарий 1: валидация правки держит модалку; preview открывается/закрывается
# Scenario 1: edit validation keeps the modal open; preview opens/closes
# ---------------------------------------------------------------------------
scenario_edit_validation() {
    testframework::section "S1: edit validation + preview / Валидация правки + предпросмотр"
    start_instance
    # Фокус запуска — params, выбор 0 = Port. ENTER открывает правку с
    # предзаполненным значением («22»).
    # Boot focus is params, selection 0 = Port. ENTER opens the edit modal
    # pre-filled with the current value ("22").
    key "${SESS}" Enter
    wait_for_text "${SESS}" "Правка / Edit: Port"
    # Некорректное значение: валидатор обязан объяснить ошибку и держаться в
    # модалке (без краха и без порчи кадра).
    # An invalid value: the validator must explain the error and stay in the
    # modal (no crash, no frame corruption).
    key "${SESS}" x
    key "${SESS}" Enter
    wait_for_text "${SESS}" "port: digits only"
    # Чиним значение: Backspace убирает «x», «3» даёт 223 → commit.
    # Fix the value: Backspace removes the "x", "3" makes 223 → commit.
    key "${SESS}" BSpace
    key "${SESS}" 3
    key "${SESS}" Enter
    wait_for_text "${SESS}" "Port = 223"
    wait_no_text "${SESS}" "Правка / Edit: Port"
    # Preview открывается и чисто закрывается.
    # Preview opens and closes cleanly.
    key "${SESS}" V
    wait_for_text "${SESS}" "Предпросмотр / Preview"
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Предпросмотр / Preview"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S1: clean exit after edit+preview"
    assert_no_temp_leak "S1"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 2: модалка сохранения показывает путь по умолчанию; dry-run не пишет
# Scenario 2: the save modal shows the default path; dry-run never writes
# ---------------------------------------------------------------------------
scenario_dry_run_save() {
    testframework::section "S2: dry-run save / Сохранение dry-run"
    start_instance
    key "${SESS}" S
    wait_for_text "${SESS}" "Сохранить в файл / Save to file"
    # Путь по умолчанию относителен CWD панели (песочница WORK).
    # The default path is relative to the pane CWD (the WORK sandbox).
    local ok=false
    if pane_capture "${SESS}" | grep -qF './sshd_config.bs.conf'; then ok=true; fi
    testframework::assert_true "${ok}" "S2: save modal shows default path ./sshd_config.bs.conf"
    # ESC закрывает модалку сохранения без записи.
    # ESC closes the save modal without saving.
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Сохранить в файл / Save to file"
    # Повторно открываем и подтверждаем ENTER → dry-run план, файл НЕ пишется.
    # Reopen and confirm with ENTER → dry-run plan, the file is NOT written.
    key "${SESS}" S
    wait_for_text "${SESS}" "Сохранить в файл / Save to file"
    key "${SESS}" Enter
    wait_for_text "${SESS}" "Dry-run"
    wait_for_text "${SESS}" "dry-run: план сохранения показан"
    ok=false
    [[ ! -e "${WORK}/sshd_config.bs.conf" ]] && ok=true
    testframework::assert_true "${ok}" "S2: dry-run save did not write the target file"
    # Результат закрывается ESC, затем выход.
    # The result closes with ESC, then quit.
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Dry-run"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S2: clean exit after dry-run save"
    # Журнал: dry-run save ohne записи (после выхода панель мертва, буфер сброшен).
    # Journal: dry-run save without a write (post-exit: the pane is dead, the buffer flushed).
    local j=""
    [[ -f "${JOURNAL}" ]] && j="$(cat "${JOURNAL}")"
    ok=false
    [[ "${j}" == *"dry-run"* ]] && ok=true
    testframework::assert_true "${ok}" "S2: journal records the dry-run save"
    assert_no_temp_leak "S2"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 3: шаговый навигационный поток (paced keys) — порядок диспетчеризации
# Scenario 3: paced navigation — the dispatch order is asserted post-mortem
# ---------------------------------------------------------------------------
# ESC-склейка: любой байт, идущий сразу за ESC в пределах 0.05s, становится ALT+<byte>;
# поэтому между ESC и следующей клавишей выдерживается пауза 0.15s (input
# pacing, а не синхронизация состояния).
# ESC-gluing: any byte following ESC within 0.05s becomes ALT+<byte>; hence a
# deliberate 0.15s pause between ESC and the next key (input pacing, not state
# synchronization).
scenario_paced_navigation() {
    testframework::section "S3: paced navigation / Шаговая навигация"
    start_instance
    key "${SESS}" V
    wait_for_text "${SESS}" "Предпросмотр / Preview"
    sleep 0.15
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Предпросмотр / Preview"
    sleep 0.15
    key "${SESS}" Down
    key "${SESS}" Enter
    # Down сдвинул выбор на следующий параметр; Enter открыл его правку.
    # Down moved the selection to the next param; Enter opened its edit modal.
    wait_for_text "${SESS}" "Правка / Edit: ListenAddress"
    sleep 0.15
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Правка / Edit: ListenAddress"
    sleep 0.15
    # Удвоенный q — страховка от гонки перерисовки после закрытия модалки.
    # Doubled q — insurance against a repaint race after the modal closes.
    key "${SESS}" q
    key "${SESS}" q
    wait_for_dead "${SESS}"
    # Постмортем: debug-трек должен показать точную последовательность клавиш.
    # Post-mortem: the debug trace must show the exact key sequence.
    testframework::assert_equal "V ESC DOWN ENTER ESC q" "$(dispatch_keys "${DBG}")" "S3: paced keys dispatched in order"
    assert_no_temp_leak "S3"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 4: сжатие ниже минимума → fallback-кадр; восстановление → перерисовка
# Scenario 4: shrink below the minimum → fallback frame; restore → redraw
# ---------------------------------------------------------------------------
scenario_resize_fallback() {
    testframework::section "S4: resize fallback / Fallback при изменении размера"
    start_instance # 100x30
    # Сжимаем ниже 80x20 → fallback-кадр. SIGWINCH не прерывает read, поэтому
    # кадры «будятся» клавишей (poke_until_text ретраит по deadline).
    # Shrink below 80x20 → fallback frame. SIGWINCH does not interrupt the read,
    # so frames are woken with a key (poke_until_text retries on a deadline).
    "${TMUX_BIN}" -S "${TMUX_SOCK}" resize-window -t "${SESS}" -x 40 -y 10
    poke_until_text "${SESS}" "Терминал слишком мал"
    poke_until_text "${SESS}" "Факт: 40x10 / Actual"
    # Восстановление → обычный кадр возвращается, fallback исчезает.
    # Restore → the normal frame comes back, the fallback disappears.
    "${TMUX_BIN}" -S "${TMUX_SOCK}" resize-window -t "${SESS}" -x 100 -y 30
    poke_until_text "${SESS}" "BS sshd wizard"
    wait_no_text "${SESS}" "Терминал слишком мал"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S4: clean exit after resize round-trip"
    assert_no_temp_leak "S4"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 5: внешний редактор (E) — успех, сбой, отсутствие программы
# Scenario 5: external editor (E) — success, failure, missing program
# ---------------------------------------------------------------------------
scenario_editor_success() {
    testframework::section "S5a: editor success / Успешный редактор"
    start_instance "${WORK}/editors/mock-ed-ok"
    key "${SESS}" E
    # Редактор отработал и вернулся; мастер доложил цикл в debug-трейс.
    # The editor ran and returned; the wizard reported the cycle to the debug trace.
    wait_for_file_text "${DBG}" "branch=editor done"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S5a: clean exit after editor"
    local ok=false
    grep -qF "editor exited rc=0" "${DBG}" && ok=true
    testframework::assert_true "${ok}" "S5a: debug log records editor rc=0"
    assert_no_temp_leak "S5a"
    kill_instance
}

scenario_editor_failure() {
    testframework::section "S5b: editor failure / Сбой редактора"
    start_instance "${WORK}/editors/mock-ed-bad"
    key "${SESS}" E
    wait_for_file_text "${DBG}" "branch=editor done"
    # Мастер жив (ошибка редактора не убивает сессию) и чисто выходит по q.
    # The wizard lives on (an editor error does not kill the session) and exits
    # cleanly on q.
    if pane_is_dead "${SESS}"; then
        echo "FAIL: S5b wizard died after editor failure" >&2
        return 1
    fi
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S5b: clean exit after editor failure"
    local ok=false
    grep -qF "editor exited rc=1" "${DBG}" && ok=true
    testframework::assert_true "${ok}" "S5b: debug log records editor rc=1"
    assert_no_temp_leak "S5b"
    kill_instance
}

scenario_editor_missing() {
    testframework::section "S5c: editor missing / Редактор не найден"
    # Ни EDITOR/VISUAL, ни nano/vi в PATH-ферме → editor::pick fails.
    # No EDITOR/VISUAL and no nano/vi in the PATH farm → editor::pick fails.
    start_instance
    key "${SESS}" E
    wait_for_text "${SESS}" "Программа не найдена / Program not found"
    # Хинт с клавишей E виден целиком в обеих языках: RU и EN — отдельные
    # строки модалки, обе ≤ 60 символов (иначе обрезались бы при ширине 64).
    # The E-key hint is fully visible in both languages: RU and EN are separate
    # modal lines, both ≤ 60 chars (else they would be truncated at width 64).
    local cap
    cap="$(pane_capture "${SESS}")"
    local ru=false en=false
    [[ "${cap}" == *"повторите E"* ]] && ru=true
    [[ "${cap}" == *"press E again"* ]] && en=true
    testframework::assert_true "${ru}" "S5c: RU hint advertises the E key"
    testframework::assert_true "${en}" "S5c: EN hint advertises the E key"
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Программа не найдена"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S5c: clean exit after missing-editor result"
    # Журнал после выхода: зависимость отмечена как ошибка, мастер продолжил.
    # Journal post-exit: the dependency is recorded as an error, the wizard continued.
    local j=""
    [[ -f "${JOURNAL}" ]] && j="$(cat "${JOURNAL}")"
    local ok=false
    [[ "${j}" == *"editor: program not found"* ]] && ok=true
    testframework::assert_true "${ok}" "S5c: journal records the missing editor"
    assert_no_temp_leak "S5c"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 6: экстремальные выходы — EOF на stdin (FIFO) и Ctrl-C
# Scenario 6: extreme exits — EOF on stdin (FIFO) and Ctrl-C
# ---------------------------------------------------------------------------
scenario_fifo_eof() {
    testframework::section "S6a: FIFO EOF / EOF на stdin"
    local fifo="${WORK}/fifo6"
    mkfifo "${fifo}"
    # Порядок важен: new-session стартует, launcher блокируется на открытии FIFO
    # (читатель ждёт writer). Только затем тест открывает fd 3 в O_RDWR — writer
    # появляется, launcher разблокируется. Так fd 3 гарантированно НЕ
    # унаследуется tmux-сервером (он запущен раньше) и не держит write-end вечно.
    # Order matters: new-session boots, the launcher blocks opening the FIFO
    # (a reader waits for a writer). Only then does the test open fd 3 O_RDWR —
    # the writer appears, the launcher unblocks. This guarantees fd 3 is NOT
    # inherited by the tmux server (started earlier) and never holds the
    # write end open forever.
    start_instance "" "${fifo}" 0
    exec 3<>"${fifo}"
    # Нормальный кадр (stdin не tty → tui::size даёт 80x24 фолбэк, не fallback).
    # Normal frame (stdin is not a tty → tui::size falls back to 80x24, no fallback).
    wait_for_text "${SESS}" "BS sshd wizard" 20
    # Закрываем fd 3 → EOF на stdin → чистый выход с записью «wizard exit».
    # Close fd 3 → EOF on stdin → clean exit with a "wizard exit" record.
    exec 3>&-
    wait_for_dead "${SESS}" 20
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S6a: clean exit on FIFO EOF"
    local j=""
    [[ -f "${JOURNAL}" ]] && j="$(cat "${JOURNAL}")"
    local ok=false
    [[ "${j}" == *"wizard start"* && "${j}" == *"wizard exit"* ]] && ok=true
    testframework::assert_true "${ok}" "S6a: journal has both wizard start and wizard exit"
    assert_no_temp_leak "S6a"
    kill_instance
}

scenario_ctrl_c() {
    testframework::section "S6b: Ctrl-C / Прерывание"
    start_instance
    # SIGINT без обработчика: bash исполняет EXIT-трапы (tui restore + steplog
    # flush) и завершается. «wizard exit» не пишется — мастер убит в цикле.
    # SIGINT is untrapped: bash runs the EXIT traps (tui restore + steplog
    # flush) and dies. "wizard exit" is not written — the wizard was killed
    # mid-loop.
    key "${SESS}" C-c
    wait_for_dead "${SESS}"
    local j=""
    [[ -f "${JOURNAL}" ]] && j="$(cat "${JOURNAL}")"
    local ok=true
    [[ "${j}" != *"wizard start"* || "${j}" == *"wizard exit"* ]] && ok=false
    testframework::assert_true "${ok}" "S6b: journal has wizard start but no wizard exit"
    assert_no_temp_leak "S6b"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 7: монитор sshd (I) — шесть категорий, прокрутка, R-refresh, закрытие
# Scenario 7: sshd monitor (I) — six categories, scrolling, R refresh, close
# ---------------------------------------------------------------------------
# Контент детерминирован моками: 29 собранных строк (S1=5, S2=4: who-сессия +
# источник + итог, S3=2, S4=13, S5=3, S6=2), видимых 27 → футер «1–27 / 29»;
# END → maxoff=2 → «3–29 / 29»; R пересобирает и сбрасывает offset в 0.
# Число строк проверено headless-репликой песочницы S7 (те же моки и PATH-ферма).
# The content is deterministic from the mocks: 29 collected lines (S1=5, S2=4:
# who session + source note + total, S3=2, S4=13, S5=3, S6=2), 27 visible →
# footer "1–27 / 29"; END → maxoff=2 → "3–29 / 29"; R re-collects and resets
# the offset to 0. The counts were verified against a headless replica of the
# S7 sandbox (same mocks and PATH farm).
scenario_monitor() {
    testframework::section "S7: sshd monitor / Монитор sshd"
    start_instance
    key "${SESS}" I
    wait_for_text "${SESS}" "Монитор sshd"
    # Первый кадр (строки 1–27): секции 1–4 и mock-контент.
    # The first frame (lines 1–27): sections 1–4 and the mock content.
    wait_for_text "${SESS}" "1. Статус и версия"
    wait_for_text "${SESS}" "сервис sshd: active"
    wait_for_text "${SESS}" "OpenSSH_9.6p1 PTY-mock"
    wait_for_text "${SESS}" "отсутствует / missing"
    wait_for_text "${SESS}" "2. Сессии"
    # Строка сессии — колонки user pts ip дата с выравнивающим паддингом,
    # поэтому ждём отдельные ячейки, а не склейку «user pts».
    # The session row is padded user/pts/ip/date columns, so we wait for the
    # individual cells rather than a glued "user pts" substring.
    wait_for_text "${SESS}" "mockuser"
    wait_for_text "${SESS}" "pts/0"
    wait_for_text "${SESS}" "192.0.2.1"
    wait_for_text "${SESS}" "2026-12-30 10:00"
    wait_for_text "${SESS}" "источник сессий / sessions source: who"
    # Итоговый счётчик секции 2: сессии перечислены и посчитаны (ss в ферме
    # нет, блок подключений молчит — итог показывает только сессии).
    # Section-2 total counter: sessions are listed and counted (no ss in the
    # farm, so the connections block stays silent and the total shows the
    # sessions count only).
    wait_for_text "${SESS}" "всего / total: сессий / sessions: 1"
    wait_for_text "${SESS}" "3. Ключи хоста"
    wait_for_text "${SESS}" "SHA256:PTYMOCKFP"
    wait_for_text "${SESS}" "4. Ключевые параметры"
    wait_for_text "${SESS}" "port=22"
    wait_for_text "${SESS}" "1–27 / 29"
    # END → хвост: секция 5 (3 ключа) и секция 6.
    # END → the tail: section 5 (3 keys) and section 6.
    key "${SESS}" End
    wait_for_text "${SESS}" "3–29 / 29"
    wait_for_text "${SESS}" "ключей / keys: 3"
    wait_for_text "${SESS}" "6. Мастер vs live"
    wait_for_text "${SESS}" "no params set in the wizard"
    # R пересобирает категории и сбрасывает offset в 0.
    # R re-collects the categories and resets the offset to 0.
    key "${SESS}" R
    wait_for_text "${SESS}" "1–27 / 29"
    # ESC закрывает модалку (пауза 0.15s — см. примечание перед S3).
    # ESC closes the modal (0.15s pause — see the note before S3).
    sleep 0.15
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Монитор sshd"
    sleep 0.15
    # Удвоенный q — страховка от гонки перерисовки после закрытия (как в S3).
    # Doubled q — insurance against a repaint race after the close (as in S3).
    key "${SESS}" q
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S7: clean exit after monitor"
    # Постмортем: порядок клавиш в debug-трейсе.
    # Post-mortem: the key order in the debug trace.
    testframework::assert_equal "I END R ESC q" "$(dispatch_keys "${DBG}")" "S7: monitor keys dispatched in order"
    # Read-only: монитор не оставляет новых файлов в песочнице.
    # Read-only: the monitor leaves no new files in the sandbox.
    local n_files
    n_files="$(find "${WORK}/dropin" "${WORK}/home/.ssh" -maxdepth 1 -type f | wc -l || true)"
    testframework::assert_equal "2" "${n_files}" "S7: monitor wrote nothing (dropin fixture + authorized_keys only)"
    assert_no_temp_leak "S7"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 8: внешний пейджер (O) — настоящий байт клавиши через tmux
# send-keys. Страж от «мёртвой привязки»: юнит-тесты выставляют TUI_KEY
# напрямую и не могут поймать клавишу, которую tui::key_read не выдаёт
# (баг с Pg). Здесь мастер получает реальный байт «O» из настоящего PTY.
# Scenario 8: external pager (O) — the real key byte via tmux send-keys.
# Guard against a "dead binding": unit tests set TUI_KEY directly and cannot
# catch a key tui::key_read never emits (the Pg bug). Here the wizard receives
# the real 'O' byte from a real PTY.
# ---------------------------------------------------------------------------
scenario_pager() {
    testframework::section "S8a: pager success / Успешный пейджер"
    # PAGER → mock-ed-ok (выходит с 0): pager::pick резолвит абсолютный путь,
    # мастер exec'ает мок на временном файле и продолжает.
    # PAGER → mock-ed-ok (exits 0): pager::pick resolves the absolute path, the
    # wizard execs the mock on the temp file and continues.
    start_instance "" "" 1 "${WORK}/editors/mock-ed-ok"
    key "${SESS}" O
    # Пейджер отработал и вернулся; мастер доложил цикл в debug-трейс.
    # The pager ran and returned; the wizard reported the cycle to the debug trace.
    wait_for_file_text "${DBG}" "branch=pager done"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S8a: clean exit after pager"
    local ok=false
    grep -qF "maybe_invoke: pager exited" "${DBG}" && ok=true
    testframework::assert_true "${ok}" "S8a: debug log records pager exit"
    assert_no_temp_leak "S8a"
    kill_instance

    testframework::section "S8b: pager missing / Пейджер не найден"
    # В PATH-ферме нет less/more и PAGER unset → pager::pick падает, модалка
    # результата даёт подсказку с клавишей O (спека §6.6).
    # No less/more in the PATH farm and PAGER unset → pager::pick fails and the
    # result modal shows the O-key hint (spec §6.6).
    start_instance "" "" 1 ""
    key "${SESS}" O
    wait_for_text "${SESS}" "Программа не найдена / Program not found"
    local cap
    cap="$(pane_capture "${SESS}")"
    local ru=false en=false
    [[ "${cap}" == *"повторите O"* ]] && ru=true
    [[ "${cap}" == *"press O again"* ]] && en=true
    testframework::assert_true "${ru}" "S8b: RU hint advertises the O key"
    testframework::assert_true "${en}" "S8b: EN hint advertises the O key"
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Программа не найдена"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S8b: clean exit after missing-pager result"
    # Журнал после выхода: зависимость отмечена как ошибка, мастер продолжил.
    # Journal post-exit: the dependency is recorded as an error, the wizard continued.
    local j=""
    [[ -f "${JOURNAL}" ]] && j="$(cat "${JOURNAL}")"
    ok=false
    [[ "${j}" == *"pager: program not found"* ]] && ok=true
    testframework::assert_true "${ok}" "S8b: journal records the missing pager"
    assert_no_temp_leak "S8b"
    kill_instance
}

# ---------------------------------------------------------------------------
# Сценарий 9: живой backup — BACKUP:-ветка apply + восстановление из копии
# Scenario 9: live backup — apply's BACKUP: branch + restore from a backup
# ---------------------------------------------------------------------------
# Все прежние экземпляры работали под --dry-run: apply/restore никогда не дошли
# до реальной записи, и BACKUP:-ветка confirm-модалки (видна только когда цель
# существует и sshd::next_backup непустой) осталась непроверенной live. Здесь
# live-инстанс (без --dry-run) + пред-существующая цель, ОТЛИЧАЮЩАЯСЯ от
# рендера (иначе preflight уводит в noop). Песочница герметична: запись идёт
# только в ${WORK}/dropin, systemctl/sshd — моки.
# All previous instances ran under --dry-run: apply/restore never reached a
# real write, and the BACKUP: branch of the confirm modal (visible only when
# the target exists and sshd::next_backup is non-empty) stayed unverified
# live. Here: a live instance (no --dry-run) + a pre-existing target that
# DIFFERS from the render (otherwise preflight diverts to noop). The sandbox
# is hermetic: writes go only into ${WORK}/dropin; systemctl/sshd are mocks.
scenario_backup_live() {
    testframework::section "S9a: backup live / Резервная копия — живой прогон"
    printf '%s\n' "port 2222" "# S9 pre-existing marker" > "${WORK}/dropin/99-bs.conf"
    start_instance "" "" 1 "" live
    key "${SESS}" A
    # Подтверждение apply: сообщение «Записать в dropin и reload?» (уникально
    # для confirm-модалки; в главном виде такой строки нет).
    # The apply confirmation: the «write to dropin and reload?» message
    # (unique to the confirm modal; the main view has no such line).
    wait_for_text "${SESS}" "Записать в dropin и reload?"
    # BACKUP:-ветка: путь будущей копии виден до Yes (спека §6.5).
    # The BACKUP: branch: the future backup path is visible before Yes (spec §6.5).
    local cap ok=false
    cap="$(pane_capture "${SESS}")"
    [[ "${cap}" == *"BACKUP:"* ]] && ok=true
    testframework::assert_true "${ok}" "S9a: apply confirmation shows the BACKUP: hint branch"
    # Умолчание No; Left → Yes; Enter → apply (запись + reload через моки).
    # Default No; Left → Yes; Enter → apply (write + reload via mocks).
    key "${SESS}" Left
    key "${SESS}" Enter
    wait_for_text "${SESS}" "Применено / Applied"
    cap="$(pane_capture "${SESS}")"
    ok=false
    [[ "${cap}" == *"Backup:"* ]] && ok=true
    testframework::assert_true "${ok}" "S9a: result modal surfaces the Backup: line"
    # Цель перезаписана рендером (маркер исчез)...
    # The target was overwritten with the render (the marker is gone)...
    ok=false
    ! grep -qF "S9 pre-existing marker" "${WORK}/dropin/99-bs.conf" && ok=true
    testframework::assert_true "${ok}" "S9a: apply overwrote the dropin target"
    # ...и копия сохранила старое содержимое (ровно одна).
    # ...and the backup preserved the old content (exactly one).
    local -i nb=0
    local backup_file="" f
    for f in "${WORK}"/dropin/99-bs.conf.bak.*; do
        [[ -e "${f}" ]] || continue
        nb=$(( nb + 1 ))
        backup_file="${f}"
    done
    ok=false
    (( nb == 1 )) && grep -qF "S9 pre-existing marker" "${backup_file}" && ok=true
    testframework::assert_true "${ok}" "S9a: apply created exactly one backup preserving the old target"
    assert_no_temp_leak "S9a apply"
    # Меню backup'ов: копия в списке (строка «▸ …99-bs.conf.bak.…»).
    # The backups menu: the backup is listed («▸ …99-bs.conf.bak.…» row).
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Применено / Applied"
    key "${SESS}" B
    wait_for_text "${SESS}" "Резервные копии / Backups for"
    cap="$(pane_capture "${SESS}")"
    ok=false
    [[ "${cap}" == *"99-bs.conf.bak."* ]] && ok=true
    testframework::assert_true "${ok}" "S9a: backups menu lists the backup"
    # Enter → вложенное подтверждение (умолчание No), заголовок «Восстановить /
    # Restore»; Left → Yes; Enter → do_restore_commit (валидация моком, reload
    # моком) → цель снова содержит маркер из копии.
    # Enter → nested confirmation (default No), «Restore» title; Left → Yes;
    # Enter → do_restore_commit (validation via mock, reload via mock) → the
    # target contains the backup's marker again.
    key "${SESS}" Enter
    wait_for_text "${SESS}" "Восстановить / Restore"
    key "${SESS}" Left
    key "${SESS}" Enter
    wait_for_text "${SESS}" "Восстановлено / Restored"
    ok=false
    grep -qF "S9 pre-existing marker" "${WORK}/dropin/99-bs.conf" && ok=true
    testframework::assert_true "${ok}" "S9a: restore brought the old target back"
    # Чистый выход + журнал: apply и restore отчитались reload ok.
    # Clean exit + journal: apply and restore reported reload ok.
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Восстановлено / Restored"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S9a: clean exit after restore"
    local j=""
    [[ -f "${JOURNAL}" ]] && j="$(cat "${JOURNAL}")"
    ok=false
    [[ "${j}" == *"apply:"*"reload ok"* ]] && ok=true
    testframework::assert_true "${ok}" "S9a: journal records the apply with reload ok"
    ok=false
    [[ "${j}" == *"restore:"*"reload ok"* ]] && ok=true
    testframework::assert_true "${ok}" "S9a: journal records the restore with reload ok"
    assert_no_temp_leak "S9a"
    kill_instance

    testframework::section "S9b: apply без существующей цели / apply without an existing target"
    # Цель удалена → next_backup пустой → confirm-модалка показывает ветку
    # «(файла для backup нет / no file to back up)» вместо BACKUP:.
    # The target is removed → next_backup is empty → the confirm modal shows
    # the «(no file to back up)» branch instead of BACKUP:.
    rm -f -- "${WORK}/dropin/99-bs.conf"
    start_instance "" "" 1 "" live
    key "${SESS}" A
    wait_for_text "${SESS}" "Записать в dropin и reload?"
    cap="$(pane_capture "${SESS}")"
    ok=false
    [[ "${cap}" == *"файла для backup нет"* ]] && ok=true
    testframework::assert_true "${ok}" "S9b: confirm shows the no-backup hint when the target is absent"
    ok=false
    [[ "${cap}" != *"BACKUP:"* ]] && ok=true
    testframework::assert_true "${ok}" "S9b: no BACKUP: hint when the target is absent"
    key "${SESS}" Escape
    wait_no_text "${SESS}" "Записать в dropin и reload?"
    key "${SESS}" q
    wait_for_dead "${SESS}"
    testframework::assert_equal "0" "$(pane_dead_status "${SESS}")" "S9b: clean exit"
    assert_no_temp_leak "S9b"
    kill_instance
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
main() {
    print_header "sshd wizard PTY Integration Tests / PTY-интеграционные тесты мастера sshd"

    testframework::init

    # Нет tmux — сценарии невозможны, пропускаем честно (не мокаем draw/read).
    # No tmux — the scenarios are impossible, skip honestly (no draw/read mocks).
    if ! command -v tmux >/dev/null 2>&1; then
        echo "  SKIP: tmux is not installed / tmux не установлен — PTY-сценарии пропущены"
        testframework::summary
        return 0
    fi

    setup_env
    build_path_farm
    build_mocks

    scenario_edit_validation
    scenario_dry_run_save
    scenario_paced_navigation
    scenario_resize_fallback
    scenario_editor_success
    scenario_editor_failure
    scenario_editor_missing
    scenario_fifo_eof
    scenario_ctrl_c
    scenario_monitor
    scenario_pager
    scenario_backup_live

    testframework::summary
}

main "$@"