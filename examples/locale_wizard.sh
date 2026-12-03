#!/usr/bin/env bs
# shellcheck shell=bash
# examples/locale_wizard.sh — localization, encoding and keyboard TUI wizard
# examples/locale_wizard.sh — TUI-визард локализации, кодировки и раскладки клавиатуры
#
# Полноэкранный визард (lib/tui): шаги «локаль», «кодировка», «клавиатура»,
# «просмотр и применение». Клавиатурный шаг умеет несколько раскладок с
# переключением языка (us,ru + grp:alt_shift_toggle), живую смену на сессию,
# сохранение на перезагрузку, готовые наборы и профиль в файле.
# A full-screen wizard (lib/tui): locale, encoding, keyboard and review/apply.
# The keyboard step supports multiple layouts with a language-switch key
# (us,ru + grp:alt_shift_toggle), live session switching, saving for reboot,
# presets and a profile file.
#
# Быстрые режимы / Fast modes (без TUI, no TUI):
#   bs examples/locale_wizard.sh --keyboard
#   bs examples/locale_wizard.sh --layout us,ru --toggle alt_shift --apply
#   bs examples/locale_wizard.sh --layout us,ru --toggle win_space --print
#   bs examples/locale_wizard.sh --save ~/kb.conf
#   bs examples/locale_wizard.sh --load ~/kb.conf --apply
#   bs examples/locale_wizard.sh --layout us,ru --toggle alt_shift --apply --dry-run
#
# Применение в систему требует root; просмотр, экспорт и смена на сессию — нет.
# Applying to the system needs root; browsing, exporting and live session changes do not.
#
# Язык интерфейса следует локали: ru_* → русский, иначе английский. Локаль
# генерируется при применении (locale-gen/localedef), иначе переводы не появятся.
# The UI language follows the locale: ru_* → Russian, else English. The locale is
# generated on apply (locale-gen/localedef), otherwise translated text never appears.
#
# Клавиши / Keys (TUI):
#   ←→ Tab      переключение шага / switch step
#   ↑↓ j k      выбор / select
#   Enter       выбрать/применить / choose/apply
#   o           ввести вручную / enter manually
#   s           сохранить профиль / save profile
#   r           перечитать текущие настройки / reload current settings
#   q           выход / quit

load "lib/tui/tui"
load "lib/system/locale"
load "lib/system/keyboard"
load "lib/system/utils"

# Data / Данные

declare -a SECTIONS=("Locale" "Encoding" "Keyboard" "Review")

declare -a BASE_LOCALES=(
  en_US en_GB ru_RU de_DE fr_FR es_ES it_IT pt_BR pt_PT uk_UA be_BY kk_KZ
  tr_TR pl_PL cs_CZ sk_SK hu_HU ro_RO bg_BG sr_RS hr_HR sl_SI el_GR nl_NL
  sv_SE no_NO da_DK fi_FI et_EE lv_LV lt_LT ja_JP zh_CN ko_KR ar_SA he_IL hi_IN
  "Other…"
)
declare -a ENCODINGS=(UTF-8 ISO-8859-1 ISO-8859-15 CP1251 KOI8-R)

declare -a KBFIELDS=("Layouts" "Model" "Variant" "Switch key" "Options" "Preset")

declare -a KB_LAYOUTS=(us ru de fr es it pt br gb ua by kz tr pl cz sk hu ro bg rs hr si el nl se no dk "fi" ee lv lt jp cn kr "Other…")
declare -a KB_MODELS=(pc105 pc104 pc101 macintosh thinkpad "Other…")
declare -a KB_VARIANTS=("(none)" dvorak colemak "ru-phonetic" "Other…")
declare -a KB_OPTIONS=("(none)" "grp:alt_shift_toggle" "ctrl:swapcaps" "caps:escape" "ctrl:nocaps" "Other…")

declare -a REVIEW_ACTIONS=(
  "Apply locale + keyboard (save all)"
  "Apply keyboard now (this session)"
  "Save keyboard for reboot"
  "Save profile file"
  "Load profile file"
  "Verify current settings"
)

# State / Состояние

declare -i SECTION=0
declare -i SEL=0

BASE="en_US"
ENCODING="UTF-8"
LAYOUT="us"
MODEL="pc105"
VARIANT=""
OPTIONS=""

STATUS_MSG=""

# UI language / Язык интерфейса: follows the selected locale (ru_* → Russian)
# Язык интерфейса следует выбранной локали (ru_* → русский)
WIZ_LANG="en"

wiz::lang_detect() {
    case "${BASE}" in
        ru_*) WIZ_LANG="ru" ;;
        *)    WIZ_LANG="en" ;;
    esac
    return 0
}

