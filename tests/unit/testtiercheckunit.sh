#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testtiercheckunit.sh — ранняя проверка tier с [ERROR] перед source
# tests/unit/testtiercheckunit.sh — early [ERROR] tier validation before sourcing
#
# Файл с "# @shell"-tier, не подходящим runtime-оболочке (например, @shell nu в
# bash), обязан падать с понятным двуязычным [ERROR], а не с синтаксической
# ошибкой от source:
#   - `bs run script` и shebang-режим (bs_cli_maybe_exec_script, bootstrap/cli.sh): exit 2;
#   - `load` в полном ядре (bs_load_full_tier_check, bootstrap/loader.sh): return 1.
# A file whose "# @shell" tier does not fit the runtime shell (for example, @shell
# nu in bash) must fail with a clear bilingual [ERROR], not with a syntax error
# from sourcing it:
#   - `bs run script` and the shebang mode (bs_cli_maybe_exec_script, bootstrap/cli.sh): exit 2;
#   - `load` in the full kernel (bs_load_full_tier_check, bootstrap/loader.sh): return 1.
# Файлы без "# @shell" (по умолчанию bash4) и файлы @shell posix не затронуты.
# Files without "# @shell" (default bash4) and @shell posix files are unaffected.

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
readonly BS_BIN="${BS_PROJECT_ROOT}/bs"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

# Подключаем bootstrap BS (ядро уже загружено через loader)
# Source BS bootstrap (the core is already loaded via the loader)
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

