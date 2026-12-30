#!/bin/sh
# Extracts one subdirectory from a gzipped source archive into an output directory.
# Usage: extract_sources.sh <archive.tar.gz> <subdir> <strip_components> <out_dir>
set -eu

archive=$1
subdir=$2
strip_components=$3
out=$4

mkdir -p "$out"
tar -xzf "$archive" -C "$out" --strip-components="$strip_components" "$subdir"
