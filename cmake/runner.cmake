# How the programs of a preset run and how a debugger reaches them on this host.
#
# select_runner() makes the one decision, both for the configure, whose ctest commands run the
# programs, and for build.cmake. It names one of these kinds:
#   native     the host runs the programs directly
#   qemu-user  qemu-<arch> in user mode runs them, with the loader and libraries of the sysroot
#   emulator   CMAKE_CROSSCOMPILING_EMULATOR, which the user gave to the configure
#   none       nothing here runs them; the reason says why
# The functions below it serve the run, debugger and check commands of build.cmake, and each
# dispatches on the kind. A new way to run programs, such as a virtual machine, adds its kind
# to select_runner() and a branch to each of these functions.

# Sets <prefix>_KIND, <prefix>_COMMAND (the words before the program and its arguments) and
# <prefix>_REASON (why nothing runs the programs) for programs of <target_arch> and
# <target_os> on a host of <host_arch> and <host_os>. The os names are lower case, with macos
# for Darwin. <sysroot> holds the loader and libraries of the target for qemu-user.
function(select_runner prefix target_arch target_os host_arch host_os sysroot)
    set(command "")
    set(reason "")
    if(target_os STREQUAL host_os AND target_arch STREQUAL host_arch)
        set(kind native)
    elseif(target_os STREQUAL "linux" AND host_os STREQUAL "linux")
        find_program(qemu_user
            NAMES qemu-${target_arch} qemu-${target_arch}-static
            NAMES_PER_DIR
            NO_CACHE
        )
        if(qemu_user)
            set(kind qemu-user)
            set(command "${qemu_user}" -cpu max)
            if(NOT sysroot STREQUAL "")
                list(APPEND command -L "${sysroot}")
            endif()
        else()
            set(kind none)
            set(reason "qemu-${target_arch} not found")
        endif()
    else()
        set(kind none)
        set(reason "this ${host_arch} ${host_os} host has no runner for ${target_os} programs")
        if(NOT target_arch STREQUAL host_arch)
            set(reason "this ${host_arch} ${host_os} host has no runner for ${target_arch} ")
            string(APPEND reason "${target_os} programs")
        endif()
    endif()
    set(${prefix}_KIND "${kind}" PARENT_SCOPE)
    set(${prefix}_COMMAND "${command}" PARENT_SCOPE)
    set(${prefix}_REASON "${reason}" PARENT_SCOPE)
endfunction()

# The rest serves build.cmake, which defines preset, preset_os, preset_arch, arg_DEBUGGER, and
# run_kind, run_command, run_sysroot and run_reason from the cache of the configured build.

# Sets <out> to the words that come before a program and its arguments to run it here.
function(runner_prefix out)
    if(run_kind STREQUAL "native")
        set(${out} "" PARENT_SCOPE)
    elseif(run_kind STREQUAL "qemu-user" OR run_kind STREQUAL "emulator")
        set(${out} "${run_command}" PARENT_SCOPE)
    elseif(run_kind STREQUAL "none")
        fail("programs of ${preset} cannot run here: ${run_reason}")
    else()
        message(FATAL_ERROR "internal error: unknown runner '${run_kind}' of ${preset}")
    endif()
endfunction()

# The debugger of programs that run natively: DEBUGGER when it is set, else gdb, lldb for
# macos, or the Visual Studio that vswhere finds for windows. Sets <out> to its path, or to ""
# and <out>_REASON to the cause.
function(native_debugger out)
    if(DEFINED arg_DEBUGGER)
        set(debugger "${arg_DEBUGGER}")
    elseif(preset_os STREQUAL "windows")
        find_program(vswhere_tool vswhere PATHS "${VSWHERE_DIR}" NO_CACHE)
        set(debugger "")
        if(vswhere_tool)
            execute_process(
                COMMAND "${vswhere_tool}" -latest -prerelease -property productPath
                OUTPUT_VARIABLE debugger
                OUTPUT_STRIP_TRAILING_WHITESPACE
                ERROR_QUIET
            )
        endif()
        if(debugger STREQUAL "")
            set(${out} "" PARENT_SCOPE)
            set(${out}_REASON "no Visual Studio found; set DEBUGGER=<name|path>" PARENT_SCOPE)
            return()
        endif()
    elseif(preset_os STREQUAL "macos")
        set(debugger lldb)
    else()
        set(debugger gdb)
    endif()
    file(TO_CMAKE_PATH "${debugger}" debugger)
    find_program(debugger_path "${debugger}" NO_CACHE)
    set(${out} "${debugger_path}" PARENT_SCOPE)
    if(NOT debugger_path)
        set(${out} "" PARENT_SCOPE)
        set(${out}_REASON "${debugger} not found; set DEBUGGER=<name|path>" PARENT_SCOPE)
    endif()
