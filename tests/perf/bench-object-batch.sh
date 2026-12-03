#!/usr/bin/env bs
# shellcheck shell=bash
# tests/perf/bench-object-batch.sh — scalar shell loop versus native object batch /
#   скалярный shell-цикл против нативного пакета объектов

set -euo pipefail

load "core/object"

# id присваивает object::new_to через bs_var_set, ShellCheck этого не видит /
# id is assigned by object::new_to via bs_var_set, which ShellCheck cannot follow
# shellcheck disable=SC2154

SCRIPT_DIR="$(bs::script_dir)"
PROJECT_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
readonly SCRIPT_DIR PROJECT_ROOT
readonly BENCH_OBJECT_BATCH_MAX_BOUND=1000000
readonly BENCH_OBJECT_BATCH_MAX_PROTOCOL_BYTES=16777216
readonly BENCH_OBJECT_BATCH_MAX_I64=9223372036854775807
BENCH_OBJECT_BATCH_TMP=""

bench_object_batch::usage() {
    printf 'Usage: bench-object-batch.sh shell|obj [COUNT] [ITERATIONS]\n' >&2
}

bench_object_batch::input_error() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 2
}

bench_object_batch::fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

bench_object_batch::cleanup() {
    [[ -z "${BENCH_OBJECT_BATCH_TMP}" ]] || rm -rf -- "${BENCH_OBJECT_BATCH_TMP}"
}

