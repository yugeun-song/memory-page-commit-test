# How the programs of a preset run and how a debugger reaches them on this host.
#
# select_runner() makes the one decision, both for the configure, whose ctest commands run the
# programs, and for build.cmake. It names one of these kinds:
#   native     the host runs the programs directly
#   qemu-user  qemu-<arch> in user mode runs them, with the loader and libraries of the sysroot
#   emulator   the user supplied a command prefix
#   none       nothing here runs them; the reason says why
# The functions below it serve the run, debugger and check commands of build.cmake, and each
# dispatches on the kind. A new way to run programs, such as a virtual machine, adds its kind
# to select_runner() and a branch to each of these functions.

# Sets <prefix>_KIND, <prefix>_COMMAND (the words before the program and its arguments) and
# <prefix>_REASON (why nothing runs the programs) for programs of <target_arch> and
# <target_os> on a host of <host_arch> and <host_os>. The os names are lower case, with macos
# for Darwin. <sysroot> holds the loader and libraries of the target for qemu-user.
function(select_runner prefix target_arch target_os host_arch host_os sysroot)
    cmake_parse_arguments(PARSE_ARGV 6 ARG "FORCE_QEMU" "" "")
    set(command "")
    set(reason "")
    if(target_os STREQUAL host_os AND target_arch STREQUAL host_arch AND NOT ARG_FORCE_QEMU)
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

function(resolve_runner prefix command_line)
    separate_arguments(command NATIVE_COMMAND "${command_line}")
    if(command)
        list(POP_FRONT command launcher)
        find_program(launcher_path "${launcher}" NO_CACHE)
    endif()
    if(launcher_path)
        list(PREPEND command "${launcher_path}")
        set(${prefix}_KIND emulator PARENT_SCOPE)
        set(${prefix}_COMMAND "${command}" PARENT_SCOPE)
        set(${prefix}_REASON "" PARENT_SCOPE)
    else()
        set(${prefix}_KIND none PARENT_SCOPE)
        set(${prefix}_COMMAND "" PARENT_SCOPE)
        set(${prefix}_REASON "RUNNER cannot start '${command_line}'; install or name its executable"
            PARENT_SCOPE
        )
    endif()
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

function(native_debugger out)
    set(debugger_path "")
    if(DEFINED arg_DEBUGGER)
        set(name "${arg_DEBUGGER}")
        if(preset_os STREQUAL "windows" AND name MATCHES "^devenv(\\.exe)?$")
            visual_studio_files(debuggers "Common7\\IDE\\devenv.exe")
            if(debuggers)
                list(GET debuggers 0 debugger_path)
            endif()
        else()
            find_program(requested_debugger "${name}" NO_CACHE)
            if(requested_debugger)
                set(debugger_path "${requested_debugger}")
            endif()
        endif()
    else()
        if(compiler_path)
            family_program(debugger_path "${compiler_path}" "${preset_cc}" debugger)
        else()
            analysis_program(debugger_path debugger)
        endif()
        set(name "${debugger_path_NAME}")
    endif()
    set(${out} "${debugger_path}" PARENT_SCOPE)
    if(NOT debugger_path)
        set(${out}_REASON "${name} not found for ${preset}; install it or set DEBUGGER=<name|path>"
            PARENT_SCOPE
        )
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
        unset(gdb_path)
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

function(verify_debugger_target debugger kind program)
    if(kind STREQUAL "lldb")
        set(command "${debugger}" --no-lldbinit --batch --file "${program}" -o "target list")
        set(expected "Current targets:")
    elseif(kind STREQUAL "gdb")
        set(command "${debugger}" -nx -batch --se "${program}" -ex "info files")
        set(expected "Symbols from")
    else()
        return()
    endif()
    execute_process(
        COMMAND "${CMAKE_COMMAND}" -E env LC_ALL=C ${command}
        RESULT_VARIABLE result
        OUTPUT_VARIABLE output
        ERROR_VARIABLE error
        TIMEOUT 10
    )
    if(NOT result STREQUAL "0" OR NOT output MATCHES "${expected}")
        string(STRIP "${error}\n${output}" cause)
        fail("debugger: ${debugger} could not load ${program}: ${cause}")
    endif()
endfunction()

