#!/usr/bin/env bs
# shellcheck shell=bash
# @shell bash4 — нужны конструкции bash: double-bracket [[ ]], local/declare flags, case/replace expansion, regex =~ / needs bash constructs: double-bracket [[ ]], local/declare flags, case/replace expansion, regex =~
# locale.sh — Localization configuration for system setup / Конфигурация локализации для
# настройки системы
# @depends core/const, core/logger, core/utils, lib/system/distro

# Source Guard / Защита от повторной загрузки
bs::guard "SYSTEM_LOCALE" || return 0

# Зависимости / Dependencies
bs::source_relative "../../core/const.sh" "../../core/logger.sh" "../../core/utils.sh" "distro.sh"

# @description Current system locale: localectl «System Locale: LANG=…», else $LANG /
# Текущая системная локаль: localectl «System Locale: LANG=…», иначе $LANG
# @stdout One locale name, e.g. ru_RU.UTF-8 / Одно имя локали, например ru_RU.UTF-8
system::locale::current() {
    local val=""
    if utils::has localectl; then
        val="$(utils::attempt localectl status | sed -n 's/.*System Locale:[[:space:]]*LANG=\([A-Za-z0-9_.@-]*\).*/\1/p')"
    fi
    printf '%s\n' "${val:-${LANG:-C}}"
}

# @private musl libc (Alpine, Void musl, Gentoo musl) is UTF-8-native: it has no
# locale-gen/localedef and locale -a lists only C/C.UTF-8, yet any *.UTF-8 locale
# works. Detect via ldd --version / musl libc (Alpine, Void musl, Gentoo musl)
# изначально UTF-8: нет locale-gen/localedef, locale -a показывает только C/C.UTF-8,
# но любая *.UTF-8 локаль работает. Определяем по ldd --version
system::locale::__musl() {
    local v
    v="$(utils::attempt ldd --version)"
    [[ "${v,,}" == *musl* ]]
}

# @private Distro-specific remedy when a locale cannot be generated / Подсказка
# под дистрибутив, когда локаль не удаётся сгенерировать
# @param $1 Locale name / Имя локали
system::locale::__gen_hint() {
    local -r lang="${1%%_*}"
    if system::distro::is_family "redhat"; then
        printf 'install glibc-langpack-%s (dnf install glibc-langpack-%s)' "${lang}" "${lang}"
    elif system::distro::is_family "debian"; then
        printf 'install the locales package (apt-get install locales)'
    elif system::distro::is_family "suse"; then
        printf 'install glibc-locale (zypper install glibc-locale)'
    elif system::distro::is_family "arch" || system::distro::is_family "gentoo"; then
        printf 'uncomment the locale in /etc/locale.gen and run locale-gen'
    elif system::distro::is_family "alpine"; then
        printf 'musl libc: use a UTF-8 locale (e.g. %s.UTF-8)' "${lang}"
    else
        printf 'install the glibc locale sources for your distribution'
    fi
}

# @description Is the locale generated on this system? Compares case-insensitively
# and treats UTF-8/utf8 as the same name (locale -a prints ru_RU.utf8). On musl
# libc any UTF-8 locale is usable without generation / Сгенерирована ли локаль в
# системе? Сравнивает без учёта регистра и считает UTF-8/utf8 одним именем
# (locale -a печатает ru_RU.utf8). На musl libc любая UTF-8 локаль рабочая без генерации
# @param $1 Locale name / Имя локали
# @return 0 if available (or the locale tool is absent and we cannot verify) /
# 0 если доступна (или утилиты locale нет и проверить невозможно)
system::locale::available() {
    local -r want="${1:-}"
    [[ -n "${want}" ]] || return 1
    # musl is UTF-8-native: *.UTF-8 works, non-UTF-8 does not exist there
    # musl изначально UTF-8: *.UTF-8 работает, не-UTF-8 там не бывает
    if system::locale::__musl; then
        case "${want,,}" in
            *.utf-8|*.utf8|c|posix) return 0 ;;
            *) return 1 ;;
        esac
    fi
    # Without the locale tool we cannot verify; do not block the caller
    # Без утилиты locale проверить нельзя; не блокируем вызывающего
    utils::has locale || return 0
    local norm="${want,,}" l
    norm="${norm//utf-8/utf8}"
    while IFS= read -r l; do
        l="${l,,}"
        l="${l//utf-8/utf8}"
        [[ "${l}" == "${norm}" ]] && return 0
    done < <(utils::attempt locale -a)
    return 1
}

