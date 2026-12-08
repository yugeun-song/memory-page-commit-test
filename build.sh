#!/bin/sh
if ! command -v cmake >/dev/null 2>&1; then
    printf "%s\n" "error: cmake is not on PATH" >&2
    exit 1
fi
exec cmake -D "BUILD_SCRIPT=$(basename -- "$0")" -P "$(dirname -- "$0")/build.cmake" -- "$@"
