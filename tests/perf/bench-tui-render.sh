#!/usr/bin/env bs
# shellcheck shell=bash
# tests/perf/bench-tui-render.sh — micro-benchmark for lib/tui/tui.sh hot paths
# tests/perf/bench-tui-render.sh — микро-бенчмарк горячих путей lib/tui/tui.sh
#
# Pure-bash in-memory benchmark; no real terminal. Each scenario runs N
# frames through one of the framework primitives and prints mean/min/max.
# Прогон чисто bash, в памяти; реальный терминал не трогается. Каждый
# сценарий даёт N кадров через один примитив; печатает mean/min/max.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
readonly SCRIPT_DIR
PROJECT_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
readonly PROJECT_ROOT
cd -- "${PROJECT_ROOT}"

frames=200
size_cols=120
size_lines=40
json_file=""

while (( $# > 0 )); do
    case "$1" in
        --frames)  frames="$2"; shift 2 ;;
        --frames=*) frames="${1#*=}"; shift ;;
        --cols)    size_cols="$2"; shift 2 ;;
        --cols=*)   size_cols="${1#*=}"; shift ;;
        --lines)   size_lines="$2"; shift 2 ;;
        --lines=*)  size_lines="${1#*=}"; shift ;;
        --json)    json_file="$2"; shift 2 ;;
        --json=*)  json_file="${1#*=}"; shift ;;
        -h|--help)
            cat <<USAGE
Usage: $0 [--frames N] [--cols N] [--lines N] [--json FILE]
USAGE
            exit 0;;
        *) printf 'bench-tui-render: unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done
[[ "${frames}" =~ ^[1-9][0-9]*$ ]] || { printf 'frames must be positive integer\n' >&2; exit 2; }

export BS_ROOT="${PROJECT_ROOT}" BS_HOME="${PROJECT_ROOT}" BS_SILENT=1
# shellcheck disable=SC1091
. "${PROJECT_ROOT}/bootstrap/init.sh"
load "lib/tui/tui"

TUI_COLS="${size_cols}"
TUI_LINES="${size_lines}"

now_us() {
    local raw
    if [[ -n "${EPOCHREALTIME:-}" ]]; then
        raw="${EPOCHREALTIME//[.,]/}"
        printf '%s' "$((10#${raw}))"
        return 0
    fi
    raw="$(date +%s%N 2>/dev/null || true)"
    if [[ "${raw}" =~ ^[0-9]+$ ]]; then
        printf '%s' "$((raw / 1000))"
        return 0
    fi
    printf 'bench-tui-render: bash EPOCHREALTIME or date +%%s%%N required\n' >&2
    return 1
}

# Стандартный sshd_wizard-подобный сценарий, разбитый на изолированные
# стадии, чтобы можно было понять, что именно жрёт время.
declare -ga BS_LABELS=( Port PasswordAuthentication PermitRootLogin UsePAM \
    Banner ChallengeResponseAuthentication KbdInteractiveAuthentication \
    AcceptEnv AllowAgentForwarding AllowTcpForwarding X11Forwarding \
    PermitUserEnvironment PermitTunnel ForceCommand ClientAliveInterval \
    ClientAliveCountMax LoginGraceTime MaxAuthTries MaxSessions Subsystem )

# Bench A: только рендер после полной отрисовки буфера x/y.
bench_render_full() {
    local i j
    tui::buf::clear >/dev/null
    for (( i = 0; i < TUI_LINES; i++ )); do
        for (( j = 0; j < TUI_COLS; j++ )); do
            tui::put "$(( i + 1 ))" "$(( j + 1 ))" "x" ""
        done
    done
    tui::render >/dev/null
}

# Bench B: только рендер diff (тот же буфер, ничего не изменилось).
# Это то, что делается КАЖДЫЙ кадр при нажатии клавиш в wizard'е.
bench_render_diff_only() {
    tui::buf::clear >/dev/null
    local i j
    for (( i = 0; i < TUI_LINES; i++ )); do
        for (( j = 0; j < TUI_COLS; j++ )); do
            tui::put "$(( i + 1 ))" "$(( j + 1 ))" "x" ""
        done
    done
    tui::render >/dev/null
    # вторая итерация render: диф должен быть пустым, если буфер не менялся
    tui::render >/dev/null
}