# @description Make the locale usable: if it is not generated, uncomment it in
# locale.gen and run locale-gen, else build it with localedef (needs root).
# localectl set-locale alone does NOT generate locales — without this step glibc
# silently falls back to C and no translated text appears / Сделать локаль рабочей:
# если она не сгенерирована, раскомментировать её в locale.gen и запустить locale-gen,
# иначе собрать через localedef (нужен root). localectl set-locale сам локали НЕ
# генерирует — без этого шага glibc молча откатывается к C и переводы не появляются
# @param $1 Locale name / Имя локали
# @return 0 if the locale is available afterwards / 0 если локаль доступна после вызова
system::locale::ensure() {
    local -r locale="${1:?locale required}"
    if system::locale::available "${locale}"; then
        return 0
    fi
    # On musl only UTF-8 exists; there is nothing to generate
    # На musl есть только UTF-8; генерировать нечего
    if system::locale::__musl; then
        log::warn "musl libc supports UTF-8 locales only: ${locale}"
        return 1
    fi
    local -r base="${locale%%.*}"
    local charset="${locale#*.}"
    [[ "${charset}" == "${locale}" ]] && charset="UTF-8"
    local -r locale_gen="${BS_LOCALE_GEN:-/etc/locale.gen}"

    if is::file "${locale_gen}" && utils::has locale-gen; then
        # The name is a literal, not a regex: dots are escaped / Имя — литерал,
        # а не регулярное выражение: точки экранируются
        local -r pattern="${locale//./\\.}"
        if ! sed -i "s/^#[[:space:]]*\(${pattern}\([[:space:]]\|\$\)\)/\1/" "${locale_gen}"; then
            log::warn "Cannot edit ${locale_gen}; $(system::locale::__gen_hint "${locale}")"
            return 1
        fi
        if ! utils::quiet locale-gen; then
            log::warn "locale-gen failed; $(system::locale::__gen_hint "${locale}")"
            return 1
        fi
    elif utils::has localedef; then
        if (( EUID != 0 )); then
            log::warn "Generating ${locale} needs root (localedef); $(system::locale::__gen_hint "${locale}")"
            return 1
        fi
        if ! utils::quiet localedef -c -i "${base}" -f "${charset}" "${locale}"; then
            log::warn "localedef failed for ${locale}; $(system::locale::__gen_hint "${locale}")"
            return 1
        fi
    else
        log::warn "No locale-gen or localedef: cannot generate ${locale}; $(system::locale::__gen_hint "${locale}")"
        return 1
    fi
    if ! system::locale::available "${locale}"; then
        log::warn "Locale ${locale} still not available after generation; $(system::locale::__gen_hint "${locale}")"
        return 1
    fi
    return 0
}

# @description Set system locale / Установить системную локаль
# @param $1 Locale (e.g., "en_US.UTF-8", "ru_RU.UTF-8") / Локаль (например, "en_US.UTF-8",
# "ru_RU.UTF-8")
# @example
#   system::locale::set "en_US.UTF-8"
system::locale::set() {
    local locale="${1:-en_US.UTF-8}"
    local -r locale_gen="${BS_LOCALE_GEN:-/etc/locale.gen}"
    local -r default_locale="${BS_DEFAULT_LOCALE:-/etc/default/locale}"
    
    if [[ ! "${locale}" =~ ^[A-Za-z0-9_.@-]+$ ]]; then
        log::warn "Invalid locale name: ${locale}"
        return "${E_ERROR}"
    fi
    
    if utils::has localectl; then
        if ! utils::quiet localectl set-locale "${locale}"; then
            log::error "localectl failed to set locale ${locale}"
            return "${E_ERROR}"
        fi
    else
        if is::file "${locale_gen}"; then
            # The name is a literal, not a regex: dots are escaped / Имя — литерал,
            # а не регулярное выражение: точки экранируются
            local -r pattern="${locale//./\\.}"
            if ! sed -i "s/^#[[:space:]]*\(${pattern}\([[:space:]]\|\$\)\)/\1/" "${locale_gen}"; then
                log::error "Cannot edit ${locale_gen}"
                return "${E_ERROR}"
            fi
            if utils::has locale-gen && ! utils::quiet locale-gen; then
                log::error "locale-gen failed"
                return "${E_ERROR}"
            fi
        fi
        
        if is::file "${default_locale}"; then
            # Change only LANG: other settings (LC_*, LANGUAGE) stay / Меняем только LANG:
            # остальные настройки (LC_*, LANGUAGE) остаются
            if grep -q '^LANG=' "${default_locale}"; then
                if ! sed -i "s/^LANG=.*/LANG=${locale}/" "${default_locale}"; then
                    log::error "Cannot edit ${default_locale}"
                    return "${E_ERROR}"
                fi
            elif ! printf 'LANG=%s\n' "${locale}" >> "${default_locale}"; then
                log::error "Cannot write ${default_locale}"
                return "${E_ERROR}"
            fi
        else
            export LANG="${locale}"
            if ! system::locale::ensure "${locale}"; then
                log::error "Locale ${locale} is not generated: translated text will not appear"
                return "${E_ERROR}"
            fi
            log::warn "No ${default_locale}: locale set for this session only"
            return 0
        fi
    fi
    
    if ! system::locale::ensure "${locale}"; then
        log::error "Locale ${locale} is not generated: translated text will not appear"
        return "${E_ERROR}"
    fi
    log::info "System locale set to ${locale}"
}

