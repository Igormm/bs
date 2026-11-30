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

usage() {
    printf 'Usage: bench-object-batch.sh shell|obj [COUNT] [ITERATIONS]\n' >&2
}

mode=${1:-}
case "${mode}" in
    shell|obj) shift ;;
    *) usage; exit 2 ;;
esac
[[ $# -le 2 ]] || {
    printf 'Too many arguments / Слишком много аргументов\n' >&2
    usage
    exit 2
}
count=${1:-100}
iterations=${2:-100}
[[ "${count}" =~ ^[1-9][0-9]*$ && "${iterations}" =~ ^[1-9][0-9]*$ ]] || {
    printf 'COUNT and ITERATIONS must be positive integers\n' >&2
    exit 2
}

if [[ "${mode}" == obj ]]; then
    backend="$(sh "${PROJECT_ROOT}/scripts/build_obj_helper.sh")" || {
        printf 'SKIP: no C compiler; native benchmark unavailable\n' >&2
        exit 0
    }
    export BS_OBJ_BACKEND="${backend}"
else
    unset BS_OBJ_BACKEND
fi

object::class bench_counter
object::field bench_counter count 0
ids=()
for ((i=0; i<count; i++)); do
    object::new_to id bench_counter
    ids+=("${id}")
done

start=$(date +%s%N)
if [[ "${mode}" == obj ]]; then
    object::batch_add count "${iterations}" "${ids[@]}"
else
    for ((r=0; r<iterations; r++)); do
        for id in "${ids[@]}"; do
            value="$(object::get "${id}" count)"
            object::set "${id}" count "$((value + 1))"
        done
    done
fi
end=$(date +%s%N)

checksum=0
for id in "${ids[@]}"; do
    value="$(object::get "${id}" count)"
    checksum=$((checksum + value))
done

printf 'mode=%s objects=%s operations=%s internal_ms=%s checksum=%s\n' \
    "${mode}" "${count}" "$((count * iterations))" "$(( (end-start)/1000000 ))" "${checksum}"
