#!/usr/bin/env bs
# shellcheck shell=bash
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], arithmetic command (( )), local/declare flags, process substitution / needs bash constructs: double-bracket [[ ]], arithmetic command (( )), local/declare flags, process substitution
# keyboard.sh — Keyboard layout configuration for system setup / Конфигурация раскладки
# клавиатуры для настройки системы
# @depends core/const, core/logger, core/utils

# Source Guard / Защита от повторной загрузки
bs::guard "SYSTEM_KEYBOARD" || return 0

# Зависимости / Dependencies
bs::source_relative "../../core/const.sh" "../../core/logger.sh" "../../core/utils.sh"

# @description Read the current keymap fields in one pass: one localectl call, then
# setxkbmap -query as a fallback / Прочитать текущие поля раскладки за один проход:
# один вызов localectl, затем setxkbmap -query как запасной вариант
# @stdout One line: layout|model|variant|options. Pipe-separated, not tab-separated:
# `read` merges empty tab fields and shifts columns / Одна строка:
# layout|model|variant|options. Разделитель `|`, а не таб: `read` склеивает пустые
# поля-табы и сдвигает колонки
system::keyboard::current() {
    local layout="" model="" variant="" options="" line key val

    # In a Hyprland session localectl/setxkbmap describe X11, not the keys the
    # compositor actually uses, so the live compositor values win / В сессии
    # Hyprland localectl/setxkbmap описывают X11, а не реальные клавиши
    # композитора, поэтому живые значения композитора важнее
    if system::keyboard::hyprland::session; then
        local hypr=""
        hypr="$(system::keyboard::hyprland::current)" || hypr=""
        if [[ -n "${hypr%%|*}" ]]; then
            printf '%s\n' "${hypr}"
            return 0
        fi
    fi

    if utils::has localectl; then
        while IFS= read -r line; do
            key="${line%%:*}"
            key="${key//[[:space:]]/}"
            val="${line#*:}"
            val="${val#"${val%%[![:space:]]*}"}"
            [[ "${val}" == "n/a" ]] && val=""
            case "${key}" in
                X11Layout)  layout="${val}" ;;
                X11Model)   model="${val}" ;;
                X11Variant) variant="${val}" ;;
                X11Options) options="${val}" ;;
            esac
        done < <(utils::attempt localectl status)
    fi

    if is::empty "${layout}" && utils::has setxkbmap; then
        while IFS= read -r line; do
            key="${line%%:*}"
            val="${line#*:}"
            val="${val#"${val%%[![:space:]]*}"}"
            case "${key}" in
                layout)  layout="${val}" ;;
                model)   model="${val}" ;;
                variant) variant="${val}" ;;
                options) options="${val}" ;;
            esac
        done < <(utils::attempt setxkbmap -query)
    fi

    printf '%s|%s|%s|%s\n' "${layout}" "${model}" "${variant}" "${options}"
}