# @description UI string by key in the current WIZ_LANG / Строка интерфейса по ключу
# на текущем WIZ_LANG. Internal keys and sentinels ("Other…", "(none)") stay English;
# only display is translated / Внутренние ключи и маркеры остаются английскими,
# переводится только отображение
wiz::tr() {
    local -r ru="${WIZ_LANG}"
    case "$1" in
        steps)        [[ "${ru}" == "ru" ]] && printf 'Шаги' || printf 'Steps' ;;
        sec_locale)   [[ "${ru}" == "ru" ]] && printf 'Локаль' || printf 'Locale' ;;
        sec_encoding) [[ "${ru}" == "ru" ]] && printf 'Кодировка' || printf 'Encoding' ;;
        sec_keyboard) [[ "${ru}" == "ru" ]] && printf 'Клавиатура' || printf 'Keyboard' ;;
        sec_review)   [[ "${ru}" == "ru" ]] && printf 'Проверка' || printf 'Review' ;;
        title_review) [[ "${ru}" == "ru" ]] && printf 'Проверка и применение' || printf 'Review & apply' ;;
        f_layouts)    [[ "${ru}" == "ru" ]] && printf 'Раскладки' || printf 'Layouts' ;;
        f_model)      [[ "${ru}" == "ru" ]] && printf 'Модель' || printf 'Model' ;;
        f_variant)    [[ "${ru}" == "ru" ]] && printf 'Вариант' || printf 'Variant' ;;
        f_toggle)     [[ "${ru}" == "ru" ]] && printf 'Переключение' || printf 'Switch key' ;;
        f_options)    [[ "${ru}" == "ru" ]] && printf 'Опции' || printf 'Options' ;;
        f_preset)     [[ "${ru}" == "ru" ]] && printf 'Набор' || printf 'Preset' ;;
        kb_hints)     [[ "${ru}" == "ru" ]] && printf 'Enter — изменить · o — вручную · s — профиль · r — перечитать' || printf 'Enter — edit · o — custom · s — save profile · r — reload' ;;
        rv_locale)    [[ "${ru}" == "ru" ]] && printf 'Локаль:' || printf 'Locale:' ;;
        rv_layouts)   [[ "${ru}" == "ru" ]] && printf 'Раскладки:' || printf 'Layouts:' ;;
        rv_model)     [[ "${ru}" == "ru" ]] && printf 'Модель:' || printf 'Model:' ;;
        rv_variant)   [[ "${ru}" == "ru" ]] && printf 'Вариант:' || printf 'Variant:' ;;
        rv_switch)    [[ "${ru}" == "ru" ]] && printf 'Переключение:' || printf 'Switch:' ;;
        rv_options)   [[ "${ru}" == "ru" ]] && printf 'Опции:' || printf 'Options:' ;;
        act_all)      [[ "${ru}" == "ru" ]] && printf 'Применить локаль + клавиатуру (сохранить)' || printf 'Apply locale + keyboard (save all)' ;;
        act_all_kb)   [[ "${ru}" == "ru" ]] && printf 'Применить клавиатуру (сессия + сохранение)' || printf 'Apply keyboard now + save' ;;
        act_now)      [[ "${ru}" == "ru" ]] && printf 'Применить сейчас (эта сессия)' || printf 'Apply keyboard now (this session)' ;;
        act_persist)  [[ "${ru}" == "ru" ]] && printf 'Сохранить на перезагрузку' || printf 'Save keyboard for reboot' ;;
        act_save)     [[ "${ru}" == "ru" ]] && printf 'Сохранить профиль' || printf 'Save profile file' ;;
        act_load)     [[ "${ru}" == "ru" ]] && printf 'Загрузить профиль' || printf 'Load profile file' ;;
        act_verify)   [[ "${ru}" == "ru" ]] && printf 'Проверить текущие настройки' || printf 'Verify current settings' ;;
        pk_layouts)   [[ "${ru}" == "ru" ]] && printf 'Раскладки — Enter добавить/убрать' || printf 'Layouts — Enter add/remove' ;;
        pk_model)     [[ "${ru}" == "ru" ]] && printf 'Модель' || printf 'Model' ;;
        pk_variant)   [[ "${ru}" == "ru" ]] && printf 'Вариант' || printf 'Variant' ;;
        pk_toggle)    [[ "${ru}" == "ru" ]] && printf 'Клавиша переключения' || printf 'Switch key' ;;
        pk_options)   [[ "${ru}" == "ru" ]] && printf 'Опции' || printf 'Options' ;;
        pk_preset)    [[ "${ru}" == "ru" ]] && printf 'Готовый набор' || printf 'Preset' ;;
        none)         [[ "${ru}" == "ru" ]] && printf '(нет)' || printf '(none)' ;;
        other)        [[ "${ru}" == "ru" ]] && printf 'Другое…' || printf 'Other…' ;;
        filter)       [[ "${ru}" == "ru" ]] && printf 'фильтр:' || printf 'filter:' ;;
        nothing)      [[ "${ru}" == "ru" ]] && printf 'ничего не найдено' || printf 'nothing found' ;;
        empty)        [[ "${ru}" == "ru" ]] && printf 'пусто' || printf 'empty' ;;
        in_base)      [[ "${ru}" == "ru" ]] && printf 'База локали (например en_US)' || printf 'Locale base (e.g. en_US)' ;;
        in_encoding)  [[ "${ru}" == "ru" ]] && printf 'Кодировка (например UTF-8)' || printf 'Encoding (e.g. UTF-8)' ;;
        in_layout)    [[ "${ru}" == "ru" ]] && printf 'Добавить раскладку (например ru)' || printf 'Add layout (e.g. ru)' ;;
        in_layouts)   [[ "${ru}" == "ru" ]] && printf 'Раскладки через запятую (us,ru)' || printf 'Layouts (comma-separated, e.g. us,ru)' ;;
        in_model)     [[ "${ru}" == "ru" ]] && printf 'Модель' || printf 'Model' ;;
        in_variant)   [[ "${ru}" == "ru" ]] && printf 'Вариант' || printf 'Variant' ;;
        in_options)   [[ "${ru}" == "ru" ]] && printf 'Опции через запятую' || printf 'Options (comma-separated)' ;;
        st_notroot)   [[ "${ru}" == "ru" ]] && printf 'Не root — только просмотр/правка/профиль; применение через sudo' || printf 'Not root — browse/edit/save profile only; apply needs sudo' ;;
        st_locale_root) [[ "${ru}" == "ru" ]] && printf 'Для локали нужен root — запустите с sudo' || printf 'Locale needs root — run with sudo' ;;
        st_locale_saved) [[ "${ru}" == "ru" ]] && printf 'Локаль сохранена:' || printf 'Locale saved:' ;;
        st_relogin)   [[ "${ru}" == "ru" ]] && printf '— войдите заново или откройте новый терминал' || printf '— re-login or open a new terminal' ;;
        st_saving_root) [[ "${ru}" == "ru" ]] && printf 'Для сохранения нужен root — запустите с sudo' || printf 'Saving needs root — run with sudo' ;;
        st_kb_applied) [[ "${ru}" == "ru" ]] && printf 'Клавиатура применена' || printf 'Keyboard applied' ;;
        st_keep_one)  [[ "${ru}" == "ru" ]] && printf 'Оставьте хотя бы одну раскладку' || printf 'Keep at least one layout' ;;
        st_preset)    [[ "${ru}" == "ru" ]] && printf 'Набор применён:' || printf 'Preset applied:' ;;
        st_loaded)    [[ "${ru}" == "ru" ]] && printf 'Профиль загружен:' || printf 'Loaded profile:' ;;
        st_saved)     [[ "${ru}" == "ru" ]] && printf 'Профиль сохранён:' || printf 'Saved profile:' ;;
        st_nowrite)   [[ "${ru}" == "ru" ]] && printf 'Не удалось записать' || printf 'Cannot write' ;;
        st_nomkdir)   [[ "${ru}" == "ru" ]] && printf 'Не удалось создать каталог для' || printf 'Cannot create directory for' ;;
        st_noprofile) [[ "${ru}" == "ru" ]] && printf 'Нет профиля:' || printf 'No profile:' ;;
        st_badprofile) [[ "${ru}" == "ru" ]] && printf 'В профиле нет раскладок:' || printf 'Profile has no layouts:' ;;
        st_reloaded)  [[ "${ru}" == "ru" ]] && printf 'Текущие настройки перечитаны' || printf 'Reloaded current settings' ;;
        st_live)      [[ "${ru}" == "ru" ]] && printf 'Сейчас:' || printf 'Live:' ;;
        st_locale_fail) [[ "${ru}" == "ru" ]] && printf 'сбой локали' || printf 'locale failed' ;;
        st_kb_fail)   [[ "${ru}" == "ru" ]] && printf 'сбой применения клавиатуры' || printf 'keyboard apply failed' ;;
        st_enc_bad)   [[ "${ru}" == "ru" ]] && printf 'Эта кодировка не покажет кириллицу — используйте UTF-8' || printf 'This encoding cannot show Cyrillic — use UTF-8' ;;
        st_not_utf8)  [[ "${ru}" == "ru" ]] && printf 'Терминал не в UTF-8 — кириллица может искажаться' || printf 'Terminal is not UTF-8 — Cyrillic may look garbled' ;;
        hint_main)    [[ "${ru}" == "ru" ]] && printf '←→ шаги  ↑↓ выбор  Enter выбрать  q выход' || printf '←→ steps  ↑↓ select  Enter choose  q quit' ;;
        hint_kb)      [[ "${ru}" == "ru" ]] && printf '←→ шаги  ↑↓ строка  Enter изменить  o вручную  s профиль  r перечитать  q выход' || printf '←→ steps  ↑↓ row  Enter edit  o custom  s save  r reload  q quit' ;;
        hint_review)  [[ "${ru}" == "ru" ]] && printf '←→ шаги  ↑↓ действие  Enter выполнить  q выход' || printf '←→ steps  ↑↓ action  Enter run  q quit' ;;
        small1)       [[ "${ru}" == "ru" ]] && printf 'Терминал слишком мал — нужен побольше' || printf 'Terminal too small — нужен терминал побольше' ;;
        small2)       [[ "${ru}" == "ru" ]] && printf 'Минимум 64x16, сейчас' || printf 'Minimum 64x16, now' ;;
        small3)       [[ "${ru}" == "ru" ]] && printf 'Измените размер окна или нажмите q' || printf 'Resize the window or press q' ;;
        quit)         [[ "${ru}" == "ru" ]] && printf 'q выход' || printf 'q quit' ;;
        *)            printf '%s' "$1" ;;
    esac
    return 0
}

