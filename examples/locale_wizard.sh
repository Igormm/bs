#!/usr/bin/env bs
# shellcheck shell=bash
# @tier shell=bash4 host=zsh backend=x11,wayland compositor=hyprland
# tier: shell/bash4 · host/zsh · backend/x11 · backend/wayland · compositor/hyprland
#
# Tier layout / Раскладка ярусов (namespaced, not one flat list):
#   shell       bash4 — body uses `local -n`, `${v,,}`, `declare -A`; zsh is
#               supported as a HOST through `bs` (the trampoline runs lib code
#               in bash), not as a direct interpreter of this file.
#   backend     x11, wayland — keyboard apply paths: setxkbmap vs compositor config.
#   compositor  hyprland — live apply via hyprctl (keyword for hyprland.conf,
#               eval for hyprland.lua) and persistent apply by rewriting the
#               kb_* keys of the input block in that config, with a backup.
#               Verified by --diagnose and by reading the option back.
# Раскладка ярусов (именованная, не плоский список): shell — язык/host — откуда
# запущен; backend — X11 или Wayland; compositor — конкретный конфиг (Hyprland).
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
# В сессии Hyprland клавиатура применяется через hyprctl, а сохраняется в
# ~/.config/hypr/hyprland.conf или hyprland.lua — root для этого не нужен.
# Applying to the system needs root; browsing, exporting and live session changes
# do not. Inside Hyprland the keymap is applied through hyprctl and saved to
# ~/.config/hypr/hyprland.conf or hyprland.lua, which needs no root either.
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
  "Diagnose keyboard"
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
        act_diag)     [[ "${ru}" == "ru" ]] && printf 'Диагностика клавиатуры' || printf 'Diagnose keyboard' ;;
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
        st_hypr_user) [[ "${ru}" == "ru" ]] && printf 'Hyprland: сохранение в ваш конфиг, root не нужен →' || printf 'Hyprland: saves to your own config, no root needed →' ;;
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
        6) wiz::tr act_diag ;;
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
DIAGNOSE=0
WIZ_HYPR=0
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
    wiz::detect_session
    local cur layout model variant options loc
    # Defensive: lib/system/keyboard and lib/system/locale must be loaded
    # for these calls to work. If they aren't, the example was likely
    # invoked through `bash` or `sh` directly, not `./bs` — the
    # `load "lib/system/keyboard"` / `load "lib/system/locale"` lines at
    # the top of this file never ran, so the functions are undefined and
    # the shell would print `command not found` on the call below. Report
    # a clear bilingual error instead; do not silently fall back to
    # defaults (a silent fallback masks the real cause and surprises the
    # user later in `wiz::apply_cli_overrides`).
    # Защита: lib/system/keyboard и lib/system/locale должны быть загружены.
    # Если нет — пример скорее всего запущен через `bash` или `sh`, а не
    # через `./bs`: `load` в начале файла не отработал, функций нет, и
    # ниже bash выдал бы `command not found`. Сообщаем понятную двуязычную
    # ошибку; не подставляем дефолты молча (тихий fallback маскирует
    # причину и позже удивит в `wiz::apply_cli_overrides`).
    if ! command -v system::keyboard::current >/dev/null 2>&1; then
        printf 'locale_wizard: lib/system/keyboard is not loaded — run via ./bs, not bash or sh\n' >&2
        printf 'locale_wizard: lib/system/keyboard не загружен — запускайте через ./bs, а не через bash или sh\n' >&2
        return 1
    fi
    if ! command -v system::locale::current >/dev/null 2>&1; then
        printf 'locale_wizard: lib/system/locale is not loaded — run via ./bs, not bash or sh\n' >&2
        printf 'locale_wizard: lib/system/locale не загружен — запускайте через ./bs, а не через bash или sh\n' >&2
        return 1
    fi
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
#
# Per-frame fork cache. The draw path runs on every keypress; calling
# `$(tui::style …)`, `$(wiz::tr …)` or `$(wiz::kb_display …)` inside it forks
# ~20 processes per frame (≈550 ms on this box). Values below are rebuilt only
# when the state actually changes / Кэш кадра. Путь отрисовки работает на каждое
# нажатие; вызовы `$(...)` внутри него порождают ~20 процессов за кадр
# (~550 мс). Значения пересчитываются только при изменении состояния.
declare -A WIZ_LABELS=()
declare -A WIZ_STYLES=()
declare -a WIZ_SECTION_LABELS=()
declare -a WIZ_FIELD_LABELS=()
declare -a WIZ_REVIEW_LABELS=()
declare -a WIZ_KB_VALUES=()
WIZ_HINT=""
WIZ_TOGGLE_CACHE=""
WIZ_CACHE_KEY=""
WIZ_CACHE_KEY_STATIC=""
WIZ_CACHE_KEY_VALUES=""

