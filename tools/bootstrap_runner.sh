#!/bin/sh
# Bootstraps the compiled Blood runner using the toolchain's own `blood` compiler.
# Usage: bootstrap_runner.sh <blood_bin> <sysroot_k2> <manifest_file> <runner_src> <out_bin> [entry]
set -eu

blood_bin=$1
sysroot=$2
manifest=$3
runner_src=$4
out=$5
entry=${6:-blood_runner.main}

abs() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s/%s\n' "$(pwd)" "$1" ;;
  esac
}

blood_abs=$(abs "$blood_bin")
std_store=$(dirname "$(abs "$sysroot")")
out_abs=$(abs "$out")
if [ -n "${BLOOD_CC:-}" ]; then
  case "$BLOOD_CC" in
    */*) BLOOD_CC=$(abs "$BLOOD_CC"); export BLOOD_CC ;;
  esac
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/blood_runner_bootstrap.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/ws" "$work/cache/objs" "$work/cache/pkgs"
cp -L "$manifest" "$work/ws/package.blood"
cp -L "$runner_src" "$work/ws/runner.blood"
chmod u+w "$work/ws/package.blood" "$work/ws/runner.blood"

export BLOOD_DB="$work/db"
export BLOOD_CACHE_DIR="$work/cache"
export BLOOD_OBJ_CACHE="$work/cache/objs"
export BLOOD_PKG_CACHE="$work/cache/pkgs"
export BLOOD_STD_STORE="$std_store"
export BLOOD_TOOLCHAIN=local
export BLOOD_TOOLCHAIN_AUTO=0
export BLOOD_OFFLINE=1
export BLOOD_CALLS=off

(cd "$work/ws" && "$blood_abs" build "$entry" --release -o "$out_abs")