# Display label for a keyboard field row / Подпись строки клавиатурного шага
wiz::field_label() {
    case "$1" in
        Layouts)      wiz::tr f_layouts ;;
        Model)        wiz::tr f_model ;;
        Variant)      wiz::tr f_variant ;;
        "Switch key") wiz::tr f_toggle ;;
        Options)      wiz::tr f_options ;;
        Preset)       wiz::tr f_preset ;;
        *)            printf '%s' "$1" ;;
    esac
    return 0
}

# Display label for a review action (index) / Подпись действия проверки (индекс)
wiz::review_label() {
    case "$1" in
        0) if (( KEYBOARD_ONLY )); then wiz::tr act_all_kb; else wiz::tr act_all; fi ;;
        1) wiz::tr act_now ;;
        2) wiz::tr act_persist ;;
        3) wiz::tr act_save ;;
        4) wiz::tr act_load ;;
        5) wiz::tr act_verify ;;
        *) printf '%s' "${REVIEW_ACTIONS[$1]:-}" ;;
    esac
    return 0
}

# Cyrillic locales need a Cyrillic-capable encoding; UTF-8 always works
# Кириллическим локалям нужна кодировка с кириллицей; UTF-8 подходит всегда
wiz::encoding_ok() {
    case "${BASE}" in
        ru_*|uk_*|be_*|bg_*|sr_*|mk_*|kk_*)
            case "${ENCODING}" in
                UTF-8|KOI8-R|CP1251|ISO-8859-5) return 0 ;;
                *) return 1 ;;
            esac ;;
    esac
    return 0
}

INPUT_LABEL=""
INPUT_VALUE=""
INPUT_CURSOR=0
INPUT_TARGET=""             # base | encoding | layout | model | variant | options

# Picker / Выбор из списка
PICKER_KIND=""              # layout | model | variant | toggle | options | preset
PICKER_TITLE=""
PICKER_FILTER=""
declare -i PICKER_SEL=0
declare -i PICKER_MULTI=0
declare -a PICKER_ALL=()
declare -a PICKER_ALL_IDS=()
declare -a PICKER_VALS=()
declare -a PICKER_IDS=()

# CLI / Флаги командной строки
KEYBOARD_ONLY=0
PRINT_ONLY=0
DRY_RUN=0
APPLY_MODE=""               # now | persist | both
SAVE_PROFILE=0
# HOME can be unset in cron/containers; do not crash under `set -u`
# HOME может быть не задан в cron/контейнерах; не падаем под `set -u`
if [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
    PROFILE_FILE="${XDG_CONFIG_HOME}/bs/keyboard.conf"
elif [[ -n "${HOME:-}" ]]; then
    PROFILE_FILE="${HOME}/.config/bs/keyboard.conf"
else
    PROFILE_FILE="${TMPDIR:-/tmp}/bs-keyboard.conf"
fi
LOAD_FILE=""
CLI_LAYOUT=""
CLI_LAYOUT_SET=0
CLI_MODEL=""
CLI_VARIANT=""
CLI_VARIANT_SET=0
CLI_OPTIONS=""
CLI_OPTIONS_SET=0
CLI_TOGGLE=""

# Helpers / Помощники

wiz::section_name() {
    printf '%s' "${SECTIONS[${SECTION}]}"
}

wiz::sec_len() {
    case "$(wiz::section_name)" in
        Locale)   printf '%s' "${#BASE_LOCALES[@]}" ;;
        Encoding) printf '%s' "${#ENCODINGS[@]}" ;;
        Keyboard) printf '%s' "${#KBFIELDS[@]}" ;;
        Review)   printf '%s' "${#REVIEW_ACTIONS[@]}" ;;
        *)        printf '1' ;;
    esac
}

# Frame metrics as plain globals: the draw path runs on every keypress, and a
# command substitution per metric would fork several times per frame.
# Метрики кадра — обычные глобалы: отрисовка идёт на каждое нажатие, и
# command substitution на каждую метрику порождал бы лишние процессы за кадр.
WIZ_RIGHT=56
WIZ_BOX_H=20
WIZ_TEXT=50

wiz::metrics() {
    WIZ_RIGHT=$(( TUI_COLS - 24 ))
    if (( WIZ_RIGHT < 40 )); then WIZ_RIGHT=40; fi
    WIZ_BOX_H=$(( TUI_LINES - 4 ))
    WIZ_TEXT=$(( WIZ_RIGHT - 6 ))
    if (( WIZ_TEXT < 10 )); then WIZ_TEXT=10; fi
    return 0
}

# Layout list helpers / Помощники списка раскладок

wiz::layout_has() {
    local -a parts=()
    IFS=',' read -r -a parts <<< "${LAYOUT}" 2>/dev/null || true
    (( ${#parts[@]} == 0 )) && return 1
    local p
    for p in "${parts[@]}"; do
        [[ "${p}" == "${1}" ]] && return 0
    done
    return 1
}

wiz::normalize_layouts() {
    local v="${1//[[:space:]]/,}"
    while [[ "${v}" == ,* ]]; do v="${v#,}"; done
    while [[ "${v}" == *, ]]; do v="${v%,}"; done
    while [[ "${v}" == *,,* ]]; do v="${v//,,/,}"; done
    printf '%s' "${v}"
}

wiz::layout_add() {
    local -r layout="$1"
    [[ -z "${layout}" ]] && return 0
    wiz::layout_has "${layout}" && return 0
    if [[ -z "${LAYOUT}" ]]; then
        LAYOUT="${layout}"
    else
        LAYOUT="${LAYOUT},${layout}"
    fi
}

wiz::layout_remove() {
    local -r layout="$1"
    local -a parts=() out=()
    IFS=',' read -r -a parts <<< "${LAYOUT}" 2>/dev/null || true
    local p
    for p in "${parts[@]}"; do
        [[ -n "${p}" && "${p}" != "${layout}" ]] && out+=("${p}")
    done
    (( ${#out[@]} == 0 )) && return 1
    local IFS=','
    LAYOUT="${out[*]}"
    return 0
}

wiz::layout_toggle() {
    if wiz::layout_has "${1}"; then
        wiz::layout_remove "${1}" || return 1
    else
        wiz::layout_add "${1}"
    fi
    return 0
}

# Switch key / Клавиша переключения языка

wiz::toggle_id() {
    case ",${OPTIONS}," in
        *,grp:alt_shift_toggle,*)  printf 'alt_shift' ;;
        *,grp:ctrl_shift_toggle,*) printf 'ctrl_shift' ;;
        *,grp:win_space_toggle,*)  printf 'win_space' ;;
        *,grp:caps_toggle,*)       printf 'caps' ;;
        *)                         printf 'none' ;;
    esac
}

wiz::toggle_label() {
    case "${1}" in
        alt_shift)  printf 'Alt+Shift' ;;
        ctrl_shift) printf 'Ctrl+Shift' ;;
        win_space)  printf 'Win+Space' ;;
        caps)       printf 'Caps Lock' ;;
        *)          wiz::tr none ;;
    esac
}