endfunction()

# The names that gdb gives the architectures in its "set architecture" command.
set(GDB_ARCH_x86_64 i386:x86-64)
set(GDB_ARCH_aarch64 aarch64)
set(GDB_ARCH_riscv64 riscv:rv64)
set(GDB_ARCH_riscv32 riscv:rv32)

# The gdb for Linux programs of <arch> that run under qemu-user: DEBUGGER when it is set, else
# the first of gdb-multiarch, gdb and <arch>-linux-gnu-gdb that knows the architecture. The
# gdb of the host comes before a cross gdb, whose version may not match the Python scripts
# that the gdb of the host installed. Sets <out> to its path, or to "" and <out>_REASON.
function(cross_gdb out arch)
    if(NOT DEFINED GDB_ARCH_${arch})
        message(FATAL_ERROR "internal error: no gdb architecture name for '${arch}'")
    endif()
    set(candidates gdb-multiarch gdb ${arch}-linux-gnu-gdb)
    if(DEFINED arg_DEBUGGER)
        set(candidates "${arg_DEBUGGER}")
    endif()
    set(tried "")
    foreach(candidate IN LISTS candidates)
        find_program(gdb_path "${candidate}" NO_CACHE)
        if(NOT gdb_path)
            list(APPEND tried "${candidate} (not found)")
            continue()
        endif()
        execute_process(
            COMMAND "${gdb_path}" -nx -batch -ex "set architecture ${GDB_ARCH_${arch}}"
            RESULT_VARIABLE result
            OUTPUT_QUIET
            ERROR_QUIET
        )
        if(result EQUAL 0)
            set(${out} "${gdb_path}" PARENT_SCOPE)
            return()
        endif()
        list(APPEND tried "${candidate} (no ${arch})")
    endforeach()
    list(JOIN tried ", " tried_text)
    set(${out} "" PARENT_SCOPE)
    set(${out}_REASON "no gdb knows ${arch}: ${tried_text}" PARENT_SCOPE)
endfunction()

# Runs a program under qemu-user with its gdb stub on a Unix socket, attaches gdb to it, and
# stops qemu when gdb ends. A socket in a private temporary directory, unlike a TCP port, is
# free of port clashes and reachable by no other user or host. The arguments are the mode
# (batch: run to the crash and print the backtrace; interactive: a gdb prompt), gdb, the
# sysroot of the target, the program, and then the qemu command that runs the program. The
# script holds no semicolon, because the command lists that carry it would split it there.
set(QEMU_GDB_SCRIPT [=[
set -u
mode=$1 gdb=$2 sysroot=$3 program=$4 qemu=$5
shift 5
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
socket=$dir/gdb.socket
"$qemu" -g "$socket" "$@" &
qemu_pid=$!
waits=0
while [ ! -S "$socket" ]
do
    if ! kill -0 "$qemu_pid" 2>/dev/null || [ "$waits" -ge 100 ]
    then
        echo "qemu did not open its gdb socket" >&2
        exit 1
    fi
    sleep 0.1
    waits=$((waits + 1))
done
unset DEBUGINFOD_URLS
if [ "$mode" = batch ]
then
    "$gdb" -nx -batch -ex "set sysroot $sysroot" -ex "target remote $socket" -ex continue \
        -ex bt "$program"
else
    "$gdb" -ex "set sysroot $sysroot" -ex "target remote $socket" "$program"
fi
status=$?
kill "$qemu_pid" 2>/dev/null
wait "$qemu_pid" 2>/dev/null
exit $status
]=])

