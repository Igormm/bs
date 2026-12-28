#!/usr/bin/env bs
# shellcheck shell=bash
# tests/unit/testattrsunit.sh — Unit tests for the core/attrs module
# tests/unit/testattrsunit.sh — Модульные тесты для модуля core/attrs
#   Parsers of the canonical @-attribute registry (split, allowlists, scan,
#   file attrs, @var blocks, DocBlock tags, check) plus the consistency of the
#   pre-kernel readers (bs_shell_file_tier, bs_load_scan_depends) with the
#   registry format and the real tree.
#   Парсеры канонического реестра @-атрибутов (разбор, allowlist-ы, scan,
#   атрибуты файла, @var-блоки, теги DocBlock, check) плюс консистентность
#   pre-kernel readers (bs_shell_file_tier, bs_load_scan_depends) с форматом
#   реестра и реальным деревом.

set -euo pipefail

readonly TEST_SCRIPT_DIR="$(bs::script_dir)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"
export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"

TMP_DIR=""

setup_tmp() {
    TMP_DIR="$(mktemp -d)"
}

cleanup_tmp() {
    if [[ -n "${TMP_DIR}" ]]; then
        rm -rf "${TMP_DIR:?}"
        TMP_DIR=""
    fi
}

# ---------------------------------------------------------------------------
# Parsing / Разбор строк-атрибутов
# ---------------------------------------------------------------------------

test_split_valid_lines() {
    bs_attrs__split '# @shell posix — reason text'
    testframework::assert_equal "shell" "$__bs_as_key" "split: file key"
    testframework::assert_equal "posix — reason text" "$__bs_as_val" "split: value keeps trailing text"

    bs_attrs__split '# @depends core/prereq'
    testframework::assert_equal "depends" "$__bs_as_key" "split: depends key"
    testframework::assert_equal "core/prereq" "$__bs_as_val" "split: depends value"

    bs_attrs__split '# @example   spaced value'
    testframework::assert_equal "example" "$__bs_as_key" "split: key before extra spaces"
    testframework::assert_equal "spaced value" "$__bs_as_val" "split: leading spaces trimmed"

    bs_attrs__split '# @var MY_VAR'
    testframework::assert_equal "var" "$__bs_as_key" "split: @var marker"
    testframework::assert_equal "MY_VAR" "$__bs_as_val" "split: @var name"

    bs_attrs__split '# @tier'
    testframework::assert_equal "tier" "$__bs_as_key" "split: key without value parses"
    testframework::assert_equal "" "$__bs_as_val" "split: value empty"
}

test_split_rejected_lines() {
    local line rc
    for line in '#comment' '#  @double' '  # @indented' '# @' '# @ shell' '' 'code'; do
        rc=0
        bs_attrs__split "${line}" || rc=$?
        testframework::assert_equal "1" "${rc}" "split: rejected [${line}]"
        testframework::assert_equal "" "$__bs_as_key" "split: key cleared on reject [${line}]"
    done
}

# ---------------------------------------------------------------------------
# Registry allowlists / Реестр ключей
# ---------------------------------------------------------------------------

test_registry_file_keys() {
    local key
    for key in shell tier depends optdeps version author; do
        testframework::assert_command "bs_attrs_file_key_ok ${key}" "registry: file key ${key}"
    done
    for key in bogus shelling tier2 description; do
        testframework::assert_false "bs_attrs_file_key_ok ${key}" "registry: not a file key (${key})"
    done
}

test_registry_var_keys() {
    # Ровно 14 ключей спеки; var — маркер, global/export — автономные метки.
    # Exactly 14 spec keys; var is the marker, global/export are standalone marks.
    local keys
    keys="${__BS_ATTRS_VAR_KEYS}"
    # IFS в CLI = $'\n\t': word splitting по пробелу нужен явный.
    # The CLI IFS is $'\n\t': splitting on spaces must be explicit.
    local old_ifs="${IFS-}"
    IFS=' '
    # shellcheck disable=SC2086  # намеренное word splitting / intentional word splitting
    set -- ${keys}
    IFS="${old_ifs}"
    testframework::assert_equal "14" "$#" "registry: exactly 14 @var spec keys"

    local key
    for key in type ops scope visibility default range unit on_invalid on_change secret since deprecated owner description; do
        testframework::assert_command "bs_attrs_var_key_ok ${key}" "registry: @var key ${key}"
    done
    testframework::assert_false "bs_attrs_var_key_ok var" "registry: var is a marker, not a spec key"
    testframework::assert_false "bs_attrs_var_key_ok global" "registry: global is a mark, not a spec key"
    testframework::assert_command "bs_attrs_var_key_ok description" "registry: description is a spec key"
}