# @description Apply a complete keymap in one shot. The console keymap accepts a
# single layout, so it gets the first one; X11 gets the whole comma-separated list
# (this is what makes language switching work) / Применить раскладку целиком за один
# проход. Консольная раскладка принимает одну, поэтому получает первую; X11 — весь
# список через запятую (именно это включает переключение языков)
# @param $1 Layouts, comma-separated (e.g. "us,ru")
# @param $2 Model (e.g. "pc105"); empty = system default
# @param $3 Variant; empty = none
# @param $4 Options, comma-separated (e.g. "grp:alt_shift_toggle")
# @param $5 Mode: persist (default, survives reboot) | now (this session) | both
# @return 0 on success, E_ERROR if no tool applied the configuration
# @example
#   system::keyboard::apply "us,ru" "pc105" "" "grp:alt_shift_toggle" both
system::keyboard::apply() {
    local -r layout="${1:-us}" model="${2:-}" variant="${3:-}" options="${4:-}"
    local -r mode="${5:-persist}"
    local -r console="${layout%%,*}"
    local -i did_persist=0 did_now=0
    local -a xkb=(setxkbmap -layout "${layout}")

    if [[ ! "${layout}" =~ ^[A-Za-z0-9_,.@-]+$ ]]; then
        log::warn "Invalid keyboard layout: ${layout}"
        return "${E_ERROR}"
    fi
    case "${mode}" in
        persist|now|both) ;;
        *)
            log::warn "Invalid keyboard apply mode: ${mode} (persist|now|both)"
            return "${E_ERROR}"
            ;;
    esac

    if [[ "${mode}" == "persist" || "${mode}" == "both" ]]; then
        if utils::has localectl; then
            local -i console_ok=0 x11_ok=0
            # The console keymap accepts one layout only, so it gets the first one
            # Консольная раскладка принимает только одну, поэтому получает первую
            if utils::quiet localectl set-keymap "${console}"; then
                console_ok=1
            else
                log::warn "localectl set-keymap ${console} failed"
            fi
            # Try X11 even if the console part failed: they are independent
            # Пробуем X11 даже при сбое консоли: это независимые части
            if utils::quiet localectl set-x11-keymap "${layout}" "${model}" "${variant}" "${options}"; then
                x11_ok=1
            else
                log::warn "localectl set-x11-keymap failed"
            fi
            (( console_ok == 1 || x11_ok == 1 )) && did_persist=1
        fi
        # No localectl (or every localectl call failed): leave did_persist=0 and
        # let the live block below change console and X11 together.
        # Нет localectl (или все его вызовы упали): did_persist=0 — живой блок
        # ниже меняет и консоль, и X11 вместе.
    fi

    local -i do_live=0
    [[ "${mode}" == "now" || "${mode}" == "both" ]] && do_live=1
    # No persistent backend: still apply live so the layout changes in this session
    # Нет постоянного бэкенда: всё равно применяем на сессию, чтобы раскладка сменилась
    [[ "${mode}" == "persist" && "${did_persist}" -eq 0 ]] && do_live=1
    if (( do_live == 1 )); then
        if [[ -n "${model}" ]]; then xkb+=(-model "${model}"); fi
        if [[ -n "${variant}" ]]; then xkb+=(-variant "${variant}"); fi
        if [[ -n "${options}" ]]; then xkb+=(-option "${options}"); fi
        if utils::has setxkbmap && utils::quiet "${xkb[@]}"; then
            did_now=1
        fi
        if utils::has loadkeys && utils::quiet loadkeys "${console}"; then
            did_now=1
        fi
    fi

    # Hyprland has its own backend: neither localectl nor setxkbmap reaches it.
    # The user config needs no root, so this runs even when the system-wide part
    # above failed / У Hyprland свой бэкенд: ни localectl, ни setxkbmap до него не
    # доходят. Пользовательский конфиг не требует root, поэтому это работает даже
    # при неудаче общесистемной части выше
    if [[ "${BS_KEYBOARD_NO_HYPRLAND:-0}" != "1" ]]; then
        if [[ "${mode}" == "persist" || "${mode}" == "both" ]]; then
            local hypr_file=""
            hypr_file="$(system::keyboard::hyprland::config_file)" || hypr_file=""
            if [[ -n "${hypr_file}" ]]; then
                if system::keyboard::hyprland::persist \
                        "${layout}" "${model}" "${variant}" "${options}" "${hypr_file}"; then
                    did_persist=1
                else
                    log::warn "Hyprland: could not save ${hypr_file}"
                fi
            fi
        fi
        if [[ "${mode}" == "now" || "${mode}" == "both" ]]; then
            if system::keyboard::hyprland::session; then
                if system::keyboard::hyprland::live "${layout}" "${model}" "${variant}" "${options}"; then
                    did_now=1
                else
                    log::warn "Hyprland: live apply failed"
                fi
            fi
        fi
    fi

    # Warn about a session-only result only after every backend had its chance:
    # the Hyprland block above can still persist / Предупреждаем о результате
    # «только сессия» после того, как все бэкенды отработали: блок Hyprland выше
    # ещё мог сохранить настройки
    if [[ "${mode}" != "now" ]] && (( did_persist == 0 && did_now == 1 )); then
        log::warn "No persistent keyboard backend: applied for this session only"
    fi

    if (( did_persist == 0 && did_now == 0 )); then
        log::error "No tool applied the keyboard configuration (${layout})"
        return "${E_ERROR}"
    fi
    log::info "Keyboard applied (${mode}): ${layout} ${model} ${variant} ${options}"
    return 0
}