# @description List available locales / Показать доступные локали
# @example
#   system::locale::list
system::locale::list() {
    if utils::has localectl; then
        utils::attempt localectl list-locales
    else
        utils::attempt locale -a
    fi
}

# @description Set language for current session / Установить язык для текущей сессии
# @param $1 Language code (e.g., "en_US.UTF-8", "ru_RU.UTF-8") / Код языка (например,
# "en_US.UTF-8", "ru_RU.UTF-8")
# @example
#   system::locale::language "en_US.UTF-8"
system::locale::language() {
    local lang="${1:-en_US.UTF-8}"
    export LANG="${lang}"
    export LANGUAGE="${lang}"
    log::info "Session language set to ${lang}"
}

# ============================================================================
# Driver interface (driver::locale::) for lib/system/devicectl
# Драйверный интерфейс (driver::locale::) для lib/system/devicectl
# ============================================================================

# @private Каталог параметров локали / locale parameter catalogue.
# @stdout TSV param<TAB>type<TAB>default<TAB>choices<TAB>tip
driver::locale::__catalog() {
    printf 'lang\tstring\t\t\tlocale / локаль (en_US.UTF-8, ru_RU.UTF-8, …)\n'
}

# @private Текущая системная локаль / current system locale.
driver::locale::__current() {
    system::locale::current
}

# @description Список устройств: одна логическая локаль системы.
# @stdout TSV handle<TAB>label<TAB>kind
driver::locale::detect() {
    if utils::has localectl || [[ -f /etc/locale.gen ]] || [[ -f /etc/default/locale ]]; then
        printf 'default\tSystem locale\tlocale\n'
        return 0
    fi
    log::warn "locale: no localectl or locale.gen"
    return "${LIB_ERROR_DEPENDENCY_MISSING}"
}

# @description Текущая локаль / current locale.
# @param $1 handle; $2 param
driver::locale::get() {
    local -r handle="$1" param="$2"
    case "${param}" in
        lang) driver::locale::__current ;;
        *) return "${E_INVALID}" ;;
    esac
    return 0
}

# @private Строка параметра с текущим значением / parameter row with current value.
driver::locale::__param_row() {
    local -r handle="$1" name="$2" type="$3" dflt="$4" choices="$5" tip="$6"
    local -r cur="$(driver::locale::get "${handle}" "${name}")"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${name}" "${type}" "${cur}" "${dflt}" "${choices}" "${tip}"
}

# @description Параметры локали / locale parameters.
# @param $1 handle
# @stdout TSV param<TAB>type<TAB>current<TAB>default<TAB>choices<TAB>tip
driver::locale::params() {
    local -r handle="$1"
    local name type dflt choices tip
    # Поля разделены \037, не табом: IFS=$'\t' склеивает пустые поля и сдвигает колонки.
    # Fields split on \037, not tab: IFS=$'\t' merges empty fields and shifts columns.
    while IFS=$'\037' read -r name type dflt choices tip; do
        driver::locale::__param_row "${handle}" "${name}" "${type}" "${dflt}" "${choices}" "${tip}"
    done < <(driver::locale::__catalog | tr '\t' '\037')
    return 0
}

# @description Живое применение локали / live apply of the locale.
# @param $1 handle; $2 param; $3 value
driver::locale::set() {
    local -r handle="$1" param="$2" value="$3"
    case "${param}" in
        lang) system::locale::set "${value}" ;;
        *) return "${E_INVALID}" ;;
    esac
}

# @description Снимок параметров локали / snapshot of locale params.
# @param $1 handle
# @stdout TSV param<TAB>value
driver::locale::snapshot() {
    local -r handle="$1"
    local name type dflt choices tip cur
    while IFS=$'\t' read -r name type dflt choices tip; do
        cur="$(driver::locale::get "${handle}" "${name}" 2>/dev/null)" || cur=""
        printf '%s\t%s\n' "${name}" "${cur}"
    done < <(driver::locale::__catalog)
    return 0
}
