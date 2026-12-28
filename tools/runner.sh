#!/bin/sh
# Stages a Blood workspace with real (non-symlink) files, isolates Blood's cache
# and store env vars, and runs a Blood subcommand.
#
# Usage:
#   runner.sh <blood_bin> <sysroot_k2> <stage_spec> <mode> <out_or_stamp> [-- <extra_args...>]
#
# <stage_spec> lines have the form: <src_path>\t<dst_rel_path>
# <mode> is one of: check | build | test | lint | lint-fix
set -eu

BLOOD_BIN=$1
SYSROOT_K2=$2
STAGE_SPEC=$3
MODE=$4
OUT_PATH=$5
shift 5
if [ "${1:-}" = "--" ]; then
  shift
fi

abs_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s/%s\n' "$(pwd)" "$1" ;;
  esac
}

BLOOD_ABS=$(abs_path "$BLOOD_BIN")
SYSROOT_ABS=$(abs_path "$SYSROOT_K2")
SPEC_ABS=$(abs_path "$STAGE_SPEC")
STD_STORE_ABS=$(dirname "$SYSROOT_ABS")

WORK_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/rules_blood.XXXXXX")
cleanup() {
  rm -rf "$WORK_ROOT"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

WS="$WORK_ROOT/ws"
mkdir -p "$WS"

# Blood rejects symlinks for both manifests and .blood sources; copy inputs as
# regular files into the temporary workspace directory.
while IFS='	' read -r src rel || [ -n "$src" ]; do
  [ -n "$src" ] || continue
  dst="$WS/$rel"
  mkdir -p "$(dirname "$dst")"
  # A directory adds its contents to the package root.
  if [ -d "$src" ]; then
    cp -RL "$src/." "$(dirname "$dst")"
    chmod -R u+w "$(dirname "$dst")"
    continue
  fi
  cp -L "$src" "$dst"
  chmod u+w "$dst"
done < "$SPEC_ABS"

export BLOOD_DB="$WORK_ROOT/db"
export BLOOD_CACHE_DIR="$WORK_ROOT/cache"
export BLOOD_OBJ_CACHE="$WORK_ROOT/cache/objs"
export BLOOD_PKG_CACHE="$WORK_ROOT/cache/pkgs"
export BLOOD_STD_STORE="$STD_STORE_ABS"
export BLOOD_TOOLCHAIN=local
export BLOOD_TOOLCHAIN_AUTO=0
export BLOOD_OFFLINE=1
export BLOOD_CALLS=off
mkdir -p "$BLOOD_CACHE_DIR" "$BLOOD_OBJ_CACHE" "$BLOOD_PKG_CACHE"

# Prints the home directory. Sandboxed build actions run without $HOME by
# default, so fall back to the shell's `~user` lookup.
home_dir() {
  if [ -n "${HOME:-}" ]; then
    printf '%s\n' "$HOME"
    return
  fi
  user=$(id -un 2>/dev/null) || return 0
  case "$user" in
    '' | *[!A-Za-z0-9._-]*) return 0 ;;
  esac
  eval "printf '%s\\n' ~$user"
}

# Prints the first LLVM WebAssembly linker found outside $PATH, if any.
find_wasm_ld() {
  home=$(home_dir)
  for candidate in \
    "$home"/.rustup/toolchains/*/lib/rustlib/*/bin/gcc-ld/wasm-ld \
    /usr/lib/llvm*/bin/wasm-ld \
    /opt/homebrew/opt/lld/bin/wasm-ld \
    /opt/homebrew/opt/llvm/bin/wasm-ld \
    /usr/local/opt/lld/bin/wasm-ld \
    /usr/local/opt/llvm/bin/wasm-ld; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return
    fi
  done
  # LLD picks its flavor from argv[0], so a `wasm-ld` symlink to `lld` works.
  for candidate in \
    "$(command -v lld 2>/dev/null || :)" \
    /usr/lib/llvm*/bin/lld \
    "$home"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld; do
    if [ -x "$candidate" ]; then
      mkdir -p "$WORK_ROOT/bin"
      ln -sf "$candidate" "$WORK_ROOT/bin/wasm-ld"
      printf '%s\n' "$WORK_ROOT/bin/wasm-ld"
      return
    fi
  done
}