# @description Change one keymap field, keeping the others / Изменить одно поле
# раскладки, сохранив остальные
# @param $1 Field: layout|model|variant|options
# @param $2 New value
system::keyboard::__apply_field() {
    local -r field="${1}" value="${2}"
    local cur layout model variant options
    cur="$(system::keyboard::current)"
    IFS='|' read -r layout model variant options <<< "${cur}"
    case "${field}" in
        layout)  layout="${value}" ;;
        model)   model="${value}" ;;
        variant) variant="${value}" ;;
        options) options="${value}" ;;
        *) return "${E_INVALID}" ;;
    esac
    system::keyboard::apply "${layout:-us}" "${model}" "${variant}" "${options}" persist
}

# @description Set keyboard layout for console and X11 / Установить раскладку клавиатуры
# для консоли и X11
# @param $1 Keyboard layout code or comma-separated list (e.g., "us", "us,ru") / Код
# раскладки или список через запятую (например, "us", "us,ru")
# @example
#   system::keyboard::layout "us,ru"
system::keyboard::layout() {
    local -r layout="${1:-us}"

    if [[ ! "${layout}" =~ ^[A-Za-z0-9_,.@-]+$ ]]; then
        log::warn "Invalid keyboard layout: ${layout}"
        return "${E_ERROR}"
    fi

    system::keyboard::__apply_field layout "${layout}" || return "${E_ERROR}"
    log::info "Keyboard layout set to ${layout}"
}

# @description Set keyboard model / Установить модель клавиатуры
# @param $1 Keyboard model (e.g., "pc105", "pc104") / Модель клавиатуры (например,
# "pc105", "pc104")
# @example
#   system::keyboard::model "pc105"
system::keyboard::model() {
    local -r model="${1:-pc105}"
    system::keyboard::__apply_field model "${model}" || return "${E_ERROR}"
    log::info "Keyboard model set to ${model}"
}

# @description Set keyboard variant / Установить вариант клавиатуры
# @param $1 Keyboard variant (e.g., "dvorak", "colemak") / Вариант клавиатуры (например,
# "dvorak", "colemak")
# @example
#   system::keyboard::variant "dvorak"
system::keyboard::variant() {
    local -r variant="${1:-}"
    system::keyboard::__apply_field variant "${variant}" || return "${E_ERROR}"
    log::info "Keyboard variant set to ${variant}"
}

# @description Set keyboard options / Установить опции клавиатуры
# @param $1 Keyboard options (e.g., "ctrl:swapcaps") / Опции клавиатуры (например,
# "ctrl:swapcaps")
# @example
#   system::keyboard::options "ctrl:swapcaps"
system::keyboard::options() {
    local -r options="${1:-}"
    system::keyboard::__apply_field options "${options}" || return "${E_ERROR}"
    log::info "Keyboard options set to ${options}"
}

# @description Ready-made layout presets with a language-switch key / Готовые наборы
# раскладок с клавишей переключения языка
# @stdout TSV: id<TAB>label<TAB>layout<TAB>variant<TAB>options. Parse via
# `tr '\t' '\037'`: tab merges empty fields / TSV: id<TAB>label<TAB>layout<TAB>variant<TAB>options.
# Разбирать через `tr '\t' '\037'`: таб склеивает пустые поля
system::keyboard::presets() {
    printf '%s\t%s\t%s\t%s\t%s\n' "us_ru_alt"  "en+ru · Alt+Shift" "us,ru" "" "grp:alt_shift_toggle"
    printf '%s\t%s\t%s\t%s\t%s\n' "us_ru_win"  "en+ru · Win+Space" "us,ru" "" "grp:win_space_toggle"
    printf '%s\t%s\t%s\t%s\t%s\n' "us_ru_caps" "en+ru · Caps Lock" "us,ru" "" "grp:caps_toggle"
    printf '%s\t%s\t%s\t%s\t%s\n' "us_de_alt"  "en+de · Alt+Shift" "us,de" "" "grp:alt_shift_toggle"
    printf '%s\t%s\t%s\t%s\t%s\n' "dvorak"     "Dvorak (US)"       "us"    "dvorak" ""
    printf '%s\t%s\t%s\t%s\t%s\n' "colemak"    "Colemak (US)"      "us"    "colemak" ""
}

