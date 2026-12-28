#!/usr/bin/env bs
# shellcheck shell=bash
# tests/validatedocs.sh — documentation structure lint
# tests/validatedocs.sh — линт структуры документации
#
# Проверяет README.md, README.en.md, documentation/**/*.md и examples/*.md:
#   A. парность ru/en: каждому documentation/ru/X.md соответствует
#      documentation/en/X.md и наоборот; README.md ↔ README.en.md
#   B. внутренние markdown-ссылки разрешаются (вне кодовых блоков; %XX
#      декодируется; http(s)/mailto/анкоры пропускаются; file:// запрещён —
#      машинно-зависимые пути в доках непереносимы)
#   C. кодовые блоки сбалансированы (чётное число строк, начинающихся с ```)
#   D. гигиена markdown: нет CRLF, нет UTF-8 BOM, нет zero-width символов
#      (U+200B..U+200D, U+FEFF, U+00AD)
#
# Checks README.md, README.en.md, documentation/**/*.md and examples/*.md:
#   A. ru/en pairing: every documentation/ru/X.md has a documentation/en/X.md
#      counterpart and vice versa; README.md ↔ README.en.md
#   B. internal markdown links resolve (outside code fences; %XX decoded;
#      http(s)/mailto/anchors skipped; file:// rejected — machine-specific
#      paths in docs are never portable)
#   C. code fences are balanced (even number of lines starting with ```)
#   D. markdown hygiene: no CRLF, no UTF-8 BOM, no zero-width characters
#      (U+200B..U+200D, U+FEFF, U+00AD)
#
# Exit codes / Коды выхода:
#   0 — нет находок / no findings
#   1 — есть находки / findings exist

set -euo pipefail

# Корень проекта от расположения скрипта: проверка работает из любого каталога
# Project root from the script location: validation works from any directory
# shell-gate: исполняемый раннер вне bs; $0 — единственный источник пути / a runner executed outside bs; $0 is the only source of its path
readonly SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
readonly BS_PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${BS_PROJECT_ROOT}"
shopt -s globstar

# Общий фреймворк: print_header, цвета и гейт NO_COLOR / TERM=dumb / не-tty
# Shared framework: print_header, colors and the NO_COLOR / TERM=dumb / non-tty gate
source "${SCRIPT_DIR}/testframework.sh"

declare -gi FINDINGS=0
declare -gi FILES=0

# @description Сообщить о находке / Report a finding
report() {
    local -r file="$1" line="$2" sev="$3" msg="$4"
    FINDINGS=$(( FINDINGS + 1 ))
    local color="${YELLOW}"
    [[ "${sev}" == "ERROR" ]] && color="${RED}"
    echo -e "${color}✗ ${file}:${line} [${sev}] ${msg}${NC}"
}

# @description Декодировать %XX-последовательности в аргументе / Decode %XX sequences in the argument
# @returns Декодированная строка на stdout / the decoded string on stdout
pct_decode() {
    local -r s="$1"
    local out="" rest="${s}"
    while [[ "${rest}" =~ ^([^%]*)%([0-9a-fA-F]{2})(.*)$ ]]; do
        out+="${BASH_REMATCH[1]}"
        out+="$(LC_ALL=C printf "\\x${BASH_REMATCH[2]}")"
        rest="${BASH_REMATCH[3]}"
    done
    printf '%s%s' "${out}" "${rest}"
}

