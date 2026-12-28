#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testattrsportableunit.sh — core/attrs.sh as POSIX code under dash, ash, ksh, mksh, zsh and bash
# tests/unit/testattrsportableunit.sh — core/attrs.sh как POSIX-код под dash, ash, ksh, mksh, zsh и bash
#
# core/attrs.sh is "@shell posix": the attribute registry, the line splitter, the file/var/func
# readers and the unknown-key check must give the same answers in every shell — no [[ ]], no
# arrays, no reliance on word splitting of unquoted $var (zsh does not split).
# core/attrs.sh — "@shell posix": реестр атрибутов, разделитель строк, читатели file/var/func и
# проверка неизвестных ключей обязаны давать одинаковые ответы в любой оболочке — без [[ ]], без
# массивов, без опоры на word splitting нераскрытого $var (zsh не делит).

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"
readonly ATTRS_SH="${BS_PROJECT_ROOT}/core/attrs.sh"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

T=""

# probe <shell> <snippet> — всё нужное подключено (shell.sh, prereq, attrs)
# probe <shell> <snippet> — всё нужное подключено (shell.sh, prereq, attrs)
probe() {
    local -r sh_bin="$1" snippet="$2"
    local f
    : > "${T}/probe.sh"
    for f in bootstrap/shell.sh core/prereq.sh core/attrs.sh; do
        printf 'BS_CURRENT_FILE="%s/%s"\n. "%s/%s"\n' "${BS_PROJECT_ROOT}" "${f}" "${BS_PROJECT_ROOT}" "${f}" >> "${T}/probe.sh"
    done
    printf '%s\n' "${snippet}" >> "${T}/probe.sh"
    env -i HOME="${T}/h" PATH="/usr/bin:/bin" "${sh_bin}" "${T}/probe.sh" 2>&1
}

eq() { testframework::assert_equal "$1" "$2" "$3" || true; }

# fixtures: файл с file-атрибутами, файл @var-блоков, файл DocBlock-тегов, файл с мусорным ключом
# fixtures: файл с file-атрибутами, файл @var-блоков, файл DocBlock-тегов, файл с мусорным ключом
make_fixtures() {
    mkdir -p "${T}/root"
    cat > "${T}/root/file.sh" <<'EOF'
#!/usr/bin/env bs
# @shell posix
# @tier core
# @depends core/attrs core/prereq
# not an attribute line
# @version 1.0
EOF
    cat > "${T}/root/var.sh" <<'EOF'
#!/usr/bin/env bs
# @var MY_PATH
# @type string
# @ops r
# @scope global
MY_PATH=/tmp
EOF
    cat > "${T}/root/func.sh" <<'EOF'
#!/usr/bin/env bs
# @description does things
# @param $1 name
does_things() {
  return 0
}
EOF
    cat > "${T}/root/bad.sh" <<'EOF'
#!/usr/bin/env bs
# @shell posix
# @bogus something
EOF
}

test_parses_and_lints() {
    local sh_bin
    while IFS= read -r sh_bin; do
        testframework::assert_command "'${sh_bin}' -n '${ATTRS_SH}'" "attrs.sh parses in ${sh_bin##*/}" || true
    done < <(testframework::posix_shells)
    if utils::has shellcheck; then
        testframework::assert_command "shellcheck -s sh '${ATTRS_SH}'" "shellcheck -s sh is clean for core/attrs.sh" || true
    fi
    testframework::assert_command "grep -q '^# @shell posix' '${ATTRS_SH}'" "core/attrs.sh is declared @shell posix" || true
}