# ============================================================================
# Hyprland backend / Бэкенд Hyprland
#
# Hyprland ignores localectl and setxkbmap: live keys come from the compositor
# and persistent keys from its own config file / Hyprland не использует
# localectl и setxkbmap: живые клавиши задаёт композитор, а постоянные — его
# собственный конфиг.
#
# Two config syntaxes exist and they need different tools / Существует два
# синтаксиса конфига, и им нужны разные инструменты:
#   hyprland.conf — legacy parser, live apply is `hyprctl keyword input:kb_* …`
#   hyprland.lua  — Lua parser (hl.config), `hyprctl keyword` answers
#                   "keyword can't work with non-legacy parsers. Use eval.",
#                   so live apply is `hyprctl eval 'hl.config({…})'`
# Set BS_KEYBOARD_NO_HYPRLAND=1 to disable this backend (tests, X11-only hosts) /
# BS_KEYBOARD_NO_HYPRLAND=1 отключает бэкенд (тесты, хосты только с X11).
# ============================================================================

# @description True when running inside a Hyprland session with a usable hyprctl /
# Истина внутри сессии Hyprland с рабочим hyprctl
# @return 0 in a Hyprland session, 1 otherwise
system::keyboard::hyprland::session() {
    [[ "${BS_KEYBOARD_NO_HYPRLAND:-0}" == "1" ]] && return 1
    utils::has hyprctl || return 1
    case "${XDG_CURRENT_DESKTOP:-}" in
        *[Hh]yprland*) return 0 ;;
    esac
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && return 0
    return 1
}

# @description Existing Hyprland config file, honouring XDG_CONFIG_HOME /
# Существующий конфиг Hyprland с учётом XDG_CONFIG_HOME
# @stdout Absolute path of hyprland.lua or hyprland.conf
# @return 0 when a config exists, 1 when there is nothing to edit
system::keyboard::hyprland::config_file() {
    [[ "${BS_KEYBOARD_NO_HYPRLAND:-0}" == "1" ]] && return 1
    local -r dir="${XDG_CONFIG_HOME:-${HOME:-}/.config}/hypr"
    [[ -n "${dir}" && -d "${dir}" ]] || return 1
    # The Lua parser wins only when there is no legacy config at all: a host with
    # both files still loads hyprland.conf first / Lua-парсер выбираем, только
    # когда legacy-конфига нет совсем: при наличии обоих файлов первым читается
    # hyprland.conf
    if [[ -f "${dir}/hyprland.conf" ]]; then
        printf '%s\n' "${dir}/hyprland.conf"
        return 0
    fi
    if [[ -f "${dir}/hyprland.lua" ]]; then
        printf '%s\n' "${dir}/hyprland.lua"
        return 0
    fi
    return 1
}

# @private One live input option, without the "str: " prefix / Одна живая опция
# input без префикса "str: "
# @param $1 Option name without the input: prefix (kb_layout, …)
# @stdout Option value, possibly empty
system::keyboard::hyprland::__getoption() {
    local -r opt="$1"
    local line
    line="$(utils::attempt hyprctl getoption "input:${opt}" | head -1)" || return 1
    case "${line}" in
        str:*|int:*|float:*) ;;
        *) return 1 ;;
    esac
    line="${line#*:}"
    printf '%s' "${line#"${line%%[![:space:]]*}"}"
    return 0
}

# @description Read the live compositor keymap / Прочитать живую раскладку композитора
# @stdout One line: layout|model|variant|options
# @return 0 on success, 1 when the values cannot be read
system::keyboard::hyprland::current() {
    system::keyboard::hyprland::session || return 1
    local layout="" model="" variant="" options=""
    layout="$(system::keyboard::hyprland::__getoption kb_layout)" || return 1
    model="$(system::keyboard::hyprland::__getoption kb_model)" || model=""
    variant="$(system::keyboard::hyprland::__getoption kb_variant)" || variant=""
    options="$(system::keyboard::hyprland::__getoption kb_options)" || options=""
    [[ -n "${layout}" ]] || return 1
    printf '%s|%s|%s|%s\n' "${layout}" "${model}" "${variant}" "${options}"
    return 0
}

