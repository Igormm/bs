#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testlocaleensureunit.sh — locale generation/verification (lib/system/locale)
# tests/unit/testlocaleensureunit.sh — генерация и проверка локали (lib/system/locale)
#
# Регрессия «поставил ru_RU.UTF-8, а русского текста нет»: localectl set-locale
# сам локали не генерирует. Проверяем available (нормализация UTF-8/utf8),
# ensure (locale.gen + locale-gen, отказ без root для localedef) и то, что set
# не сообщает об успехе, когда локаль не сгенерирована.
# Regression for "set ru_RU.UTF-8 but no Russian text": localectl set-locale
# does not generate locales by itself. Covers available (UTF-8/utf8 folding),
# ensure (locale.gen + locale-gen, root refusal for localedef) and that set
# does not report success when the locale was not generated.

set -euo pipefail

TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly TEST_SCRIPT_DIR
BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
readonly BS_PROJECT_ROOT

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

SANDBOX=""
ORIG_PATH="${PATH}"
REAL_CHMOD="$(command -v chmod)"

sandbox_new() {
    SANDBOX="$(mktemp -d)"
    mkdir -p "${SANDBOX}/bin"
    printf 'C\nC.utf8\nen_US.utf8\n' > "${SANDBOX}/locales"
    : > "${SANDBOX}/calls"
    local tool real
    for tool in bash sh cat cp mv rm mkdir chmod grep sed head tail cut tr wc dirname basename mktemp date uname id ls readlink stat awk touch sort env tput ln sleep find; do
        real="$(PATH="${ORIG_PATH}" command -v "${tool}" 2>/dev/null)" || continue
        ln -sf "${real}" "${SANDBOX}/bin/${tool}"
    done
    export PATH="${SANDBOX}/bin"
    export BS_TEST_CALLS="${SANDBOX}/calls"
    export BS_LOCALE_GEN="${SANDBOX}/locale.gen"
    export BS_DEFAULT_LOCALE="${SANDBOX}/default_locale"
    # Keep distro hints hermetic: no host os-release/cache reads
    # Подсказки дистрибутива без чтения хостовых os-release/кеша
    export DISTRO_FAMILY="unknown"
}

sandbox_drop() {
    export PATH="${ORIG_PATH}"
    unset BS_LOCALE_GEN BS_DEFAULT_LOCALE DISTRO_FAMILY
    rm -rf "${SANDBOX:?}"
}

fake_ldd() {
    {
        printf '#!/usr/bin/env bash\n'
        printf 'printf %%s\\n "%s"\n' "$1"
        printf 'exit 0\n'
    } > "${SANDBOX}/bin/ldd"
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/ldd"
}

fake_locale() {
    cat > "${SANDBOX}/bin/locale" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-a" ]]; then
    cat "${SANDBOX}/locales"
elif [[ "\${1:-}" == "charmap" ]]; then
    printf 'UTF-8\n'
fi
exit 0
EOF
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/locale"
}

fake_locale_gen() {
    # Simulate locale-gen: every uncommented line in locale.gen becomes available
    # Имитируем locale-gen: каждая раскомментированная строка становится доступной
    cat > "${SANDBOX}/bin/locale-gen" <<EOF
#!/usr/bin/env bash
printf 'locale-gen %s\n' "\$*" >> "${SANDBOX}/calls"
while read -r name rest; do
    case "\${name}" in ''|\#*) continue ;; esac
    printf '%s\n' "\${name,,}" | sed 's/utf-8/utf8/' >> "${SANDBOX}/locales"
done < "${SANDBOX}/locale.gen"
exit 0
EOF
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/locale-gen"
}

fake_localedef() {
    cat > "${SANDBOX}/bin/localedef" <<EOF
#!/usr/bin/env bash
printf 'localedef %s\n' "\$*" >> "${SANDBOX}/calls"
printf '%s\n' "\${@: -1}" >> "${SANDBOX}/locales"
exit 0
EOF
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/localedef"
}

fake_localectl() {
    cat > "${SANDBOX}/bin/localectl" <<EOF
#!/usr/bin/env bash
printf 'localectl %s\n' "\$*" >> "${SANDBOX}/calls"
if [[ "\${1:-}" == "status" ]]; then
    printf '   System Locale: LANG=en_US.UTF-8\n'
fi
exit 0
EOF
    "${REAL_CHMOD}" +x "${SANDBOX}/bin/localectl"
}

load "lib/system/locale"