test_registry_func_and_known() {
    local key
    for key in description param return returns stdout example deprecated private see; do
        testframework::assert_command "bs_attrs_func_key_ok ${key}" "registry: DocBlock tag ${key}"
    done
    testframework::assert_false "bs_attrs_func_key_ok shell" "registry: shell is not a DocBlock tag"

    testframework::assert_command "bs_attrs_known shell" "known: file key"
    testframework::assert_command "bs_attrs_known description" "known: DocBlock tag"
    testframework::assert_command "bs_attrs_known var" "known: @var marker"
    testframework::assert_command "bs_attrs_known global" "known: @global mark"
    testframework::assert_command "bs_attrs_known export" "known: @export mark"
    testframework::assert_false "bs_attrs_known bogus" "known: unknown key rejected"
    testframework::assert_false "bs_attrs_known match" "known: false positive @match rejected"
    testframework::assert_false "bs_attrs_known section" "known: false positive @section rejected"
}

test_registry_dump() {
    local out hit
    out="$(bs_attrs_dump)"
    # file(6) + marks(3) + var(14) + func(20) = 43 записи / entries
    testframework::assert_equal "43" "$(printf '%s\n' "${out}" | wc -l)" "dump: 43 registry entries"

    hit="$(printf '%s\n' "${out}" | grep -c "$(printf 'file\tshell')" || true)"
    testframework::assert_equal "1" "${hit}" "dump: file shell listed"
    hit="$(printf '%s\n' "${out}" | grep -c "$(printf 'var\tglobal')" || true)"
    testframework::assert_equal "1" "${hit}" "dump: var global listed"
    hit="$(printf '%s\n' "${out}" | grep -c "$(printf 'func\treturns')" || true)"
    testframework::assert_equal "1" "${hit}" "dump: func returns listed"
}

# ---------------------------------------------------------------------------
# File readers / Читатели уровня файла
# ---------------------------------------------------------------------------

file_fixture() {
    cat > "${TMP_DIR}/files.sh" <<'EOF'
#!/usr/bin/env bs
# @shell posix — reason
# @tier core — builtins
# @depends core/prereq
# @optdeps sh, ls
# @version 1.0.0
# @author BS
# @description Not a file key.
# @var SOMETHING
# @optdeps second value
EOF
}

test_file_attr() {
    local f="${TMP_DIR}/files.sh"
    file_fixture

    testframework::assert_equal "posix — reason" "$(bs_attrs_file_attr "${f}" shell)" "file_attr: shell value"
    testframework::assert_equal "core — builtins" "$(bs_attrs_file_attr "${f}" tier)" "file_attr: tier value"
    testframework::assert_equal "core/prereq" "$(bs_attrs_file_attr "${f}" depends)" "file_attr: depends value"
    testframework::assert_equal "sh, ls" "$(bs_attrs_file_attr "${f}" optdeps)" "file_attr: first @optdeps wins"
    testframework::assert_equal "1.0.0" "$(bs_attrs_file_attr "${f}" version)" "file_attr: version value"
    testframework::assert_equal "BS" "$(bs_attrs_file_attr "${f}" author)" "file_attr: author value"

    local rc
    rc=0
    bs_attrs_file_attr "${f}" description >/dev/null || rc=$?
    testframework::assert_equal "2" "${rc}" "file_attr: non-file key is rc 2"

    # Валидный file-ключ, отсутствующий в файле → rc 1.
    # Valid file key absent from the file → rc 1.
    cat > "${TMP_DIR}/noauthor.sh" <<'EOF'
# @shell posix
EOF
    rc=0
    bs_attrs_file_attr "${TMP_DIR}/noauthor.sh" author >/dev/null || rc=$?
    testframework::assert_equal "1" "${rc}" "file_attr: file key absent is rc 1"

    rc=0
    bs_attrs_file_attr "${f}" '' >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "2" "${rc}" "file_attr: empty key is rc 2"

    rc=0
    bs_attrs_file_attr "${TMP_DIR}/missing.sh" shell >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "file_attr: missing file is rc 1"
}