wiz::set_toggle() {
    local -r id="$1"
    local -a parts=() out=()
    IFS=',' read -r -a parts <<< "${OPTIONS}" 2>/dev/null || true
    local tok
    for tok in "${parts[@]}"; do
        [[ -z "${tok}" || "${tok}" == grp:* ]] && continue
        out+=("${tok}")
    done
    case "${id}" in
        alt_shift)  out+=("grp:alt_shift_toggle") ;;
        ctrl_shift) out+=("grp:ctrl_shift_toggle") ;;
        win_space)  out+=("grp:win_space_toggle") ;;
        caps)       out+=("grp:caps_toggle") ;;
        none|"")    ;;
        *)          return 1 ;;
    esac
    if (( ${#out[@]} == 0 )); then
        OPTIONS=""
    else
        local IFS=','
        OPTIONS="${out[*]}"
    fi
    return 0
}

wiz::toggle_by_name() {
    case "${1}" in
        alt_shift|alt+shift|alt-shift|alt)       wiz::set_toggle alt_shift ;;
        ctrl_shift|ctrl+shift|ctrl-shift|ctrl)   wiz::set_toggle ctrl_shift ;;
        win_space|win+space|win-space|super|win) wiz::set_toggle win_space ;;
        caps|capslock|caps-lock)                 wiz::set_toggle caps ;;
        none|off|"")                             wiz::set_toggle none ;;
        *) return 1 ;;
    esac
}

# Current settings / Текущие настройки

wiz::detect_current() {
    local cur layout model variant options loc
    cur="$(system::keyboard::current)"
    IFS='|' read -r layout model variant options <<< "${cur}" 2>/dev/null || true
    [[ -n "${layout}" ]] && LAYOUT="${layout}"
    [[ -n "${model}" ]] && MODEL="${model}"
    VARIANT="${variant}"
    OPTIONS="${options}"
    # Start from the system locale so the UI opens in the user's language
    # Стартуем с системной локали, чтобы интерфейс открылся на языке пользователя
    loc="$(system::locale::current)"
    if [[ "${loc}" == *.* ]]; then
        BASE="${loc%%.*}"
        ENCODING="${loc#*.}"
    elif [[ -n "${loc}" && "${loc}" != "C" && "${loc}" != "POSIX" ]]; then
        BASE="${loc}"
    fi
    return 0
}

wiz::summary_short() {
    printf '%s · %s · %s · %s' "${LAYOUT}" "${MODEL}" "${VARIANT:-none}" "$(wiz::toggle_label "$(wiz::toggle_id)")"
}

# Profile file / Файл профиля
#   layout=us,ru
#   model=pc105
#   variant=
#   options=grp:alt_shift_toggle

wiz::profile_save() {
    local -r file="${PROFILE_FILE}"
    if ! mkdir -p "$(dirname "${file}")" 2>/dev/null; then
        STATUS_MSG="$(wiz::tr st_nomkdir) ${file}"
        return 1
    fi
    if {
        printf '# BS keyboard profile\n'
        printf 'layout=%s\n' "${LAYOUT}"
        printf 'model=%s\n' "${MODEL}"
        printf 'variant=%s\n' "${VARIANT}"
        printf 'options=%s\n' "${OPTIONS}"
    } > "${file}" 2>/dev/null; then
        STATUS_MSG="$(wiz::tr st_saved) ${file}"
        return 0
    fi
    STATUS_MSG="$(wiz::tr st_nowrite) ${file}"
    return 1
}

wiz::profile_load() {
    local -r file="$1"
    if [[ ! -f "${file}" ]]; then
        STATUS_MSG="$(wiz::tr st_noprofile) ${file}"
        return 1
    fi
    local k v have_layout=0
    while IFS='=' read -r k v || [[ -n "${k}" ]]; do
        k="${k%$'\r'}"
        case "${k}" in
            ''|\#*) continue ;;
            layout)
                v="$(wiz::normalize_layouts "${v}")"
                if [[ -z "${v}" ]]; then
                    STATUS_MSG="$(wiz::tr st_badprofile) ${file}"
                    return 1
                fi
                LAYOUT="${v}"; have_layout=1 ;;
            model)   MODEL="${v}" ;;
            variant) VARIANT="${v}" ;;
            options) OPTIONS="${v}" ;;
        esac
    done < "${file}"
    if (( have_layout == 0 )); then
        STATUS_MSG="$(wiz::tr st_badprofile) ${file}"
        return 1
    fi
    STATUS_MSG="$(wiz::tr st_loaded) ${file}"
    return 0
}

# Draw / Отрисовка

wiz::draw_sidebar() {
    local -i i
    tui::box 2 1 20 7 "$(wiz::tr steps)" "$(tui::style bold magenta)"
    for (( i = 0; i < ${#SECTIONS[@]}; i++ )); do
        if (( i == SECTION )); then
            tui::put $(( 3 + i )) 3 "▸ $(wiz::tr "sec_${SECTIONS[${i}],,}")" "$(tui::style bold reverse white)"
        else
            tui::put $(( 3 + i )) 3 "  $(wiz::tr "sec_${SECTIONS[${i}],,}")" ""
        fi
    done
}

wiz::draw_list_box() {
    local -r title="$1"
    local -n vals="$2"
    local -n sel="$3"
    local -i i total=${#vals[@]} h=${WIZ_BOX_H}
    tui::box 2 23 "${WIZ_RIGHT}" "${h}" "${title}" "$(tui::style bold cyan)"
    if (( total == 0 )); then
        tui::put 4 25 "$(wiz::tr empty)" "$(tui::style dim)"
        return 0
    fi
    local -i vis=$(( h - 2 )) offset=0 idx tw=${WIZ_TEXT}
    (( vis < 1 )) && vis=1
    (( sel >= offset + vis )) && offset=$(( sel - vis + 1 ))
    for (( i = 0; i < vis; i++ )); do
        idx=$(( offset + i ))
        (( idx >= total )) && break
        local line="${vals[${idx}]}"
        if [[ "${line}" == "Other…" ]]; then line="$(wiz::tr other)"; fi
        if (( idx == sel )); then
            tui::put $(( 3 + i )) 25 "▸ ${line:0:tw}" "$(tui::style bold reverse cyan)"
        else
            tui::put $(( 3 + i )) 25 "  ${line:0:tw}" ""
        fi
    done
    return 0
}

wiz::draw_locale() {
    wiz::draw_list_box "$(wiz::tr sec_locale) (${BASE}.${ENCODING})" "BASE_LOCALES" "SEL"
}

wiz::draw_encoding() {
    wiz::draw_list_box "$(wiz::tr sec_encoding)" "ENCODINGS" "SEL"
}

wiz::kb_display() {
    case "${1}" in
        layouts) printf '%s' "${LAYOUT}" ;;
        model)   printf '%s' "${MODEL:-default}" ;;
        variant) [[ -n "${VARIANT}" ]] && printf '%s' "${VARIANT}" || printf '%s' "$(wiz::tr none)" ;;
        switch\ key|toggle) wiz::toggle_label "$(wiz::toggle_id)" ;;
        options) [[ -n "${OPTIONS}" ]] && printf '%s' "${OPTIONS}" || printf '%s' "$(wiz::tr none)" ;;
        preset)  printf 'press Enter' ;;
    esac
}