function(qemu_debugger out arch)
    get_filename_component(requested "${arg_DEBUGGER}" NAME_WE)
    if(requested MATCHES "^lldb(-[0-9]+)?$" OR
       (NOT DEFINED arg_DEBUGGER AND preset_cc STREQUAL "clang"))
        set(kind lldb)
        native_debugger(client)
        if(client)
            execute_process(
                COMMAND "${client}" --no-lldbinit --batch -o "platform select qemu-user"
                RESULT_VARIABLE result
                OUTPUT_QUIET
                ERROR_QUIET
                TIMEOUT 5
            )
            if(NOT result STREQUAL "0")
                set(client_REASON "${client} needs the LLDB qemu-user platform plugin")
                set(client "")
            endif()
        endif()
    else()
        set(kind gdb)
        cross_gdb(client ${arch})
    endif()
    set(${out} "${client}" PARENT_SCOPE)
    set(${out}_KIND "${kind}" PARENT_SCOPE)
    set(${out}_REASON "${client_REASON}" PARENT_SCOPE)
endfunction()

function(qemu_debug_command out mode client socket program)
    set(qemu_options ${run_command})
    list(POP_FRONT qemu_options qemu)
    set(${out}
        sh "${ROOT_DIR}/scripts/qemu-debugger.sh" "${mode}" "client=${client}" "${preset_arch}"
        "sysroot=${run_sysroot}" "socket=${socket}" "${program}" "${qemu}"
        ${qemu_options} "${program}" ${ARGN}
        PARENT_SCOPE
    )
endfunction()

# The command that runs <program> with the arguments that follow it again, under a debugger
# in batch mode, and prints the backtrace where it crashes. The program reads its input from
# /dev/null, so that it cannot wait for input that nobody types. Sets <out> to the command,
# <out>_NAME to the name of the debugger, <out>_TEXT to a form to show, and <out>_REASON when
# no debugger is found; <out>_TEXT then names the command that the missing debugger would run,
# and <out>_HINT says what that command does.
function(backtrace_command out program)
    set(program_args ${ARGN})
    list(JOIN program_args " " args_text)
    set(command "")
    set(reason "")
    if(run_kind STREQUAL "native" AND preset_os STREQUAL "windows" AND arg_DEBUGGER MATCHES "^devenv(\\.exe)?$")
        # Visual Studio, the debugger of Windows programs here, has no batch mode, so the text
        # names the command that opens the program in it, where it stops at the fault.
        file(RELATIVE_PATH program_rel "${ROOT_DIR}" "${program}")
        set(text "${BUILD_SCRIPT} debugger ${preset}")
        if(program_rel MATCHES "^bin/[^/]+/([^/]+)/(.+)\\.exe$")
            string(APPEND text " TARGET=${CMAKE_MATCH_2}")
            if(NOT CMAKE_MATCH_1 STREQUAL "debug")
                string(APPEND text " PROFILE=${CMAKE_MATCH_1}")
            endif()
        endif()
        if(NOT args_text STREQUAL "")
            string(APPEND text " \"ARGS=${args_text}\"")
        endif()
        set(reason "Visual Studio, the debugger of Windows programs here, has no batch mode")
        set(debugger_name "")
    elseif(run_kind STREQUAL "native")
        native_debugger(debugger)
        if(preset_cc STREQUAL "clang")
            set(debugger_name lldb)
        else()
            set(debugger_name gdb)
        endif()
        if(debugger)
            get_filename_component(debugger_name "${debugger}" NAME_WE)
            string(TOLOWER "${debugger_name}" debugger_name)
        else()
            set(reason "${debugger_REASON}")
        endif()
        set(gdb_run "run </dev/null")
        set(stdin_device /dev/null)
        if(CMAKE_HOST_WIN32)
            set(stdin_device NUL)
        endif()
        set(lldb_run "process launch --stdin ${stdin_device}")
        if(debugger_name MATCHES "(^|-)gdb($|-)")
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
        qemu_debugger(debugger ${preset_arch})
        if(debugger)
            get_filename_component(debugger_name "${debugger}" NAME)
            qemu_debug_command(command "${debugger_KIND}-batch" "${debugger}" ""
                "${program}" ${program_args}
            )
        else()
            set(reason "${debugger_REASON}")
            set(debugger_name "")
        endif()
        file(RELATIVE_PATH program_rel "${ROOT_DIR}" "${program}")
        string(REGEX REPLACE "^bin/[^/]+/[^/]+/" "" program_target "${program_rel}")
        set(text "${BUILD_SCRIPT} debugger ${preset} TARGET=${program_target}")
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
    if(run_kind STREQUAL "native" AND preset_os STREQUAL "windows" AND arg_DEBUGGER MATCHES "^devenv(\\.exe)?$")
        set(${out}_HINT "this opens it in Visual Studio, which stops at the fault" PARENT_SCOPE)
    else()
        set(${out}_HINT "with a debugger, this prints it" PARENT_SCOPE)
    endif()