test_file_attrs() {
    local f="${TMP_DIR}/files.sh"
    file_fixture

    # Только 7 ключей уровня файла; @description и @var исключены.
    # Only the 7 file-level keys; @description and @var excluded.
    testframework::assert_equal "7" "$(bs_attrs_file_attrs "${f}" | wc -l)" "file_attrs: only file-level keys"
    testframework::assert_equal \
        "$(printf '2\tshell\tposix — reason')" \
        "$(bs_attrs_file_attrs "${f}" | sed -n 1p)" \
        "file_attrs: real line number, key, value"
    testframework::assert_equal \
        "$(printf '10\toptdeps\tsecond value')" \
        "$(bs_attrs_file_attrs "${f}" | sed -n 7p)" \
        "file_attrs: every occurrence listed"

    local rc
    rc=0
    bs_attrs_file_attrs "${TMP_DIR}/missing.sh" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "file_attrs: missing file is rc 1"
}

test_scan() {
    local f="${TMP_DIR}/files.sh"
    file_fixture

    # scan контекстно-независим: строки 2–10 — все 9 атрибутов.
    # scan is context-free: lines 2–10, all 9 attributes.
    testframework::assert_equal "9" "$(bs_attrs_scan "${f}" | wc -l)" "scan: every attribute line"
    testframework::assert_equal \
        "$(printf '2\tshell\tposix — reason')" \
        "$(bs_attrs_scan "${f}" | sed -n 1p)" \
        "scan: line number, key, value"

    # Файл без завершающего перевода строки: последняя строка тоже считается.
    # File without a trailing newline: the last line counts too.
    local f2="${TMP_DIR}/nonl.sh"
    printf '#!/bin/sh\n# @tier core' > "${f2}"
    testframework::assert_equal "1" "$(bs_attrs_scan "${f2}" | wc -l)" "scan: last line without newline"
    testframework::assert_equal \
        "$(printf '2\ttier\tcore')" \
        "$(bs_attrs_scan "${f2}")" \
        "scan: last line content"

    local rc
    rc=0
    bs_attrs_scan "${TMP_DIR}/missing.sh" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "scan: missing file is rc 1"
    rc=0
    bs_attrs_scan '' >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "scan: empty argument is rc 1"
}

# ---------------------------------------------------------------------------
# @var blocks / @var-блоки
# ---------------------------------------------------------------------------

test_var_block() {
    local f="${TMP_DIR}/vars.sh"
    cat > "${f}" <<'EOF'
# @var MY_VAR
# @type str
# @ops trim
# @default x
# @secret

MY_VAR=x

# @var OTHER
# @scope global
EOF

    testframework::assert_equal \
        "$(printf 'MY_VAR\ttype=str;ops=trim;default=x;secret=\nOTHER\tscope=global')" \
        "$(bs_attrs_var_block "${f}")" \
        "var_block: blocks flushed at blank line and at EOF"

    # Ключ без значения («# @secret») даёт пустое значение спеки.
    # A key without a value («# @secret») yields an empty spec value.
    testframework::assert_command \
        "bs_attrs_var_block '${f}' | grep -q 'secret='" \
        "var_block: valueless key present"

    local rc
    rc=0
    bs_attrs_var_block "${TMP_DIR}/missing.sh" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "var_block: missing file is rc 1"
}

# ---------------------------------------------------------------------------
# DocBlock tags / Теги DocBlock
# ---------------------------------------------------------------------------

