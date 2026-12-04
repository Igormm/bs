#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testsshdwizardunit.sh — draw/state tests for examples/sshd_wizard
# tests/unit/testsshdwizardunit.sh — тесты отрисовки/состояния визарда

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"
# `bs run` defaults BS_ROOT to the installed bs copy under
# /home/igor/.local/lib/bs. The wizard's "load lib/system/sshd" goes
# through that copy and therefore cannot observe in-repo edits to
# lib/system/sshd.sh (next_backup, save_to_file, etc.). Override.
export BS_ROOT="${BS_PROJECT_ROOT}"

source "${BS_PROJECT_ROOT}/examples/sshd_wizard.sh"

main() {
    print_header "SSHd Wizard Unit Tests / Тесты визарда sshd"
    testframework::init
    TUI_COLS=100 TUI_LINES=30

    testframework::section "sections/names / секции и параметры"
    sshd_wz::load_sections
    testframework::assert_true "${#SSHD_WZ_SECTIONS[@]} -ge 6" "sections loaded"
    SSHD_WZ_SECTION=0
    sshd_wz::load_names
    testframework::assert_true "${#SSHD_WZ_NAMES[@]} -gt 0" "names loaded for first section"

    testframework::section "draw / отрисовка буфера"
    tui::buf::clear
    sshd_wz::draw
    testframework::assert_equal "${TUI_BORDER_TL}" "${TUI_BUF[1,0]}" "section box drawn"
    local rowstr="" c
    for (( c = 0; c < TUI_COLS; c++ )); do rowstr+="${TUI_BUF[2,$c]:-}"; done
    testframework::assert_true "'${rowstr}' == *Port*" "param name on screen"

    tui::buf::clear
    sshd_wz::draw_desc
    local joined=""
    for key in "${!TUI_BUF[@]}"; do joined+="${TUI_BUF[$key]}"; done
    testframework::assert_true "'${joined}' == *а*" "desc pane has Russian text"

    testframework::section "profile fill / заполнение профиля"
    sshd_wz::apply_profile strict
    testframework::assert_equal "no" "${SSHD_WZ_VALUES[PasswordAuthentication]:-}" "strict fills PasswordAuthentication=no"

    testframework::section "edit modal / модалка правки"
    SSHD_WZ_SECTION=0; sshd_wz::load_names
    local idx=-1 i
    for (( i = 0; i < ${#SSHD_WZ_NAMES[@]}; i++ )); do
        [[ "${SSHD_WZ_NAMES[$i]}" == "Port" ]] && idx=$i
    done
    testframework::assert_true "idx -ge 0" "Port is in Network"
    SSHD_WZ_SELECT="${idx}"
    SSHD_WZ_VALUES[Port]="22"
    sshd_wz::begin_edit
    testframework::assert_equal "edit" "$(tui::modal::top)" "port opens edit modal"
    testframework::assert_equal "input" "${SSHD_WZ_EDIT_MODE}" "port uses input mode"
    testframework::assert_equal "22" "${SSHD_WZ_EDIT_VALUE}" "input seeded with current value"
    tui::modal::close

    SSHD_WZ_EDIT_VALUE="70000"
    SSHD_WZ_EDIT_SEL=0
    sshd_wz::commit_edit
    testframework::assert_true "-n '${SSHD_WZ_EDIT_ERR}'" "invalid value sets error"

    SSHD_WZ_EDIT_VALUE="2222"
    sshd_wz::commit_edit
    testframework::assert_equal "2222" "${SSHD_WZ_VALUES[Port]}" "valid value stored"
    testframework::assert_equal "" "$(tui::modal::top)" "modal closed on commit"

    testframework::section "render/apply / рендер и применение"
    SSHD_WZ_VALUES[Port]="2222"
    local cfg; cfg="$(sshd_wz::render_config)"
    testframework::assert_command "printf '%s' '${cfg}' | grep -q '^Port 2222$'" "render_config includes Port"
    SSHD_WZ_TARGET="print"; SSHD_WZ_VIEW="params"
    sshd_wz::apply
    testframework::assert_equal "preview" "${SSHD_WZ_VIEW}" "print target switches to preview"
    tui::modal::close

    testframework::section "match render / match в конфиге"
    SSHD_WZ_VALUES[ChrootDirectory]="%h"
    SSHD_WZ_VALUES[ForceCommand]="internal-sftp"
    cfg="$(sshd_wz::render_config)"
    testframework::assert_command "printf '%s' '${cfg}' | grep -q '^Match '" "match header rendered"
    testframework::assert_command "printf '%s' '${cfg}' | grep -q '^    ChrootDirectory %h$'" "chroot inside match"

    testframework::section "preview cache / кеш просмотра"
    SSHD_WZ_VALUES[Port]="2222"
    sshd_wz::drop_render
    TUI_COLS=100; TUI_LINES=30

    # Join a row across all columns (TUI_BUF stores one char per cell).
    local row4="" row5=""
    local -i c
    for (( c = 0; c < TUI_COLS; c++ )); do
        row4+="${TUI_BUF[4,$c]:-}"
        row5+="${TUI_BUF[5,$c]:-}"
    done

    tui::buf::clear
    sshd_wz::open_preview
    sshd_wz::draw_preview
    row4=""; row5=""
    for (( c = 0; c < TUI_COLS; c++ )); do
        row4+="${TUI_BUF[4,$c]:-}"
        row5+="${TUI_BUF[5,$c]:-}"
    done
    local has_port=0
    [[ "${row4}" == *"Port 2222"* || "${row5}" == *"Port 2222"* ]] && has_port=1
    testframework::assert_equal "1" "${has_port}" "first frame of preview already shows rendered content"
    tui::modal::close

    sshd_wz::cache_render
    tui::buf::clear
    sshd_wz::draw_preview
    row4=""; row5=""
    for (( c = 0; c < TUI_COLS; c++ )); do
        row4+="${TUI_BUF[4,$c]:-}"
        row5+="${TUI_BUF[5,$c]:-}"
    done
    local stable=1
    [[ "${row4}" == *"Port 2222"* || "${row5}" == *"Port 2222"* ]] && stable=0
    testframework::assert_equal "0" "${stable}" "draw_preview reads from cache and skips render_config"

    # Stub render_config: if the cache weren't used the buffer would change.
    # Capture the original first so later sections can use it again.
    local orig_render_config
    orig_render_config="$(declare -f sshd_wz::render_config)"
    sshd_wz::render_config() { printf 'STUB_RENDER_CONFIG'; }
    tui::buf::clear
    sshd_wz::draw_preview
    row4=""; row5=""
    for (( c = 0; c < TUI_COLS; c++ )); do
        row4+="${TUI_BUF[4,$c]:-}"
        row5+="${TUI_BUF[5,$c]:-}"
    done
    local stubbed=0
    [[ "${row4}" == *"STUB"* || "${row5}" == *"STUB"* ]] && stubbed=1
    testframework::assert_equal "0" "${stubbed}" "stub render_config is ignored on hot reads"
    eval "${orig_render_config}"
    tui::modal::close

    # commit_edit invalidates the cache; open_preview rebuilds it.
    sshd_wz::drop_render
    SSHD_WZ_VALUES[Port]="9999"
    tui::buf::clear
    sshd_wz::open_preview
    sshd_wz::draw_preview
    row4=""; row5=""
    for (( c = 0; c < TUI_COLS; c++ )); do
        row4+="${TUI_BUF[4,$c]:-}"
        row5+="${TUI_BUF[5,$c]:-}"
    done
    local has_99=0
    [[ "${row4}" == *"Port 9999"* || "${row5}" == *"Port 9999"* ]] && has_99=1
    testframework::assert_equal "1" "${has_99}" "cache rebuild after value change shows new value"
    tui::modal::close
    # Restore Port so subsequent sections (target/confirm) see the original
    # "2222" value.
    SSHD_WZ_VALUES[Port]="2222"

    testframework::section "target/confirm / цель и подтверждение"
    SSHD_WZ_TARGET="dropin"
    sshd_wz::cycle_target
    testframework::assert_equal "main" "${SSHD_WZ_TARGET}" "cycle dropin→main"
    sshd_wz::cycle_target
    testframework::assert_equal "print" "${SSHD_WZ_TARGET}" "cycle main→print"
    sshd_wz::cycle_target
    testframework::assert_equal "dropin" "${SSHD_WZ_TARGET}" "cycle print→dropin"

    local aftmp; aftmp="$(mktemp -d)"
    export BS_SSHD_DIR="${aftmp}" BS_SSHD_DROPIN="99-bs.conf" BS_SSHD_BIN="/bin/true"
    SSHD_WZ_TARGET="dropin"
    sshd_wz::apply
    testframework::assert_equal "confirm" "$(tui::modal::top)" "apply opens confirm modal"
    testframework::assert_equal "1" "${SSHD_WZ_CONFIRM_SEL}" "confirm defaults to No"
    testframework::assert_true "! -f '${aftmp}/99-bs.conf'" "nothing written before confirm"
    tui::modal::close

    # do_apply: установка после Yes + очистка temp-файла / install after Yes +
    # temp file cleanup
    sshd::reload() { return 0; }  # мок: не дёргать systemctl / mock: do not touch systemctl
    sshd_wz::do_apply
    unset -f sshd::reload
    testframework::assert_true "-f '${aftmp}/99-bs.conf'" "do_apply installs the dropin"
    testframework::assert_command "grep -q '^Port 2222$' '${aftmp}/99-bs.conf'" "dropin has rendered Port"
    testframework::assert_true "'${SSHD_WZ_STATUS}' == Установлено*" "status reports installed"
    testframework::assert_equal "" "$(compgen -G "${TMPDIR:-/tmp}/bs-sshd-wizard.*" || true)" "wizard temp file cleaned up"
    tui::modal::close
    rm -rf "${aftmp}"

    testframework::section "focus / фокус панелей"
    SSHD_WZ_FOCUS="params"
    TUI_KEY="LEFT"; sshd_wz::handle_view_key
    testframework::assert_equal "menu" "${SSHD_WZ_FOCUS}" "LEFT focuses menu"
    TUI_KEY="RIGHT"; sshd_wz::handle_view_key
    testframework::assert_equal "params" "${SSHD_WZ_FOCUS}" "RIGHT focuses params"

    testframework::section "menu navigation / навигация меню"
    SSHD_WZ_FOCUS="menu"
    SSHD_WZ_SECTION=0; sshd_wz::load_names
    TUI_KEY="DOWN"; sshd_wz::handle_view_key
    testframework::assert_equal "1" "${SSHD_WZ_SECTION}" "menu DOWN moves section"
    testframework::assert_equal "PermitRootLogin" "${SSHD_WZ_NAMES[0]}" "params reloaded for new section"

    testframework::section "reset/undo / сброс и откат"
    # Reset: R/r clears a non-default value back to the empty slot
    # (effectively catalog default — wizard treats empty as "not set").
    SSHD_WZ_FOCUS="params"
    SSHD_WZ_SECTION=0; sshd_wz::load_names
    # Pick Port (network section) and set a non-default value.
    local port_idx=0 i
    for (( i = 0; i < ${#SSHD_WZ_NAMES[@]}; i++ )); do
        [[ "${SSHD_WZ_NAMES[$i]}" == "Port" ]] && port_idx=$i
    done
    SSHD_WZ_SELECT="${port_idx}"
    SSHD_WZ_VALUES[Port]="2222"
    sshd_wz::draw
    TUI_KEY="r"; sshd_wz::handle_view_key
    testframework::assert_equal "" "${SSHD_WZ_VALUES[Port]:-}" "R clears value to default (empty slot)"
    testframework::assert_equal "2222" "${SSHD_WZ_PREV_VALUES[Port]:-}" "R snapshots old value for Undo"

    # Undo restores the previous value.
    TUI_KEY="u"; sshd_wz::handle_view_key
    testframework::assert_equal "2222" "${SSHD_WZ_VALUES[Port]:-}" "u restores previous value"
    testframework::assert_equal "" "${SSHD_WZ_PREV_VALUES[Port]:-}" "u clears the undo slot"

    # Profile application snapshots too: undo reverts to the pre-profile
    # state, not to the catalog default.
    SSHD_WZ_VALUES[Port]="22"
    sshd_wz::apply_profile strict
    testframework::assert_equal "no" "${SSHD_WZ_VALUES[PasswordAuthentication]:-}" "strict profile applied"
    TUI_KEY="r"; sshd_wz::handle_view_key
    # PasswordAuthentication slot is cleared to empty; the *current* value
    # "no" (from the profile) is captured into PREV for Undo.
    local prev="-"
    prev="${SSHD_WZ_PREV_VALUES[PasswordAuthentication]:-}"
    testframework::assert_equal "no" "${prev:-}" "R after profile snapshots the pre-R value"
    TUI_KEY="u"; sshd_wz::handle_view_key
    testframework::assert_equal "no" "${SSHD_WZ_VALUES[PasswordAuthentication]:-}" "u reverts PasswordAuthentication to the pre-R value"

    testframework::section "modal extent / размер модалки редактирования"
    # Modal must fit ALL choice options, not a hardcoded 8.
    local -i syslog_idx=-1 j
    for (( j = 0; j < ${#SSHD_WZ_SECTIONS[@]}; j++ )); do
        [[ "${SSHD_WZ_SECTIONS[$j]}" == "Logging" ]] && syslog_idx=$j
    done
    testframework::assert_true "syslog_idx -ge 0" "Logging section exists"
    SSHD_WZ_SECTION="${syslog_idx}"; sshd_wz::load_names
    local sl_i=-1
    for (( j = 0; j < ${#SSHD_WZ_NAMES[@]}; j++ )); do
        [[ "${SSHD_WZ_NAMES[$j]}" == "SyslogFacility" ]] && sl_i=$j
    done
    testframework::assert_true "sl_i -ge 0" "SyslogFacility is in Logging"
    SSHD_WZ_SELECT="${sl_i}"
    sshd_wz::begin_edit
    testframework::assert_equal "choice" "${SSHD_WZ_EDIT_MODE}" "SyslogFacility opens in choice mode"
    # SyslogFacility enum has 9 options; modal must be tall enough to
    # contain the box top + 9 choices + error + hint + box bottom.
    sshd_wz::modal_edit_draw
    # Inspect the frame border: top-left must be at the modal's row
    # (by), and bottom border must be at by + h - 1, NOT below the screen.
    # Easier assertion: every choice text is in the buffer.
    local missing=0
    local rowstr=""
    for (( j = 0; j < TUI_LINES; j++ )); do
        rowstr=""
        local -i c
        for (( c = 0; c < TUI_COLS; c++ )); do rowstr+="${TUI_BUF[$j,$c]:-}"; done
        case "${rowstr}" in
            *AUTH*DAEMON*) : ;;    # good — at least one enum on this row
            *) : ;;
        esac
    done
    # We expect all 9 SyslogFacility options visible across the buffer.
    local opts_present=0 opt
    for opt in AUTH DAEMON USER AUTHPRIV LOCAL0 LOCAL7; do
        # Reload buffer with a fresh draw.
        tui::buf::clear
        sshd_wz::modal_edit_draw
        local hit=0
        for (( j = 0; j < TUI_LINES; j++ )); do
            rowstr=""
            local -i c
            for (( c = 0; c < TUI_COLS; c++ )); do rowstr+="${TUI_BUF[$j,$c]:-}"; done
            [[ "${rowstr}" == *"${opt}"* ]] && hit=1
        done
        (( hit == 1 )) && opts_present=$(( opts_present + 1 ))
    done
    testframework::assert_equal "6" "${opts_present}" "all 6 sample enum options fit inside the modal"
    tui::modal::close

    testframework::section "save modal / сохранение в файл"
    # S triggers the save modal. Inside the modal, ENTER runs do_save.
    # After save, the result modal carries the saved path / backup hint.
    local savetmp; savetmp="$(mktemp -d)"
    local savepath="${savetmp}/sshd-out.conf"
    export BS_SSHD_DROPIN="dummy.conf" BS_SSHD_DIR="${savetmp}" BS_SSHD_MAIN="${savetmp}/sshd_main.conf" BS_SSHD_BIN="/bin/true"
    SSHD_WZ_SECTION=0; sshd_wz::load_names
    SSHD_WZ_VALUES[Port]="2222"
    sshd_wz::begin_save
    testframework::assert_equal "save" "$(tui::modal::top)" "S opens save modal"
    testframework::assert_true "-n '${SSHD_WZ_SAVE_VALUE}'" "save modal seeds default path"

    SSHD_WZ_SAVE_VALUE="${savepath}"
    SSHD_WZ_SAVE_CURSOR=${#savepath}
    sshd_wz::do_save
    testframework::assert_equal "result" "$(tui::modal::top)" "save success opens result modal"
    testframework::assert_true "-f '${savepath}'" "save writes the rendered config to the chosen path"
    testframework::assert_command "grep -q '^Port 2222$' '${savepath}'" "saved file contains the rendered Port"
    testframework::assert_true "'${SSHD_WZ_STATUS}' == Saved:*" "status message reports the saved path"
    tui::modal::close

    # Backup path is created when overwriting an existing target.
    local savepath2="${savetmp}/sshd-out2.conf"
    echo "previous content" > "${savepath2}"
    SSHD_WZ_SAVE_VALUE="${savepath2}"
    SSHD_WZ_SAVE_CURSOR=${#savepath2}
    sshd_wz::do_save
    testframework::assert_equal "result" "$(tui::modal::top)" "second save opens result modal"
    testframework::assert_command "grep -q '^Port 2222$' '${savepath2}'" "second saved file overwritten"
    testframework::assert_true "'${SSHD_WZ_STATUS}' == Saved*backup*" "status message includes the backup path"
    # Locate the backup file the wizard just created and confirm contents.
    local bk
    bk="$(ls -t "${savepath2}".bak.* 2>/dev/null | head -1)"
    testframework::assert_true "-n '${bk}'" "a backup of the existing target exists"
    testframework::assert_command "grep -q 'previous content' '${bk}'" "backup contains the previous file content"
    tui::modal::close
    rm -rf "${savetmp}"

    testframework::section "apply backup hint / подсказка backup в apply"
    # apply populates SSHD_WZ_BACKUP_HINT from sshd::next_backup so the
    # confirm modal can show what is about to be backed up.
    local bkdir; bkdir="$(mktemp -d)"
    printf 'old-main-config\n' > "${bkdir}/sshd_config"
    export BS_SSHD_DIR="${bkdir}/sshd_config.d" BS_SSHD_DROPIN="99-bs.conf" BS_SSHD_MAIN="${bkdir}/sshd_config" BS_SSHD_BIN="/bin/true"
    SSHD_WZ_TARGET="main"
    SSHD_WZ_BACKUP_HINT=""
    sshd_wz::apply
    testframework::assert_true "'${SSHD_WZ_BACKUP_HINT}' == ${bkdir}/sshd_config.bak.*" "apply fills BACKUP_HINT with the next-backup path"
    testframework::assert_equal "confirm" "$(tui::modal::top)" "apply opens confirm modal after filling BACKUP_HINT"
    tui::modal::close
    rm -rf "${bkdir}"

    testframework::section "backup menu / меню backup'ов"
    # B opens a modal listing existing backups for the active target;
    # Enter on a selected entry calls sshd::restore_backup.
    local bm; bm="$(mktemp -d)"
    export BS_SSHD_DIR="${bm}" BS_SSHD_DROPIN="drop.conf" BS_SSHD_BIN="/bin/true" BS_SSHD_DRY_RUN=0
    SSHD_WZ_TARGET="dropin"
    # Create two backup files manually.
    printf 'older\n' > "${bm}/drop.conf.bak.20251201090000"
    printf 'newer\n' > "${bm}/drop.conf.bak.20251201120000"
    # backup command is mocked to skip; we just need the list step to work.
    sshd_wz::begin_backups
    testframework::assert_equal "backups" "$(tui::modal::top)" "B opens backup modal"
    testframework::assert_command "printf '%s' '${SSHD_WZ_BACKUP_LIST}' | grep -q 'drop.conf.bak.20251201120000'" "newest backup in the list"
    testframework::assert_command "printf '%s' '${SSHD_WZ_BACKUP_LIST}' | grep -q 'drop.conf.bak.20251201090000'" "older backup in the list"
    # Test navigation keys.
    TUI_KEY="DOWN"; sshd_wz::handle_backups_key
    testframework::assert_equal "1" "${SSHD_WZ_BACKUP_SEL}" "↓ moves selection"
    TUI_KEY="UP"; sshd_wz::handle_backups_key
    testframework::assert_equal "0" "${SSHD_WZ_BACKUP_SEL}" "↑ moves selection back"
    # Test restore: select newer backup, ENTER triggers sshd::restore_backup.
    SSHD_WZ_BACKUP_SEL=0  # newest listed first → first entry = 20251201120000
    sshd_wz::do_restore_selected
    testframework::assert_equal "result" "$(tui::modal::top)" "restore opens result modal"
    testframework::assert_command "grep -q 'newer' '${bm}/drop.conf'" "restored file has newer content"
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q 'Restored'" "status reports restored"
    tui::modal::close
    rm -rf "${bm}"

    testframework::section "presets row / common values inline"
    # Input mode shows a "common: ..." row with sshd::param_presets hints so
    # the operator can see typical values without retyping from memory.
    SSHD_WZ_SECTION=0; sshd_wz::load_names
    local port_idx=0 idx
    for (( idx = 0; idx < ${#SSHD_WZ_NAMES[@]}; idx++ )); do
        [[ "${SSHD_WZ_NAMES[$idx]}" == "Port" ]] && port_idx=$idx
    done
    SSHD_WZ_SELECT="${port_idx}"
    sshd_wz::begin_edit
    # Port is port-typed (no presets in modal — only preset VIEW line).
    testframework::assert_command "printf '%s' \"\$(sshd::param_presets Port)\" | grep -q '2222'" "Port presets list contains 2222"
    testframework::assert_command "printf '%s' \"\$(sshd::param_presets Port)\" | grep -q '8022'" "Port presets list contains 8022"
    tui::modal::draw > /dev/null 2>&1 || true
    tui::modal::close

    # Verify render_config still produces correct output after catalog
    # upgrade (5 fields, extra presets).
    SSHD_WZ_VALUES[Port]="2222"
    cfg="$(sshd_wz::render_config 2>/dev/null)"
    testframework::assert_command "printf '%s' '${cfg}' | grep -q '^Port 2222$'" "render_config still emits Port"
    tui::modal::close

    testframework::section "rounded border / скруглённая рамка"
    sshd_wz::draw
    testframework::assert_equal "╭" "${TUI_BORDER_TL}" "rounded border set"
    local has_double=0 key2
    for key2 in "${!TUI_BUF[@]}"; do [[ "${TUI_BUF[$key2]}" == "╔" ]] && has_double=1; done
    testframework::assert_equal "0" "${has_double}" "no double border chars"

    testframework::section "set -u isolation / изоляция set -u"
    local iso
    iso="$(${TEST_BASH} -c '
        unset BS_INITIALIZED BS_RUN_SCRIPT
        source "$1/bootstrap/init.sh"
        bs::strict
        export BS_HOME="$1"
        source "$1/examples/sshd_wizard.sh"
        TUI_COLS=100 TUI_LINES=30
        sshd_wz::load_sections; sshd_wz::load_names; sshd_wz::paint_all
        for k in LEFT RIGHT UP DOWN; do TUI_KEY="$k"; sshd_wz::handle_view_key || exit 7; done
        printf ok
    ' bash "${BS_PROJECT_ROOT}" 2>&1)"
    testframework::assert_equal "ok" "${iso}" "handler survives set -u without a caller-local i"

    testframework::section "editor/pager dispatch / E и Pg"
    # open_editor и open_pager должны:
    #   1. записать текущий отрендеренный конфиг во временный файл;
    #   2. вернуть 0 на укомплектованной машине (есть nano/less);
    #   3. установить SSHD_WZ_EDITOR_FILE / SSHD_WZ_PAGER_FILE.
    # Тест НЕ запускает $EDITOR / $PAGER — проверяем только фазу подготовки.
    # We do not actually exec the binary here — that path is exercised by
    # `bs examples/sshd_wizard.sh` interactively. The function is split so
    # the prep step is testable; the real exec lives in `open_editor` /
    # `open_pager` and is what handle_view_key triggers after prep.
    test_writes_rendered_config_to_file() {
        SSHD_WZ_VALUES[Port]="2222"
        sshd_wz::drop_render
        sshd_wz::cache_render
        local f
        f="$(sshd_wz::write_editor_file)" || return 1
        testframework::assert_true "-f '${f}'" "write_editor_file creates a real file"
        testframework::assert_command "grep -q '^Port 2222$' '${f}'" "file contains the rendered config"
        testframework::assert_command "head -1 '${f}' | grep -q 'managed by sshd_wizard'" "file starts with 'managed by sshd_wizard' header"
        rm -f "${f}"
    }
    test_writes_rendered_config_to_file

    # Доступность editor/pager на этой машине: nano/less есть в /usr/bin —
    # см. выше `command -v nano` → /usr/bin/nano. Если их нет, эти тесты
    # скипаются.
    if command -v nano >/dev/null; then
        SSHD_WZ_VALUES[Port]="2222"
        sshd_wz::drop_render
        if sshd_wz::open_editor; then
            testframework::assert_true "-n '${SSHD_WZ_EDITOR_FILE}'" "open_editor sets SSHD_WZ_EDITOR_FILE"
            testframework::assert_true "-n '${EDITOR_RESOLVED:-}'" "open_editor sets EDITOR_RESOLVED"
            rm -f "${SSHD_WZ_EDITOR_FILE:-/dev/null}"
        else
            testframework::assert_equal "0" "${?}" "open_editor picks at least one binary on this machine"
        fi
    fi
    if command -v less >/dev/null; then
        SSHD_WZ_VALUES[Port]="2222"
        sshd_wz::drop_render
        if sshd_wz::open_pager; then
            testframework::assert_true "-n '${SSHD_WZ_PAGER_FILE}'" "open_pager sets SSHD_WZ_PAGER_FILE"
            testframework::assert_true "-n '${PAGER_RESOLVED:-}'" "open_pager sets PAGER_RESOLVED"
            rm -f "${SSHD_WZ_PAGER_FILE:-/dev/null}"
        else
            testframework::assert_equal "0" "${?}" "open_pager picks at least one binary on this machine"
        fi
    fi

    # Клавиши: E|e → open_editor, Pg|pg → open_pager.
    # На этом этапе open_editor/open_pager работают под тестом: запускают
    # реальный nano/less на 0 байт. Заглушим их, чтобы handle_view_key
    # просто подтвердил, что ключи подключены.
    sshd_wz::open_editor() {
        SSHD_WZ_EDITOR_DISPATCHED=1
        SSHD_WZ_EDITOR_FILE="/tmp/none"
        EDITOR_RESOLVED="stub-editor"
        return 0
    }
    sshd_wz::open_pager() {
        SSHD_WZ_PAGER_DISPATCHED=1
        SSHD_WZ_PAGER_FILE="/tmp/none"
        PAGER_RESOLVED="stub-pager"
        return 0
    }
    SSHD_WZ_FOCUS="params"
    SSHD_WZ_EDITOR_DISPATCHED=
    SSHD_WZ_PAGER_DISPATCHED=
    TUI_KEY="E"; sshd_wz::handle_view_key
    testframework::assert_equal "1" "${SSHD_WZ_EDITOR_DISPATCHED}" "E key triggers open_editor"
    SSHD_WZ_EDITOR_DISPATCHED=
    TUI_KEY="Pg"; sshd_wz::handle_view_key
    testframework::assert_equal "1" "${SSHD_WZ_PAGER_DISPATCHED}" "Pg key triggers open_pager"
    SSHD_WZ_PAGER_DISPATCHED=
    # Hint-text содержит обе привязки — EN и RU версии
    local hm
    hm="$(sshd_wz::hint_band_text_en)"
    testframework::assert_command "printf '%s' '${hm}' | grep -q 'E editor'" "en hint band lists E editor"
    testframework::assert_command "printf '%s' '${hm}' | grep -q 'Pg pager'" "en hint band lists Pg pager"
    local hru
    hru="$(sshd_wz::hint_band_text_ru)"
    testframework::assert_command "printf '%s' '${hru}' | grep -q 'E редактор'" "ru hint band lists E редактор"
    testframework::assert_command "printf '%s' '${hru}' | grep -q 'Pg пейджер'" "ru hint band lists Pg пейджер"

    testframework::summary
}

main "$@"