# Bench C: wizard-like полный кадр + кеш стилей.
bench_render_wizard() {
    tui::buf::clear >/dev/null
    tui::border::set rounded
    tui::box 1 1 $(( TUI_COLS / 4 )) $(( TUI_LINES - 2 )) "Sections"
    tui::box 1 $(( TUI_COLS / 4 + 2 )) $(( 3 * TUI_COLS / 4 - 2 )) $(( TUI_LINES - 2 )) "Params"
    tui::box $(( TUI_LINES - 5 )) 1 "${TUI_COLS}" 5 "Tip"
    tui::list 3 $(( TUI_COLS / 4 + 4 )) $(( 3 * TUI_COLS / 4 - 6 )) $(( TUI_LINES - 11 )) \
        BS_LABELS 0 ""
    tui::statusbar "↑↓ · Enter · E editor · Pg pager · q quit" ""
    tui::render >/dev/null
}

# Bench D: 200 вызовов tui::style (20 разных аргументов × 10).
# loader для tui::style fork-free на сегодняшний день НЕ fork-free на стороне
# вызывающего: $(tui::style ...) захватывает stdout через subshell.
bench_style_subshell() {
    local out
    local i
    for (( i = 0; i < 20; i++ )); do
        out="$(tui::style bold)"
        out="$(tui::style bold red)"
        out="$(tui::style bold reverse cyan)"
        out="$(tui::style dim)"
        out="$(tui::style bg_black white)"
        out="$(tui::style bold cyan)"
        out="$(tui::style bold green)"
        out="$(tui::style bold reverse green)"
        out="$(tui::style bold magenta)"
        out="$(tui::style reverse cyan)"
    done
}

declare -a results=()
run_scenario() {
    local label="$1" fn="$2"
    local -i i start end delta sum=0 GC_min=-1 GC_max=0
    "${fn}" >/dev/null 2>&1 || true   # warmup
    for (( i = 0; i < frames; i++ )); do
        start="$(now_us)"
        "${fn}" >/dev/null 2>&1
        end="$(now_us)"
        delta=$(( end - start ))
        sum=$(( sum + delta ))
        (( GC_min < 0 || delta < GC_min )) && GC_min="${delta}"
        (( delta > GC_max )) && GC_max="${delta}"
    done
    local mean ms_min ms_max
    mean=$(awk -v s="${sum}" -v n="${frames}" 'BEGIN { printf "%.3f", s / n / 1000 }')
    ms_min=$(awk -v m="${GC_min}" 'BEGIN { printf "%.3f", m / 1000 }')
    ms_max=$(awk -v m="${GC_max}" 'BEGIN { printf "%.3f", m / 1000 }')
    printf '%-30s %5d frames  mean %9s ms  min %9s ms  max %9s ms\n' \
        "${label}" "${frames}" "${mean}" "${ms_min}" "${ms_max}"
    results+=("${label}|${mean}|${ms_min}|${ms_max}")
}

printf 'BS TUI render benchmark / Бенчмарк рендера lib/tui\n'
printf 'Frames / Кадров: %d, screen / Экран: %dx%d\n\n' "${frames}" "${TUI_COLS}" "${TUI_LINES}"
run_scenario "render_full_put" bench_render_full
run_scenario "render_diff_only" bench_render_diff_only
run_scenario "render_wizard"    bench_render_wizard
run_scenario "style_subshell×200" bench_style_subshell

write_json() {
    local file="${1:?output file}"
    local r label sep="    "
    mkdir -p -- "$(dirname -- "${file}")"
    {
        printf '{\n  "frames": %s, "cols": %s, "lines": %s,\n  "results": [\n' \
            "${frames}" "${TUI_COLS}" "${TUI_LINES}"
        for r in "${results[@]}"; do
            IFS='|' read -r label mean mins maxs <<<"${r}"
            printf '%s{"scenario":"%s","mean_ms":%s,"min_ms":%s,"max_ms":%s}\n' \
                "${sep}" "${label}" "${mean}" "${mins}" "${maxs}"
            sep="    ,"
        done
        printf '  ]\n}\n'
    } > "${file}"
    printf '\nJSON → %s\n' "${file}"
}

if [[ -n "${json_file}" ]]; then
    write_json "${json_file}"
fi

exit 0
