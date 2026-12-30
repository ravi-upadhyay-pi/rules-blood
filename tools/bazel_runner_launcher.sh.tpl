#!/bin/sh
set -eu
export TMPDIR="${TEST_TMPDIR:-${TMPDIR:-/tmp}}"
exec %RUNNER% %ARGS%