# Build cached strings once per state change / Пересобрать строки только при смене состояния
#
# Two cache generations, not one. Labels and styles depend on the UI language
# only, keyboard values on the keymap only. The old single key included LAYOUT
# and OPTIONS, so picking a layout rebuilt ~103 strings through command
# substitutions (~0.5 s on the reference box) although not one label had changed
# / Два поколения кеша, а не одно. Подписи и стили зависят только от языка
# интерфейса, значения — только от раскладки. Старый общий ключ включал LAYOUT и
# OPTIONS, поэтому выбор раскладки пересобирал ~103 строки через подстановки
# команд (~0,5 с на эталонной машине), хотя не изменилась ни одна подпись
wiz::draw_refresh() {
    local key
    local -r sk="${WIZ_LANG}|${KEYBOARD_ONLY}|${#SECTIONS[@]}"
    if [[ "${sk}" != "${WIZ_CACHE_KEY_STATIC}" ]]; then
        WIZ_CACHE_KEY_STATIC="${sk}"
        wiz::draw_refresh_static
    fi
    local -r vk="${LAYOUT}|${MODEL}|${VARIANT}|${OPTIONS}"
    if [[ "${vk}" != "${WIZ_CACHE_KEY_VALUES}" ]]; then
        WIZ_CACHE_KEY_VALUES="${vk}"
        WIZ_TOGGLE_CACHE="$(wiz::toggle_label "$(wiz::toggle_id)")"
        wiz::draw_refresh_values
    fi
    return 0
}