wiz::draw_keyboard() {
    local -i i
    local -i h=${WIZ_BOX_H}
    tui::box 2 23 "${WIZ_RIGHT}" "${h}" "$(wiz::tr sec_keyboard)" "$(tui::style bold cyan)"
    local -i total=${#KBFIELDS[@]} tw=${WIZ_TEXT}
    for (( i = 0; i < total; i++ )); do
        local key label
        key="${KBFIELDS[${i}]}"
        key="${key,,}"
        label="$(wiz::field_label "${KBFIELDS[${i}]}"): $(wiz::kb_display "${key}")"
        if (( i == SEL )); then
            tui::put $(( 3 + i )) 25 "▸ ${label:0:tw}" "$(tui::style bold reverse cyan)"
        else
            tui::put $(( 3 + i )) 25 "  ${label:0:tw}" ""
        fi
    done
    tui::put $(( 3 + total + 1 )) 25 "$(wiz::tr kb_hints)" "$(tui::style dim)"
}

wiz::draw_review() {
    local -i i row=3 h=${WIZ_BOX_H} tw=${WIZ_TEXT}
    local s
    tui::box 2 23 "${WIZ_RIGHT}" "${h}" "$(wiz::tr title_review)" "$(tui::style bold green)"
    s="$(wiz::tr rv_locale) ${BASE}.${ENCODING}"; tui::put "${row}" 25 "${s:0:tw}" "$(tui::style bold)"; row=$(( row + 1 ))
    s="$(wiz::tr rv_layouts) ${LAYOUT}"; tui::put "${row}" 25 "${s:0:tw}" "$(tui::style bold)"; row=$(( row + 1 ))
    s="$(wiz::tr rv_model) ${MODEL}"; tui::put "${row}" 25 "${s:0:tw}" "$(tui::style bold)"; row=$(( row + 1 ))
    s="$(wiz::tr rv_variant) ${VARIANT:-$(wiz::tr none)}"; tui::put "${row}" 25 "${s:0:tw}" "$(tui::style bold)"; row=$(( row + 1 ))
    s="$(wiz::tr rv_switch) $(wiz::toggle_label "$(wiz::toggle_id)")"; tui::put "${row}" 25 "${s:0:tw}" "$(tui::style bold)"; row=$(( row + 1 ))
    s="$(wiz::tr rv_options) ${OPTIONS:-$(wiz::tr none)}"; tui::put "${row}" 25 "${s:0:tw}" "$(tui::style bold)"; row=$(( row + 1 ))
    row=$(( row + 1 ))

    local -i vis=$(( h - row + 1 ))
    (( vis < 1 )) && vis=1
    local -i offset=0 idx
    (( SEL >= offset + vis )) && offset=$(( SEL - vis + 1 ))
    for (( i = 0; i < vis; i++ )); do
        idx=$(( offset + i ))
        (( idx >= ${#REVIEW_ACTIONS[@]} )) && break
        local al
        al="$(wiz::review_label "${idx}")"
        if (( idx == SEL )); then
            tui::put $(( row + i )) 25 "▸ ${al:0:tw}" "$(tui::style bold reverse green)"
        else
            tui::put $(( row + i )) 25 "  ${al:0:tw}" ""
        fi
    done
    return 0
}

wiz::draw_frame() {
    if (( TUI_COLS < 64 || TUI_LINES < 16 )); then
        tui::titlebar "  BS Locale Wizard" "$(tui::style bold bg_blue white)"
        tui::put 3 2 "$(wiz::tr small1)" "$(tui::style bold red)"
        tui::put 4 2 "$(wiz::tr small2) ${TUI_COLS}x${TUI_LINES}" "$(tui::style dim)"
        tui::put 5 2 "$(wiz::tr small3)" "$(tui::style dim)"
        tui::statusbar "  $(wiz::tr quit)" "$(tui::style bg_black white)"
        return 0
    fi
    tui::titlebar "  BS Locale Wizard • ${TUI_COLS}x${TUI_LINES}" "$(tui::style bold bg_blue white)"
    wiz::metrics
    wiz::draw_sidebar
    case "$(wiz::section_name)" in
        Locale)   wiz::draw_locale ;;
        Encoding) wiz::draw_encoding ;;
        Keyboard) wiz::draw_keyboard ;;
        Review)   wiz::draw_review ;;
    esac
    if [[ -n "${STATUS_MSG}" ]]; then
        tui::statusbar "  ${STATUS_MSG}" "$(tui::style bg_black white)"
    else
        local hints
        hints="$(wiz::tr hint_main)"
        case "$(wiz::section_name)" in
            Keyboard) hints="$(wiz::tr hint_kb)" ;;
            Review)   hints="$(wiz::tr hint_review)" ;;
        esac
        tui::statusbar "  ${hints}" "$(tui::style bg_black white)"
    fi
}

wiz::draw_input() {
    local -i w=$(( TUI_COLS - 8 )) h=5
    (( w > 56 )) && w=56
    (( w < 20 )) && w=20
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "${INPUT_LABEL}" "$(tui::style bold cyan)"
    tui::input $(( by + 2 )) $(( bx + 3 )) $(( w - 5 )) "${INPUT_VALUE}" "${INPUT_CURSOR}"
}