# The command that runs <program> with the arguments that follow it again, under a debugger
# in batch mode, and prints the backtrace where it crashes. The program reads its input from
# /dev/null, so that it cannot wait for input that nobody types. Sets <out> to the command,
# <out>_NAME to the name of the debugger, <out>_TEXT to a form to show, and <out>_REASON when
# no debugger is found; <out>_TEXT then names the command that the missing debugger would run.
function(backtrace_command out program)
    set(program_args ${ARGN})
    list(JOIN program_args " " args_text)
    set(command "")
    set(reason "")
    if(run_kind STREQUAL "native")
        native_debugger(debugger)
        set(debugger_name gdb)
        if(debugger)
            get_filename_component(debugger_name "${debugger}" NAME_WE)
            string(TOLOWER "${debugger_name}" debugger_name)
        else()
            set(reason "${debugger_REASON}")
        endif()
        set(gdb_run "run </dev/null")
        set(lldb_run "process launch --stdin /dev/null")
        if(debugger_name MATCHES "^gdb")
            set(command "${debugger}" -nx -batch -ex "${gdb_run}" -ex bt --args "${program}"
                ${program_args}
            )
            set(text "gdb -nx -batch -ex '${gdb_run}' -ex bt --args ${program} ${args_text}")
        elseif(debugger_name MATCHES "^lldb")
            set(command "${debugger}" --batch -o "${lldb_run}" -k bt -- "${program}"
                ${program_args}
            )
            set(text "lldb --batch -o '${lldb_run}' -k bt -- ${program} ${args_text}")
        else()
            set(reason "${debugger_name} has no batch mode that this script knows, unlike gdb")
            set(text "gdb -nx -batch -ex '${gdb_run}' -ex bt --args ${program} ${args_text}")
        endif()
    elseif(run_kind STREQUAL "qemu-user")
        cross_gdb(debugger ${preset_arch})
        set(gdb_name "${debugger}")
        if(NOT debugger)
            set(reason "${debugger_REASON}")
            set(gdb_name gdb-multiarch)
        endif()
        get_filename_component(debugger_name "${gdb_name}" NAME)
        list(POP_FRONT run_command qemu)
        set(command sh -c "${QEMU_GDB_SCRIPT}" sh batch "${debugger}" "${run_sysroot}"
            "${program}" "${qemu}" ${run_command} "${program}" ${program_args}
        )
        set(qemu_words "${qemu}" -g /tmp/gdb.socket ${run_command} "${program}" ${program_args})
        list(JOIN qemu_words " " qemu_text)
        string(CONCAT text
            "${qemu_text} & ${gdb_name} -nx -batch -ex 'set sysroot ${run_sysroot}' "
            "-ex 'target remote /tmp/gdb.socket' -ex continue -ex bt ${program}"
        )
    elseif(run_kind STREQUAL "emulator")
        list(JOIN run_command " " emulator_text)
        set(reason "the programs run under ${emulator_text}, which this script cannot debug")
        set(debugger_name "")
        set(text "")
    else()
        message(FATAL_ERROR "internal error: no backtrace for the runner '${run_kind}'")
    endif()
    if(NOT reason STREQUAL "")
        set(command "")
    endif()
    string(STRIP "${text}" text)
    set(${out} "${command}" PARENT_SCOPE)
    set(${out}_NAME "${debugger_name}" PARENT_SCOPE)
    set(${out}_TEXT "${text}" PARENT_SCOPE)
    set(${out}_REASON "${reason}" PARENT_SCOPE)
endfunction()