# Static part: translations, section labels, styles / Статическая часть:
# переводы, подписи разделов, стили
wiz::draw_refresh_static() {
    local key
    for key in steps sec_locale sec_encoding sec_keyboard sec_review title_review \
               f_layouts f_model f_variant f_toggle f_options f_preset kb_hints \
               rv_locale rv_layouts rv_model rv_variant rv_switch rv_options \
               act_all act_all_kb act_now act_persist act_save act_load act_verify act_diag \
               pk_layouts pk_model pk_variant pk_toggle pk_options pk_preset \
               none other filter nothing empty in_base in_encoding in_layout \
               in_layouts in_model in_variant in_options st_notroot st_locale_root \
               st_locale_saved st_relogin st_saving_root st_kb_applied st_keep_one \
               st_preset st_loaded st_saved st_nowrite st_nomkdir st_noprofile \
               st_badprofile st_reloaded st_live st_locale_fail st_kb_fail \
               st_enc_bad st_not_utf8 st_hypr_user hint_main hint_kb hint_review small1 small2 \
               small3 quit; do
        WIZ_LABELS["${key}"]="$(wiz::tr "${key}")"
    done
    local i
    for (( i = 0; i < ${#SECTIONS[@]}; i++ )); do
        WIZ_SECTION_LABELS[i]="$(wiz::tr "sec_${SECTIONS[${i}],,}")"
    done
    for (( i = 0; i < ${#KBFIELDS[@]}; i++ )); do
        WIZ_FIELD_LABELS[i]="$(wiz::field_label "${KBFIELDS[${i}]}")"
    done
    for (( i = 0; i < ${#REVIEW_ACTIONS[@]}; i++ )); do
        WIZ_REVIEW_LABELS[i]="$(wiz::review_label "${i}")"
    done
    # Styles (static, computed once) / Стили (статичные, вычисляются один раз)
    WIZ_STYLES[title]="$(tui::style bold bg_blue white)"
    WIZ_STYLES[sidebar]="$(tui::style bold magenta)"
    WIZ_STYLES[sbox]="$(tui::style bold cyan)"
    WIZ_STYLES[gbox]="$(tui::style bold green)"
    WIZ_STYLES[sel_cyan]="$(tui::style bold reverse cyan)"
    WIZ_STYLES[sel_green]="$(tui::style bold reverse green)"
    WIZ_STYLES[sel_white]="$(tui::style bold reverse white)"
    WIZ_STYLES[bold]="$(tui::style bold)"
    WIZ_STYLES[dim]="$(tui::style dim)"
    WIZ_STYLES[red]="$(tui::style bold red)"
    WIZ_STYLES[status]="$(tui::style bg_black white)"
    return 0
}

# Build the six keyboard field values without subshells / Собрать шесть значений
# клавиатурных полей без подоболочек
wiz::draw_refresh_values() {
    WIZ_KB_VALUES[0]="${LAYOUT}"
    WIZ_KB_VALUES[1]="${MODEL:-default}"
    WIZ_KB_VALUES[2]="${VARIANT:-${WIZ_LABELS[none]}}"
    WIZ_KB_VALUES[3]="${WIZ_TOGGLE_CACHE}"
    WIZ_KB_VALUES[4]="${OPTIONS:-${WIZ_LABELS[none]}}"
    WIZ_KB_VALUES[5]="press Enter"
    return 0
}

wiz::draw_sidebar() {
    local -i i
    tui::box 2 1 20 7 "${WIZ_LABELS[steps]}" "${WIZ_STYLES[sidebar]}"
    for (( i = 0; i < ${#SECTIONS[@]}; i++ )); do
        if (( i == SECTION )); then
            tui::put $(( 3 + i )) 3 "▸ ${WIZ_SECTION_LABELS[${i}]}" "${WIZ_STYLES[sel_white]}"
        else
            tui::put $(( 3 + i )) 3 "  ${WIZ_SECTION_LABELS[${i}]}" ""
        fi
    done
}

wiz::draw_list_box() {
    local -r title="$1"
    local -n vals="$2"
    local -n sel="$3"
    local -i i total=${#vals[@]} h=${WIZ_BOX_H}
    tui::box 2 23 "${WIZ_RIGHT}" "${h}" "${title}" "${WIZ_STYLES[sbox]}"
    if (( total == 0 )); then
        tui::put 4 25 "${WIZ_LABELS[empty]}" "${WIZ_STYLES[dim]}"
        return 0
    fi
    local -i vis=$(( h - 2 )) offset=0 idx tw=${WIZ_TEXT}
    (( vis < 1 )) && vis=1
    (( sel >= offset + vis )) && offset=$(( sel - vis + 1 ))
    for (( i = 0; i < vis; i++ )); do
        idx=$(( offset + i ))
        (( idx >= total )) && break
        local line="${vals[${idx}]}"
        if [[ "${line}" == "Other…" ]]; then line="${WIZ_LABELS[other]}"; fi
        if (( idx == sel )); then
            tui::put $(( 3 + i )) 25 "▸ ${line:0:tw}" "${WIZ_STYLES[sel_cyan]}"
        else
            tui::put $(( 3 + i )) 25 "  ${line:0:tw}" ""
        fi
    done
    return 0
}

wiz::draw_locale() {
    wiz::draw_list_box "${WIZ_LABELS[sec_locale]} (${BASE}.${ENCODING})" "BASE_LOCALES" "SEL"
}

wiz::draw_encoding() {
    wiz::draw_list_box "${WIZ_LABELS[sec_encoding]}" "ENCODINGS" "SEL"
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
    tui::box 2 23 "${WIZ_RIGHT}" "${h}" "${WIZ_LABELS[sec_keyboard]}" "${WIZ_STYLES[sbox]}"
    local -i total=${#KBFIELDS[@]} tw=${WIZ_TEXT}
    local label
    for (( i = 0; i < total; i++ )); do
        label="${WIZ_FIELD_LABELS[${i}]}: ${WIZ_KB_VALUES[${i}]}"
        if (( i == SEL )); then
            tui::put $(( 3 + i )) 25 "▸ ${label:0:tw}" "${WIZ_STYLES[sel_cyan]}"
        else
            tui::put $(( 3 + i )) 25 "  ${label:0:tw}" ""
        fi
    done
    tui::put $(( 3 + total + 1 )) 25 "${WIZ_LABELS[kb_hints]}" "${WIZ_STYLES[dim]}"
}

wiz::draw_review() {
    local -i i row=3 h=${WIZ_BOX_H} tw=${WIZ_TEXT}
    local s
    tui::box 2 23 "${WIZ_RIGHT}" "${h}" "${WIZ_LABELS[title_review]}" "${WIZ_STYLES[gbox]}"
    s="${WIZ_LABELS[rv_locale]} ${BASE}.${ENCODING}"; tui::put "${row}" 25 "${s:0:tw}" "${WIZ_STYLES[bold]}"; row=$(( row + 1 ))
    s="${WIZ_LABELS[rv_layouts]} ${LAYOUT}"; tui::put "${row}" 25 "${s:0:tw}" "${WIZ_STYLES[bold]}"; row=$(( row + 1 ))
    s="${WIZ_LABELS[rv_model]} ${MODEL}"; tui::put "${row}" 25 "${s:0:tw}" "${WIZ_STYLES[bold]}"; row=$(( row + 1 ))
    s="${WIZ_LABELS[rv_variant]} ${VARIANT:-${WIZ_LABELS[none]}}"; tui::put "${row}" 25 "${s:0:tw}" "${WIZ_STYLES[bold]}"; row=$(( row + 1 ))
    s="${WIZ_LABELS[rv_switch]} ${WIZ_TOGGLE_CACHE}"; tui::put "${row}" 25 "${s:0:tw}" "${WIZ_STYLES[bold]}"; row=$(( row + 1 ))
    s="${WIZ_LABELS[rv_options]} ${OPTIONS:-${WIZ_LABELS[none]}}"; tui::put "${row}" 25 "${s:0:tw}" "${WIZ_STYLES[bold]}"; row=$(( row + 1 ))
    row=$(( row + 1 ))

    local -i vis=$(( h - row + 1 ))
    (( vis < 1 )) && vis=1
    local -i offset=0 idx
    (( SEL >= offset + vis )) && offset=$(( SEL - vis + 1 ))
    for (( i = 0; i < vis; i++ )); do
        idx=$(( offset + i ))
        (( idx >= ${#REVIEW_ACTIONS[@]} )) && break
        local al="${WIZ_REVIEW_LABELS[${idx}]}"
        if (( idx == SEL )); then
            tui::put $(( row + i )) 25 "▸ ${al:0:tw}" "${WIZ_STYLES[sel_green]}"
        else
            tui::put $(( row + i )) 25 "  ${al:0:tw}" ""
        fi
    done
    return 0
}

wiz::draw_frame() {
    wiz::draw_refresh
    if (( TUI_COLS < 64 || TUI_LINES < 16 )); then
        tui::titlebar "  BS Locale Wizard" "${WIZ_STYLES[title]}"
        tui::put 3 2 "${WIZ_LABELS[small1]}" "${WIZ_STYLES[red]}"
        tui::put 4 2 "${WIZ_LABELS[small2]} ${TUI_COLS}x${TUI_LINES}" "${WIZ_STYLES[dim]}"
        tui::put 5 2 "${WIZ_LABELS[small3]}" "${WIZ_STYLES[dim]}"
        tui::statusbar "  ${WIZ_LABELS[quit]}" "${WIZ_STYLES[status]}"
        return 0
    fi
    tui::titlebar "  BS Locale Wizard • ${TUI_COLS}x${TUI_LINES}" "${WIZ_STYLES[title]}"
    wiz::metrics
    wiz::draw_sidebar
    case "${SECTIONS[${SECTION}]}" in
        Locale)   wiz::draw_locale ;;
        Encoding) wiz::draw_encoding ;;
        Keyboard) wiz::draw_keyboard ;;
        Review)   wiz::draw_review ;;
    esac
    if [[ -n "${STATUS_MSG}" ]]; then
        tui::statusbar "  ${STATUS_MSG}" "${WIZ_STYLES[status]}"
    else
        case "${SECTIONS[${SECTION}]}" in
            Keyboard) WIZ_HINT="${WIZ_LABELS[hint_kb]}" ;;
            Review)   WIZ_HINT="${WIZ_LABELS[hint_review]}" ;;
            *)        WIZ_HINT="${WIZ_LABELS[hint_main]}" ;;
        esac
        tui::statusbar "  ${WIZ_HINT}" "${WIZ_STYLES[status]}"
    fi
}

wiz::draw_input() {
    local -i w=$(( TUI_COLS - 8 )) h=5
    (( w > 56 )) && w=56
    (( w < 20 )) && w=20
    tui::center "${w}" "${h}"
    local -i bx="${TUI_CENTER_X}" by="${TUI_CENTER_Y}"
    tui::box "${by}" "${bx}" "${w}" "${h}" "${INPUT_LABEL}" "${WIZ_STYLES[sbox]}"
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
    tui::box "${by}" "${bx}" "${w}" "${h}" "${PICKER_TITLE}" "${WIZ_STYLES[sbox]}"
    tui::put $(( by + 1 )) $(( bx + 2 )) "${WIZ_LABELS[filter]} ${PICKER_FILTER}▏" "${WIZ_STYLES[dim]}"
    local -i vis=$(( h - 3 )) offset=0 idx
    (( vis < 1 )) && vis=1
    (( PICKER_SEL >= offset + vis )) && offset=$(( PICKER_SEL - vis + 1 ))
    if (( ${#PICKER_VALS[@]} == 0 )); then
        tui::put $(( by + 2 )) $(( bx + 2 )) "  ${WIZ_LABELS[nothing]}" "${WIZ_STYLES[dim]}"
        return 0
    fi
    for (( i = 0; i < vis; i++ )); do
        idx=$(( offset + i ))
        (( idx >= ${#PICKER_VALS[@]} )) && break
        local mark="  " line="${PICKER_VALS[${idx}]}"
        case "${line}" in
            "Other…") line="${WIZ_LABELS[other]}" ;;
            "(none)") line="${WIZ_LABELS[none]}" ;;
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
            tui::put $(( by + 2 + i )) $(( bx + 2 )) "▸ ${line:0:$(( w - 6 ))}" "${WIZ_STYLES[sel_cyan]}"
        else
            tui::put $(( by + 2 + i )) $(( bx + 2 )) "  ${line:0:$(( w - 6 ))}" ""
        fi
    done
    return 0
}

# Diagnostics / Диагностика

wiz::detect_session() {
    WIZ_HYPR=0
    case "${XDG_CURRENT_DESKTOP:-}" in
        *[Hh]yprland*) WIZ_HYPR=1 ;;
    esac
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && WIZ_HYPR=1
    return 0
}

wiz::diag_session() {
    printf '  XDG_SESSION_TYPE:            %s\n' "${XDG_SESSION_TYPE:-(unset)}"
    printf '  XDG_CURRENT_DESKTOP:         %s\n' "${XDG_CURRENT_DESKTOP:-(unset)}"
    printf '  WAYLAND_DISPLAY:             %s\n' "${WAYLAND_DISPLAY:-(unset)}"
    printf '  DISPLAY:                     %s\n' "${DISPLAY:-(unset)}"
    printf '  HYPRLAND_INSTANCE_SIGNATURE: %s\n' "${HYPRLAND_INSTANCE_SIGNATURE:-(unset)}"
    printf '  compositor:                  %s\n' "$([[ "${WIZ_HYPR}" -eq 1 ]] && printf 'Hyprland (Wayland)' || printf 'not Hyprland')"
}

wiz::diag_current() {
    if utils::has localectl; then
        printf '  localectl status:\n'
        utils::attempt localectl status | sed 's/^/    /'
    else
        printf '  localectl: not installed / не установлен\n'
    fi
    if utils::has setxkbmap; then
        printf '  setxkbmap -query (X11 only / только X11):\n'
        utils::attempt setxkbmap -query | sed 's/^/    /'
    else
        printf '  setxkbmap: not installed / не установлен\n'
    fi
}

wiz::diag_hyprland() {
    local target=""
    target="$(wiz::hypr_target)" || target=""
    if [[ -n "${target}" ]]; then
        printf '  writable config / конфиг на запись: %s\n' "${target}"
    else
        printf '  no writable hyprland.conf/hyprland.lua found / конфиг не найден\n'
    fi
    if ! utils::has hyprctl; then
        printf '  hyprctl: not installed — cannot read the live Hyprland config\n'
        return 0
    fi
    if (( WIZ_HYPR == 0 )); then
        printf '  not in a Hyprland session — live hyprctl options are unavailable\n'
        printf '  не в сессии Hyprland — живые опции hyprctl недоступны\n'
        return 0
    fi
    local opt v
    for opt in kb_layout kb_variant kb_model kb_options; do
        v="$(utils::attempt hyprctl getoption "input:${opt}" | head -1)"
        printf '  input:%-12s = %s\n' "${opt}" "${v:-(unset)}"
    done
    printf '  keyboards known to Hyprland / клавиатуры, видимые Hyprland:\n'
    local found=0
    while IFS= read -r line; do
        case "${line,,}" in
            *keyboard*|*keychron*) printf '    %s\n' "${line}"; found=1 ;;
        esac
    done < <(utils::attempt hyprctl devices)
    (( found )) || printf '    (none / нет)\n'
}

wiz::diag_devices() {
    local -r file="/proc/bus/input/devices"
    if [[ ! -r "${file}" ]]; then
        printf '  %s is not readable / недоступен\n' "${file}"
        return 0
    fi
    local line name="" vendor="" product="" handlers="" found=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        case "${line}" in
            N:*) name="${line#N: Name=\"}"; name="${name%\"}" ;;
            I:*) vendor="${line#*Vendor=}"; vendor="${vendor%% *}"
                 product="${line#*Product=}"; product="${product%% *}" ;;
            H:*) handlers="${line#H: Handlers=}" ;;
            '')
                if [[ -n "${name}" ]]; then
                    case "${name,,}" in
                        *keyboard*|*keychron*|*keybd*)
                            printf '    %-42s VID=%s PID=%s [%s]\n' "${name}" "${vendor}" "${product}" "${handlers}"
                            found=1 ;;
                    esac
                fi
                name=""; vendor=""; product=""; handlers=""
                ;;
        esac
    done < "${file}"
    if [[ -n "${name}" ]]; then
        case "${name,,}" in
            *keyboard*|*keychron*|*keybd*)
                printf '    %-42s VID=%s PID=%s [%s]\n' "${name}" "${vendor}" "${product}" "${handlers}"
                found=1 ;;
        esac
    fi
    (( found )) || printf '    (no keyboard-like device found / клавиатура не найдена)\n'
    printf '  note: Keychron Mac mode reports VID=05ac (Apple) and swaps Ctrl/Super;\n'
    printf '        Windows mode usually reports VID=1ea7 or 258a.\n'
}

wiz::diag_tools() {
    local tool
    for tool in localectl setxkbmap loadkeys hyprctl xkbcli evtest xinput \
                locale locale-gen localedef; do
        printf '  %-12s %s\n' "${tool}" "$(utils::has "${tool}" && printf 'yes' || printf 'no')"
    done
    printf '  ru_RU.UTF-8  %s\n' "$(system::locale::available 'ru_RU.UTF-8' && printf 'generated' || printf 'NOT generated')"
}

wiz::diag_recommend() {
    printf '  Hyprland ignores localectl and setxkbmap: it reads ~/.config/hypr/hyprland.conf\n'
    printf '  Hyprland не использует localectl/setxkbmap: он читает hyprland.conf\n'
    local target=""
    target="$(wiz::hypr_target)" || target=""
    if [[ -n "${target}" ]]; then
        printf '  Config used for saving / файл для сохранения: %s\n' "${target}"
        case "${target}" in
            *.lua)
                printf '  Lua parser: live apply goes through hyprctl eval, keyword refuses it\n'
                printf '  Lua-парсер: живая смена идёт через hyprctl eval, keyword отказывается\n'
                printf '    hyprctl eval '\''hl.config({ input = { kb_layout = "%s", kb_options = "%s" } })'\''\n' \
                    "${LAYOUT}" "${OPTIONS}"
                ;;
        esac
        printf '  Apply + save / применить и сохранить:\n'
        printf '    bs examples/locale_wizard.sh --layout %s --options "%s" --apply\n\n' \
            "${LAYOUT}" "${OPTIONS}"
    fi
    printf '\n'
    printf '  input {\n'
    printf '      kb_layout = %s\n' "${LAYOUT}"
    printf '      kb_variant = %s\n' "${VARIANT}"
    printf '      kb_model = %s\n' "${MODEL}"
    printf '      kb_options = %s\n' "${OPTIONS}"
    printf '  }\n\n'
    if [[ "${target}" == *.lua ]]; then
        printf '  Live now (legacy hyprland.conf only — Lua uses the eval above):\n'
        printf '  Живая смена (только legacy hyprland.conf — Lua использует eval выше):\n'
    else
        printf '  Live now / прямо сейчас:\n'
    fi
    printf '    hyprctl keyword input:kb_layout "%s"\n' "${LAYOUT}"
    printf '    hyprctl keyword input:kb_variant "%s"\n' "${VARIANT}"
    printf '    hyprctl keyword input:kb_model "%s"\n' "${MODEL}"
    printf '    hyprctl keyword input:kb_options "%s"\n' "${OPTIONS}"
    printf '\n  For one Keychron device (use the exact name from above):\n'
    printf '  Для одного Keychron (возьмите точное имя из списка выше):\n'
    printf '    device {\n'
    printf '      name = "Keychron Keychron K2"\n'
    printf '      kb_layout = %s\n' "${LAYOUT}"
    printf '      kb_options = %s\n' "${OPTIONS}"
    printf '    }\n'
    printf '\n  If Ctrl/Super are swapped: add ctrl:swapcaps to kb_options\n'
    printf '  Если поменялись Ctrl/Super: добавьте ctrl:swapcaps в kb_options\n'
}

wiz::diag_tier() {
    printf '  shell:       bash4 (local -n, ${v,,}, declare -A)\n'
    printf '  host:        zsh via bs; lib code runs in bash after the trampoline\n'
    printf '  backend:     x11 (setxkbmap), wayland (compositor config)\n'
    printf '  compositor:  hyprland (hyprctl + hyprland.conf)\n'
    printf '  lookup:      shell/bash4 · host/zsh · backend/x11 · backend/wayland · compositor/hyprland\n'
}

wiz::diagnose() {
    wiz::detect_session
    printf '\n╭──────────────────────────────────────────────────────────────╮\n'
    printf '│ Keyboard diagnostics / Диагностика клавиатуры              │\n'
    printf '╰──────────────────────────────────────────────────────────────╯\n\n'
    printf 'Tier / Ярус\n'; wiz::diag_tier; printf '\n'
    printf 'Session / Сессия\n'; wiz::diag_session; printf '\n'
    printf 'Current keymap / Текущая раскладка\n'; wiz::diag_current; printf '\n'
    printf 'Hyprland settings / Настройки Hyprland\n'; wiz::diag_hyprland; printf '\n'
    printf 'Physical keyboards / Физические клавиатуры\n'; wiz::diag_devices; printf '\n'
    printf 'Tools / Утилиты\n'; wiz::diag_tools; printf '\n'
    printf 'Recommended config / Рекомендуемый конфиг\n'; wiz::diag_recommend
    printf '\n'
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

# Writable Hyprland config, if there is one / Конфиг Hyprland, доступный на запись.
# Saving there needs no root, unlike localectl / Сохранение туда root не требует,
# в отличие от localectl
wiz::hypr_target() {
    command -v system::keyboard::hyprland::config_file >/dev/null 2>&1 || return 1
    local file=""
    file="$(system::keyboard::hyprland::config_file)" || return 1
    [[ -n "${file}" && -w "${file}" ]] || return 1
    printf '%s' "${file}"
    return 0
}

# Persisting needs root only when there is no user-owned Hyprland config to
# write / Сохранение требует root, только когда нет пользовательского конфига
# Hyprland, куда можно записать
wiz::apply_needs_root() {
    (( EUID == 0 )) && return 1
    wiz::hypr_target >/dev/null && return 1
    return 0
}

wiz::do_apply() {
    local -r mode="$1"
    if [[ "${mode}" != "now" ]] && wiz::apply_needs_root; then
        STATUS_MSG="$(wiz::tr st_saving_root)"
        return 1
    fi
    local out
    if out="$(system::keyboard::apply "${LAYOUT}" "${MODEL}" "${VARIANT}" "${OPTIONS}" "${mode}" 2>&1)"; then
        STATUS_MSG="$(wiz::tr st_kb_applied) (${mode}): ${LAYOUT} · ${MODEL}"
        if [[ "${mode}" != "now" ]]; then
            local target=""
            target="$(wiz::hypr_target)" || target=""
            if [[ -n "${target}" ]]; then
                STATUS_MSG="${STATUS_MSG} → ${target}"
            elif (( WIZ_HYPR )); then
                STATUS_MSG="${STATUS_MSG} — see --diagnose"
            fi
        fi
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
        6) tui::quit; wiz::diagnose; exit 0 ;;
    esac
    return 0
}

# CLI / Командная строка

wiz::usage() {
    cat <<'EOF'
Usage / Использование: locale_wizard.sh [options]

  TUI (no flags / без флагов) — full wizard.

  --keyboard               keyboard step only / только клавиатура
  --diagnose, -d           full keyboard/Hyprland diagnostics / диагностика
  --layout LIST            layouts, comma-separated / раскладки через запятую: us,ru
  --model MODEL            pc105, pc104, … / модель
  --variant VARIANT        dvorak, colemak, … / вариант
  --options OPTS           raw XKB options / опции XKB
  --toggle KEY             alt_shift | ctrl_shift | win_space | caps | none
  --apply                  apply now and save / применить и сохранить
  --apply-now              this session only / только эта сессия
  --persist                save for reboot only / только на перезагрузку
                           (Hyprland: writes ~/.config/hypr/hyprland.conf or
                            hyprland.lua, no root needed / без root)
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
            --diagnose|-d) DIAGNOSE=1 ;;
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
    # Hyprland ignores the commands above: show what actually reaches it /
    # Hyprland игнорирует команды выше: показываем то, что реально до него доходит
    local target=""
    target="$(wiz::hypr_target)" || target=""
    if [[ -n "${target}" ]]; then
        case "${target}" in
            *.lua)
                printf '# %s (Lua parser / Lua-парсер)\n' "${target}"
                printf 'hl.config({ input = { kb_layout = "%s", kb_model = "%s", kb_variant = "%s", kb_options = "%s" } })\n' \
                    "${LAYOUT}" "${MODEL}" "${VARIANT}" "${OPTIONS}"
                printf 'hyprctl eval '\''hl.config({ input = { kb_layout = "%s", kb_variant = "%s", kb_options = "%s" } })'\''\n' \
                    "${LAYOUT}" "${VARIANT}" "${OPTIONS}"
                ;;
            *)
                printf '# %s\n' "${target}"
                printf 'input {\n    kb_layout = %s\n    kb_model = %s\n    kb_variant = %s\n    kb_options = %s\n}\n' \
                    "${LAYOUT}" "${MODEL}" "${VARIANT}" "${OPTIONS}"
                printf 'hyprctl keyword input:kb_layout "%s"\n' "${LAYOUT}"
                printf 'hyprctl keyword input:kb_options "%s"\n' "${OPTIONS}"
                ;;
        esac
    fi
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
        if [[ "${APPLY_MODE}" != "now" ]] && wiz::apply_needs_root; then
            printf 'locale_wizard: applying/saving needs root, run with sudo\n' >&2
            printf 'locale_wizard: without root only a writable Hyprland config can be saved\n' >&2
            return 1
        fi
        system::keyboard::apply "${LAYOUT}" "${MODEL}" "${VARIANT}" "${OPTIONS}" "${APPLY_MODE}" || rc=1
        if [[ "${APPLY_MODE}" != "now" ]]; then
            local target=""
            target="$(wiz::hypr_target)" || target=""
            if [[ -n "${target}" ]]; then
                printf 'Hyprland: saved to %s / сохранено в %s\n' "${target}" "${target}"
            elif (( WIZ_HYPR )); then
                printf "note: no writable Hyprland config found — run --diagnose\n" >&2
                printf "примечание: конфиг Hyprland не найден — запустите --diagnose\n" >&2
            fi
        fi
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
        d|D|в|В) tui::quit; wiz::diagnose; exit 0 ;;
        LEFT)
            if (( SECTION > 0 )); then SECTION=$(( SECTION - 1 )); SEL=0; fi ;;
        RIGHT|TAB)
            if (( SECTION < ${#SECTIONS[@]} - 1 )); then SECTION=$(( SECTION + 1 )); SEL=0; fi ;;
        UP|k|K|ц|Ц)
            if (( SEL > 0 )); then SEL=$(( SEL - 1 )); fi ;;
        DOWN|j|J|о|О)
            # No $(wiz::sec_len): two forks per Down key / Без $(wiz::sec_len):
            # два форка на каждое нажатие Down
            case "${SECTIONS[${SECTION}]}" in
                Locale)   m=${#BASE_LOCALES[@]} ;;
                Encoding) m=${#ENCODINGS[@]} ;;
                Keyboard) m=${#KBFIELDS[@]} ;;
                Review)   m=${#REVIEW_ACTIONS[@]} ;;
                *)        m=1 ;;
            esac
            if (( SEL < m - 1 )); then SEL=$(( SEL + 1 )); fi ;;
        ENTER)
            case "${SECTIONS[${SECTION}]}" in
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
            case "${SECTIONS[${SECTION}]}" in
                Locale)   wiz::open_input "$(wiz::tr in_base)" base ;;
                Encoding) wiz::open_input "$(wiz::tr in_encoding)" encoding ;;
                Keyboard) wiz::kb_custom_row "${SEL}" ;;
            esac ;;
        s|S|ы|Ы)
            if [[ "${SECTIONS[${SECTION}]}" == "Keyboard" ]]; then
                wiz::profile_save || true
            fi ;;
        r|R|к|К)
            if [[ "${SECTIONS[${SECTION}]}" == "Keyboard" ]]; then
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
        local target=""
        target="$(wiz::hypr_target)" || target=""
        if [[ -n "${target}" ]]; then
            STATUS_MSG="$(wiz::tr st_hypr_user) ${target}"
        else
            STATUS_MSG="$(wiz::tr st_notroot)"
        fi
    fi

    local running=1
    while (( running )); do
        tui::handle_resize
        tui::buf::clear
        wiz::draw_frame
        tui::modal::draw_all
        tui::render
        tui::key_read
        if [[ "${TUI_KEY}" == "EOF" ]]; then
            running=0
            continue
        fi

        case "${TUI_MODAL_TOP}" in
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

    if (( DIAGNOSE )); then
        wiz::diagnose
        return 0
    fi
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