endfunction()

# Runs <program> with the arguments that follow it again under a debugger in batch mode, in
# <working_dir>, and prints its backtrace; <label> starts each line of this script. Without a
# debugger, it names the cause and the command that would print the backtrace.
function(print_backtrace label working_dir program)
    backtrace_command(backtrace "${program}" ${ARGN})
    if(NOT backtrace_REASON STREQUAL "")
        say("${label}: no backtrace, ${backtrace_REASON}")
        if(NOT backtrace_TEXT STREQUAL "")
            echo_line("   ${backtrace_HINT}: ${backtrace_TEXT}")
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
    if(DEFINED arg_GDB_SOCKET)
        select_runner(stub ${preset_arch} ${preset_os} ${host_arch} ${host_os_lower}
            "${run_sysroot}" FORCE_QEMU
        )
        if(NOT stub_KIND STREQUAL "qemu-user")
            fail("debugger: ${stub_REASON}")
        endif()
        get_filename_component(socket "${arg_GDB_SOCKET}" ABSOLUTE BASE_DIR "${ROOT_DIR}")
        get_filename_component(socket_dir "${socket}" DIRECTORY)
        if(NOT IS_DIRECTORY "${socket_dir}" OR socket MATCHES "[,%;]")
            fail("GDB_SOCKET needs a new socket path in an existing directory: '${socket}'")
        endif()
        if(EXISTS "${socket}" OR IS_SYMLINK "${socket}")
            fail("GDB_SOCKET path already exists: '${socket}'")
        endif()
        set(run_command "${stub_COMMAND}")
        qemu_debug_command(debugger_command external "" "${socket}" "${program}" ${program_args})
        set(detach "")
        set(debugger_name "QEMU")
        say("debugger: waiting on ${socket} for ${program_rel}")
        say("debugger: open the program in GDB or LLDB in another terminal")
        echo_line("   GDB:  target remote ${socket}")
        echo_line("   LLDB: process connect -p gdb-remote unix-connect://${socket}")
        echo_line("   In LLDB, set platform.plugin.qemu-user.architecture to ${preset_arch}")
        echo_line("   and select platform qemu-user before loading the executable.")
    elseif(run_kind STREQUAL "native")
        native_debugger(debugger)
        if(NOT debugger)
            fail("debugger: ${debugger_REASON}")
        endif()
        get_filename_component(debugger_kind "${debugger}" NAME_WE)
        string(TOLOWER "${debugger_kind}" debugger_kind)
        set(debugger_name "${debugger_kind}")
        # Visual Studio opens its own window, so this script does not wait for it.
        set(detach "")
        if(debugger_kind MATCHES "(^|-)gdb($|-)")
            verify_debugger_target("${debugger}" gdb "${program}")
            set(debugger_command "${debugger}" --args "${program}" ${program_args})
        elseif(debugger_kind MATCHES "^lldb")
            verify_debugger_target("${debugger}" lldb "${program}")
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
        qemu_debugger(debugger ${preset_arch})
        if(NOT debugger)
            fail("debugger: ${debugger_REASON}")
        endif()
        verify_debugger_target("${debugger}" "${debugger_KIND}" "${program}")
        qemu_debug_command(debugger_command "${debugger_KIND}" "${debugger}" ""
            "${program}" ${program_args}
        )
        set(detach "")
        list(GET run_command 0 qemu)
        get_filename_component(qemu_name "${qemu}" NAME)
        get_filename_component(debugger_name "${debugger}" NAME)
        string(STRIP "${program_rel} ${arg_ARGS}" program_text)
        say("debugger: ${debugger_name} on ${program_text} under ${qemu_name}")
        say("debugger: the program is stopped at startup; break at main, then continue")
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