# Runs <program> with the arguments that follow it again under a debugger in batch mode, in
# <working_dir>, and prints its backtrace; <label> starts each line of this script. Without a
# debugger, it names the cause and the command that would print the backtrace.
function(print_backtrace label working_dir program)
    backtrace_command(backtrace "${program}" ${ARGN})
    if(NOT backtrace_REASON STREQUAL "")
        say("${label}: no backtrace, ${backtrace_REASON}")
        if(NOT backtrace_TEXT STREQUAL "")
            echo_line("   with a debugger, this prints it: ${backtrace_TEXT}")
        endif()
        return()
    endif()
    say("${label}: backtrace by ${backtrace_NAME}, which runs it again with the same arguments")
    # gdb asks before it downloads debug information, which a batch run cannot answer.
    execute_process(
        COMMAND "${CMAKE_COMMAND}" -E env --unset=DEBUGINFOD_URLS ${backtrace}
        WORKING_DIRECTORY "${working_dir}"
        OUTPUT_VARIABLE output
        ERROR_VARIABLE output
        ECHO_OUTPUT_VARIABLE
        ECHO_ERROR_VARIABLE
    )
    if(NOT output MATCHES "received signal|terminated with signal|stop reason = (signal|EXC_)")
        say("${label}: the program did not crash under the debugger, so it printed no backtrace")
    endif()
endfunction()

# Starts the debugger on <program> with the arguments that follow it, in this terminal.
function(start_debugger program)
    set(program_args ${ARGN})
    file(RELATIVE_PATH program_rel "${ROOT_DIR}" "${program}")
    if(run_kind STREQUAL "native")
        native_debugger(debugger)
        if(NOT debugger)
            fail("debugger: ${debugger_REASON}")
        endif()
        get_filename_component(debugger_kind "${debugger}" NAME_WE)
        string(TOLOWER "${debugger_kind}" debugger_kind)
        set(debugger_name "${debugger_kind}")
        # Visual Studio opens its own window, so this script does not wait for it.
        set(detach "")
        if(debugger_kind MATCHES "^gdb")
            set(debugger_command "${debugger}" --args "${program}" ${program_args})
        elseif(debugger_kind MATCHES "^lldb")
            set(debugger_command "${debugger}" -- "${program}" ${program_args})
        elseif(debugger_kind STREQUAL "devenv")
            set(debugger_command "${debugger}" /DebugExe "${program}" ${program_args})
            # start takes its first quoted argument as the window title, and CMake quotes an
            # argument only when it holds a space.
            set(detach "$ENV{ComSpec}" /c start "Visual Studio")
        else()
            set(debugger_command "${debugger}" "${program}" ${program_args})
        endif()
        say("debugger: ${debugger_kind} on ${program_rel} ${arg_ARGS}")
    elseif(run_kind STREQUAL "qemu-user")
        cross_gdb(debugger ${preset_arch})
        if(NOT debugger)
            fail("debugger: ${debugger_REASON}")
        endif()
        set(qemu_command ${run_command})
        list(POP_FRONT qemu_command qemu)
        set(detach "")
        set(debugger_command sh -c "${QEMU_GDB_SCRIPT}" sh interactive "${debugger}"
            "${run_sysroot}" "${program}" "${qemu}" ${qemu_command} "${program}" ${program_args}
        )
        get_filename_component(qemu_name "${qemu}" NAME)
        get_filename_component(debugger_name "${debugger}" NAME)
        string(STRIP "${program_rel} ${arg_ARGS}" program_text)
        say("debugger: ${debugger_name} on ${program_text} under ${qemu_name} -g")
        say("debugger: the program waits at its entry point; 'continue' runs it")
    elseif(run_kind STREQUAL "emulator")
        list(JOIN run_command " " emulator_text)
        fail("debugger: ${preset} programs run under ${emulator_text}, which gdb cannot reach here")
    elseif(run_kind STREQUAL "none")
        fail("debugger: programs of ${preset} cannot run here: ${run_reason}")
    else()
        message(FATAL_ERROR "internal error: no debugger for the runner '${run_kind}'")
    endif()
    execute_process(
        COMMAND ${detach} ${debugger_command}
        WORKING_DIRECTORY "${ROOT_DIR}"
        RESULT_VARIABLE status
    )
    if(NOT status EQUAL 0)
        fail("debugger: ${debugger_name} exited with ${status}")
    endif()
    if(detach)
        say("debugger: Visual Studio opened ${program_rel}; F5 starts it")
    endif()
endfunction()