# Главная функция тестов / Main test function
main() {
    print_header "Early Tier Check Unit Tests / Ранняя проверка tier"
    testframework::init

    local T rc out
    T="$(mktemp -d)"
    # shellcheck disable=SC2064  # T раскрыт сразу / T is expanded right away
    trap "rm -rf '${T}'" EXIT

    # Фикстуры: скрипты для `bs run` / Fixtures: scripts for `bs run`
    printf '#!/usr/bin/env bs\n# @shell nu\nprint "hello from nu"\n' > "${T}/wrong_tier.nu"
    printf '#!/usr/bin/env bs\n# @shell fish\nset x 1\n' > "${T}/wrong_tier.fish"
    printf '#!/usr/bin/env bs\n# @shell nushell\nprint "synonym"\n' > "${T}/wrong_tier_syn.nu"
    printf '#!/usr/bin/env bs\n# @shell fish,nu\nset x 1\n' > "${T}/wrong_tier_list.sh"
    printf '#!/usr/bin/env bs\n# @shell posix\necho "posix ok"\n' > "${T}/good_posix.sh"
    printf '#!/usr/bin/env bs\n# @shell bash4\necho "bash4 ok"\n' > "${T}/good_bash4.sh"
    printf '#!/usr/bin/env bs\n# @shell posix,bash4\necho "list ok"\n' > "${T}/good_list.sh"
    printf '#!/usr/bin/env bs\necho "plain ok"\n' > "${T}/good_plain.sh"

    testframework::section "bs run: неверный tier / wrong tier"

    rc=0
    out="$("${BS_BIN}" run "${T}/wrong_tier.nu" 2>&1)" || rc=$?
    testframework::assert_equal "2" "${rc}" "bs run of a @shell nu script exits 2"
    if printf '%s' "${out}" | grep -q "\[ERROR\]" \
        && printf '%s' "${out}" | grep -q "nu" \
        && printf '%s' "${out}" | grep -q "bash"; then
        testframework::assert_true "true" "bs run reports the bilingual [ERROR] naming both tiers"
    else
        testframework::assert_true "false" "bs run reports the bilingual [ERROR] naming both tiers (got: ${out})"
    fi

    rc=0
    out="$("${BS_BIN}" run "${T}/wrong_tier.fish" 2>&1)" || rc=$?
    testframework::assert_equal "2" "${rc}" "bs run of a @shell fish script exits 2"
    if printf '%s' "${out}" | grep -q "\[ERROR\]" && printf '%s' "${out}" | grep -q "fish"; then
        testframework::assert_true "true" "bs run names the fish tier in [ERROR]"
    else
        testframework::assert_true "false" "bs run names the fish tier in [ERROR] (got: ${out})"
    fi

    # Синонимы tier из реестра: nushell = nu / registry tier synonyms: nushell = nu
    rc=0
    out="$("${BS_BIN}" run "${T}/wrong_tier_syn.nu" 2>&1)" || rc=$?
    testframework::assert_equal "2" "${rc}" "bs run of a @shell nushell (synonym) script exits 2"
    if printf '%s' "${out}" | grep -q "\[ERROR\]"; then
        testframework::assert_true "true" "bs run resolves the nushell synonym and reports [ERROR]"
    else
        testframework::assert_true "false" "bs run resolves the nushell synonym and reports [ERROR] (got: ${out})"
    fi

    # Список tier: fish,nu не подходит bash-рантайму / tier list: fish,nu does not fit the bash runtime
    rc=0
    out="$("${BS_BIN}" run "${T}/wrong_tier_list.sh" 2>&1)" || rc=$?
    testframework::assert_equal "2" "${rc}" "bs run of a @shell fish,nu script exits 2"

    # Ошибка уходит только в stderr, stdout чист / the error goes to stderr only, stdout is clean
    rc=0
    out="$("${BS_BIN}" run "${T}/wrong_tier.nu" 2>/dev/null)" || rc=$?
    testframework::assert_equal "2" "${rc}" "wrong-tier exit code is 2 with stdout discarded"
    testframework::assert_equal "" "${out}" "wrong-tier [ERROR] does not pollute stdout"

    # Несуществующий файл: проверка существования раньше tier-проверки
    # A missing file: the existence check comes before the tier check
    rc=0
    out="$("${BS_BIN}" run "${T}/no_such_file.sh" 2>&1)" || rc=$?
    testframework::assert_equal "2" "${rc}" "bs run of a missing file exits 2"
    if printf '%s' "${out}" | grep -q "not found" && ! printf '%s' "${out}" | grep -q "\[ERROR\] файл"; then
        testframework::assert_true "true" "a missing file gets the usual not-found error, not the tier [ERROR]"
    else
        testframework::assert_true "false" "a missing file gets the usual not-found error, not the tier [ERROR] (got: ${out})"
    fi

    testframework::section "shebang-режим: неверный tier / shebang mode: wrong tier"

    rc=0
    out="$("${BS_BIN}" "${T}/wrong_tier.nu" 2>&1)" || rc=$?
    testframework::assert_equal "2" "${rc}" "shebang mode of a @shell nu script exits 2"
    if printf '%s' "${out}" | grep -q "\[ERROR\]"; then
        testframework::assert_true "true" "shebang mode reports [ERROR] for a wrong-tier script"
    else
        testframework::assert_true "false" "shebang mode reports [ERROR] for a wrong-tier script (got: ${out})"
    fi

    testframework::section "bs run: подходящий tier не затронут / fitting tier unaffected"

    rc=0
    out="$("${BS_BIN}" run "${T}/good_posix.sh" 2>&1)" || rc=$?
    testframework::assert_equal "0" "${rc}" "bs run of a @shell posix script exits 0"
    if printf '%s' "${out}" | grep -q "posix ok"; then
        testframework::assert_true "true" "bs run of a @shell posix script runs it"
    else
        testframework::assert_true "false" "bs run of a @shell posix script runs it (got: ${out})"
    fi

    rc=0
    out="$("${BS_BIN}" run "${T}/good_plain.sh" 2>&1)" || rc=$?
    testframework::assert_equal "0" "${rc}" "bs run of an unannotated script exits 0"
    if printf '%s' "${out}" | grep -q "plain ok"; then
        testframework::assert_true "true" "an unannotated script (default bash4) still runs"
    else
        testframework::assert_true "false" "an unannotated script (default bash4) still runs (got: ${out})"
    fi

    # Явный @shell bash4 в bash-рантайме разрешён / an explicit @shell bash4 is allowed in the bash runtime
    rc=0
    out="$("${BS_BIN}" run "${T}/good_bash4.sh" 2>&1)" || rc=$?
    testframework::assert_equal "0" "${rc}" "bs run of a @shell bash4 script exits 0"
    if printf '%s' "${out}" | grep -q "bash4 ok"; then
        testframework::assert_true "true" "an @shell bash4 script runs under the bash runtime"
    else
        testframework::assert_true "false" "an @shell bash4 script runs under the bash runtime (got: ${out})"
    fi

    # Список tier с posix внутри разрешён из любой оболочки / a tier list containing posix is allowed from any shell
    rc=0
    out="$("${BS_BIN}" run "${T}/good_list.sh" 2>&1)" || rc=$?
    testframework::assert_equal "0" "${rc}" "bs run of a @shell posix,bash4 script exits 0"
    if printf '%s' "${out}" | grep -q "list ok"; then
        testframework::assert_true "true" "a @shell posix,bash4 script runs (posix in the list allows any shell)"
    else
        testframework::assert_true "false" "a @shell posix,bash4 script runs (got: ${out})"
    fi

    testframework::section "load: модуль неверного tier / wrong-tier module"

    # Временное дерево BS_ROOT с фикстурами-модулями
    # A temporary BS_ROOT tree with module fixtures
    mkdir -p "${T}/root/lib"
    printf '#!/usr/bin/env bs\n# @shell nu\nprint "x"\n' > "${T}/root/lib/wrong_tier.sh"
    printf '#!/usr/bin/env bs\n# @shell posix\necho ok\n' > "${T}/root/lib/good_posix.sh"
    printf '#!/usr/bin/env bs\n# @shell bash4\necho ok\n' > "${T}/root/lib/good_bash4.sh"
    printf '#!/usr/bin/env bs\necho ok\n' > "${T}/root/lib/plain.sh"

    rc=0
    out=$( BS_ROOT="${T}/root" bs_load "lib/wrong_tier" 2>&1 ) || rc=$?
    testframework::assert_equal "1" "${rc}" "load of a @shell nu module in bash fails"
    if printf '%s' "${out}" | grep -q "\[ERROR\]" \
        && printf '%s' "${out}" | grep -q "nu" \
        && printf '%s' "${out}" | grep -q "bash"; then
        testframework::assert_true "true" "load reports the bilingual [ERROR] naming both tiers"
    else
        testframework::assert_true "false" "load reports the bilingual [ERROR] naming both tiers (got: ${out})"
    fi

    testframework::section "load: подходящие модули не затронуты / fitting modules unaffected"

    rc=0
    out=$( BS_ROOT="${T}/root" bs_load "lib/good_posix" 2>&1 ) || rc=$?
    testframework::assert_equal "0" "${rc}" "load of a @shell posix module exits 0"

    rc=0
    out=$( BS_ROOT="${T}/root" bs_load "lib/plain" 2>&1 ) || rc=$?
    testframework::assert_equal "0" "${rc}" "load of an unannotated module (default bash4) exits 0"

    # Явный @shell bash4-модуль в bash-рантайме разрешён и в полном режиме
    # An explicit @shell bash4 module is allowed in the bash runtime even in full mode
    rc=0
    out=$( BS_ROOT="${T}/root" bs_load "lib/good_bash4" 2>&1 ) || rc=$?
    testframework::assert_equal "0" "${rc}" "load of a @shell bash4 module exits 0 in full mode"

    testframework::section "bs_load_full_tier_check: гейты / gates"

    # В POSIX-режиме полная проверка пропускается (её работу делает posix_check)
    # In POSIX mode the full check is skipped (posix_check does that job)
    rc=0
    out=$( BS_KERNEL_MODE=posix bs_load_full_tier_check "lib/wrong_tier" 2>&1 ) || rc=$?
    testframework::assert_equal "0" "${rc}" "bs_load_full_tier_check is a no-op in POSIX mode"

    # Без BS_KERNEL_MODE=full проверка тоже no-op (гейт по режиму ядра)
    # Without BS_KERNEL_MODE=full the check is a no-op too (the kernel-mode gate)
    rc=0
    out=$( ( unset BS_KERNEL_MODE; bs_load_full_tier_check "lib/wrong_tier" ) 2>&1 ) || rc=$?
    testframework::assert_equal "0" "${rc}" "bs_load_full_tier_check is a no-op when BS_KERNEL_MODE is unset"

    # Модуль вне BS_ROOT (tier по умолчанию bash4) в bash-runtime разрешён
    # A module outside BS_ROOT (default tier bash4) is allowed in the bash runtime
    rc=0
    out=$( BS_ROOT="${T}/root" bs_load_full_tier_check "lib/does_not_exist" 2>&1 ) || rc=$?
    testframework::assert_equal "0" "${rc}" "a missing module file keeps the default tier and passes the check"

    testframework::summary
}

main "$@"