wiz::picker_refilter() {
    PICKER_VALS=()
    PICKER_IDS=()
    local -i i
    local v
    for i in "${!PICKER_ALL[@]}"; do
        v="${PICKER_ALL[${i}]}"
        if [[ -z "${PICKER_FILTER}" || "${v,,}" == *"${PICKER_FILTER,,}"* ]]; then
            PICKER_VALS+=("${v}")
            PICKER_IDS+=("${PICKER_ALL_IDS[${i}]}")
        fi
    done
    local -i total=${#PICKER_VALS[@]}
    if (( total == 0 )); then
        PICKER_SEL=0
    elif (( PICKER_SEL >= total )); then
        PICKER_SEL=$(( total - 1 ))
    fi
    return 0
}

wiz::draw_picker() {
    local -i w=48 h=$(( ${#PICKER_VALS[@]} + 3 ))
    (( w > TUI_COLS - 4 )) && w=$(( TUI_COLS - 4 ))
    (( h > TUI_LINES - 4 )) && h=$(( TUI_LINES - 4 ))
    (( h < 5 )) && h=5
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}" i
    tui::box "${by}" "${bx}" "${w}" "${h}" "${PICKER_TITLE}" "$(tui::style bold cyan)"
    tui::put $(( by + 1 )) $(( bx + 2 )) "$(wiz::tr filter) ${PICKER_FILTER}▏" "$(tui::style dim)"
    local -i vis=$(( h - 3 )) offset=0 idx
    (( vis < 1 )) && vis=1
    (( PICKER_SEL >= offset + vis )) && offset=$(( PICKER_SEL - vis + 1 ))
    if (( ${#PICKER_VALS[@]} == 0 )); then
        tui::put $(( by + 2 )) $(( bx + 2 )) "  $(wiz::tr nothing)" "$(tui::style dim)"
        return 0
    fi
    for (( i = 0; i < vis; i++ )); do
        idx=$(( offset + i ))
        (( idx >= ${#PICKER_VALS[@]} )) && break
        local mark="  " line="${PICKER_VALS[${idx}]}"
        case "${line}" in
            "Other…") line="$(wiz::tr other)" ;;
            "(none)") line="$(wiz::tr none)" ;;
        esac
        if (( PICKER_MULTI )); then
            if wiz::layout_has "${PICKER_IDS[${idx}]}"; then
                mark="[x]"
            else
                mark="[ ]"
            fi
        fi
        line="${mark} ${line}"
        if (( idx == PICKER_SEL )); then
            tui::put $(( by + 2 + i )) $(( bx + 2 )) "▸ ${line:0:$(( w - 6 ))}" "$(tui::style bold reverse cyan)"
        else
            tui::put $(( by + 2 + i )) $(( bx + 2 )) "  ${line:0:$(( w - 6 ))}" ""
        fi
    done
    return 0
}

# Actions / Действия

wiz::open_input() {
    INPUT_LABEL="$1"
    INPUT_TARGET="$2"
    INPUT_VALUE=""
    INPUT_CURSOR=0
    tui::modal::open input wiz::draw_input
}

wiz::picker_open() {
    PICKER_KIND="$1"
    PICKER_FILTER=""
    PICKER_SEL=0
    PICKER_MULTI=0
    PICKER_ALL=()
    PICKER_ALL_IDS=()
    local v
    case "${PICKER_KIND}" in
        layout)
            PICKER_TITLE="$(wiz::tr pk_layouts)"
            PICKER_MULTI=1
            for v in "${KB_LAYOUTS[@]}"; do
                PICKER_ALL+=("${v}")
                PICKER_ALL_IDS+=("${v}")
            done
            ;;
        model)
            PICKER_TITLE="$(wiz::tr pk_model)"
            for v in "${KB_MODELS[@]}"; do
                PICKER_ALL+=("${v}")
                PICKER_ALL_IDS+=("${v}")
            done
            ;;
        variant)
            PICKER_TITLE="$(wiz::tr pk_variant)"
            for v in "${KB_VARIANTS[@]}"; do
                PICKER_ALL+=("${v}")
                PICKER_ALL_IDS+=("${v}")
            done
            ;;
        toggle)
            PICKER_TITLE="$(wiz::tr pk_toggle)"
            PICKER_ALL=("Alt+Shift" "Ctrl+Shift" "Win+Space" "Caps Lock" "(none)")
            PICKER_ALL_IDS=(alt_shift ctrl_shift win_space caps none)
            ;;
        options)
            PICKER_TITLE="$(wiz::tr pk_options)"
            for v in "${KB_OPTIONS[@]}"; do
                PICKER_ALL+=("${v}")
                PICKER_ALL_IDS+=("${v}")
            done
            ;;
        preset)
            PICKER_TITLE="$(wiz::tr pk_preset)"
            local id label pl pv po
            while IFS=$'\037' read -r id label pl pv po; do
                [[ -z "${id}" ]] && continue
                PICKER_ALL+=("${label}")
                PICKER_ALL_IDS+=("${id}|${pl}|${pv}|${po}")
            done < <(system::keyboard::presets | tr '\t' '\037')
            ;;
    esac
    wiz::picker_refilter
    tui::modal::open picker wiz::draw_picker
}

wiz::kb_open_row() {
    case "$1" in
        0) wiz::picker_open layout ;;
        1) wiz::picker_open model ;;
        2) wiz::picker_open variant ;;
        3) wiz::picker_open toggle ;;
        4) wiz::picker_open options ;;
        5) wiz::picker_open preset ;;
    esac
}

wiz::kb_custom_row() {
    case "$1" in
        0) wiz::open_input "$(wiz::tr in_layouts)" layout ;;
        1) wiz::open_input "$(wiz::tr in_model)" model ;;
        2) wiz::open_input "$(wiz::tr in_variant)" variant ;;
        3) wiz::picker_open toggle ;;
        4) wiz::open_input "$(wiz::tr in_options)" options ;;
        5) wiz::picker_open preset ;;
    esac
}

wiz::picker_accept() {
    local -r id="${PICKER_IDS[${PICKER_SEL}]:-}" disp="${PICKER_VALS[${PICKER_SEL}]:-}"
    [[ -z "${disp}" ]] && return 0
    case "${PICKER_KIND}" in
        layout)
            if [[ "${disp}" == "Other…" ]]; then
                tui::modal::close picker
                wiz::open_input "$(wiz::tr in_layout)" layout
                return 0
            fi
            wiz::layout_toggle "${id}" || STATUS_MSG="$(wiz::tr st_keep_one)"
            wiz::picker_refilter
            ;;
        model)
            tui::modal::close picker
            if [[ "${disp}" == "Other…" ]]; then
                wiz::open_input "$(wiz::tr in_model)" model
            else
                MODEL="${id}"
            fi
            ;;
        variant)
            tui::modal::close picker
            if [[ "${disp}" == "Other…" ]]; then
                wiz::open_input "$(wiz::tr in_variant)" variant
            elif [[ "${id}" == "(none)" ]]; then
                VARIANT=""
            else
                VARIANT="${id}"
            fi
            ;;
        options)
            tui::modal::close picker
            if [[ "${disp}" == "Other…" ]]; then
                wiz::open_input "$(wiz::tr in_options)" options
            elif [[ "${id}" == "(none)" ]]; then
                OPTIONS=""
            else
                OPTIONS="${id}"
            fi
            ;;
        toggle)
            tui::modal::close picker
            wiz::set_toggle "${id}" || true
            ;;
        preset)
            tui::modal::close picker
            local _ pl pv po
            IFS='|' read -r _ pl pv po <<< "${id}" 2>/dev/null || true
            LAYOUT="${pl}"
            VARIANT="${pv}"
            OPTIONS="${po}"
            STATUS_MSG="$(wiz::tr st_preset) ${disp}"
            ;;
    esac
    return 0
}

wiz::apply_input() {
    local -r v="${INPUT_VALUE}"
    local -a parts=()
    local p
    case "${INPUT_TARGET}" in
        base)     BASE="${v}"; wiz::lang_detect ;;
        encoding)
            ENCODING="${v}"
            wiz::encoding_ok || STATUS_MSG="$(wiz::tr st_enc_bad)" ;;
        layout)
            # Accept "us ru" as well as "us,ru" / принимаем и "us ru", и "us,ru"
            v="$(wiz::normalize_layouts "${v}")"
            IFS=',' read -r -a parts <<< "${v}" 2>/dev/null || true
            for p in "${parts[@]}"; do
                [[ -n "${p}" ]] && wiz::layout_add "${p}"
            done
            ;;
        model)    MODEL="${v}" ;;
        variant)  VARIANT="${v}" ;;
        options)  OPTIONS="${v}" ;;
    esac
    return 0
}

wiz::do_locale() {
    if (( EUID != 0 )); then
        STATUS_MSG="$(wiz::tr st_locale_root)"
        return 1
    fi
    if ! wiz::encoding_ok; then
        STATUS_MSG="$(wiz::tr st_enc_bad)"
        return 1
    fi
    local out
    if out="$(system::locale::set "${BASE}.${ENCODING}" 2>&1)"; then
        STATUS_MSG="$(wiz::tr st_locale_saved) ${BASE}.${ENCODING} $(wiz::tr st_relogin)"
        return 0
    fi
    STATUS_MSG="${out:-$(wiz::tr st_locale_fail)}"
    return 1
}

wiz::do_apply() {
    local -r mode="$1"
    if [[ "${mode}" != "now" ]] && (( EUID != 0 )); then
        STATUS_MSG="$(wiz::tr st_saving_root)"
        return 1
    fi
    local out
    if out="$(system::keyboard::apply "${LAYOUT}" "${MODEL}" "${VARIANT}" "${OPTIONS}" "${mode}" 2>&1)"; then
        STATUS_MSG="$(wiz::tr st_kb_applied) (${mode}): ${LAYOUT} · ${MODEL}"
        return 0
    fi
    STATUS_MSG="${out:-$(wiz::tr st_kb_fail)}"
    return 1
}

