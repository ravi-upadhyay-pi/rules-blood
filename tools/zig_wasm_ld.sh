#!/bin/sh
set -eu
exec "${BLOOD_ZIG:-zig}" wasm-ld "$@"