# Exports BLOOD_WASM_LD: an explicit value wins, then $PATH, then known locations.
resolve_wasm_ld() {
  if [ -n "${BLOOD_WASM_LD:-}" ]; then
    if ! command -v "$BLOOD_WASM_LD" >/dev/null 2>&1; then
      printf 'rules_blood: BLOOD_WASM_LD=%s is not an executable file. Fix or remove that setting.\n' "$BLOOD_WASM_LD" >&2
      exit 1
    fi
    return
  fi
  BLOOD_WASM_LD=$(command -v wasm-ld 2>/dev/null || find_wasm_ld)
  if [ -z "$BLOOD_WASM_LD" ]; then
    cat >&2 <<'HINT'
rules_blood: WebAssembly targets need LLVM's `wasm-ld`, and none was found.
  Debian/Ubuntu: sudo apt install lld
  Fedora:        sudo dnf install lld
  macOS:         brew install lld
  Any system:    install Rust with rustup, which includes a copy
If it is installed somewhere else, name it:
  Bazel: bazel build --action_env=BLOOD_WASM_LD=/path/to/wasm-ld ...
  Buck2: in .buckconfig.local, add
           [blood]
           wasm_ld = /path/to/wasm-ld
HINT
    exit 1
  fi
  export BLOOD_WASM_LD
}

case "$MODE" in
  check)
    (cd "$WS" && "$BLOOD_ABS" check "$@")
    : > "$OUT_PATH"
    ;;
  build)
    case " $* " in
      *" --target wasm32"*) resolve_wasm_ld ;;
    esac
    OUT_ABS=$(abs_path "$OUT_PATH")
    (cd "$WS" && "$BLOOD_ABS" build "$@" -o "$OUT_ABS")
    ;;
  test)
    (cd "$WS" && "$BLOOD_ABS" test "$@")
    ;;
  lint)
    (cd "$WS" && "$BLOOD_ABS" lint "$@")
    ;;
  lint-fix)
    WRITEBACK_ABS=$(abs_path "$OUT_PATH")
    # Capture non-zero exit codes instead of aborting under `set -e` so autofixes still write back when unfixable warnings remain.
    rc=0
    (cd "$WS" && "$BLOOD_ABS" lint "$@") || rc=$?
    dry_run=0
    for arg in "$@"; do
      if [ "$arg" = "--dry-run" ]; then
        dry_run=1
        break
      fi
    done
    # Copy modified files listed in writeback.tsv back to the workspace unless `--dry-run` was requested.
    if [ "$dry_run" -eq 0 ] && [ -n "$OUT_PATH" ] && [ -f "$WRITEBACK_ABS" ]; then
      while IFS='	' read -r src rel || [ -n "$src" ]; do
        [ -n "$src" ] || continue
        staged="$WS/$rel"
        [ -f "$staged" ] || continue
        case "$src" in
          /*) dest=$src ;;
          *)
            if [ -n "${BUILD_WORKSPACE_DIRECTORY:-}" ]; then
              dest="$BUILD_WORKSPACE_DIRECTORY/$src"
            else
              dest=$(abs_path "$src")
            fi
            ;;
        esac
        # Skip byte-identical files so unchanged sources keep their existing mtimes.
        if [ -e "$dest" ] && cmp -s "$staged" "$dest"; then
          continue
        fi
        mkdir -p "$(dirname "$dest")"
        # Overwrite contents in place to preserve existing file permissions and inodes.
        cat "$staged" > "$dest"
      done < "$WRITEBACK_ABS"
    fi
    exit "$rc"
    ;;
  *)
    printf 'rules_blood: unknown mode %s\n' "$MODE" >&2
    exit 2
    ;;
esac