wiz::verify() {
    local cur
    cur="$(system::keyboard::current)"
    STATUS_MSG="$(wiz::tr st_live) ${cur//|/ · }"
    return 0
}

wiz::run_review_action() {
    case "$1" in
        0)
            local -i loc_ok=0
            if (( KEYBOARD_ONLY == 0 )); then wiz::do_locale && loc_ok=1; fi
            wiz::do_apply both || true
            if (( loc_ok == 1 )); then STATUS_MSG="${STATUS_MSG} $(wiz::tr st_relogin)"; fi ;;
        1) wiz::do_apply now || true ;;
        2) wiz::do_apply persist || true ;;
        3) wiz::profile_save || true ;;
        4) wiz::profile_load "${PROFILE_FILE}" || true ;;
        5) wiz::verify || true ;;
    esac
    return 0
}

# CLI / Командная строка

wiz::usage() {
    cat <<'EOF'
Usage / Использование: locale_wizard.sh [options]

  TUI (no flags / без флагов) — full wizard.

  --keyboard               keyboard step only / только клавиатура
  --layout LIST            layouts, comma-separated / раскладки через запятую: us,ru
  --model MODEL            pc105, pc104, … / модель
  --variant VARIANT        dvorak, colemak, … / вариант
  --options OPTS           raw XKB options / опции XKB
  --toggle KEY             alt_shift | ctrl_shift | win_space | caps | none
  --apply                  apply now and save / применить и сохранить
  --apply-now              this session only / только эта сессия
  --persist                save for reboot only / только на перезагрузку
  --save [FILE]            save profile / сохранить профиль
                           (default: ~/.config/bs/keyboard.conf)
  --load FILE              load profile / загрузить профиль
  --print                  print settings and commands, exit / вывести и выйти
  --dry-run                print what would run, change nothing / только показать
  -h, --help               this help / эта справка
EOF
}

wiz::die() {
    printf 'locale_wizard: %s\n' "$1" >&2
    printf 'Try --help / см. --help\n' >&2
    exit 2
}

wiz::parse_args() {
    while (( $# > 0 )); do
        case "$1" in
            --keyboard) KEYBOARD_ONLY=1 ;;
            --layout)
                (( $# >= 2 )) || wiz::die "--layout needs a value"
                CLI_LAYOUT="$2"; CLI_LAYOUT_SET=1; shift ;;
            --layout=*) CLI_LAYOUT="${1#*=}"; CLI_LAYOUT_SET=1 ;;
            --model)
                (( $# >= 2 )) || wiz::die "--model needs a value"
                CLI_MODEL="$2"; shift ;;
            --model=*) CLI_MODEL="${1#*=}" ;;
            --variant)
                (( $# >= 2 )) || wiz::die "--variant needs a value"
                CLI_VARIANT="$2"; CLI_VARIANT_SET=1; shift ;;
            --variant=*) CLI_VARIANT="${1#*=}"; CLI_VARIANT_SET=1 ;;
            --options)
                (( $# >= 2 )) || wiz::die "--options needs a value"
                CLI_OPTIONS="$2"; CLI_OPTIONS_SET=1; shift ;;
            --options=*) CLI_OPTIONS="${1#*=}"; CLI_OPTIONS_SET=1 ;;
            --toggle)
                (( $# >= 2 )) || wiz::die "--toggle needs a value"
                CLI_TOGGLE="$2"; shift ;;
            --toggle=*) CLI_TOGGLE="${1#*=}" ;;
            --apply) APPLY_MODE="both" ;;
            --apply-now) APPLY_MODE="now" ;;
            --persist) APPLY_MODE="persist" ;;
            --save)
                SAVE_PROFILE=1
                if (( $# >= 2 )) && [[ "$2" != -* ]]; then
                    PROFILE_FILE="$2"; shift
                fi ;;
            --save=*) SAVE_PROFILE=1; PROFILE_FILE="${1#*=}" ;;
            --load)
                (( $# >= 2 )) || wiz::die "--load needs a file"
                LOAD_FILE="$2"; shift ;;
            --load=*) LOAD_FILE="${1#*=}" ;;
            --print) PRINT_ONLY=1 ;;
            --dry-run) DRY_RUN=1 ;;
            -h|--help) wiz::usage; exit 0 ;;
            *) wiz::die "unknown argument: $1" ;;
        esac
        shift
    done
    return 0
}

wiz::apply_cli_overrides() {
    if (( CLI_LAYOUT_SET )); then
        # An explicitly empty list is a mistake, not "keep detected"
        # Явно пустой список — ошибка, а не «оставить найденное»
        LAYOUT="$(wiz::normalize_layouts "${CLI_LAYOUT}")"
        [[ -n "${LAYOUT}" ]] || wiz::die "--layout needs at least one layout"
    fi
    [[ -n "${CLI_MODEL}" ]] && MODEL="${CLI_MODEL}"
    (( CLI_VARIANT_SET )) && VARIANT="${CLI_VARIANT}"
    (( CLI_OPTIONS_SET )) && OPTIONS="${CLI_OPTIONS}"
    if [[ -n "${CLI_TOGGLE}" ]]; then
        wiz::toggle_by_name "${CLI_TOGGLE}" || wiz::die "unknown --toggle value: ${CLI_TOGGLE}"
    fi
    return 0
}

wiz::print_commands() {
    printf 'localectl set-keymap %s\n' "${LAYOUT%%,*}"
    printf 'localectl set-x11-keymap %s %s %s %s\n' "${LAYOUT}" "${MODEL}" "${VARIANT}" "${OPTIONS}"
    # Не "${xkb[*]}": IFS в bs = $'\n\t', и массив склеился бы переводами строк
    # Not "${xkb[*]}": IFS under bs is $'\n\t', so the array would join with newlines
    printf 'setxkbmap -layout %s' "${LAYOUT}"
    [[ -n "${MODEL}" ]] && printf ' -model %s' "${MODEL}"
    [[ -n "${VARIANT}" ]] && printf ' -variant %s' "${VARIANT}"
    [[ -n "${OPTIONS}" ]] && printf ' -option %s' "${OPTIONS}"
    printf '\n'
}

wiz::print_config() {
    printf 'layout=%s\n' "${LAYOUT}"
    printf 'model=%s\n' "${MODEL}"
    printf 'variant=%s\n' "${VARIANT}"
    printf 'options=%s\n' "${OPTIONS}"
    printf '\n# commands / команды\n'
    wiz::print_commands
}

wiz::run_cli() {
    local -i rc=0
    if (( DRY_RUN )); then
        wiz::print_config
        return 0
    fi
    if [[ -n "${APPLY_MODE}" ]]; then
        if [[ "${APPLY_MODE}" != "now" ]] && (( EUID != 0 )); then
            printf 'locale_wizard: applying/saving needs root, run with sudo\n' >&2
            return 1
        fi
        system::keyboard::apply "${LAYOUT}" "${MODEL}" "${VARIANT}" "${OPTIONS}" "${APPLY_MODE}" || rc=1
    fi
    if (( SAVE_PROFILE )); then
        if wiz::profile_save; then
            printf '%s\n' "${STATUS_MSG}"
        else
            printf '%s\n' "${STATUS_MSG}" >&2
            rc=1
        fi
    fi
    return "${rc}"
}