main() {
    print_header "locale ensure/available Unit Tests / Юнит-тесты ensure/available"
    testframework::init

    local rc=0

    testframework::section "available: UTF-8 и utf8 — одно имя / name folding"
    sandbox_new
    fake_locale
    printf 'ru_RU.utf8\n' >> "${SANDBOX}/locales"
    rc=0; system::locale::available "ru_RU.UTF-8" || rc=$?
    testframework::assert_equal "0" "${rc}" "ru_RU.UTF-8 matches ru_RU.utf8"
    rc=0; system::locale::available "xx_XX.UTF-8" || rc=$?
    testframework::assert_equal "1" "${rc}" "a missing locale is not available"

    testframework::section "ensure: locale.gen + locale-gen / generation"
    printf 'C\nC.utf8\nen_US.utf8\n' > "${SANDBOX}/locales"
    printf '# ru_RU.UTF-8 UTF-8\n# en_US.UTF-8 UTF-8\n' > "${SANDBOX}/locale.gen"
    fake_locale_gen
    rc=0; system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "ensure generates via locale-gen"
    testframework::assert_command "grep -q '^ru_RU.UTF-8 UTF-8' '${SANDBOX}/locale.gen'" "line uncommented"
    testframework::assert_command "grep -q '^# en_US.UTF-8' '${SANDBOX}/locale.gen'" "other lines stay commented"
    testframework::assert_command "grep -q '^locale-gen' '${SANDBOX}/calls'" "locale-gen ran"
    rc=0; system::locale::available "ru_RU.UTF-8" || rc=$?
    testframework::assert_equal "0" "${rc}" "locale is available after generation"

    testframework::section "ensure: уже доступна — ничего не делает / no-op"
    : > "${SANDBOX}/calls"
    rc=0; system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "already available -> 0"
    testframework::assert_equal "0" "$(grep -c . "${SANDBOX}/calls" || true)" "no generation calls"

    if ! testframework::is_root; then
        testframework::section "ensure: localedef без root — отказ / root refusal"
        sandbox_drop
        sandbox_new
        fake_locale
        fake_localedef
        rm -f "${SANDBOX}/locale.gen"
        rc=0; system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>&1 || rc=$?
        testframework::assert_equal "1" "${rc}" "non-root cannot localedef"
        testframework::assert_equal "0" "$(grep -c '^localedef' "${SANDBOX}/calls" || true)" "localedef not run"
    fi

    testframework::section "set: localectl + генерация / set generates too"
    sandbox_drop
    sandbox_new
    fake_locale
    fake_localectl
    fake_locale_gen
    printf '# ru_RU.UTF-8 UTF-8\n' > "${SANDBOX}/locale.gen"
    printf 'LANG=C\n' > "${SANDBOX}/default_locale"
    rc=0; system::locale::set "ru_RU.UTF-8" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "set succeeds when generation works"
    testframework::assert_command "grep -qF 'localectl set-locale ru_RU.UTF-8' '${SANDBOX}/calls'" "set-locale dispatched"
    testframework::assert_command "grep -q '^locale-gen' '${SANDBOX}/calls'" "set also generated the locale"

    testframework::section "set: локаль не сгенерирована — не молчит / no silent success"
    sandbox_drop
    sandbox_new
    fake_locale
    fake_localectl
    fake_localedef
    rm -f "${SANDBOX}/locale.gen"
    rc=0; system::locale::set "ru_RU.UTF-8" >/dev/null 2>&1 || rc=$?
    if testframework::is_root; then
        testframework::assert_equal "0" "${rc}" "root: localedef fallback succeeds"
    else
        testframework::assert_equal "1" "${rc}" "non-root: set reports failure, not silent success"
    fi

    testframework::section "musl (Alpine): UTF-8 работает без генерации / no generation"
    sandbox_drop
    sandbox_new
    fake_locale
    fake_ldd "musl libc (x86_64)"
    rc=0; system::locale::available "ru_RU.UTF-8" || rc=$?
    testframework::assert_equal "0" "${rc}" "musl: ru_RU.UTF-8 is usable"
    rc=0; system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "musl: ensure is a no-op for UTF-8"
    testframework::assert_equal "0" "$(grep -c . "${SANDBOX}/calls" || true)" "musl: nothing generated"
    rc=0; system::locale::available "ru_RU.KOI8-R" || rc=$?
    testframework::assert_equal "1" "${rc}" "musl: non-UTF-8 does not exist"
    rc=0; system::locale::ensure "ru_RU.KOI8-R" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "musl: ensure refuses non-UTF-8"

    testframework::section "glibc ldd: обычный путь / normal path"
    fake_ldd "ldd (GNU libc) 2.42"
    rc=0; system::locale::available "ru_RU.UTF-8" || rc=$?
    testframework::assert_equal "1" "${rc}" "glibc: missing locale is still missing"

    testframework::section "подсказки дистрибутива / distro remedies"
    sandbox_drop
    sandbox_new
    fake_locale
    rm -f "${SANDBOX}/locale.gen"
    export DISTRO_FAMILY="redhat"
    system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>"${SANDBOX}/hint.err" || true
    testframework::assert_command "grep -q 'glibc-langpack-ru' '${SANDBOX}/hint.err'" "redhat: langpack hint"
    export DISTRO_FAMILY="debian"
    system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>"${SANDBOX}/hint.err" || true
    testframework::assert_command "grep -q 'apt-get install locales' '${SANDBOX}/hint.err'" "debian: locales package hint"
    export DISTRO_FAMILY="suse"
    system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>"${SANDBOX}/hint.err" || true
    testframework::assert_command "grep -q 'zypper install glibc-locale' '${SANDBOX}/hint.err'" "suse: glibc-locale hint"
    export DISTRO_FAMILY="alpine"
    system::locale::ensure "ru_RU.UTF-8" >/dev/null 2>"${SANDBOX}/hint.err" || true
    testframework::assert_command "grep -q 'musl libc: use a UTF-8 locale' '${SANDBOX}/hint.err'" "alpine: UTF-8 hint"

    testframework::section "current: localectl, затем LANG / then LANG"
    fake_localectl
    testframework::assert_equal "en_US.UTF-8" "$(system::locale::current)" "current reads localectl"
    sandbox_drop
    sandbox_new
    fake_locale
    testframework::assert_equal "C.UTF-8" "$(LANG=C.UTF-8 system::locale::current)" "current falls back to LANG"

    sandbox_drop
    testframework::summary
}

main "$@"