test_behaviour() {
    local sh_bin sh_name
    make_fixtures
    while IFS= read -r sh_bin; do
        sh_name="${sh_bin##*/}"
        # --- file-level reader / читатель file-атрибутов
        eq "posix" "$(probe "${sh_bin}" "bs_attrs_file_attr ${T}/root/file.sh shell")" "${sh_name}: file_attr reads shell"
        eq "core" "$(probe "${sh_bin}" "bs_attrs_file_attr ${T}/root/file.sh tier")" "${sh_name}: file_attr reads tier"
        eq "core/attrs core/prereq" "$(probe "${sh_bin}" "bs_attrs_file_attr ${T}/root/file.sh depends")" "${sh_name}: file_attr reads depends"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_file_attr ${T}/root/file.sh optdeps >/dev/null; echo rc=\$?")" "${sh_name}: file_attr misses an absent key"
        eq "rc=2" "$(probe "${sh_bin}" "bs_attrs_file_attr ${T}/root/file.sh var >/dev/null; echo rc=\$?")" "${sh_name}: file_attr rejects a non-file key"
        eq "rc=2" "$(probe "${sh_bin}" "bs_attrs_file_attr ${T}/root/file.sh '' >/dev/null; echo rc=\$?")" "${sh_name}: file_attr rejects an empty key"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_file_attr ${T}/root/nope.sh shell >/dev/null; echo rc=\$?")" "${sh_name}: file_attr misses a missing file"
        # --- all file attributes / все file-атрибуты
        eq "4" "$(probe "${sh_bin}" "bs_attrs_file_attrs ${T}/root/file.sh | wc -l")" "${sh_name}: file_attrs lists all four file attrs"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_file_attrs ${T}/root/nope.sh >/dev/null; echo rc=\$?")" "${sh_name}: file_attrs misses a missing file"
        # --- scan / скан
        eq "4" "$(probe "${sh_bin}" "bs_attrs_scan ${T}/root/file.sh | wc -l")" "${sh_name}: scan lists all four attribute lines"
        eq "3	tier	core" "$(probe "${sh_bin}" "bs_attrs_scan ${T}/root/file.sh | sed -n 2p")" "${sh_name}: scan prints line<TAB>key<TAB>value"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_scan ${T}/root/nope.sh >/dev/null; echo rc=\$?")" "${sh_name}: scan misses a missing file"
        # --- @var blocks / @var-блоки
        eq "MY_PATH	type=string;ops=r;scope=global" "$(probe "${sh_bin}" "bs_attrs_var_block ${T}/root/var.sh")" "${sh_name}: var_block parses one block"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_var_block ${T}/root/nope.sh >/dev/null; echo rc=\$?")" "${sh_name}: var_block misses a missing file"
        # --- DocBlock tags / теги DocBlock
        eq "2" "$(probe "${sh_bin}" "bs_attrs_func ${T}/root/func.sh | wc -l")" "${sh_name}: func lists both DocBlock tags"
        eq "does_things	description	does things" "$(probe "${sh_bin}" "bs_attrs_func ${T}/root/func.sh | sed -n 1p")" "${sh_name}: func prints func<TAB>tag<TAB>value"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_func ${T}/root/nope.sh >/dev/null; echo rc=\$?")" "${sh_name}: func misses a missing file"
        # --- unknown-key check / проверка неизвестных ключей
        eq "rc=0" "$(probe "${sh_bin}" "bs_attrs_check ${T}/root/file.sh 2>/dev/null; echo rc=\$?")" "${sh_name}: check passes a clean file"
        eq "rc=2" "$(probe "${sh_bin}" "bs_attrs_check ${T}/root/bad.sh 2>/dev/null; echo rc=\$?")" "${sh_name}: check fails an unknown key"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_check ${T}/root/nope.sh >/dev/null 2>&1; echo rc=\$?")" "${sh_name}: check misses a missing file"
        # --- registry / реестр
        eq "43" "$(probe "${sh_bin}" "bs_attrs_dump | wc -l")" "${sh_name}: dump has 43 registry entries"
        eq "rc=0" "$(probe "${sh_bin}" "bs_attrs_known shell; echo rc=\$?")" "${sh_name}: known accepts a file key"
        eq "rc=1" "$(probe "${sh_bin}" "bs_attrs_known bogus >/dev/null; echo rc=\$?")" "${sh_name}: known rejects an unknown key"
        # --- the real registry file is clean / сам реестр чист
        eq "rc=0" "$(probe "${sh_bin}" "bs_attrs_check ${ATTRS_SH} 2>/dev/null; echo rc=\$?")" "${sh_name}: the registry file itself is clean"
    done < <(testframework::posix_shells)
}

test_aliases() {
    local sh_name sh_bin
    for sh_name in bash zsh; do
        sh_bin="$(command -v "${sh_name}" || true)"
        [[ -n "${sh_bin}" ]] || continue
        eq "posix" "$(probe "${sh_bin}" "attrs::file_attr ${T}/root/file.sh shell")" "${sh_name}: attrs::file_attr is an alias of bs_attrs_file_attr"
        eq "43" "$(probe "${sh_bin}" "attrs::dump | wc -l")" "${sh_name}: attrs::dump is an alias of bs_attrs_dump"
    done
}

main() {
    T="$(mktemp -d)"
    testframework::section "Parse and lint / Разбор и линт"; test_parses_and_lints
    testframework::section "Behaviour in every shell / Поведение в каждой оболочке"; test_behaviour
    testframework::section "Aliases / Псевдонимы"; test_aliases
    rm -rf "${T:?}"
    testframework::summary
}

main "$@"