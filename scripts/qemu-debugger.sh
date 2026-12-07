#!/bin/sh
set -eu

mode=$1
client=${2#client=}
arch=$3
sysroot=${4#sysroot=}
socket=${5#socket=}
program=$6
qemu=$7
shift 7

case "$mode" in
    external)
        if [ -e "$socket" ] || [ -L "$socket" ]; then
            printf 'debugger: socket path already exists: %s\n' "$socket" >&2
            exit 1
        fi
        exec "$qemu" -g "$socket" "$@"
        ;;
    gdb|gdb-batch|lldb|lldb-batch) ;;
    *)
        printf 'debugger: unknown session mode: %s\n' "$mode" >&2
        exit 1
        ;;
esac

dir=$(mktemp -d)
socket=$dir/gdb.sock
case "$mode" in
    *-batch) "$qemu" -g "$socket" "$@" </dev/null & ;;
    *) "$qemu" -g "$socket" "$@" & ;;
esac
qemu_pid=$!
cleanup()
{
    kill "$qemu_pid" 2>/dev/null || :
    wait "$qemu_pid" 2>/dev/null || :
    rm -f "$socket"
    rmdir "$dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

attempts=0
while [ ! -S "$socket" ]; do
    if ! kill -0 "$qemu_pid" 2>/dev/null || [ "$attempts" -ge 100 ]; then
        printf 'debugger: %s did not open %s\n' "$qemu" "$socket" >&2
        exit 1
    fi
    sleep 0.1
    attempts=$((attempts + 1))
done

unset DEBUGINFOD_URLS
set --
case "$mode" in
    gdb*)
        if [ "$mode" = gdb-batch ]; then
            set -- -nx -batch
        fi
        if [ -n "$sysroot" ]; then
            set -- "$@" -ex "set sysroot $sysroot"
        fi
        set -- "$@" -ex "target remote $socket"
        if [ "$mode" = gdb-batch ]; then
            set -- "$@" -ex continue -ex bt
        fi
        ;;
    lldb*)
        if [ "$mode" = lldb-batch ]; then
            set -- --no-lldbinit --batch
        fi
        set -- "$@" -O "settings set platform.plugin.qemu-user.architecture $arch" \
            -O 'platform select qemu-user'
        if [ -n "$sysroot" ]; then
            set -- "$@" -o "target modules search-paths add / \"$sysroot\""
        fi
        set -- "$@" -o "process connect -p gdb-remote \"unix-connect://$socket\""
        if [ "$mode" = lldb-batch ]; then
            set -- "$@" -o continue -k 'thread backtrace all'
        fi
        ;;
esac

"$client" "$@" "$program"