# @description Apply the keymap to the running compositor / Применить раскладку к
# запущенному композитору. Legacy configs get `hyprctl keyword`, Lua configs get
# `hyprctl eval`, because keyword refuses non-legacy parsers / Legacy-конфиги
# получают `hyprctl keyword`, Lua-конфиги — `hyprctl eval`, так как keyword
# отказывается работать с не-legacy парсерами
# @param $1 Layouts, comma-separated; $2 Model; $3 Variant; $4 Options
# @return 0 when the compositor reports the requested layout back
system::keyboard::hyprland::live() {
    local -r layout="${1:-us}" model="${2:-}" variant="${3:-}" options="${4:-}"
    system::keyboard::hyprland::session || return 1

    local reply=""
    reply="$(utils::attempt hyprctl keyword input:kb_layout "${layout}")"
    if [[ "${reply}" == *"non-legacy parsers"* ]]; then
        # Values go into a Lua string literal: reject quotes and escapes instead
        # of trying to escape them / Значения попадают в строковый литерал Lua:
        # отклоняем кавычки и экранирование вместо попытки их экранировать
        local -r pair="${model}${variant}${options}"
        if [[ ! "${pair}" =~ ^[A-Za-z0-9_,.:@-]*$ ]]; then
            log::warn "Hyprland Lua apply: unsupported characters in model/variant/options"
            return "${E_ERROR}"
        fi
        reply="$(utils::attempt hyprctl eval \
            "hl.config({ input = { kb_layout = \"${layout}\", kb_model = \"${model}\", kb_variant = \"${variant}\", kb_options = \"${options}\" } })")"
        if [[ "${reply}" != *ok* ]]; then
            log::warn "hyprctl eval failed: ${reply}"
            return "${E_ERROR}"
        fi
    else
        local -r names=(kb_model kb_variant kb_options)
        local -r values=("${model}" "${variant}" "${options}")
        local -i i
        for (( i = 0; i < ${#names[@]}; i++ )); do
            reply="$(utils::attempt hyprctl keyword "input:${names[${i}]}" "${values[${i}]}")"
            if [[ "${reply}" != *ok* ]]; then
                log::warn "hyprctl keyword input:${names[${i}]} failed: ${reply}"
                return "${E_ERROR}"
            fi
        done
    fi

    # Read back instead of trusting "ok": a typo'd option name is silent
    # Перечитываем, а не верим "ok": опечатка в имени опции проходит молча
    local now=""
    now="$(system::keyboard::hyprland::__getoption kb_layout)" || now=""
    if [[ "${now}" != "${layout}" ]]; then
        log::warn "Hyprland did not take the layout (got '${now}', wanted '${layout}')"
        return "${E_ERROR}"
    fi
    return 0
}

# @private Rewrite the kb_* keys inside the input block of a Hyprland config /
# Переписать ключи kb_* внутри блока input конфига Hyprland. Only depth 1 of the
# input block is touched, so a nested touchpad/device block survives / Трогается
# только глубина 1 блока input, поэтому вложенные touchpad/device не страдают
# @param $1 Source file; $2 Destination file; $3 lua|conf
# @param $4 Layouts; $5 Model; $6 Variant; $7 Options
system::keyboard::hyprland::__rewrite() {
    local -r src="$1" dst="$2" syntax="$3"
    local -r layout="$4" model="$5" variant="$6" options="$7"
    awk -v syntax="${syntax}" -v layout="${layout}" -v model="${model}" \
        -v variant="${variant}" -v options="${options}" '
        function render(key, value, indent) {
            if (syntax == "lua") {
                return indent key " = \"" value "\","
            }
            return indent key " = " value
        }
        function indent_of(line,    out) {
            out = line
            sub(/[^[:space:]].*$/, "", out)
            return out
        }
        BEGIN {
            depth = 0; inside = 0; done = 0
            seen["kb_layout"] = 0; seen["kb_model"] = 0
            seen["kb_variant"] = 0; seen["kb_options"] = 0
            val["kb_layout"] = layout; val["kb_model"] = model
            val["kb_variant"] = variant; val["kb_options"] = options
            n = split("kb_layout kb_model kb_variant kb_options", order, " ")
        }
        {
            if (!inside) {
                if (!done && $0 ~ /^[[:space:]]*input[[:space:]]*=[[:space:]]*\{/ ||
                    !done && $0 ~ /^[[:space:]]*input[[:space:]]*\{/) {
                    inside = 1
                    depth = gsub(/\{/, "{") - gsub(/\}/, "}")
                    indent = indent_of($0) "    "
                    print
                    next
                }
                print
                next
            }
            # Inside the input block / Внутри блока input
            if (depth == 1 && $0 ~ /^[[:space:]]*kb_(layout|model|variant|options)[[:space:]]*=/) {
                key = $0
                sub(/^[[:space:]]*/, "", key)
                sub(/[[:space:]]*=.*$/, "", key)
                if (key in seen) {
                    print render(key, val[key], indent_of($0))
                    seen[key] = 1
                    next
                }
            }
            opens = gsub(/\{/, "{")
            closes = gsub(/\}/, "}")
            depth += opens - closes
            if (depth <= 0) {
                for (i = 1; i <= n; i++) {
                    if (!seen[order[i]]) {
                        print render(order[i], val[order[i]], indent)
                    }
                }
                inside = 0; done = 1
            }
            print
        }
        END {
            if (!done) {
                if (syntax == "lua") {
                    print "hl.config({"
                    print "    input = {"
                    for (i = 1; i <= n; i++) {
                        print render(order[i], val[order[i]], "        ")
                    }
                    print "    },"
                    print "})"
                } else {
                    print "input {"
                    for (i = 1; i <= n; i++) {
                        print render(order[i], val[order[i]], "    ")
                    }
                    print "}"
                }
            }
        }
    ' "${src}" > "${dst}"
}

# @description Save the keymap into the Hyprland config, with a backup / Сохранить
# раскладку в конфиг Hyprland с резервной копией. Works without root: the config
# belongs to the user / Root не нужен: конфиг принадлежит пользователю
# @param $1 Layouts; $2 Model; $3 Variant; $4 Options
# @param $5 Optional explicit config path; default is the detected one
# @stdout Path of the file that was written
# @return 0 on success, E_ERROR when nothing could be written
system::keyboard::hyprland::persist() {
    local -r layout="${1:-us}" model="${2:-}" variant="${3:-}" options="${4:-}"
    local file="${5:-}"
    if [[ -z "${file}" ]]; then
        file="$(system::keyboard::hyprland::config_file)" || file=""
    fi
    if [[ -z "${file}" ]]; then
        log::warn "Hyprland: no hyprland.conf/hyprland.lua found, nothing to save"
        return "${E_ERROR}"
    fi
    local syntax="conf"
    case "${file}" in
        *.lua) syntax="lua" ;;
    esac
    if [[ ! -f "${file}" ]]; then
        log::warn "Hyprland config is not a regular file: ${file}"
        return "${E_ERROR}"
    fi
    if [[ ! -r "${file}" || ! -w "${file}" ]]; then
        log::warn "Hyprland config is not writable: ${file}"
        return "${E_ERROR}"
    fi
    local -r tmp="${file}.bs-tmp.$$"
    if ! system::keyboard::hyprland::__rewrite "${file}" "${tmp}" "${syntax}" \
            "${layout}" "${model}" "${variant}" "${options}"; then
        rm -f "${tmp}"
        log::warn "Hyprland: failed to render ${file}"
        return "${E_ERROR}"
    fi
    if [[ ! -s "${tmp}" ]]; then
        rm -f "${tmp}"
        log::warn "Hyprland: rendered config is empty, keeping ${file} untouched"
        return "${E_ERROR}"
    fi
    local -r backup="${file}.bs-backup"
    if ! cp -p "${file}" "${backup}"; then
        rm -f "${tmp}"
        log::warn "Hyprland: cannot back up ${file}"
        return "${E_ERROR}"
    fi
    if ! cat "${tmp}" > "${file}"; then
        rm -f "${tmp}"
        log::warn "Hyprland: cannot write ${file}"
        return "${E_ERROR}"
    fi
    rm -f "${tmp}"
    # No log::info here: it writes to stdout, and stdout carries the file path /
    # Без log::info: он пишет в stdout, а stdout отдан под путь к файлу
    printf '%s\n' "${file}"
    # A running compositor reloads the file itself; reload only helps legacy
    # setups and is harmless otherwise / Запущенный композитор перечитывает файл
    # сам; reload нужен разве что legacy-конфигам и безвреден в остальных случаях
    if system::keyboard::hyprland::session; then
        utils::ignore hyprctl reload config-only
    fi
    return 0
}

# ============================================================================
# Driver interface (driver::keyboard::) for lib/system/devicectl
# Драйверный интерфейс (driver::keyboard::) для lib/system/devicectl
# ============================================================================

# @private Каталог параметров раскладки / keymap parameter catalogue.
# @stdout TSV param<TAB>type<TAB>default<TAB>choices<TAB>tip
driver::keyboard::__catalog() {
    printf 'layout\tstring\tus\t\tlayout / раскладка (us, ru, de, …)\n'
    printf 'model\tstring\tpc105\t\tmodel / модель (pc105, pc104, …)\n'
    printf 'variant\tstring\t\t\tvariant / вариант (dvorak, colemak, …)\n'
    printf 'options\tstring\t\t\toptions / опции (grp:alt_shift_toggle, ctrl:swapcaps, …)\n'
}

# @private Значение одного X11-поля из localectl status.
# @param $1 field: X11Layout|X11Model|X11Variant|X11Options
# @stdout значение (пусто, если не найдено) / value (empty when absent)
driver::keyboard::__x11_field() {
    local -r field="$1"
    local line key val out=""
    while IFS= read -r line; do
        key="${line%%:*}"; key="${key//[[:space:]]/}"
        val="${line#*:}"; val="${val#"${val%%[![:space:]]*}"}"
        [[ "${val}" == "n/a" ]] && val=""
        [[ "${key}" == "${field}" ]] && out="${val}"
    done < <(utils::attempt localectl status)
    printf '%s' "${out}"
}

# @description Список устройств: одна логическая клавиатура (системная раскладка).
# @stdout TSV handle<TAB>label<TAB>kind
driver::keyboard::detect() {
    if utils::has localectl || utils::has setxkbmap; then
        printf 'default\tKeyboard layout\tkeyboard\n'
        return 0
    fi
    log::warn "keyboard: no localectl/setxkbmap"
    return "${LIB_ERROR_DEPENDENCY_MISSING}"
}

# @description Текущее значение поля раскладки / current keymap field value.
# @param $1 handle; $2 param
driver::keyboard::get() {
    local -r handle="$1" param="$2"
    local field
    case "${param}" in
        layout)  field="X11Layout" ;;
        model)   field="X11Model" ;;
        variant) field="X11Variant" ;;
        options) field="X11Options" ;;
        *) return "${E_INVALID}" ;;
    esac
    driver::keyboard::__x11_field "${field}"
    return 0
}

# @private Строка параметра с текущим значением / parameter row with current value.
driver::keyboard::__param_row() {
    local -r handle="$1" name="$2" type="$3" dflt="$4" choices="$5" tip="$6"
    local -r cur="$(driver::keyboard::get "${handle}" "${name}")"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${name}" "${type}" "${cur}" "${dflt}" "${choices}" "${tip}"
}

# @description Параметры клавиатуры / keyboard parameters.
# @param $1 handle
# @stdout TSV param<TAB>type<TAB>current<TAB>default<TAB>choices<TAB>tip
driver::keyboard::params() {
    local -r handle="$1"
    local name type dflt choices tip
    # Поля разделены \037, не табом: IFS=$'\t' склеивает пустые поля и сдвигает колонки.
    # Fields split on \037, not tab: IFS=$'\t' merges empty fields and shifts columns.
    while IFS=$'\037' read -r name type dflt choices tip; do
        driver::keyboard::__param_row "${handle}" "${name}" "${type}" "${dflt}" "${choices}" "${tip}"
    done < <(driver::keyboard::__catalog | tr '\t' '\037')
    return 0
}

# @description Живое применение поля раскладки / live apply of a keymap field.
# @param $1 handle; $2 param; $3 value
driver::keyboard::set() {
    local -r handle="$1" param="$2" value="$3"
    case "${param}" in
        layout)  system::keyboard::layout "${value}" ;;
        model)   system::keyboard::model "${value}" ;;
        variant) system::keyboard::variant "${value}" ;;
        options) system::keyboard::options "${value}" ;;
        *) return "${E_INVALID}" ;;
    esac
}

# @description Снимок всех полей раскладки / snapshot of all keymap fields.
# @param $1 handle
# @stdout TSV param<TAB>value
driver::keyboard::snapshot() {
    local -r handle="$1"
    local name type dflt choices tip cur
    while IFS=$'\t' read -r name type dflt choices tip; do
        cur="$(driver::keyboard::get "${handle}" "${name}" 2>/dev/null)" || cur=""
        printf '%s\t%s\n' "${name}" "${cur}"
    done < <(driver::keyboard::__catalog)
    return 0
}