test_func() {
    local f="${TMP_DIR}/funcs.sh"
    cat > "${f}" <<'EOF'
# @description Add two numbers.
# @param $1 a
# @param $2 b
# @returns the sum
f() { :; }

# @description Orphan: blank line resets
# @stdout nothing

g() { :; }

# @description X
some_code
# @description Y
h() { :; }

# @description Wrapped.
function wrapped() { :; }

if (
EOF

    testframework::assert_equal \
        "$(printf 'f\tdescription\tAdd two numbers.\nf\tparam\t$1 a\nf\tparam\t$2 b\nf\treturns\tthe sum\nh\tdescription\tY\nwrapped\tdescription\tWrapped.')" \
        "$(bs_attrs_func "${f}")" \
        "func: tags flushed under the definition, blank/code reset"

    local out
    out="$(bs_attrs_func "${f}")"
    testframework::assert_equal "0" "$(printf '%s\n' "${out}" | grep -c "$(printf '^g\t')" || true)" "func: buffer reset by blank line (g)"
    testframework::assert_equal "0" "$(printf '%s\n' "${out}" | grep -c "$(printf '^if\t')" || true)" "func: 'if (' is not a definition"

    local rc
    rc=0
    bs_attrs_func "${TMP_DIR}/missing.sh" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "func: missing file is rc 1"
}

# ---------------------------------------------------------------------------
# check / неизвестные ключи
# ---------------------------------------------------------------------------

test_check() {
    local f="${TMP_DIR}/check.sh"
    cat > "${f}" <<'EOF'
# @shell posix
# @tier core
# @description clean file
clean() { :; }
EOF
    testframework::assert_command "bs_attrs_check '${f}'" "check: clean file passes"

    cat > "${f}" <<'EOF'
# @shell posix
# @bogus x
# @match y
EOF
    local err_file="${TMP_DIR}/err.txt" rc
    rc=0
    bs_attrs_check "${f}" >/dev/null 2>"${err_file}" || rc=$?
    testframework::assert_equal "2" "${rc}" "check: unknown keys give rc 2"
    testframework::assert_command "grep -q 'unknown key @bogus' '${err_file}'" "check: reports @bogus"
    testframework::assert_command "grep -q 'unknown key @match' '${err_file}'" "check: reports @match"
    testframework::assert_command "grep -q ':2:' '${err_file}'" "check: reports the line number"

    rc=0
    bs_attrs_check "${TMP_DIR}/missing.sh" >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "check: missing file is rc 1"
}

# ---------------------------------------------------------------------------
# Pre-kernel consistency / Консистентность с pre-kernel readers
# ---------------------------------------------------------------------------

test_tier_reader_consistency() {
    # Зеркало: bs_shell_file_tier (bootstrap/shell.sh) берёт первое слово строки
    # «# @shell», реестр — то же значение целиком. Формат строк едина.
    # Mirror: bs_shell_file_tier (bootstrap/shell.sh) takes the first word of the
    # «# @shell» line, the registry the same value in full. The line format is uniform.
    local f="${TMP_DIR}/tier.sh"
    cat > "${f}" <<'EOF'
# @shell posix — reason
# @tier core — note
EOF
    testframework::assert_equal "posix" "$(bs_shell_file_tier "${f}")" "tier mirror: pre-kernel reader"
    testframework::assert_equal "posix — reason" "$(bs_attrs_file_attr "${f}" shell)" "tier mirror: registry value"
    local registry_val
    registry_val="$(bs_attrs_file_attr "${f}" shell)"
    testframework::assert_equal \
        "$(bs_shell_file_tier "${f}")" \
        "${registry_val%% *}" \
        "tier mirror: first word of the registry value"

    # Реальное дерево: для каждого core-файла с @shell значения совпадают.
    # Real tree: for every core file with @shell the values agree.
    local file val tier mismatches=0
    for file in "${BS_PROJECT_ROOT}"/core/*.sh; do
        val="$(bs_attrs_file_attr "${file}" shell || true)"
        [ -n "${val}" ] || continue
        tier="$(bs_shell_file_tier "${file}")"
        if [ "${tier}" != "${val%% *}" ]; then
            mismatches=$((mismatches + 1))
            echo "  tier mismatch: ${file}: pre-kernel=[${tier}] registry=[${val}]"
        fi
    done
    testframework::assert_equal "0" "${mismatches}" "tier mirror: whole core/ agrees"
}

test_depends_reader_consistency() {
    # Зеркало: bs_load_scan_depends (bootstrap/loader.sh) читает @depends из шапки;
    # реестр — тот же формат. Строки с trailing-комментарием loader обрезает,
    # поэтому они пропускаются (реестр комментарий сохраняет намеренно).
    # Mirror: bs_load_scan_depends (bootstrap/loader.sh) reads @depends from the
    # header; the registry uses the same format. Lines with a trailing comment are
    # stripped by the loader, so they are skipped (the registry keeps comments on
    # purpose).
    bs_load_scan_depends "${BS_PROJECT_ROOT}/core/attrs.sh"
    testframework::assert_equal "core/prereq" "${__bs_ld_depends}" "depends mirror: loader reads core/attrs.sh"

    local file line rest lv av mismatches=0
    for file in "${BS_PROJECT_ROOT}"/core/*.sh \
        "${BS_PROJECT_ROOT}"/bootstrap/*.sh \
        "${BS_PROJECT_ROOT}"/lib/*.sh \
        "${BS_PROJECT_ROOT}"/lib/*/*.sh; do
        [ -f "${file}" ] || continue
        line="$(grep -m1 '^# @depends' "${file}" 2>/dev/null || true)"
        [ -n "${line}" ] || continue
        rest="${line#'# @depends'}"
        case "${rest}" in
            *'#'*) continue ;;
        esac
        bs_load_scan_depends "${file}"
        lv="${__bs_ld_depends}"
        av="$(bs_attrs_file_attr "${file}" depends || true)"
        if [ "${lv}" != "${av}" ]; then
            mismatches=$((mismatches + 1))
            echo "  depends mismatch: ${file}: loader=[${lv}] registry=[${av}]"
        fi
    done
    testframework::assert_equal "0" "${mismatches}" "depends mirror: whole tree agrees"
}

