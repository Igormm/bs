#!/bin/sh
# shellcheck shell=sh
# @shell posix — cc/gcc/clang, cksum, mktemp, chmod; no bash constructs / cc/gcc/clang, cksum, mktemp, chmod; без конструкций bash
# @tier dev — an optional build step; the runtime needs no compiler / опциональный шаг сборки; рантайму компилятор не нужен
#
# scripts/build_obj_helper.sh — собрать опциональный C-хелпер пакетного сложения
# libexec/obj.c в кэш-каталог и напечатать путь бинарника. Это ОПЦИОНАЛЬНО:
# объектная модель core/object.sh работает без компилятора; хелпер лишь ускоряет
# пакетные операции над целыми числами (протокол OBJ1).
# scripts/build_obj_helper.sh — build the optional C batch-add helper libexec/obj.c
# into the cache directory and print the binary path. It is OPTIONAL: the
# core/object.sh object model works without a compiler; the helper only speeds up
# batch integer operations (the OBJ1 protocol).
#
# Использование / Usage:
#   sh scripts/build_obj_helper.sh           # собрать (если ещё нет) и напечатать путь / build and print the path
#   sh scripts/build_obj_helper.sh --check   # пересобрать принудительно / force a rebuild
#   CC=/path/cc sh scripts/build_obj_helper.sh
#
# Exit 0 — путь напечатан; 1 — NO_COMPILER или BUILD_FAILED; 2 — плохие аргументы
# (BUILD_FAILED). Только NO_COMPILER означает чистый fallback без компилятора.
# Exit 0 — path printed; 1 — NO_COMPILER or BUILD_FAILED; 2 — bad arguments
# (BUILD_FAILED). Only NO_COMPILER means a clean compiler-less fallback.

set -eu

# Каталог скрипта (не cwd): src ищется рядом с самим скриптом / The script's own
# directory (not the cwd): src is resolved next to the script itself
script_dir=.
case "$0" in
  */*) script_dir=${0%/*} ;;
esac
src="${script_dir}/../libexec/obj.c"
protocol=1
check=0
CC=${CC:-}
cc_path=''
stage_dir=''

build_failed() {
  printf 'BUILD_FAILED: build_obj_helper: %s\n' "$*" >&2
  exit 1
}

usage() {
  printf '%s\n' \
    'Usage: scripts/build_obj_helper.sh [--check]' \
    '' \
    '  --check  rebuild even when a cached binary exists' \
    '' \
    'Uses the CC variable, else cc/gcc/clang. Prints the binary path on success.'
}

cleanup() {
  if [ -n "$stage_dir" ]; then
    rm -rf "$stage_dir" || :
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) check=1 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    --*)
      printf 'BUILD_FAILED: build_obj_helper: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2 ;;
    *) break ;;
  esac
  shift
done

if [ "$#" -gt 0 ]; then
  printf 'BUILD_FAILED: build_obj_helper: unexpected argument: %s\n' "$1" >&2
  exit 2
fi

[ -f "$src" ] || build_failed "source file missing: $src"

cache=${BS_CACHE_DIR:-"${XDG_CACHE_HOME:-"${HOME:-/tmp}/.cache"}/bs"}
case "$cache" in
  /*) ;;
  *)
    if [ -n "${BS_CACHE_DIR:-}" ]; then
      build_failed "BS_CACHE_DIR must be an absolute path: $cache"
    fi
    build_failed "cache directory must be an absolute path: $cache" ;;
esac

find_cc() {
  if [ -n "$CC" ]; then
    cc_path=$(command -v "$CC" 2>/dev/null) || cc_path=''
  fi
  if [ -z "$cc_path" ]; then
    for c in cc gcc clang; do
      if cc_path=$(command -v "$c" 2>/dev/null); then
        CC=$c
        break
      fi
    done
  fi
  [ -n "$cc_path" ]
}

find_cc || {
  printf 'NO_COMPILER: build_obj_helper: no C compiler (cc/gcc/clang); the shell object model is the fallback / нет компилятора; фолбэк — объектная модель shell\n' >&2
  exit 1
}

# Относительный путь компилятора превращается в абсолютный ДО ключа кэша.
# A relative compiler path becomes absolute BEFORE it enters the cache key.
case "$cc_path" in
  /*) ;;
  */*)
    cc_dir=${cc_path%/*}
    cc_dir=$(cd "$cc_dir" 2>/dev/null && pwd -P) || build_failed "cannot resolve compiler directory: $cc_dir"
    cc_path="${cc_dir}/${cc_path##*/}" ;;
esac

umask 077
mkdir -p "$cache" || build_failed "cannot create cache directory: $cache"
stage_dir=$(mktemp -d "${cache}/.obj-build.XXXXXX") || build_failed "cannot create private staging directory in: $cache"
trap cleanup 0
trap 'exit 1' 1 2 3 15

version_file="${stage_dir}/compiler.version"
if "$cc_path" --version >"$version_file"; then
  :
else
  version_rc=$?
  build_failed "compiler version command failed with status ${version_rc}: $cc_path"
fi

sum_line=$(cksum "$src") || build_failed "cannot checksum source: $src"
sum=${sum_line%% *}
cc_path_line=$(printf '%s' "$cc_path" | cksum) || build_failed "cannot checksum compiler path: $cc_path"
cc_path_sum=${cc_path_line%% *}
cc_version_line=$(cksum "$version_file") || build_failed "cannot checksum compiler version output"
cc_version_sum=${cc_version_line%% *}
cc_name=${cc_path##*/}
out="${cache}/obj-${protocol}-${sum}-${cc_name}-${cc_path_sum}-${cc_version_sum}"

if [ "$check" = 1 ] || [ ! -f "$out" ] || [ ! -x "$out" ]; then
  [ ! -d "$out" ] || build_failed "cache output is a directory: $out"
  tmp="${stage_dir}/obj"
  if "$cc_path" -std=c99 -O2 -Wall -Wextra -o "$tmp" "$src" 1>&2; then
    :
  else
    compile_rc=$?
    build_failed "$cc_path failed to compile $src with status ${compile_rc}"
  fi
  chmod 0700 "$tmp" || build_failed "cannot set helper mode 0700: $tmp"
  mv "$tmp" "$out" || build_failed "cannot install helper into cache: $out"
fi

[ -f "$out" ] && [ -x "$out" ] || build_failed "cached helper is not a regular executable: $out"
printf '%s\n' "$out"