# Main loop / Главный цикл

wiz::handle_main_key() {
    local -i m
    # A status note is transient: the next keypress brings the hints back
    # Статус — временный: следующее нажатие возвращает подсказки
    STATUS_MSG=""
    case "${TUI_KEY}" in
        q|Q|й|Й) return 1 ;;
        LEFT)
            if (( SECTION > 0 )); then SECTION=$(( SECTION - 1 )); SEL=0; fi ;;
        RIGHT|TAB)
            if (( SECTION < ${#SECTIONS[@]} - 1 )); then SECTION=$(( SECTION + 1 )); SEL=0; fi ;;
        UP|k|K|ц|Ц)
            if (( SEL > 0 )); then SEL=$(( SEL - 1 )); fi ;;
        DOWN|j|J|о|О)
            m="$(wiz::sec_len)"
            if (( SEL < m - 1 )); then SEL=$(( SEL + 1 )); fi ;;
        ENTER)
            case "$(wiz::section_name)" in
                Locale)
                    local v
                    v="${BASE_LOCALES[${SEL}]:-}"
                    if [[ "${v}" == "Other…" ]]; then
                        wiz::open_input "$(wiz::tr in_base)" base
                    else
                        BASE="${v}"
                        wiz::lang_detect
                    fi ;;
                Encoding)
                    ENCODING="${ENCODINGS[${SEL}]:-UTF-8}"
                    wiz::encoding_ok || STATUS_MSG="$(wiz::tr st_enc_bad)" ;;
                Keyboard)
                    wiz::kb_open_row "${SEL}" ;;
                Review)
                    wiz::run_review_action "${SEL}" ;;
            esac ;;
        o|O|щ|Щ)
            case "$(wiz::section_name)" in
                Locale)   wiz::open_input "$(wiz::tr in_base)" base ;;
                Encoding) wiz::open_input "$(wiz::tr in_encoding)" encoding ;;
                Keyboard) wiz::kb_custom_row "${SEL}" ;;
            esac ;;
        s|S|ы|Ы)
            if [[ "$(wiz::section_name)" == "Keyboard" ]]; then
                wiz::profile_save || true
            fi ;;
        r|R|к|К)
            if [[ "$(wiz::section_name)" == "Keyboard" ]]; then
                wiz::detect_current
                wiz::lang_detect
                STATUS_MSG="$(wiz::tr st_reloaded)"
            fi ;;
    esac
    return 0
}

wiz::handle_picker_key() {
    case "${TUI_KEY}" in
        ESC) tui::modal::close picker ;;
        ENTER) wiz::picker_accept ;;
        UP)
            if (( PICKER_SEL > 0 )); then PICKER_SEL=$(( PICKER_SEL - 1 )); fi ;;
        DOWN)
            if (( PICKER_SEL < ${#PICKER_VALS[@]} - 1 )); then PICKER_SEL=$(( PICKER_SEL + 1 )); fi ;;
        PGUP)
            PICKER_SEL=$(( PICKER_SEL - 10 )); (( PICKER_SEL < 0 )) && PICKER_SEL=0 ;;
        PGDN)
            PICKER_SEL=$(( PICKER_SEL + 10 ))
            (( PICKER_SEL >= ${#PICKER_VALS[@]} )) && PICKER_SEL=$(( ${#PICKER_VALS[@]} - 1 ))
            (( PICKER_SEL < 0 )) && PICKER_SEL=0 ;;
        BACKSPACE)
            if [[ -n "${PICKER_FILTER}" ]]; then
                PICKER_FILTER="${PICKER_FILTER:0:${#PICKER_FILTER}-1}"
                PICKER_SEL=0
                wiz::picker_refilter
            fi ;;
        *)
            if [[ -n "${TUI_KEY_CHAR}" && "${TUI_KEY}" == "${TUI_KEY_CHAR}" ]]; then
                PICKER_FILTER="${PICKER_FILTER}${TUI_KEY_CHAR}"
                PICKER_SEL=0
                wiz::picker_refilter
            fi ;;
    esac
    return 0
}

wiz::handle_input_key() {
    case "${TUI_KEY}" in
        ENTER)
            tui::modal::close input
            [[ -n "${INPUT_VALUE}" ]] && wiz::apply_input ;;
        ESC)
            tui::modal::close input ;;
        BACKSPACE)
            if (( INPUT_CURSOR > 0 )); then
                INPUT_VALUE="${INPUT_VALUE:0:${INPUT_CURSOR}-1}${INPUT_VALUE:${INPUT_CURSOR}}"
                INPUT_CURSOR=$(( INPUT_CURSOR - 1 ))
            fi ;;
        LEFT)
            if (( INPUT_CURSOR > 0 )); then INPUT_CURSOR=$(( INPUT_CURSOR - 1 )); fi ;;
        RIGHT)
            if (( INPUT_CURSOR < ${#INPUT_VALUE} )); then INPUT_CURSOR=$(( INPUT_CURSOR + 1 )); fi ;;
        *)
            if [[ -n "${TUI_KEY_CHAR}" && "${TUI_KEY}" == "${TUI_KEY_CHAR}" ]]; then
                INPUT_VALUE="${INPUT_VALUE:0:${INPUT_CURSOR}}${TUI_KEY_CHAR}${INPUT_VALUE:${INPUT_CURSOR}}"
                INPUT_CURSOR=$(( INPUT_CURSOR + 1 ))
            fi ;;
    esac
    return 0
}

wiz::run_tui() {
    if (( KEYBOARD_ONLY )); then
        SECTIONS=("Keyboard" "Review")
        SECTION=0
    fi
    SEL=0

    tui::init
    wiz::lang_detect
    # Warn when the terminal itself cannot show UTF-8 Cyrillic
    # Предупреждаем, если сам терминал не умеет UTF-8 кириллицу
    local cm=""
    cm="$(utils::attempt locale charmap)"
    if [[ -n "${cm}" && "${cm}" != "UTF-8" ]]; then
        STATUS_MSG="$(wiz::tr st_not_utf8)"
    elif (( EUID != 0 )); then
        STATUS_MSG="$(wiz::tr st_notroot)"
    fi

    local running=1
    while (( running )); do
        tui::handle_resize
        tui::buf::clear
        wiz::draw_frame
        tui::modal::draw_all
        tui::render
        tui::key_read

        case "$(tui::modal::top)" in
            input)   wiz::handle_input_key ;;
            picker)  wiz::handle_picker_key ;;
            *)
                wiz::handle_main_key || running=0
                ;;
        esac
    done

    tui::quit
}

main() {
    wiz::parse_args "$@"
    wiz::detect_current
    if [[ -n "${LOAD_FILE}" ]]; then
        if ! wiz::profile_load "${LOAD_FILE}"; then
            printf 'locale_wizard: %s\n' "${STATUS_MSG}" >&2
            return 1
        fi
    fi
    wiz::apply_cli_overrides

    if (( PRINT_ONLY || DRY_RUN )); then
        wiz::print_config
        return 0
    fi
    if [[ -n "${APPLY_MODE}" ]] || (( SAVE_PROFILE )); then
        wiz::run_cli
        return $?
    fi

    if [[ ! -t 0 ]]; then
        printf 'locale_wizard: no TTY — use --print, --apply or --dry-run\n' >&2
        printf 'locale_wizard: нет терминала — используйте --print, --apply или --dry-run\n' >&2
        return 2
    fi

    wiz::run_tui
}

if bs::is_main; then
    main "$@"
fi