test_format_uniformity() {
    # Формат всех attribute-строк едина: «# @ключ», колонка 0, ровно один пробел.
    # Every attribute line has the uniform format: «# @key», column 0, exactly
    # one space. No indented and no double-spaced attribute lines anywhere.
    local bad
    bad="$(grep -rn '^[[:space:]]\+# @\|^#  @' \
        "${BS_PROJECT_ROOT}"/core/*.sh \
        "${BS_PROJECT_ROOT}"/bootstrap/*.sh \
        "${BS_PROJECT_ROOT}"/lib/*.sh \
        "${BS_PROJECT_ROOT}"/lib/*/*.sh \
        "${BS_PROJECT_ROOT}"/scripts/*.sh 2>/dev/null | wc -l || true)"
    testframework::assert_equal "0" "${bad}" "format: no indented or double-spaced attribute lines"
}

# ---------------------------------------------------------------------------
# Real tree / Реальное дерево
# ---------------------------------------------------------------------------

test_real_tree() {
    testframework::assert_command "command -v bs_attrs_scan >/dev/null" "kernel: core/attrs loaded via core/var @depends"

    local file rc bad=0
    for file in "${BS_PROJECT_ROOT}"/core/*.sh \
        "${BS_PROJECT_ROOT}"/bootstrap/*.sh \
        "${BS_PROJECT_ROOT}"/lib/*.sh \
        "${BS_PROJECT_ROOT}"/lib/*/*.sh \
        "${BS_PROJECT_ROOT}"/scripts/*.sh; do
        [ -f "${file}" ] || continue
        rc=0
        bs_attrs_check "${file}" >/dev/null 2>&1 || rc=$?
        if [ "${rc}" -ne 0 ]; then
            bad=$((bad + 1))
            echo "  attrs check failed (rc=${rc}): ${file}"
        fi
    done
    testframework::assert_equal "0" "${bad}" "real tree: every framework file passes bs_attrs_check"
}

# ---------------------------------------------------------------------------
# CLI / `bs attrs`
# ---------------------------------------------------------------------------

test_cli() {
    local out_file="${TMP_DIR}/dump.txt" hit rc
    (cd "${BS_PROJECT_ROOT}" && "${TEST_BASH}" bs attrs) > "${out_file}"
    testframework::assert_equal "43" "$(wc -l < "${out_file}")" "cli: bs attrs dumps 43 entries"
    hit="$(grep -c "$(printf 'file\tshell')" "${out_file}" || true)"
    testframework::assert_equal "1" "${hit}" "cli: dump contains file shell"

    rc=0
    (cd "${BS_PROJECT_ROOT}" && "${TEST_BASH}" bs attrs check core/attrs.sh) >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "0" "${rc}" "cli: bs attrs check clean file rc 0"

    rc=0
    (cd "${BS_PROJECT_ROOT}" && "${TEST_BASH}" bs attrs bogus) >/dev/null 2>&1 || rc=$?
    testframework::assert_equal "1" "${rc}" "cli: unknown subcommand fails"

    (cd "${BS_PROJECT_ROOT}" && "${TEST_BASH}" bs attrs --help) > "${out_file}"
    hit="$(grep -c 'Usage:' "${out_file}" || true)"
    testframework::assert_equal "1" "${hit}" "cli: bs attrs --help"
}

main() {
    print_header "Attrs Unit Tests / Модульные тесты core/attrs"

    testframework::init
    setup_tmp

    testframework::section "Split / Разбор строк"
    test_split_valid_lines
    test_split_rejected_lines

    testframework::section "Registry / Реестр ключей"
    test_registry_file_keys
    test_registry_var_keys
    test_registry_func_and_known
    test_registry_dump

    testframework::section "File readers / Читатели файла"
    test_file_attr
    test_file_attrs
    test_scan

    testframework::section "Var blocks / @var-блоки"
    test_var_block

    testframework::section "DocBlock tags / Теги DocBlock"
    test_func

    testframework::section "Check / неизвестные ключи"
    test_check

    testframework::section "Pre-kernel consistency / Консистентность"
    test_tier_reader_consistency
    test_depends_reader_consistency
    test_format_uniformity

    testframework::section "Real tree / Реальное дерево"
    test_real_tree

    testframework::section "CLI / bs attrs"
    test_cli

    cleanup_tmp
    testframework::summary
}

main "$@"