# @description Проверить цель одной markdown-ссылки / Check the target of one markdown link
check_link_target() {
    local -r file="$1" lineno="$2" target="$3" dir="$4"
    local -r title_re='^(.*)\ "([^"]*)"$'
    local decoded p
    decoded="$(pct_decode "${target}")"
    decoded="${decoded%%#*}" # якорь не проверяем / anchors are not validated
    # хвост « путь "Title"»: кавычковый markdown-заголовок не часть пути
    # / a « path "Title"» tail: the quoted markdown title is not part of the path
    if [[ "${decoded}" =~ ${title_re} ]]; then
        decoded="${BASH_REMATCH[1]}"
    fi
    case "${decoded}" in
        "" | http://* | https://* | mailto:*)
            return 0 # якорь той же страницы и внешние ссылки не проверяем / same-page anchors and external links are not checked
            ;;
    esac
    if [[ "${decoded}" == file://* ]]; then
        report "${file}" "${lineno}" "ERROR" "machine-specific file:// link: ${target} (use a repo-relative path)"
        return 0
    fi
    if [[ "${decoded}" == /* ]]; then
        # абсолютный путь в доке относим к корню репозитория / a root-absolute doc path is repo-relative
        p="${BS_PROJECT_ROOT}${decoded}"
    else
        p="${dir}/${decoded}"
    fi
    if [[ -e "${p}" ]]; then
        return 0
    fi
    report "${file}" "${lineno}" "ERROR" "broken link: (${target}) does not resolve"
}

# @description Проверить ссылки одного файла / Check the links of one file
check_links() {
    local -r file="$1"
    local -r dir="$(dirname "${file}")"
    local hit lineno link target
    while IFS= read -r hit; do
        lineno="${hit%%:*}"
        link="${hit#*:}" # [text](target)
        target="${link#*](}"
        target="${target%)}"
        check_link_target "${file}" "${lineno}" "${target}" "${dir}"
    done < <(awk '
        /^```/ { infence = !infence; next }
        infence { next }
        {
            # инлайн-код живых ссылок не содержит / inline code holds no live links
            gsub(/`[^`]*`/, "")
            s = $0
            while (match(s, /\[[^]]*\]\([^)]*\)/)) {
                print NR ":" substr(s, RSTART, RLENGTH)
                s = substr(s, RSTART + RLENGTH)
            }
        }
    ' "${file}")
}

# @description Чётность числа кодовых блоков / Code fence parity
check_fences() {
    local -r file="$1"
    local -i n
    n="$(awk '/^```/{c++} END{print c+0}' "${file}")"
    if (( n % 2 != 0 )); then
        report "${file}" 0 "ERROR" "unbalanced code fences: ${n} fence lines (odd)"
    fi
}

# @description Гигиена markdown: CRLF, BOM, zero-width / Markdown hygiene: CRLF, BOM, zero-width
check_hygiene() {
    local -r file="$1"
    if LC_ALL=C grep -q $'\r' "${file}"; then
        report "${file}" 0 "ERROR" "CRLF line ending found (use LF)"
    fi
    if [[ "$(head -c 3 "${file}")" == $'\xef\xbb\xbf' ]]; then
        report "${file}" 0 "ERROR" "UTF-8 BOM at start of file"
    fi
    if LC_ALL=C grep -q -e $'\xe2\x80\x8b' -e $'\xe2\x80\x8c' -e $'\xe2\x80\x8d' -e $'\xef\xbb\xbf' -e $'\xc2\xad' "${file}"; then
        report "${file}" 0 "ERROR" "zero-width character (U+200B..U+200D, U+FEFF or U+00AD)"
    fi
}

# @description Парность ru/en / ru/en pairing
check_pairs() {
    local f rel
    while IFS= read -r f; do
        rel="${f#documentation/ru/}"
        if [[ ! -f "documentation/en/${rel}" ]]; then
            report "${f}" 0 "ERROR" "no en counterpart: documentation/en/${rel}"
        fi
    done < <(find documentation/ru -type f -name '*.md' | sort)
    while IFS= read -r f; do
        rel="${f#documentation/en/}"
        if [[ ! -f "documentation/ru/${rel}" ]]; then
            report "${f}" 0 "ERROR" "no ru counterpart: documentation/ru/${rel}"
        fi
    done < <(find documentation/en -type f -name '*.md' | sort)
    if [[ ! -f README.en.md ]]; then
        report "README.md" 0 "ERROR" "no en counterpart: README.en.md"
    fi
    if [[ ! -f README.md ]]; then
        report "README.en.md" 0 "ERROR" "no ru counterpart: README.md"
    fi
}

# Основная функция
main() {
    print_header "Documentation Lint / Линт документации"

    check_pairs

    local doc
    while IFS= read -r doc; do
        [[ -f "${doc}" ]] || continue
        FILES=$(( FILES + 1 ))
        check_links "${doc}"
        check_fences "${doc}"
        check_hygiene "${doc}"
    done < <(printf '%s\n' README.md README.en.md documentation/**/*.md examples/*.md 2>/dev/null | sort -u)

    echo
    echo -e "${YELLOW}Files checked / Файлов проверено: ${FILES}${NC}"
    if (( FINDINGS > 0 )); then
        echo -e "${RED}✗ ${FINDINGS} finding(s) / находок: ${FINDINGS}${NC}"
        return 1
    fi
    echo -e "${GREEN}✓ No findings / Находок нет${NC}"
    return 0
}

main "$@"