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
}

# PATH-ферма: только перечисленные команды (симлинки на хост-копии). Гарантирует,
# что в панеля нет ни настоящего sshd/systemctl, ни nano/vi — сценарии детерминированы.
# PATH farm: only the listed commands (symlinks to host copies). Guarantees the
# panes have no real sshd/systemctl and no nano/vi — scenarios stay deterministic.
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

# Моки: sshd (rc=0, тишина — валидация проходит) и редакторы для сценария 5
# (вне PATH-фермы, передаются абсолютным путём через EDITOR).
# Mocks: sshd (rc=0, silent — validation passes) and the scenario-5 editors
# (outside the PATH farm, passed via the absolute EDITOR path).
build_mocks() {
    printf '%s\n' '#!/usr/bin/env sh' 'exit 0' > "${WORK}/bin/sshd"
    chmod +x "${WORK}/bin/sshd"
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
# Wrapper: boots the bs kernel, loads the wizard, then points it at the hermetic
# sandbox. The module's BS_SSHD_* hooks are plain globals set at source time, so
# they are reassigned AFTER sourcing (same pattern as the unit tests).
build_wrapper() { # $1=n $2=journal $3=debug-log
    local n="$1" journal="$2" dbg="$3"
    {
        printf '%s\n' '#!/usr/bin/env bash'
        printf '%s\n' "# Wrapper for PTY test instance ${n} (generated)."
        printf '%s\n' "export BS_ROOT='${BS_PROJECT_ROOT}'"
        printf '%s\n' 'unset BS_INITIALIZED'
        printf '%s\n' "# shellcheck source=/dev/null"
        printf '%s\n' "source '${BS_PROJECT_ROOT}/bootstrap/init.sh'"
        printf '%s\n' 'bs::strict'
        printf '%s\n' "# shellcheck source=/dev/null"
        printf '%s\n' "source '${BS_PROJECT_ROOT}/examples/sshd_wizard.sh'"
        printf '%s\n' "BS_SSHD_DIR='${WORK}/dropin'"
        printf '%s\n' "BS_SSHD_MAIN='${WORK}/sshd_config'"
        printf '%s\n' "BS_SSHD_BIN='${WORK}/bin/sshd'"
        printf '%s\n' "BS_SSHD_SERVICE='sshd'"
        printf '%s\n' "BS_SSHD_DROPIN='99-bs.conf'"
        printf '%s\n' "SSHD_WZ_LOG='${journal}'"
        printf '%s\n' "SSHD_WZ_DEBUG_LOG='${dbg}'"
        printf '%s\n' 'main --dry-run'
    } > "${WORK}/wrapper${n}.sh"
    chmod +x "${WORK}/wrapper${n}.sh"
}

# Launcher: герметичное окружение панели (PATH-ферма, HOME/TMPDIR, EDITOR),
# cd в песочницу (путь сохранения по умолчанию относителен CWD) и exec wrapper.
# Для сценария FIFO-EOF добавляется перенаправление stdin из FIFO.
# Launcher: hermetic pane env (PATH farm, HOME/TMPDIR, EDITOR), cd into the
# sandbox (the default save path is relative to CWD) and exec the wrapper.
# The FIFO-EOF scenario adds a stdin redirection from the FIFO.
build_launcher() { # $1=n $2=editor-path(""=none) $3=fifo(""=none)
    local n="$1" editor="${2:-}" fifo="${3:-}" redir=""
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
        printf '%s\n' "cd '${WORK}' || exit 90"
        printf '%s\n' "exec '${TEST_BASH}' '${WORK}/wrapper${n}.sh'${redir}"
    } > "${WORK}/launcher${n}.sh"
    chmod +x "${WORK}/launcher${n}.sh"
}

# ---------------------------------------------------------------------------
# Жизненный цикл экземпляра / Instance lifecycle
# ---------------------------------------------------------------------------
# Один экземпляр = одна свежая tmux-сессия (уникальное имя wzN). Запуск с
# --dry-run: мастер не пишет в реальные пути. remain-on-exit ставится до первых
# send-keys, чтобы мёртвая панель сохранялась для постмортем-ассертов.
# One instance = one fresh tmux session (unique wzN name). --dry-run: the wizard
# never writes to real paths. remain-on-exit is set before the first send-keys so
# the dead pane survives for post-mortem asserts.
start_instance() { # $1=editor-path(""=none) $2=fifo(""=none) ${3:-1}=wait-title(0/1)
    INSTANCE_N=$(( INSTANCE_N + 1 ))
    SESS="wz${INSTANCE_N}"
    JOURNAL="${WORK}/logs/journal${INSTANCE_N}.log"
    DBG="${WORK}/logs/debug${INSTANCE_N}.log"
    build_wrapper "${INSTANCE_N}" "${JOURNAL}" "${DBG}"
    build_launcher "${INSTANCE_N}" "${1:-}" "${2:-}"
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

    testframework::summary
}

main "$@"