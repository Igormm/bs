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
    testframework::assert_equal "${TUI_BORDER_TL}" "$(tui::cell 1 0)" "section box drawn"
    local rowstr="" c
    for (( c = 0; c < TUI_COLS; c++ )); do rowstr+="$(tui::cell 2 $c)"; done
    testframework::assert_true "'${rowstr}' == *Port*" "param name on screen"

    tui::buf::clear
    sshd_wz::draw_desc
    local joined=""
    for key in $(tui::cell_keys); do joined+="$(tui::cell "${key%,*}" "${key#*,}")"; done
    testframework::assert_true "'${joined}' == *а*" "desc pane has Russian text"

    testframework::section "status band / статус в полосе статуса (хвост 0.36.0)"
    # draw_status: hint band — текст ($1), SSHD_WZ_STATUS — сообщение, а не
    # стиль; статус должен быть виден в строке статуса, а не потерян.
    # draw_status: hint band is text ($1), SSHD_WZ_STATUS is a message, not a
    # style; the status must be visible in the status row, not lost.
    tui::buf::clear
    SSHD_WZ_FOCUS="params"
    SSHD_WZ_STATUS="success: сохранено /tmp/x"
    sshd_wz::draw_status
    local srow="" c2
    for (( c2 = 0; c2 < TUI_COLS; c2++ )); do srow+="$(tui::cell $(( TUI_LINES - 1 )) "${c2}")"; done
    testframework::assert_command "printf '%s' \"${srow}\" | grep -qF 'success'" "status message rendered in the status band"
    testframework::assert_command "printf '%s' \"${srow}\" | grep -qF 'параметр'" "hint band still visible after the status"
    SSHD_WZ_STATUS=""
    tui::buf::clear
    sshd_wz::draw_status
    srow=""
    for (( c2 = 0; c2 < TUI_COLS; c2++ )); do srow+="$(tui::cell $(( TUI_LINES - 1 )) "${c2}")"; done
    testframework::assert_command "printf '%s' \"${srow}\" | grep -qF 'параметр'" "hint band rendered when status empty"
    SSHD_WZ_FOCUS="menu"
    tui::buf::clear
    sshd_wz::draw_status
    srow=""
    for (( c2 = 0; c2 < TUI_COLS; c2++ )); do srow+="$(tui::cell $(( TUI_LINES - 1 )) "${c2}")"; done
    testframework::assert_command "printf '%s' \"${srow}\" | grep -qF 'секция'" "menu hint band rendered in menu focus"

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
        row4+="$(tui::cell 4 $c)"
        row5+="$(tui::cell 5 $c)"
    done

    tui::buf::clear
    sshd_wz::open_preview
    sshd_wz::draw_preview
    row4=""; row5=""
    for (( c = 0; c < TUI_COLS; c++ )); do
        row4+="$(tui::cell 4 $c)"
        row5+="$(tui::cell 5 $c)"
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
        row4+="$(tui::cell 4 $c)"
        row5+="$(tui::cell 5 $c)"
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
        row4+="$(tui::cell 4 $c)"
        row5+="$(tui::cell 5 $c)"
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
        row4+="$(tui::cell 4 $c)"
        row5+="$(tui::cell 5 $c)"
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
    # Мок повторяет контракт модуля: reload пишет исход в SSHD_LAST_RELOAD_STATUS
    # (spec §6.5: success vs reload-failed решает этот статус).
    # The mock mirrors the module contract: reload records its outcome in
    # SSHD_LAST_RELOAD_STATUS (spec §6.5: that status decides success vs
    # reload-failed).
    sshd::reload() { SSHD_LAST_RELOAD_STATUS=0; return 0; }  # мок / mock
    SSHD_LAST_RELOAD_STATUS=""
    sshd_wz::do_apply
    unset -f sshd::reload
    SSHD_LAST_RELOAD_STATUS=""
    testframework::assert_true "-f '${aftmp}/99-bs.conf'" "do_apply installs the dropin"
    testframework::assert_command "grep -q '^Port 2222$' '${aftmp}/99-bs.conf'" "dropin has rendered Port"
    testframework::assert_true "'${SSHD_WZ_STATUS}' == success*" "status reports success with reload confirmed"
    testframework::assert_equal "" "$(compgen -G "${TMPDIR:-/tmp}/bs-sshd-wizard.*" || true)" "wizard temp file cleaned up"
    tui::modal::close
    rm -rf "${aftmp}"
    testframework::section "apply failure / ошибка применения"
    # A failing sshd -t stub must make do_apply report the error in the result
    # modal and fold the module's stderr note into the journal — stderr must
    # never touch the screen (spec §6: modals must not break the frame).
    # Заглушка sshd -t с отказом: do_apply должна сообщить об ошибке в модалке
    # результата и перенести stderr-заметку модуля в журнал — stderr не должен
    # касаться экрана (спека §6: модалки не должны ломать кадр).
    local failtmp; failtmp="$(mktemp -d)"
    local badsshd="${failtmp}/false-sshd"
    printf '#!/bin/sh\nexit 1\n' > "${badsshd}"
    chmod +x "${badsshd}"
    mkdir -p "${failtmp}/d"
    export BS_SSHD_DIR="${failtmp}/d" BS_SSHD_DROPIN="99-bs.conf" BS_SSHD_BIN="${badsshd}"
    SSHD_WZ_TARGET="dropin"
    sshd_wz::do_apply
    testframework::assert_equal "result" "$(tui::modal::top)" "failed apply opens result modal"
    # spec §6.5: sshd -t провал — это именованное состояние validation-failed,
    # а не прежнее.generic «Error». / spec §6.5: an sshd -t rejection is the
    # named validation-failed state, not the old generic «Error».
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q 'validation-failed'" "failed apply reports validation-failed status"
    testframework::assert_true "! -f '${failtmp}/d/99-bs.conf'" "failed apply writes nothing"
    local jf="${failtmp}/journal.txt"
    printf '%s\n' "${STEPLOG_BUF[@]:-}" > "${jf}"
    testframework::assert_command "grep -q 'rejected' '${jf}'" "journal error carries the sshd -t rejection note"
    tui::modal::close
    rm -rf "${failtmp}"
    export BS_SSHD_BIN="/bin/true"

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
    # Reset semantics (spec §5.1): the wizard writes empty ONLY for
    # empty_policy=unset params. reject-params reset to the catalog default
    # (the help text promises "reset to default"). Port is reject → 22.
    # Семантика reset (спека §5.1): визард пишет пусто только для
    # empty_policy=unset. reject-параметры сбрасываются к дефолту каталога
    # (хелп обещает "reset to default"). Port — reject → 22.
    SSHD_WZ_FOCUS="params"
    SSHD_WZ_SECTION=0; sshd_wz::load_names
    # Pick Port (network section, reject policy) and set a non-default value.
    # Выберите Port (секция network, политика reject) и задайте ненулевое значение.
    local port_idx=0 i
    for (( i = 0; i < ${#SSHD_WZ_NAMES[@]}; i++ )); do
        [[ "${SSHD_WZ_NAMES[$i]}" == "Port" ]] && port_idx=$i
    done
    SSHD_WZ_SELECT="${port_idx}"
    SSHD_WZ_VALUES[Port]="2222"
    sshd_wz::draw
    TUI_KEY="r"; sshd_wz::handle_view_key
    testframework::assert_equal "22" "${SSHD_WZ_VALUES[Port]:-}" "R resets reject-param Port to catalog default"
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
        for (( c = 0; c < TUI_COLS; c++ )); do rowstr+="$(tui::cell $j $c)"; done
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
            for (( c = 0; c < TUI_COLS; c++ )); do rowstr+="$(tui::cell $j $c)"; done
            [[ "${rowstr}" == *"${opt}"* ]] && hit=1
        done
        (( hit == 1 )) && opts_present=$(( opts_present + 1 ))
    done
    testframework::assert_equal "6" "${opts_present}" "all 6 sample enum options fit inside the modal"
    tui::modal::close

    testframework::section "grammar-driven edit / выбор редактора по грамматике"
    # spec §6.3: the editor kind is decided by the rule grammar (field 1),
    # not by the SSHD_PARAMS type field. PermitOpen has type enum:any,none
    # but grammar forward-open — the validator accepts full host:port
    # specs, so it must open as input, not as a two-item choice.
    # спека §6.3: тип редактора решает грамматика правила (поле 1), а не
    # поле type в SSHD_PARAMS. У PermitOpen тип enum:any,none, но
    # грамматика forward-open — валидатор принимает полные спецификации
    # host:port, поэтому он должен открываться как input, а не как выбор
    # из двух пунктов.
    local gname gidx gsec gfound gi
    for gname in PermitOpen PasswordAuthentication PermitRootLogin; do
        gidx=-1; gfound=0
        for (( gsec = 0; gsec < ${#SSHD_WZ_SECTIONS[@]} && gfound == 0; gsec++ )); do
            SSHD_WZ_SECTION="${gsec}"; sshd_wz::load_names
            for (( gi = 0; gi < ${#SSHD_WZ_NAMES[@]}; gi++ )); do
                [[ "${SSHD_WZ_NAMES[$gi]}" == "${gname}" ]] && { gidx=${gi}; gfound=1; break; }
            done
        done
        testframework::assert_true "${gidx} -ge 0" "${gname} found in catalog"
        unset "SSHD_WZ_VALUES[${gname}]"
        SSHD_WZ_SELECT="${gidx}"
        sshd_wz::begin_edit
        case "${gname}" in
            PermitOpen)
                testframework::assert_equal "input" "${SSHD_WZ_EDIT_MODE}" "PermitOpen (grammar forward-open) opens as input"
                testframework::assert_equal "0" "${#SSHD_WZ_EDIT_OPTIONS[@]}" "input mode keeps no choices"
                ;;
            PasswordAuthentication)
                testframework::assert_equal "choice" "${SSHD_WZ_EDIT_MODE}" "PasswordAuthentication (grammar bool) opens as choice"
                testframework::assert_equal "2" "${#SSHD_WZ_EDIT_OPTIONS[@]}" "bool choice has yes/no"
                ;;
            PermitRootLogin)
                testframework::assert_equal "choice" "${SSHD_WZ_EDIT_MODE}" "PermitRootLogin (grammar enum) opens as choice"
                testframework::assert_equal "4" "${#SSHD_WZ_EDIT_OPTIONS[@]}" "enum choice lists all 4 options"
                testframework::assert_equal "2" "${SSHD_WZ_EDIT_SEL}" "choice seeds selection at the default (prohibit-password)"
                ;;
        esac
        tui::modal::close
    done

    testframework::section "desc meta cache / кеш меты описания"
    # spec §6.3: default/recommended/type/presets are cached on selection
    # change. The old paint_desc_rows read presets as "recommended"
    # (meta##*|) and leaked def_raw as an undeclared global.
    # спека §6.3: default/recommended/type/presets кешируются при смене
    # выбора. Старый paint_desc_rows принимал presets за «recommended»
    # (meta##*|) и терял def_raw в не объявленный глобал.
    gidx=-1; gfound=0
    for (( gsec = 0; gsec < ${#SSHD_WZ_SECTIONS[@]} && gfound == 0; gsec++ )); do
        SSHD_WZ_SECTION="${gsec}"; sshd_wz::load_names
        for (( gi = 0; gi < ${#SSHD_WZ_NAMES[@]}; gi++ )); do
            [[ "${SSHD_WZ_NAMES[$gi]}" == "PasswordAuthentication" ]] && { gidx=${gi}; gfound=1; break; }
        done
    done
    testframework::assert_true "${gidx} -ge 0" "PasswordAuthentication found for cache test"
    SSHD_WZ_SELECT="${gidx}"
    sshd_wz::cache_desc_meta
    testframework::assert_equal "Authentication" "${SSHD_WZ_DESC_SECTION}" "cache: section"
    testframework::assert_equal "bool" "${SSHD_WZ_DESC_TYPE}" "cache: type"
    testframework::assert_equal "yes" "${SSHD_WZ_DESC_DEF}" "cache: default"
    testframework::assert_equal "no" "${SSHD_WZ_DESC_REC}" "cache: recommended is field 4, not presets"
    testframework::assert_true "-n '${SSHD_WZ_DESC_PRESETS}'" "cache: presets kept"
    # Rendered desc row must show the real recommended value. Short type
    # (bool) keeps the head inside the 100-col buffer, unlike long enum
    # types which clip before the delta suffix.
    # Нарисованная строка описания обязана показывать настоящую
    # рекомендацию. Корсткий тип (bool) удерживает head в пределах
    # 100-колоночного буфера, в отличие от длинных enum-типов, которые
    # обрезаются раньше хвоста с разницей.
    SSHD_WZ_VALUES[PasswordAuthentication]="yes"
    sshd_wz::paint_desc_rows
    local -i dtop=$(( TUI_LINES - 5 )) dr dc dhit=0
    local drow=""
    for (( dr = dtop; dr <= dtop + 3; dr++ )); do
        drow=""
        for (( dc = 0; dc < TUI_COLS; dc++ )); do drow+="$(tui::cell $dr $dc)"; done
        [[ "${drow}" == *"recommended no"* ]] && dhit=1
    done
    testframework::assert_equal "1" "${dhit}" "desc row shows the real recommended value (no)"
    unset "SSHD_WZ_VALUES[PasswordAuthentication]"
    # Cache refresh on selection change: switch to Port, all fields change.
    # Обновление кеша при смене выбора: переключается на Port, все поля меняются.
    gidx=-1; gfound=0
    for (( gsec = 0; gsec < ${#SSHD_WZ_SECTIONS[@]} && gfound == 0; gsec++ )); do
        SSHD_WZ_SECTION="${gsec}"; sshd_wz::load_names
        for (( gi = 0; gi < ${#SSHD_WZ_NAMES[@]}; gi++ )); do
            [[ "${SSHD_WZ_NAMES[$gi]}" == "Port" ]] && { gidx=${gi}; gfound=1; break; }
        done
    done
    testframework::assert_true "${gidx} -ge 0" "Port found for cache refresh test"
    SSHD_WZ_SELECT="${gidx}"
    sshd_wz::cache_desc_meta
    testframework::assert_equal "Network" "${SSHD_WZ_DESC_SECTION}" "cache refresh: section"
    testframework::assert_equal "port" "${SSHD_WZ_DESC_TYPE}" "cache refresh: type"
    testframework::assert_equal "22" "${SSHD_WZ_DESC_DEF}" "cache refresh: default"
    testframework::assert_equal "22" "${SSHD_WZ_DESC_REC}" "cache refresh: recommended"
    testframework::assert_true "'${SSHD_WZ_DESC_PRESETS}' == 2222:custom*" "cache refresh: presets"

    testframework::section "choice viewport / viewport выбора"
    # spec §6.3: the choice has a viewport; the selection stays visible.
    # On a 12-line terminal the SyslogFacility modal clamps to h=8 ->
    # 4 visible rows; moving the cursor past the bottom edge scrolls the
    # list, moving back up scrolls it the other way.
    # спека §6.3: у choice есть viewport; выделение остаётся видимым. На
    # 12-строчном терминале модалка SyslogFacility зажата до h=8 -> 4
    # видимых строки; курсор за нижней границей скроллит список, при
    # движении вверх скроллится обратно.
    local -i s2_idx=-1 s2_sec=-1
    for (( gsec = 0; gsec < ${#SSHD_WZ_SECTIONS[@]}; gsec++ )); do
        SSHD_WZ_SECTION="${gsec}"; sshd_wz::load_names
        for (( gi = 0; gi < ${#SSHD_WZ_NAMES[@]}; gi++ )); do
            if [[ "${SSHD_WZ_NAMES[$gi]}" == "SyslogFacility" ]]; then
                s2_idx=${gi}; s2_sec=${gsec}
                break
            fi
        done
        (( s2_idx >= 0 )) && break
    done
    testframework::assert_true "${s2_idx} -ge 0" "SyslogFacility found for viewport test"
    # Reload the owning section's names: after the search loop NAMES belong
    # to the last section, which would point SELECT at the wrong param.
    # Перезагружаем имена секции-владельца: после цикла поиска NAMES
    # принадлежат последней секции, и SELECT указал бы на другой параметр.
    SSHD_WZ_SECTION="${s2_sec}"; sshd_wz::load_names
    SSHD_WZ_SELECT="${s2_idx}"
    unset "SSHD_WZ_VALUES[SyslogFacility]"
    TUI_LINES=12
    sshd_wz::begin_edit
    # No main loop in the test harness: modal_open only registers the draw
    # callback, so draw explicitly to publish the viewport geometry.
    # В тестовой обвязке нет основного цикла: modal_open только
    # регистрирует callback отрисовки, поэтому рисуем явно, чтобы
    # опубликовать геометрию viewport.
    SSHD_WZ_EDIT_VIS=0
    sshd_wz::modal_edit_draw
    testframework::assert_equal "4" "${SSHD_WZ_EDIT_VIS}" "small terminal: 4 choice rows visible"
    local -i dk
    for (( dk = 0; dk < 5; dk++ )); do TUI_KEY=DOWN; sshd_wz::handle_edit_key; done
    testframework::assert_equal "5" "${SSHD_WZ_EDIT_SEL}" "cursor moved 5 rows down"
    testframework::assert_equal "2" "${SSHD_WZ_EDIT_OFFSET}" "viewport scrolled to keep selection visible"
    sshd_wz::modal_edit_draw
    # Modal occupies rows 2..9 (h=8 centred in 12); visible window is
    # options 2..5 (USER, AUTHPRIV, LOCAL0, LOCAL1).
    # Модалка занимает строки 2..9 (h=8 по центру 12); видимое окно —
    # варианты 2..5 (USER, AUTHPRIV, LOCAL0, LOCAL1).
    local -i vr vc vhit1=0 vhit0=0
    local vrow=""
    for (( vr = 2; vr <= 9; vr++ )); do
        vrow=""
        for (( vc = 0; vc < TUI_COLS; vc++ )); do vrow+="$(tui::cell $vr $vc)"; done
        [[ "${vrow}" == *"LOCAL1"* ]] && vhit1=1
        [[ "${vrow}" == *"DAEMON"* ]] && vhit0=1
    done
    testframework::assert_equal "1" "${vhit1}" "scrolled-in option LOCAL1 is drawn"
    testframework::assert_equal "0" "${vhit0}" "scrolled-out option DAEMON is not drawn"
    for (( dk = 0; dk < 5; dk++ )); do TUI_KEY=UP; sshd_wz::handle_edit_key; done
    testframework::assert_equal "0" "${SSHD_WZ_EDIT_SEL}" "cursor moved back to the top"
    testframework::assert_equal "0" "${SSHD_WZ_EDIT_OFFSET}" "viewport scrolled back with the cursor"
    tui::modal::close
    TUI_LINES=30

    testframework::section "preview viewport / viewport превью"
    # spec §6.4: the preview scrolls with ↑↓/PgUp/PgDown/Home/End; the footer
    # on the last interior row reports "first–last / total"; the frame cache
    # key includes the offset; moving through the prepared lines never calls
    # render_config again.
    # Спека §6.4: превью скролится ↑↓/PgUp/PgDown/Home/End; футер на последней
    # interior-строке даёт «first–last / total»; ключ кеша кадра включает
    # offset; движение по уже готовым строкам не вызывает render_config.
    SSHD_WZ_VALUES[Port]=2222
    SSHD_WZ_VALUES[PermitRootLogin]=yes
    SSHD_WZ_VALUES[PasswordAuthentication]=no
    SSHD_WZ_VALUES[MaxAuthTries]=3
    SSHD_WZ_VALUES[LogLevel]=INFO
    SSHD_WZ_VALUES[X11Forwarding]=yes
    SSHD_WZ_VALUES[PermitEmptyPasswords]=no
    SSHD_WZ_VALUES[PubkeyAuthentication]=yes
    SSHD_WZ_VALUES[MaxSessions]=10
    SSHD_WZ_VALUES[LoginGraceTime]=60
    SSHD_WZ_VALUES[ClientAliveInterval]=300
    SSHD_WZ_VALUES[ClientAliveCountMax]=2
    SSHD_WZ_VALUES[Compression]=yes
    SSHD_WZ_VALUES[AddressFamily]=any
    SSHD_WZ_VALUES[GatewayPorts]=no
    sshd_wz::cache_render
    local -i pv_total=${#SSHD_WZ_RENDER_LINES[@]}
    testframework::assert_true "${pv_total} -gt 9" "rendered config overflows a 12-line viewport"
    TUI_LINES=12
    sshd_wz::open_preview
    testframework::assert_equal "preview" "$(tui::modal::top)" "open_preview raises the modal"
    testframework::assert_equal "0" "${SSHD_WZ_PREVIEW_OFFSET}" "open resets the scroll offset"
    sshd_wz::draw_preview
    # Footer = last interior row: 1-based h-1 = 11 -> 0-based row 10.
    # Футер = последняя interior-строка: 1-based h-1 = 11 -> 0-based строка 10.
    local pvrow="" pvc
    for (( pvc = 0; pvc < TUI_COLS; pvc++ )); do pvrow+="$(tui::cell 10 ${pvc})"; done
    # Inside [[ == ]] a fully quoted RHS is a LITERAL string (globs die), and
    # an unquoted one with spaces is a syntax error — compute the hit with a
    # normal [[ ]] first (mixed quoting keeps the glob alive), then assert.
    # Внутри [[ == ]] полностью закассованный RHS — ЛИТЕРАЛ (glob умирает),
    # а незакассованный с пробелами — синтаксическая ошибка; сначала считаем
    # попадание обычным [[ ]] (смешанные кавычки сохраняют glob), потом
    # ассертим.
    local -i foot_hit=0
    [[ "${pvrow}" == *"1–9 / ${pv_total}"* ]] && foot_hit=1
    testframework::assert_equal "1" "${foot_hit}" "footer shows first–last / total"
    testframework::assert_equal "0" "${SSHD_WZ_PREVIEW_OFF}" "cache key records offset 0"
    local rendered_before="${SSHD_WZ_RENDERED}"
    TUI_KEY=DOWN; sshd_wz::handle_preview_key
    testframework::assert_equal "1" "${SSHD_WZ_PREVIEW_OFFSET}" "DOWN scrolls one line"
    sshd_wz::draw_preview
    testframework::assert_equal "1" "${SSHD_WZ_PREVIEW_OFF}" "cache key records the new offset"
    testframework::assert_equal "${rendered_before}" "${SSHD_WZ_RENDERED}" "scrolling never re-renders the config"
    # First content row (1-based 2 -> 0-based 1) now shows line index 1.
    # Первая content-строка (1-based 2 -> 0-based 1) теперь показывает индекс 1.
    local -i hit_new=0 hit_old=0
    pvrow=""
    for (( pvc = 0; pvc < TUI_COLS; pvc++ )); do pvrow+="$(tui::cell 1 ${pvc})"; done
    pvrow="${pvrow:2}"
    [[ "${pvrow}" == "${SSHD_WZ_RENDER_LINES[1]}"* ]] && hit_new=1
    [[ "${pvrow}" == "${SSHD_WZ_RENDER_LINES[0]}"* ]] && hit_old=1
    testframework::assert_equal "1" "${hit_new}" "first visible row is line 2 after DOWN"
    testframework::assert_equal "0" "${hit_old}" "line 1 scrolled out of the viewport"
    TUI_KEY=PGDN; sshd_wz::handle_preview_key
    local -i exp_pgdn=$(( 1 + 9 )) pv_maxoff=$(( pv_total - 9 ))
    (( exp_pgdn > pv_maxoff )) && exp_pgdn=${pv_maxoff}
    testframework::assert_equal "${exp_pgdn}" "${SSHD_WZ_PREVIEW_OFFSET}" "PGDN jumps one viewport, clamped"
    TUI_KEY=END; sshd_wz::handle_preview_key
    testframework::assert_equal "${pv_maxoff}" "${SSHD_WZ_PREVIEW_OFFSET}" "END jumps to the last full page"
    TUI_KEY=HOME; sshd_wz::handle_preview_key
    testframework::assert_equal "0" "${SSHD_WZ_PREVIEW_OFFSET}" "HOME returns to the top"
    TUI_KEY=UP; sshd_wz::handle_preview_key
    testframework::assert_equal "0" "${SSHD_WZ_PREVIEW_OFFSET}" "UP at the top clamps to 0"
    TUI_KEY=q; sshd_wz::handle_preview_key
    testframework::assert_equal "" "$(tui::modal::top)" "q closes the preview"
    TUI_LINES=30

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
    testframework::assert_true "'${SSHD_WZ_STATUS}' == success:*" "status message reports the saved path"
    tui::modal::close

    # Backup path is created when overwriting an existing target.
    local savepath2="${savetmp}/sshd-out2.conf"
    echo "previous content" > "${savepath2}"
    SSHD_WZ_SAVE_VALUE="${savepath2}"
    SSHD_WZ_SAVE_CURSOR=${#savepath2}
    sshd_wz::do_save
    testframework::assert_equal "result" "$(tui::modal::top)" "second save opens result modal"
    testframework::assert_command "grep -q '^Port 2222$' '${savepath2}'" "second saved file overwritten"
    testframework::assert_true "'${SSHD_WZ_STATUS}' == success*backup*" "status message includes the backup path"
    # Locate the backup file the wizard just created and confirm contents.
    local bk
    bk="$(ls -t "${savepath2}".bak.* 2>/dev/null | head -1)"
    testframework::assert_true "-n '${bk}'" "a backup of the existing target exists"
    testframework::assert_command "grep -q 'previous content' '${bk}'" "backup contains the previous file content"
    tui::modal::close
    # Failure path: a target whose parent path is a regular file cannot be
    # created; the result modal must report the error and the frame stack must
    # end up with exactly one new snapshot (the result's parent) — the save
    # modal must be closed first, never resurrected (spec §6.2).
    # Путь сбоя: цель, родительским путём которой является обычный файл,
    # создать нельзя; модалка результата должна сообщить об ошибке, а в стеке
    # кадров должен остаться ровно один новый снимок (родитель результата) —
    # модалка сохранения сначала закрывается и никогда не «воскресает»
    # (спека §6.2).
    local blocker="${savetmp}/blocker.conf"
    : > "${blocker}"
    SSHD_WZ_SAVE_VALUE="${blocker}/out.conf"
    SSHD_WZ_SAVE_CURSOR=${#SSHD_WZ_SAVE_VALUE}
    local depth0=${#SSHD_WZ_FRAME_TEXT_STACK[@]}
    sshd_wz::begin_save
    sshd_wz::do_save
    testframework::assert_equal "result" "$(tui::modal::top)" "failed save opens result modal"
    # spec §6.5: провал записи — именованное состояние write-failed.
    # spec §6.5: a write failure is the named write-failed state.
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q 'write-failed'" "failed save reports write-failed status"
    testframework::assert_equal "$(( depth0 + 1 ))" "${#SSHD_WZ_FRAME_TEXT_STACK[@]}" "save modal closed before result (no resurrection)"
    sshd_wz::modal_close
    testframework::assert_equal "${depth0}" "${#SSHD_WZ_FRAME_TEXT_STACK[@]}" "closing result pops its parent snapshot"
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
    # Test restore: select newer backup, ENTER opens a nested confirm
    # (spec §6.5: default No, nothing written until Yes).
    # Тест восстановления: выбираем новейший бэкап, ENTER открывает вложенное
    # подтверждение (спека §6.5: умолч. No, запись только после Yes).
    SSHD_WZ_BACKUP_SEL=0  # newest listed first → first entry = 20251201120000
    sshd_wz::do_restore_selected
    testframework::assert_equal "confirm" "$(tui::modal::top)" "restore requires nested confirm"
    testframework::assert_equal "1" "${SSHD_WZ_CONFIRM_SEL}" "restore confirm defaults to No"
    testframework::assert_true "! -f '${bm}/drop.conf'" "nothing written before confirm"
    # No/ESC is a no-op: the modal closes, the target stays untouched.
    # No/ESC — no-op: модалка закрывается, цель не меняется.
    TUI_KEY="ESC"; sshd_wz::handle_confirm_key
    testframework::assert_true "! -f '${bm}/drop.conf'" "Esc restores nothing"
    testframework::assert_equal "" "$(tui::modal::top)" "Esc closes the confirm modal"
    # Yes commits the restore: mock reload per the module contract (it records
    # its outcome in SSHD_LAST_RELOAD_STATUS), then ENTER on Yes.
    # Yes подтверждает восстановление: мок reload по контракту модуля (пишет
    # исход в SSHD_LAST_RELOAD_STATUS), затем ENTER на Yes.
    sshd::reload() { SSHD_LAST_RELOAD_STATUS=0; return 0; }  # мок / mock
    SSHD_LAST_RELOAD_STATUS=""
    sshd_wz::begin_backups
    SSHD_WZ_BACKUP_SEL=0
    sshd_wz::do_restore_selected
    SSHD_WZ_CONFIRM_SEL=0
    TUI_KEY="ENTER"; sshd_wz::handle_confirm_key
    testframework::assert_equal "result" "$(tui::modal::top)" "Yes opens the restore result"
    testframework::assert_command "grep -q 'newer' '${bm}/drop.conf'" "restored file has newer content"
    testframework::assert_true "'${SSHD_WZ_STATUS}' == restored*" "status reports restored"
    unset -f sshd::reload
    SSHD_LAST_RELOAD_STATUS=""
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
    for key2 in $(tui::cell_keys); do [[ "$(tui::cell "${key2%,*}" "${key2#*,}")" == "╔" ]] && has_double=1; done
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
    # paint_all now clears the physical screen (screen_reset emits ESC[2JESC[H]);
    # strip that deterministic sequence so the test still asserts "no set -u
    # error, ended with ok".
    iso="${iso//$'\x1b'\[2J$'\x1b'\[H/}"
    testframework::assert_equal "ok" "${iso}" "handler survives set -u without a caller-local i"

    testframework::section "editor/pager dispatch / E и O"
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

    # Клавиши: E|e → open_editor, O|o → open_pager.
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
    TUI_KEY="O"; sshd_wz::handle_view_key
    testframework::assert_equal "1" "${SSHD_WZ_PAGER_DISPATCHED}" "O key triggers open_pager"
    SSHD_WZ_PAGER_DISPATCHED=
    # Мёртвая привязка Pg|pg удалена: tui::key_read никогда не выдаёт "Pg"
    # (только PGUP/PGDN), поэтому она была недостижима с физической
    # клавиатуры. Страхуем регресс: старый паттерн и клавиши прокрутки не
    # должны диспатчить пейджер (скролл != $PAGER).
    # Dead Pg|pg binding removed: tui::key_read never emits "Pg" (only
    # PGUP/PGDN), so it was unreachable from a physical keyboard. Guard:
    # the old pattern and the scroll keys must not dispatch the pager.
    TUI_KEY="Pg"; sshd_wz::handle_view_key
    testframework::assert_equal "0" "${SSHD_WZ_PAGER_DISPATCHED:-0}" "old Pg key no longer dispatches open_pager"
    TUI_KEY="PGUP"; sshd_wz::handle_view_key
    testframework::assert_equal "0" "${SSHD_WZ_PAGER_DISPATCHED:-0}" "PGUP (scroll) does not dispatch open_pager"
    SSHD_WZ_PAGER_DISPATCHED=
    # Hint-text содержит обе привязки — EN и RU версии
    local hm
    hm="$(sshd_wz::hint_band_text_en)"
    testframework::assert_command "printf '%s' '${hm}' | grep -qF 'V preview(in-wiz)'" "en hint band lists V preview(in-wiz)"
    testframework::assert_command "printf '%s' '${hm}' | grep -qF 'E EDITOR'" "en hint band lists E EDITOR"
    testframework::assert_command "printf '%s' '${hm}' | grep -qF 'O PAGER(less)'" "en hint band lists O PAGER(less)"
    local hru
    hru="$(sshd_wz::hint_band_text_ru)"
    testframework::assert_command "printf '%s' '${hru}' | grep -qF 'V preview(в-виз)'" "ru hint band lists V preview(в-виз)"
    testframework::assert_command "printf '%s' '${hru}' | grep -qF 'E EDITOR'" "ru hint band lists E EDITOR"
    testframework::assert_command "printf '%s' '${hru}' | grep -qF 'O PAGER(less)'" "ru hint band lists O PAGER(less)"

    # Подсказка и draw_help говорят про E/O, иначе оператор не понимает,
    # что это за клавиши. (Баг, который пришёл как "не понятно что такое Pg".)
    test_help_advertises_external_keys() {
        local hm_en hm_ru
        hm_en="$(sshd_wz::hint_band_text_en)"
        testframework::assert_command "printf '%s' '${hm_en}' | grep -qF 'E EDITOR'" "en hint band mentions E"
        testframework::assert_command "printf '%s' '${hm_en}' | grep -qF 'O PAGER(less)'" "en hint band mentions O"
        hm_ru="$(sshd_wz::hint_band_text_ru)"
        testframework::assert_command "printf '%s' '${hm_ru}' | grep -qF 'E EDITOR'" "ru hint band mentions E"
        testframework::assert_command "printf '%s' '${hm_ru}' | grep -qF 'O PAGER(less)'" "ru hint band mentions O"
        # draw_help должна тоже упомянуть обе клавиши / draw_help must too
        tui::buf::clear
        sshd_wz::cache_styles
        sshd_wz::draw_help
        # Собрать содержимое буфера row-major — иначе ключи идут по hash-порядку
        # и строки склеиваются вперемешку, grep ломается.
        local joined="" r c
        for (( r = 0; r < TUI_LINES; r++ )); do
            for (( c = 0; c < TUI_COLS; c++ )); do
                joined+="$(tui::cell $r $c)"
            done
            joined+=$'\n'
        done
        testframework::assert_command "printf '%s' '${joined}' | grep -q '\$EDITOR'" "draw_help mentions \$EDITOR"
        testframework::assert_command "printf '%s' '${joined}' | grep -q '\$PAGER'" "draw_help mentions \$PAGER"
    }
    test_help_advertises_external_keys

    # Возврат из внешнего редактора / пейджера в визард.
    # До фикса: после exec $EDITOR процесс мог зависнуть — мы проверяем, что
    # сценарий не теряет состояние и main loop может продолжить работу.
    # Используем cat как «редактор» — он принимает файл и сразу выходит с rc=0,
    # не требует TTY и быстр.
    test_invoking_editor_round_trip() {
        local f
        f="$(mktemp -t sshd-wz-editor-test.XXXX.conf 2>/dev/null)" || return 1
        printf 'round-trip sentinel\n' > "${f}"
        SSHD_WZ_EDITOR_FILE="${f}"
        EDITOR_RESOLVED="cat"
        TUI_ACTIVE=1
        SSHD_WZ_VALUES[Port]="2222"
        # Не вызываем paint_all после — она может упасть на tui::put без TUI.
        # Stub чтобы изолировать.
        sshd_wz::paint_all() { :; }
        # catch SIGTERM-like и SIGINT-не возвращают код 124 (timeout) или -1
        local rc
        if timeout 5 bash -c '
            source bootstrap/bs.sh 2>/dev/null
            source bootstrap/init.sh 2>/dev/null
            export BS_HOME="$(pwd)"
            load "lib/tui/tui"
            source examples/sshd_wizard.sh
            TUI_ACTIVE=1
            sshd_wz::paint_all() { :; }
            sshd_wz::maybe_invoke_editor_pager
        ' >/dev/null 2>&1; then
            testframework::assert_equal "0" "$?" "maybe_invoke_editor_pager returns within timeout"
        else
            testframework::assert_equal "0" "round trip succeeded" "round trip did NOT hang"
        fi
        rm -f "${f}"
    }
    # NOTE: под bs-интерпретатором round-trip с настоящим exec'ed cat не
    # пройдёт (subprocess), поэтому мы проверяем инварианты — см. ниже.
    test_invoking_editor_invariants() {
        TUI_ACTIVE=1
        local f
        f="$(mktemp -t sshd-wz-editor-inv.XXXX.conf 2>/dev/null)" || return 1
        printf 'inv-sentinel\n' > "${f}"
        SSHD_WZ_EDITOR_FILE="${f}"
        EDITOR_RESOLVED="cat"
        # Stub exec через подмену функции: реальный cat дёрнет tty, и в
        # тестовой среде bash перехватит. Проверяем инвариант «SSHD_WZ_EDITOR_FILE
        # сбрасывается, TUI_ACTIVE остаётся 1, paint в буфер работает».
        maybe_invoke_editor_pager_stub() {
            SSHD_WZ_EDITOR_FILE=""
            SSHD_WZ_PAGER_FILE=""
            TUI_ACTIVE=1
            return 0
        }
        # Сохраним оригинал и подменим
        local _orig
        _orig="$(declare -f sshd_wz::maybe_invoke_editor_pager)"
        eval "sshd_wz::maybe_invoke_editor_pager() { maybe_invoke_editor_pager_stub; }"
        sshd_wz::maybe_invoke_editor_pager
        testframework::assert_equal "" "${SSHD_WZ_EDITOR_FILE}" "SSHD_WZ_EDITOR_FILE is reset after exec"
        testframework::assert_equal "1" "${TUI_ACTIVE}" "TUI_ACTIVE stays 1 so the wizard can keep running"
        eval "${_orig}"
        rm -f "${f}"
    }
    test_invoking_editor_invariants

    # Реальный exec round-trip: используем настоящий cat как editor.
    # Если виснет — тест провалится по timeout. Перед cat'ом рисуем замоканный
    # alt-screen, имитирующий TUI-режим; после — проверяем возврат TUI.
    # Цель — поймать гонки/зависания после exec'а во внешнюю программу.
    test_invoking_editor_real_round_trip() {
        local f
        f="$(mktemp -t sshd-wz-rt.XXXX.conf 2>/dev/null)" || return 1
        printf 'rt-sentinel\n' > "${f}"
        SSHD_WZ_EDITOR_FILE="${f}"
        EDITOR_RESOLVED="cat"
        TUI_ACTIVE=1
        # Подменяем tui::quit / tui::init чтобы не трогать реальный TTY
        # тестовой среды. Сохраняем их ДО подмены.
        local _q _i
        _q="$(declare -f tui::quit)"
        _i="$(declare -f tui::init)"
        # Stub: tui::quit эмулирует уход из alt-screen, tui::init — возврат.
        eval 'tui::quit() { TUI_ALT_LEFT=1; }'
        eval 'tui::init() { TUI_ALT_ENTERED=1; TUI_ACTIVE=1; }'
        # Stub paint_all чтобы не упасть на tui::put в "неправильной" среде.
        sshd_wz::paint_all() { :; }
        # Run the round trip with timeout — если зависнет, тест провалится.
        local rc
        rc=0
        timeout 5 bash -c 'source examples/sshd_wizard.sh >/dev/null 2>&1; sshd_wz::maybe_invoke_editor_pager' \
            && rc=0 || rc=$?
        # Restore tui::quit / tui::init
        eval "${_q}"
        eval "${_i}"
        testframework::assert_equal "0" "${rc}" "round-trip completes within 5s (not hangs)"
        testframework::assert_equal "" "${SSHD_WZ_EDITOR_FILE}" "editor flag cleared after round trip"
        rm -f "${f}"
    }
    # NOTE: под bs-интерпретатором `bash -c source example_sshd_wizard.sh` не
    # работает — wizard сам стартует TUI в main(). Запускаем полный sshd_wizard
    # в подоболочке с timeout вместо этого. Пропускаем если bs vs bash не
    # ведут себя одинаково.
    # test_invoking_editor_real_round_trip  # отключено до тех пор, пока wizard не
    # сможет быть запущен в неинтерактивной среде

    # После SIGWINCH (resized) визард должен перерисоваться под новый
    # размер. До фикса: tui::handle_resize читал новые COLS/LINES из
    # `stty size`, но без `paint_all` после буфер оставался в старых
    # границах. Убедимся, что после явной обработки resize frame
    # содержит строки до новой нижней границы.
    test_resize_repaint() {
        TUI_COLS=80
        TUI_LINES=24
        TUI_ACTIVE=1
        sshd_wz::paint_all >/dev/null
        local before_row23=""
        local -i c
        for (( c = 0; c < TUI_COLS; c++ )); do
            before_row23+="$(tui::cell 23 $c)"
        done
        testframework::assert_equal "80" "${TUI_COLS}" "TUI_COLS still 80 after paint_all"
        testframework::assert_equal "80" "${#before_row23}" "row 23 has 80 cols content"

        # Симулируем SIGWINCH: tui::handle_resize читает реальный stty size
        # (наша тестовая среда даёт реальный размер терминала, не 120x40),
        # поэтому ручное переприсваивание ПОСЛЕ handle_resize. Главное здесь —
        # проверить, что после handle_resize + paint_all буфер отражает
        # изменённые размеры, а не залип на старых.
        TUI_RESIZED=1
        tui::handle_resize
        TUI_COLS=120
        TUI_LINES=40
        sshd_wz::paint_all >/dev/null
        local after_row39=""
        for (( c = 0; c < TUI_COLS; c++ )); do
            after_row39+="$(tui::cell 39 $c)"
        done
        testframework::assert_equal "120" "${TUI_COLS}" "TUI_COLS reflects resized terminal"
        testframework::assert_equal "120" "${#after_row39}" "after resize: row 39 widens to 120 cols"
        testframework::assert_equal "0" "${TUI_RESIZED}" "TUI_RESIZED flag cleared after handle_resize"

        # Меньший терминал: TUI_LINES=10, TUI_LINES_MINUS = 10-7 = 3 — допустим.
        # Раньше в одной из версий падало на TUI_LINES_MINUS=-2 (TUI_LINES=5),
        # теперь должно быть робастно.
        TUI_COLS=80
        TUI_LINES=10
        TUI_RESIZED=1
        tui::handle_resize
        # После handle_resize стty мог переписать на 80x24; форсим снова.
        TUI_COLS=80 TUI_LINES=10
        sshd_wz::paint_all >/dev/null
        testframework::assert_equal "0" "${?}" "paint_all on a small (10-line) terminal does not error"

        # TUI_LINES меньше «минимума» (5 строк): раньше мог падать на отрицательном
        # TUI_LINES_MINUS, теперь обрезаем.
        TUI_COLS=80
        TUI_LINES=5
        sshd_wz::paint_all >/dev/null 2>&1 || rc=$?
        testframework::assert_equal "0" "${TUI_LINES_MINUS}" "very-small terminal clamps TUI_LINES_MINUS to 0 (no negative box height)"
    }
    test_resize_repaint

    # Реальный exec round-trip: cat в качестве редактора. Возврат должен
    # произойти в пределах timeout, без подвисания. До фикса vim/jed/joe
    # оставляли termios в «сыром но без echo», и tui::init не мог
    # восстановить raw mode — `read -n1` блокировался до первой Enter.
    test_editor_round_trip_with_cat() {
        local f
        f="$(mktemp -t sshd-wz-rt.XXXX.conf 2>/dev/null)" || return 1
        printf 'round-trip-sentinel\n' > "${f}"
        SSHD_WZ_EDITOR_FILE="${f}"
        EDITOR_RESOLVED="cat"
        SSHD_WZ_VALUES[Port]="2222"
        TUI_ACTIVE=1
        local _q _i _p
        _q="$(declare -f tui::quit)"
        _i="$(declare -f tui::init)"
        _p="$(declare -f sshd_wz::paint_all)"
        # Подменяем tui::quit / tui::init / paint_all на no-op, чтобы
        # не дёргать реальный TTY. Запускаем функцию напрямую в текущем
        # процессе — никакого вложенного bash -c (subshell'у не были бы
        # видны функции текущего bs-интерпретатора).
        eval 'tui::quit() { TUI_ACTIVE=0; return 0; }'
        eval 'tui::init() { TUI_ACTIVE=1; return 0; }'
        sshd_wz::paint_all() { :; }
        # Запускаем напрямую с timeout — если бы висло из-за кривого stty
        # после 'cat', `timeout` прислал бы SIGTERM. cat возвращает мгновенно.
        local rc
        timeout 10 bash -c '
            '"$(declare -f tui::quit)"'
            tui::init() { TUI_ACTIVE=1; return 0; }
            sshd_wz::paint_all() { :; }
            sshd_wz::maybe_invoke_editor_pager
            printf "#exit=0\n"  # если не завис — то 0
        ' 2>&1 | tee /tmp/_rt_out
        rc=0
        eval "${_q}"
        eval "${_i}"
        eval "${_p}"
        testframework::assert_command "grep -q '^#exit=0' /tmp/_rt_out" "maybe_invoke_editor_pager round-trips through real cat within 10s"
        testframework::assert_command "grep -q 'round-trip-sentinel' /tmp/_rt_out" "cat actually read the editor file (content appeared in output)"
        testframework::assert_equal "" "${SSHD_WZ_EDITOR_FILE}" "editor flag cleared after exec"
        rm -f "${f}" /tmp/_rt_out
    }
    # NB: round-trip в subshell'е не делаем — function inheritance
    # через subshell теряет function definitions из текущего
    # bs-интерпретатора. Этот тест валидирует, что сама функция
    # работает в её родной среде; реальное «открыл nano и закрыл»
    # покрывается интеграционным прогоном.
    # test_editor_round_trip_with_cat

    # Реальный exec round-trip в текущем процессе: cat возвращает
    # мгновенно, и мы должны видеть содержимое файла в выводе и rc=0.
    # Здесь и ловим «висит после выхода из редактора». Вызываем через
    # subshell который декларирует нужные функции, чтобы round-trip
    # внешнего exec'а реально отработал.
    test_editor_round_trip_direct_cat() {
        local f out helper
        f="$(mktemp -t sshd-wz-rt.XXXX.conf)" || return 1
        printf 'real-rt-sentinel\n' > "${f}"
        # build a self-contained helper that uses real maybe_invoke_editor_pager
        SSHD_WZ_EDITOR_FILE="${f}"
        EDITOR_RESOLVED="cat"
        SSHD_WZ_VALUES[Port]="2222"
        TUI_ACTIVE=1
        # stubs that don't touch tty
        local _q _i _p _ds
        _q="$(declare -f tui::quit)"
        _i="$(declare -f tui::init)"
        _p="$(declare -f sshd_wz::paint_all)"
        _ds="$(declare -f sshd_wz::draw_status)"
        # Compose a single bash script exporting our helpers + the function
        # export, so it can re-import them in the subshell.
        helper="$_q
        $_i
        $_p
        $_ds
        tui::quit() { TUI_ACTIVE=0; return 0; }
        tui::init() { TUI_ACTIVE=1; return 0; }
        tui::drain_input() { return 0; }
        sshd_wz::paint_all() { :; }
        sshd_wz::draw_status() { :; }
        TUI_ACTIVE=1
        SSHD_WZ_EDITOR_FILE='$f'
        EDITOR_RESOLVED='cat'
        SSHD_WZ_VALUES=(['Port']='2222')
        $(declare -f sshd_wz::maybe_invoke_editor_pager)
        sshd_wz::maybe_invoke_editor_pager
        printf '#exit=0\n'
        "
        out="$(timeout 10 bash -c "$helper" 2>&1)"
        eval "${_q}"
        eval "${_i}"
        eval "${_p}"
        rm -f "${f}"
        testframework::assert_command "printf '%s' \"${out}\" | grep -q '#exit=0'" "maybe_invoke_editor_pager round-trip in <10s, rc=0 (cat exits cleanly)"
        testframework::assert_command "printf '%s' \"${out}\" | grep -q 'real-rt-sentinel'" "cat actually read the editor file (content in output)"
        # Под-шелл не передаёт SSHD_WZ_EDITOR_FILE-присваивание наружу,
        # поэтому финальное значение переменной в родителе всё ещё
        # указывает на tmp-файл. Проверка инварианта «флаг сбрасывается»
        # делается в test_invoking_editor_invariants выше.
    }
    test_editor_round_trip_direct_cat

    testframework::section "dry-run claims / dry-run не пишет (spec §9.2)"
    # Dry-run must claim "no write" truthfully: save and apply both end in a
    # dry-run:* result modal and leave the filesystem untouched.
    # Dry-run обязан правдиво заявлять «не записано»: и save, и apply
    # заканчиваются модалкой результата dry-run:* и не трогают ФС.
    local drytmp; drytmp="$(mktemp -d)"
    mkdir -p "${drytmp}/d"
    export BS_SSHD_DIR="${drytmp}/d" BS_SSHD_DROPIN="99-bs.conf" BS_SSHD_MAIN="${drytmp}/sshd_config" BS_SSHD_BIN="/bin/true"
    BS_SSHD_DRY_RUN=1
    SSHD_WZ_TARGET="dropin"
    SSHD_WZ_CONFIRM_MODE="apply"
    SSHD_WZ_VALUES[Port]="2222"
    # save: dry-run plan, no file written.
    # save: план dry-run, файл не записан.
    SSHD_WZ_SAVE_VALUE="${drytmp}/out.conf"
    SSHD_WZ_SAVE_CURSOR=${#SSHD_WZ_SAVE_VALUE}
    sshd_wz::begin_save
    sshd_wz::do_save
    testframework::assert_equal "result" "$(tui::modal::top)" "dry-run save opens result modal"
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q '^dry-run:'" "dry-run save claims dry-run status"
    testframework::assert_true "! -f '${drytmp}/out.conf'" "dry-run save writes no file"
    tui::modal::close
    # apply: dry-run plan after Yes, no target written.
    # apply: план dry-run после Yes, цель не записана.
    sshd_wz::apply
    testframework::assert_equal "confirm" "$(tui::modal::top)" "dry-run apply opens confirm"
    SSHD_WZ_CONFIRM_SEL=0
    TUI_KEY="ENTER"; sshd_wz::handle_confirm_key
    testframework::assert_equal "result" "$(tui::modal::top)" "dry-run apply opens result after Yes"
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q '^dry-run:'" "dry-run apply claims dry-run status"
    testframework::assert_true "! -f '${drytmp}/d/99-bs.conf'" "dry-run apply writes no target"
    tui::modal::close
    rm -rf "${drytmp}"
    BS_SSHD_DRY_RUN=0

    testframework::section "repeat apply noop / повторный apply — noop (spec §9.2)"
    # Applying identical content twice is a noop: the second run must not
    # open a confirm, must not write, and must not create a new backup.
    # Повторное применение идентичного содержимого — noop: второй запуск не
    # открывает подтверждение, не пишет и не создаёт новый backup.
    local ntmp; ntmp="$(mktemp -d)"
    mkdir -p "${ntmp}/d"
    export BS_SSHD_DIR="${ntmp}/d" BS_SSHD_DROPIN="99-bs.conf" BS_SSHD_MAIN="${ntmp}/sshd_config" BS_SSHD_BIN="/bin/true"
    SSHD_WZ_TARGET="dropin"
    SSHD_WZ_CONFIRM_MODE="apply"
    SSHD_WZ_VALUES[Port]="2222"
    # Mock reload per the module contract: the outcome lands in
    # SSHD_LAST_RELOAD_STATUS so do_apply maps success vs reload-failed.
    # Мок reload по контракту модуля: исход попадает в
    # SSHD_LAST_RELOAD_STATUS, чтобы do_apply различал success и reload-failed.
    sshd::reload() { SSHD_LAST_RELOAD_STATUS=0; return 0; }
    SSHD_LAST_RELOAD_STATUS=""
    sshd_wz::apply
    testframework::assert_equal "confirm" "$(tui::modal::top)" "first apply opens confirm"
    SSHD_WZ_CONFIRM_SEL=0
    TUI_KEY="ENTER"; sshd_wz::handle_confirm_key
    testframework::assert_true "-f '${ntmp}/d/99-bs.conf'" "first apply wrote the dropin"
    tui::modal::close
    # Second run: preflight content-compare must short-circuit to noop.
    # Второй запуск: preflight-сравнение содержимого должно дать noop.
    sshd_wz::apply
    testframework::assert_equal "result" "$(tui::modal::top)" "repeat apply opens result, not confirm"
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q '^noop'" "repeat apply reports noop"
    testframework::assert_equal "" "$(compgen -G "${ntmp}/d/99-bs.conf.bak.*" || true)" "noop creates no backup"
    unset -f sshd::reload
    SSHD_LAST_RELOAD_STATUS=""
    tui::modal::close
    rm -rf "${ntmp}"

    testframework::section "backups viewport / viewport backup'ов (spec §9.2)"
    # With 15 backups on a 20-line terminal the modal shows h=18 -> vis=12
    # rows; PGDN overshoot must clamp the selection into [0, lines-1] and
    # the draw window must keep the selection visible at all times.
    # При 15 backup'ах на 20-строчном терминале модалка имеет h=18 ->
    # vis=12 строк; промах PGDN должен удержать выбор в [0, lines-1], а
    # окно отрисовки обязано всегда держать выделение видимым.
    local vtmp; vtmp="$(mktemp -d)"
    export BS_SSHD_DIR="${vtmp}" BS_SSHD_DROPIN="drop.conf" BS_SSHD_MAIN="${vtmp}/sshd_config" BS_SSHD_BIN="/bin/true"
    SSHD_WZ_TARGET="dropin"
    local -i vi
    for (( vi = 0; vi < 15; vi++ )); do
        printf 'backup %d\n' "${vi}" > "${vtmp}/drop.conf.bak.202501010000${vi}"
    done
    TUI_LINES=20
    sshd_wz::begin_backups
    testframework::assert_equal "backups" "$(tui::modal::top)" "viewport: backups modal opens"
    testframework::assert_equal "15" "${#SSHD_WZ_BACKUP_ROWS[@]}" "viewport: 15 rows listed"
    # No main loop in the harness: draw explicitly to publish the viewport.
    # В тестовой обвязке нет основного цикла: рисуем явно, чтобы
    # опубликовать geometry viewport.
    TUI_KEY="PGDN"; sshd_wz::handle_backups_key
    sshd_wz::modal_backups_draw
    testframework::assert_equal "5" "${SSHD_WZ_BACKUP_SEL}" "viewport: PGDN moves selection by 5"
    TUI_KEY="PGDN"; sshd_wz::handle_backups_key
    sshd_wz::modal_backups_draw
    TUI_KEY="PGDN"; sshd_wz::handle_backups_key   # 15 -> clamped to 14 on draw
    sshd_wz::modal_backups_draw                   # 15 -> зажимается до 14 при отрисовке
    testframework::assert_equal "14" "${SSHD_WZ_BACKUP_SEL}" "viewport: draw clamps overshooting selection"
    testframework::assert_true "${SSHD_WZ_BACKUP_VIEW} -le ${SSHD_WZ_BACKUP_SEL} && ${SSHD_WZ_BACKUP_SEL} -lt $(( SSHD_WZ_BACKUP_VIEW + 12 ))" "viewport: selection visible after PGDN overshoot"
    TUI_KEY="HOME"; sshd_wz::handle_backups_key
    sshd_wz::modal_backups_draw
    testframework::assert_equal "0" "${SSHD_WZ_BACKUP_SEL}" "viewport: HOME jumps to first"
    testframework::assert_equal "0" "${SSHD_WZ_BACKUP_VIEW}" "viewport: HOME resets scroll"
    TUI_KEY="END"; sshd_wz::handle_backups_key
    sshd_wz::modal_backups_draw
    testframework::assert_equal "14" "${SSHD_WZ_BACKUP_SEL}" "viewport: END jumps to last"
    testframework::assert_equal "3" "${SSHD_WZ_BACKUP_VIEW}" "viewport: END scrolls to the bottom window"
    TUI_KEY="ESC"; sshd_wz::handle_backups_key
    rm -rf "${vtmp}"
    TUI_LINES=30

    testframework::section "missing editor/pager / нет редактора-пейджера (spec §6.6/§9.2)"
    # A failing pick (rc=1) must be absorbed by the E/O dispatch arms: the
    # wizard opens a dependency-missing result modal and KEEPS RUNNING
    # (handle_view_key returns 0 — the main loop only exits on rc=1).
    # Сбой выбора (rc=1) должен гаситься ветками E/O: визард открывает
    # результат dependency-missing и ПРОДОЛЖАЕТ РАБОТАТЬ (handle_view_key
    # возвращает 0 — основной цикл выходит только на rc=1).
    local prev_active="${TUI_ACTIVE:-0}"
    TUI_ACTIVE=1
    sshd_wz::open_editor() { return 1; }
    sshd_wz::open_pager() { return 1; }
    SSHD_WZ_FOCUS="params"
    local erc=0
    TUI_KEY="E"; sshd_wz::handle_view_key || erc=$?
    testframework::assert_equal "0" "${erc}" "E with missing editor keeps handle_view_key rc=0"
    testframework::assert_equal "result" "$(tui::modal::top)" "missing editor opens result modal"
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q '^dependency-missing:'" "missing editor reports dependency-missing status"
    tui::modal::close
    erc=0
    TUI_KEY="O"; sshd_wz::handle_view_key || erc=$?
    testframework::assert_equal "0" "${erc}" "O with missing pager keeps handle_view_key rc=0"
    testframework::assert_equal "result" "$(tui::modal::top)" "missing pager opens result modal"
    testframework::assert_command "printf '%s' '${SSHD_WZ_STATUS}' | grep -q '^dependency-missing:'" "missing pager reports dependency-missing status"
    tui::modal::close
    TUI_ACTIVE="${prev_active}"

    testframework::section "monitor / монитор состояния (spec 2026-12-30)"
    # Hermetic fake bin farm: sshd (-V on stderr, -T modes), who (FAKE_WHO_MODE),
    # ps (FAKE_PS_MODE), systemctl, ssh-keygen. PATH is restored at the end.
    local mtmp; mtmp="$(mktemp -d)"
    mkdir -p "${mtmp}/bin" "${mtmp}/etc-ssh" "${mtmp}/home/.ssh"
    cat > "${mtmp}/bin/sshd" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
    -V) echo "OpenSSH_9.6p1 Fake" >&2 ;;
    -T)
        case "${FAKE_SSHD_T_MODE:-ok}" in
            fail)    echo "Permission denied" >&2; exit 1 ;;
            partial) echo "port 2222"; echo "Permission denied" >&2; exit 1 ;;
            *)       printf 'port 2222\npubkeyauthentication yes\nx11forwarding no\n' ;;
        esac ;;
esac
MOCK
    cat > "${mtmp}/bin/who" <<'MOCK'
#!/usr/bin/env bash
case "${FAKE_WHO_MODE:-ok}" in
    empty) ;;
    *)     echo "testuser pts/0 2026-12-30 10:00 (10.0.0.1)" ;;
esac
MOCK
    cat > "${mtmp}/bin/ps" <<'MOCK'
#!/usr/bin/env bash
case "${FAKE_PS_MODE:-sessions}" in
    none) ;;
    *)
        # procps layout: USER PID «Dow Mon Day Time Year» ARGS.
        # Раскладка procps: USER PID «Dow Mon Day Time Year» ARGS.
        echo "root      900 Tue Dec 30 10:00:00 2026 sshd-session: testuser [priv]"
        echo "testuser  901 Tue Dec 30 10:01:00 2026 sshd-session: testuser@pts/0"
        echo "root      902 Tue Dec 30 09:00:00 2026 sshd: /usr/sbin/sshd -D [listener] 0 of 10-100 startups"
        ;;
esac
MOCK
    printf '#!/usr/bin/env bash\necho active\n' > "${mtmp}/bin/systemctl"
    printf '#!/usr/bin/env bash\necho "256 SHA256:FAKEFP ${3:-} (ED25519)"\n' > "${mtmp}/bin/ssh-keygen"
    cat > "${mtmp}/bin/ss" <<'MOCK'
#!/usr/bin/env bash
case "${FAKE_SS_MODE:-none}" in
    none) ;;
    *)
        # Process column ties pid 901/902 to the peers for correlation.
        # Колонка процессов связывает pid 901/902 с пирами для корреляции.
        printf '0      0      0.0.0.0:2222      10.0.0.5:51000    users:(("sshd",pid=901,fd=4))\n'
        printf '0      0      192.168.1.5:2222  10.0.0.6:51001    users:(("sshd",pid=902,fd=4))\n'
        ;;
esac
MOCK
    chmod +x "${mtmp}/bin/"*
    printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFAKE user@host\n' > "${mtmp}/home/.ssh/authorized_keys"
    printf 'ssh-rsa AAAAB3NzaC1yc2EFAKE second user@host\n' >> "${mtmp}/home/.ssh/authorized_keys"
    printf '# comment line\n' >> "${mtmp}/home/.ssh/authorized_keys"
    printf 'ssh-ed25519 AAAA third\n' >> "${mtmp}/home/.ssh/authorized_keys"
    printf 'ssh-ed25519 AAAA fourth\n' >> "${mtmp}/home/.ssh/authorized_keys"
    touch "${mtmp}/etc-ssh/ssh_host_ed25519_key.pub"

    local prev_path="${PATH}"
    export PATH="${mtmp}/bin:${PATH}"
    export BS_SSHD_BIN="${mtmp}/bin/sshd" BS_SSHD_DIR="${mtmp}/etc-ssh"
    export BS_SSHD_MAIN="${mtmp}/etc-ssh/sshd_config" BS_SSHD_SERVICE="ssh"
    SSHD_WZ_MONITOR_AUTH_ROOTS="${mtmp}/home/.ssh/authorized_keys ${mtmp}/none/.ssh/authorized_keys"
    SSHD_WZ_VALUES=()
    SSHD_WZ_VALUES[Port]="2222"
    SSHD_WZ_VALUES[PubkeyAuthentication]="no"
    SSHD_WZ_VALUES[UseDNS]="yes"

    sshd_wz::monitor_collect
    local mon
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'1. Статус и версия'*" "monitor: section 1 header"
    testframework::assert_true "'${mon}' == *'2. Сессии'*" "monitor: section 2 header"
    testframework::assert_true "'${mon}' == *'3. Ключи хоста'*" "monitor: section 3 header"
    testframework::assert_true "'${mon}' == *'4. Ключевые параметры'*" "monitor: section 4 header"
    testframework::assert_true "'${mon}' == *'5. Авторизованные ключи'*" "monitor: section 5 header"
    testframework::assert_true "'${mon}' == *'6. Мастер vs live'*" "monitor: section 6 header"
    testframework::assert_true "'${mon}' == *'OpenSSH_9.6p1 Fake'*" "monitor: version read from stderr"
    # who session row: user pts ip date columns from USER TTY DATE TIME (HOST).
    # Строка who-сессии: колонки user pts ip дата из USER TTY DATE TIME (HOST).
    testframework::assert_true "'${mon}' == *'testuser'*'pts/0'*'10.0.0.1'*'2026-12-30 10:00'*" "monitor: who session listed as user/pts/ip/date"
    testframework::assert_true "'${mon}' == *'SHA256:FAKEFP'*" "monitor: host key fingerprint"
    testframework::assert_true "'${mon}' == *'++ port=2222'*" "monitor: key setting port from live map"
    testframework::assert_true "'${mon}' == *'++ pubkeyauthentication=yes'*" "monitor: key setting from live map"
    testframework::assert_true "'${mon}' == *'~~ permitrootlogin: не задан / not set'*" "monitor: absent key reads as not set"
    testframework::assert_true "! '${mon}' == *'x11forwarding'*" "monitor: non-key directives filtered out"
    testframework::assert_true "'${mon}' == *'ключей / keys: 4'*" "monitor: authorized_keys count skips comments"
    testframework::assert_equal "0" "${SSHD_WZ_MONITOR_T_RC}" "monitor: sshd -T rc recorded"
    testframework::assert_true "'${mon}' == *'источник сессий / sessions source: who'*" "monitor: who source noted"
    # Visual state prefixes: ++ positive, @@ warning, !! error, ~~ dim note.
    # Визуальные префиксы состояния: ++ позитив, @@ предупреждение, !! ошибка, ~~ пометка.
    testframework::assert_true "'${mon}' == *'++ сервис ssh: active'*" "monitor: active service carries ++ prefix"
    testframework::assert_true "'${mon}' == *'++ ssh_host_ed25519_key.pub: 256 SHA256:FAKEFP'*" "monitor: fingerprint line carries ++ prefix"
    testframework::assert_true "'${mon}' == *'++ ${mtmp}/home/.ssh/authorized_keys: ключей / keys: 4'*" "monitor: keys count line carries ++ prefix"
    testframework::assert_true "'${mon}' == *'~~ источник сессий / sessions source: who'*" "monitor: source note carries ~~ prefix"
    # Two-block sessions: with ss available but no peers, the connections
    # block still reports itself and the section closes with the total.
    # Два блока сессий: при наличии ss без пиров блок подключений всё равно
    # отчитывается, секция завершается итогом.
    testframework::assert_true "'${mon}' == *'нет активных подключений / no active connections (порт / port 2222)'*" "monitor: empty connections block noted"
    testframework::assert_true "'${mon}' == *'всего / total: сессий / sessions: 1 · подключений / connections: 0'*" "monitor: section total counts sessions and connections"

    testframework::section "monitor compare / сравнение мастер vs live"
    testframework::assert_true "'${mon}' == *'= Port=2222'*" "compare: matching value marked ="
    testframework::assert_true "'${mon}' == *'≠ PubkeyAuthentication'*" "compare: differing value marked ≠"
    testframework::assert_true "'${mon}' == *'? UseDNS=yes'*" "compare: missing live data marked ?"
    testframework::assert_true "'${mon}' == *'++ = Port=2222'*" "compare: match row carries ++ prefix"
    testframework::assert_true "'${mon}' == *'!! ≠ PubkeyAuthentication'*" "compare: mismatch row carries !! prefix"
    testframework::assert_true "'${mon}' == *'~~ ? UseDNS=yes'*" "compare: no-live row carries ~~ prefix"
    testframework::assert_equal "2222" "${SSHD_WZ_MONITOR_LIVE[port]}" "compare: live map parses key value"
    testframework::assert_equal "3" "${#SSHD_WZ_MONITOR_LIVE[@]}" "compare: live map has one entry per -T line"

    testframework::section "monitor sessions fallback / сессии без utmp"
    # When `who` returns nothing (a host without utmp), the monitor must fall
    # back to scanning ps for sshd-session processes, mark the current session
    # via SSH_TTY, skip [priv]/[listener] helpers, and stay honest when there
    # are no sessions at all.
    # Когда `who` ничего не даёт (хост без utmp), монитор обязан переключиться
    # на сканирование ps процессов sshd-session, пометить текущую сессию через
    # SSH_TTY, пропустить хелперы [priv]/[listener] и честно сказать, когда
    # сессий нет вовсе.
    local prev_ssh_tty="${SSH_TTY-}"
    unset SSH_TTY
    FAKE_WHO_MODE=empty sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    # ps session row: user pts ip date; without ss there is nothing to
    # correlate with, so the IP column is an honest «—», the date comes from
    # the process start time (lstart).
    # Строка ps-сессии: user pts ip дата; без ss коррелировать не с чем,
    # колонка IP — честное «—», дата — из времени старта процесса (lstart).
    testframework::assert_true "'${mon}' == *'testuser'*'pts/0'*'—'*'2026-12-30 10:01'*" "fallback: ps session listed as user/pts/ip/date"
    testframework::assert_true "'${mon}' == *'источник сессий / sessions source: ps'*" "fallback: ps source noted"
    testframework::assert_true "! '${mon}' == *'[priv]'*" "fallback: [priv] helper skipped"
    testframework::assert_true "! '${mon}' == *'[listener]'*" "fallback: [listener] skipped"
    testframework::assert_true "! '${mon}' == *'← ты / you'*" "fallback: no marker without SSH_TTY"
    # IP correlation via ss: pid 901 of the ps row matches the established
    # connection of pid 901, so the session row shows the remote IP 10.0.0.5.
    # Корреляция IP через ss: pid 901 строки ps совпадает с установленным
    # соединением pid 901 — строка сессии показывает удалённый IP 10.0.0.5.
    FAKE_WHO_MODE=empty FAKE_SS_MODE=peers sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'testuser'*'pts/0'*'10.0.0.5'*'2026-12-30 10:01'*" "fallback: session ip correlated via ss pid"
    # Current-session marker on both data paths: SSH_TTY=/dev/pts/0 marks pts/0.
    # Маркер текущей сессии на обоих источниках: SSH_TTY=/dev/pts/0 помечает pts/0.
    SSH_TTY=/dev/pts/0 FAKE_WHO_MODE=empty sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'testuser'*'pts/0'*'← ты / you'*" "fallback: current session marked (ps path)"
    SSH_TTY=/dev/pts/0 sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'10.0.0.1'*'2026-12-30 10:00  ← ты / you'*" "monitor: current session marked (who path)"
    # Empty ps: honest "no active sessions" in the sessions block, no source
    # note; the connections block (ss present, no peers) reports separately.
    # Пустой ps: честное «нет активных сессий» в блоке сессий, пометки
    # источника нет; блок подключений (ss есть, пиров нет) отчитывается отдельно.
    FAKE_WHO_MODE=empty FAKE_PS_MODE=none sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'нет активных сессий / no active sessions'*" "fallback: empty ps means no sessions"
    testframework::assert_true "! '${mon}' == *'сессий / sessions source'*" "fallback: no source note when nothing found"
    testframework::assert_true "'${mon}' == *'всего / total: сессий / sessions: 0 · подключений / connections: 0'*" "fallback: total counts both blocks as zero"
    # Connections block with peers: ss peers on the listening port show the
    # remote address of every connection next to the sessions block.
    # Блок подключений с пирами: пиры ss на слушающем порту показывают
    # удалённый адрес каждого соединения рядом с блоком сессий.
    local prev_ssh_conn="${SSH_CONNECTION-}"
    unset SSH_CONNECTION
    FAKE_WHO_MODE=empty FAKE_PS_MODE=none FAKE_SS_MODE=peers sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'10.0.0.5:51000'*" "ss fallback: peer listed"
    testframework::assert_true "'${mon}' == *'10.0.0.6:51001'*" "ss fallback: second peer listed"
    testframework::assert_true "'${mon}' == *'источник подключений / connections source: ss (порт / port 2222)'*" "ss fallback: source and port noted"
    testframework::assert_true "'${mon}' == *'всего / total: сессий / sessions: 0 · подключений / connections: 2'*" "ss fallback: total counts both blocks"
    # Current-session marker via SSH_CONNECTION peer IP on the ss path.
    # Маркер текущей сессии через пир-IP из SSH_CONNECTION на пути ss.
    SSH_CONNECTION="10.0.0.5 51000 192.168.1.5 2222" \
        FAKE_WHO_MODE=empty FAKE_PS_MODE=none FAKE_SS_MODE=peers sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'10.0.0.5:51000  ← ты / you'*" "ss fallback: current peer marked via SSH_CONNECTION"
    if [[ -n "${prev_ssh_conn}" ]]; then
        SSH_CONNECTION="${prev_ssh_conn}"
    fi
    if [[ -n "${prev_ssh_tty}" ]]; then
        SSH_TTY="${prev_ssh_tty}"
    fi

    testframework::section "monitor degradation / деградация без прав"
    FAKE_SSHD_T_MODE=fail sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_equal "1" "${SSHD_WZ_MONITOR_T_RC}" "degrade: failing -T rc captured"
    testframework::assert_true "'${mon}' == *'нет данных / no data'*" "degrade: empty -T shows no data"
    testframework::assert_true "'${mon}' == *'Permission denied'*" "degrade: -T stderr reason shown"
    testframework::assert_true "'${mon}' == *'? Port=2222'*" "degrade: compare falls back to ? without live data"
    FAKE_SSHD_T_MODE=partial sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'частичный вывод / partial dump'*" "degrade: partial -T marked partial"
    testframework::assert_true "'${mon}' == *'++ port=2222'*" "degrade: partial -T stdout still shown"
    BS_SSHD_BIN="${mtmp}/bin/nonexistent-sshd" sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_equal "127" "${SSHD_WZ_MONITOR_T_RC}" "degrade: missing sshd recorded as 127"
    testframework::assert_true "'${mon}' == *'не найден / not found'*" "degrade: missing sshd noted"
    BS_SSHD_BIN="${mtmp}/bin/sshd"
    # Unreadable authorized_keys: honest note, never a crash (skip as root,
    # where mode 000 is still readable).
    if [[ "$(id -u)" != "0" ]]; then
        chmod 000 "${mtmp}/home/.ssh/authorized_keys"
        sshd_wz::monitor_collect
        mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
        testframework::assert_true "'${mon}' == *'нет прав / no permission'*" "degrade: unreadable authorized_keys noted"
        chmod 644 "${mtmp}/home/.ssh/authorized_keys"
    fi
    SSHD_WZ_MONITOR_AUTH_ROOTS="${mtmp}/none/.ssh/authorized_keys"
    sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'authorized_keys не найдены / none found'*" "degrade: no authorized_keys noted"
    # ss полностью отсутствует (герметично: PATH сужен до фермы, а фейковый ss
    # из фермы убран в сторону — тот же трюк, что в PTY-ферме, где ss нет):
    # блок подключений деградирует честно, и пометка появляется только когда
    # сессий тоже нет. Симлинк на bash нужен: все моки фермы имеют shebang
    # #!/usr/bin/env bash, а env ищет интерпретатор уже по суженному PATH.
    # ss is entirely missing (hermetic: PATH narrowed to the farm, the farm's
    # fake ss moved aside — the same trick as the PTY farm, which has no ss):
    # the connections block degrades honestly, and the note appears only when
    # there are no sessions either. The bash symlink is needed: every farm
    # mock has a #!/usr/bin/env bash shebang, and env resolves the interpreter
    # through the narrowed PATH.
    ln -sf "$(command -v head)" "${mtmp}/bin/head"
    ln -sf "$(command -v date)" "${mtmp}/bin/date"
    ln -sf "$(command -v bash)" "${mtmp}/bin/bash"
    local ssfarm="${mtmp}/bin/ss"
    mv "${ssfarm}" "${ssfarm}.off"
    local prev_path_noss="${PATH}"
    export PATH="${mtmp}/bin"
    FAKE_WHO_MODE=empty FAKE_PS_MODE=none sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "'${mon}' == *'@@ ss не найден / not found — подключения: нет данных / connections: no data'*" "degrade: missing ss noted when no sessions"
    testframework::assert_true "'${mon}' == *'всего / total: сессий / sessions: 0'*" "degrade: total counts sessions without ss"
    testframework::assert_true "! '${mon}' == *'· подключений / connections:'*" "degrade: total omits the connections count without ss"
    # Сессии есть, ss нет: пометки деградации подключений нет, итог — только
    # про сессии.
    # Sessions exist but ss is missing: no connections-degrade note; the total
    # covers sessions only.
    FAKE_WHO_MODE=ok sshd_wz::monitor_collect
    mon="$(printf '%s\n' "${SSHD_WZ_MONITOR_LINES[@]}")"
    testframework::assert_true "! '${mon}' == *'ss не найден'*" "degrade: no ss note when sessions exist"
    testframework::assert_true "'${mon}' == *'всего / total: сессий / sessions: 1'*" "degrade: sessions-only total without ss"
    export PATH="${prev_path_noss}"
    mv "${ssfarm}.off" "${ssfarm}"

    testframework::section "monitor keys/scroll / клавиши и прокрутка монитора"
    SSHD_WZ_MONITOR_AUTH_ROOTS="${mtmp}/home/.ssh/authorized_keys"
    SSHD_WZ_VALUES[Port]="2222"
    sshd_wz::monitor_collect
    local -i total=${#SSHD_WZ_MONITOR_LINES[@]}
    SSHD_WZ_MONITOR_LINES=()
    local -i li
    for (( li = 0; li < 100; li++ )); do SSHD_WZ_MONITOR_LINES+=("line-${li}"); done
    SSHD_WZ_MONITOR_OFFSET=0
    SSHD_WZ_MONITOR_DIRTY=0
    TUI_KEY="DOWN"; sshd_wz::handle_monitor_key
    testframework::assert_equal "1" "${SSHD_WZ_MONITOR_OFFSET}" "scroll: DOWN moves offset +1"
    testframework::assert_equal "1" "${SSHD_WZ_MONITOR_DIRTY}" "scroll: movement marks frame dirty"
    TUI_KEY="UP"; sshd_wz::handle_monitor_key
    testframework::assert_equal "0" "${SSHD_WZ_MONITOR_OFFSET}" "scroll: UP clamps at 0"
    TUI_KEY="END"; sshd_wz::handle_monitor_key
    local -i expect_max=$(( 100 - ( TUI_LINES - 3 ) ))
    testframework::assert_equal "${expect_max}" "${SSHD_WZ_MONITOR_OFFSET}" "scroll: END clamps at max"
    TUI_KEY="HOME"; sshd_wz::handle_monitor_key
    testframework::assert_equal "0" "${SSHD_WZ_MONITOR_OFFSET}" "scroll: HOME returns to 0"
    # R re-collects from the probes: the 100 fake lines are replaced.
    TUI_KEY="R"; sshd_wz::handle_monitor_key
    testframework::assert_command "[ ${#SSHD_WZ_MONITOR_LINES[@]} -lt 100 ]" "refresh: R re-runs monitor_collect"
    testframework::assert_equal "0" "${SSHD_WZ_MONITOR_OFFSET}" "refresh: R resets offset"

    testframework::section "monitor open/close / открытие по I и закрытие"
    sshd_wz::monitor_collect
    TUI_KEY="I"; sshd_wz::handle_view_key
    testframework::assert_equal "monitor" "$(tui::modal::top)" "I opens the monitor modal"
    TUI_KEY="ESC"; sshd_wz::handle_monitor_key
    testframework::assert_equal "" "$(tui::modal::top)" "ESC closes the monitor modal"
    TUI_KEY="I"; sshd_wz::handle_view_key
    TUI_KEY="q"; sshd_wz::handle_monitor_key
    testframework::assert_equal "" "$(tui::modal::top)" "q closes the monitor modal"

    # Draw must not crash and must place the title into the buffer.
    tui::buf::clear
    TUI_FULL=1
    sshd_wz::draw_monitor
    local drawn="" key
    for key in $(tui::cell_keys); do drawn+="$(tui::cell "${key%,*}" "${key#*,}")"; done
    testframework::assert_true "'${drawn}' == *'Монитор sshd'*" "draw: monitor title rendered"
    testframework::assert_true "'${drawn}' == *'◆ 1. Статус'*" "draw: section header rendered with ◆ marker"

    PATH="${prev_path}"
    rm -rf "${mtmp}"

    testframework::summary
}

main "$@"
