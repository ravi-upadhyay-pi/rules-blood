#!/bin/sh
# Copies non-test `.blood` sources from an extracted package directory into an output directory.
# Usage: copy_sources.sh <src_dir> <out_dir> [find_exclude_args...]
set -eu

src_dir=$1
out=$(mkdir -p "$2" && cd "$2" && pwd)
shift 2

cd "$src_dir"
find . -type f -name "*.blood" ! -name package.blood ! -name "*_tests.blood" "$@" |
  while IFS= read -r file; do
    mkdir -p "$out/$(dirname "$file")"
    cp "$file" "$out/$file"
  done