bench_object_batch::validate_bound() {
    local label="$1" value="$2" number
    [[ "${value}" =~ ^[1-9][0-9]*$ ]] || {
        printf 'ERROR: %s must be a canonical positive integer <= %s\n' \
            "${label}" "${BENCH_OBJECT_BATCH_MAX_BOUND}" >&2
        return 2
    }
    # Длину проверяем до арифметики: переполненная строка не должна попадать в $(( )). /
    # Check length before arithmetic: an overflowing string must never reach $(( )).
    (( ${#value} <= 7 )) || {
        printf 'ERROR: %s must be <= %s\n' "${label}" "${BENCH_OBJECT_BATCH_MAX_BOUND}" >&2
        return 2
    }
    number=$((10#${value}))
    if (( number > BENCH_OBJECT_BATCH_MAX_BOUND )); then
        printf 'ERROR: %s must be <= %s\n' "${label}" "${BENCH_OBJECT_BATCH_MAX_BOUND}" >&2
        return 2
    fi
    return 0
}

bench_object_batch::protocol_input_bytes() {
    local count="$1" iterations="$2"
    printf '%s\n' "$((5 + ${#count} + 1 + count * (${#iterations} + 3)))"
}

bench_object_batch::check_protocol_bytes() {
    local bytes="$1" number
    [[ "${bytes}" =~ ^[0-9]+$ ]] || return 2
    (( ${#bytes} <= 8 )) || return 2
    number=$((10#${bytes}))
    (( number <= BENCH_OBJECT_BATCH_MAX_PROTOCOL_BYTES )) || return 2
    return 0
}

bench_object_batch::check_operations() {
    local value="$1" max="${BENCH_OBJECT_BATCH_MAX_I64}" LC_ALL=C
    [[ "${value}" =~ ^[0-9]+$ ]] || return 2
    if (( ${#value} > ${#max} )); then return 2; fi
    if (( ${#value} == ${#max} )); then
        # Лексическое сравнение намеренно: арифметика 19-значных чисел может переполниться. /
        # Intentional lexical comparison: arithmetic on 19-digit values can overflow.
        # shellcheck disable=SC2071
        [[ "${value}" > "${max}" ]] && return 2
    fi
    return 0
}

bench_object_batch::check_checksum() {
    [[ "$1" == "$2" ]] || return 2
    return 0
}

bench_object_batch::verify_native() {
    local calls_file="$1" status_file="$2" stdout_file="$3" batch_rc="$4"
    local count="$5" iterations="$6" fallback_file="$7"
    local native_calls helper_status line line_no=0 stdout_bytes expected_bytes
    native_calls="$(<"${calls_file}")"
    [[ "${native_calls}" == add ]] || {
        bench_object_batch::fail "native execution unproven: expected exactly one add call"
    }
    [[ -f "${status_file}" ]] || {
        bench_object_batch::fail "native execution unproven: helper status file is missing"
    }
    helper_status="$(<"${status_file}")"
    [[ "${helper_status}" == 0 ]] || {
        bench_object_batch::fail "obj helper failed with status ${helper_status}"
    }
    (( batch_rc == 0 )) || {
        bench_object_batch::fail "object::batch_add failed with status ${batch_rc}"
    }
    [[ -f "${stdout_file}" ]] || {
        bench_object_batch::fail "native stdout proof failed: captured stdout is missing"
    }
    stdout_bytes="$(wc -c < "${stdout_file}")" || {
        bench_object_batch::fail "native stdout proof failed: cannot size captured stdout"
    }
    expected_bytes=$((count * (${#iterations} + 1)))
    (( stdout_bytes == expected_bytes )) || {
        bench_object_batch::fail "native stdout proof failed: expected ${expected_bytes} bytes, got ${stdout_bytes}"
    }
    while :; do
        line=""
        if IFS= read -r line; then
            line_no=$((line_no + 1))
            (( line_no <= count )) || {
                bench_object_batch::fail "native stdout proof failed: too many lines"
            }
            [[ "${line}" == "${iterations}" ]] || {
                bench_object_batch::fail "native stdout proof failed: line ${line_no} expected '${iterations}'"
            }
        else
            [[ -z "${line}" ]] || {
                bench_object_batch::fail "native stdout proof failed: missing final newline"
            }
            break
        fi
    done < "${stdout_file}"
    (( line_no == count )) || {
        bench_object_batch::fail "native stdout proof failed: expected ${count} lines, got ${line_no}"
    }
    [[ ! -e "${fallback_file}" ]] || {
        bench_object_batch::fail "native execution unproven: shell computation fallback was called"
    }
}

bench_object_batch::main() {
    local mode count iterations count_num iterations_num operations protocol_bytes
    local backend build_rc build_err wrapper calls_file status_file stdout_file
    local fallback_file shell_compute_original
    local start end internal_ms checksum batch_rc=0 value id
    local -a ids=()

    mode=${1-}
    case "${mode}" in
        shell|obj) shift ;;
        *) bench_object_batch::usage; exit 2 ;;
    esac
    [[ $# -le 2 ]] || {
        printf 'Too many arguments / Слишком много аргументов\n' >&2
        bench_object_batch::usage
        exit 2
    }

    # Значение по умолчанию — только для отсутствующего аргумента; явная пустота неверна. /
    # Default only an absent argument; an explicitly empty value is invalid.
    count=${1-100}
    iterations=${2-100}
    bench_object_batch::validate_bound COUNT "${count}" || exit 2
    bench_object_batch::validate_bound ITERATIONS "${iterations}" || exit 2
    count_num=$((10#${count}))
    iterations_num=$((10#${iterations}))
    if (( count_num > BENCH_OBJECT_BATCH_MAX_I64 / iterations_num )); then
        bench_object_batch::input_error "COUNT * ITERATIONS is not representable"
    fi
    operations=$((count_num * iterations_num))
    bench_object_batch::check_operations "${operations}" || {
        bench_object_batch::input_error "COUNT * ITERATIONS is not representable"
    }
    protocol_bytes="$(bench_object_batch::protocol_input_bytes "${count}" "${iterations}")"
    bench_object_batch::check_protocol_bytes "${protocol_bytes}" || {
        bench_object_batch::input_error "protocol input is ${protocol_bytes} bytes; maximum is 16777216"
    }

    if [[ "${mode}" == obj ]]; then
        if ! command -v head >/dev/null 2>&1 || ! head -c 0 /dev/null >/dev/null 2>&1; then
            printf 'SKIP: native benchmark requires POSIX head -c\n' >&2
            return 0
        fi

        BENCH_OBJECT_BATCH_TMP="$(mktemp -d)" || {
            bench_object_batch::fail "cannot create benchmark temporary directory"
        }
        bs_cleanup_add bench_object_batch::cleanup
        build_err="${BENCH_OBJECT_BATCH_TMP}/builder.stderr"
        build_rc=0
        backend="$(sh "${PROJECT_ROOT}/scripts/build_obj_helper.sh" 2>"${build_err}")" || build_rc=$?
        # Диагностику сборщика сохраняем и при успехе, и при отказе. /
        # Preserve builder diagnostics on both success and failure.
        cat "${build_err}" >&2
        if (( build_rc != 0 )); then
            if grep -q '^NO_COMPILER:' "${build_err}"; then
                printf 'SKIP: no C compiler; native benchmark unavailable\n' >&2
                return 0
            fi
            bench_object_batch::fail "obj helper build failed with status ${build_rc}"
        fi
        [[ "${backend}" == /* && -f "${backend}" && -x "${backend}" ]] || {
            bench_object_batch::fail "builder did not return an absolute executable helper path"
        }

        wrapper="${BENCH_OBJECT_BATCH_TMP}/obj-wrapper"
        calls_file="${BENCH_OBJECT_BATCH_TMP}/obj.calls"
        status_file="${BENCH_OBJECT_BATCH_TMP}/obj.status"
        stdout_file="${BENCH_OBJECT_BATCH_TMP}/obj.stdout"
        : > "${calls_file}"
        : > "${stdout_file}"
        cat > "${wrapper}" <<'WRAPPER'
#!/bin/sh
printf '%s\n' "${1-}" >> "$BENCH_OBJECT_BATCH_CALLS"
"$BENCH_OBJECT_BATCH_REAL" "$@" > "$BENCH_OBJECT_BATCH_STDOUT"
rc=$?
cat "$BENCH_OBJECT_BATCH_STDOUT"
forward_rc=$?
if [ "$forward_rc" -ne 0 ]; then rc=$forward_rc; fi
printf '%s\n' "$rc" > "$BENCH_OBJECT_BATCH_STATUS"
exit "$rc"
WRAPPER
        chmod +x "${wrapper}"
        export BENCH_OBJECT_BATCH_REAL="${backend}"
        export BENCH_OBJECT_BATCH_CALLS="${calls_file}"
        export BENCH_OBJECT_BATCH_STATUS="${status_file}"
        export BENCH_OBJECT_BATCH_STDOUT="${stdout_file}"
        export BS_OBJ_BACKEND="${wrapper}"
        [[ "$(object::backend)" == obj ]] || {
            bench_object_batch::fail "native backend wrapper was not selected"
        }

        # Нативный ряд доказателен только без shell-пересчёта. Сохраняем исходный
        # приватный вычислитель и оборачиваем его маркером перед измеряемым пакетом.
        # A native row is proven only without shell recomputation. Preserve the
        # original private compute function and wrap it with a marker before timing.
        fallback_file="${BENCH_OBJECT_BATCH_TMP}/shell-fallback"
        shell_compute_original="$(declare -f bs_obj__batch_compute_shell)"
        shell_compute_original="${shell_compute_original/bs_obj__batch_compute_shell/bs_obj__batch_compute_shell_original}"
        eval "$shell_compute_original"
        bs_obj__batch_compute_shell() {
            printf 'called\n' >> "$fallback_file"
            bs_obj__batch_compute_shell_original
        }
    else
        unset BS_OBJ_BACKEND
    fi

    object::class bench_counter
    object::field bench_counter count 0
    for ((i=0; i<count_num; i++)); do
        object::new_to id bench_counter
        ids+=("${id}")
    done

    start=$(date +%s%N)
    if [[ "${mode}" == obj ]]; then
        object::batch_add count "${iterations}" "${ids[@]}" || batch_rc=$?
    else
        for ((i=0; i<iterations_num; i++)); do
            for id in "${ids[@]}"; do
                value="$(object::get "${id}" count)"
                object::set "${id}" count "$((value + 1))"
            done
        done
    fi
    end=$(date +%s%N)
    internal_ms=$(( (end-start)/1000000 ))

    if [[ "${mode}" == obj ]]; then
        bench_object_batch::verify_native "${calls_file}" "${status_file}" "${stdout_file}" \
            "${batch_rc}" "${count}" "${iterations}" "${fallback_file}"
    fi

    checksum=0
    for id in "${ids[@]}"; do
        value="$(object::get "${id}" count)"
        checksum=$((checksum + value))
    done
    bench_object_batch::check_checksum "${operations}" "${checksum}" || {
        bench_object_batch::fail "checksum mismatch: expected ${operations}, got ${checksum}"
    }

    printf 'mode=%s objects=%s operations=%s internal_ms=%s checksum=%s\n' \
        "${mode}" "${count}" "${operations}" "${internal_ms}" "${checksum}"
}

bench_object_batch::main "$@"
