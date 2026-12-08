# The doctor command of build.cmake: for each preset, what this host has and lacks to build,
# run and debug its programs, with the command that installs each missing tool.

# The package managers that the install commands use, in the order that doctor looks for them,
# and the install command of each.
set(PACKAGE_MANAGERS pacman apt-get dnf zypper apk pkg)
set(INSTALL_pacman pacman -S --needed)
set(INSTALL_apt-get apt-get install)
set(INSTALL_dnf dnf install)
set(INSTALL_zypper zypper install)
set(INSTALL_apk apk add)
set(INSTALL_pkg pkg install)

# The package of each tool for each package manager, in the order of PACKAGE_MANAGERS; "-"
# means that the manager has no package for it. @arch@ stands for the target architecture.
# The names PACKAGES_<arch>_<tool> hold the tools of a Linux target of another architecture.
set(PACKAGES_ninja ninja ninja-build ninja-build ninja samurai ninja)
set(PACKAGES_gcc gcc gcc gcc gcc gcc gcc)
set(PACKAGES_clang clang clang clang clang clang llvm)
set(PACKAGES_lld lld lld lld lld lld llvm)
set(PACKAGES_gdb gdb gdb gdb gdb gdb gdb)
set(PACKAGES_libc glibc libc6-dev glibc-devel glibc-devel musl-dev -)
set(PACKAGES_qemu_user qemu-user qemu-user qemu-user qemu-linux-user qemu-@arch@ -)
set(PACKAGES_qemu_binfmt qemu-user-static-binfmt qemu-user-static qemu-user-static - - -)
set(PACKAGES_podman podman podman podman podman podman -)
set(PACKAGES_aarch64_gcc
    aarch64-linux-gnu-gcc gcc-aarch64-linux-gnu gcc-aarch64-linux-gnu - - -
)
set(PACKAGES_aarch64_libc aarch64-linux-gnu-glibc libc6-dev-arm64-cross - - - -)
set(PACKAGES_aarch64_gdb gdb gdb-multiarch gdb gdb gdb-multiarch -)
set(PACKAGES_riscv64_gcc
    riscv64-linux-gnu-gcc gcc-riscv64-linux-gnu gcc-riscv64-linux-gnu - - -
)
set(PACKAGES_riscv64_libc riscv64-linux-gnu-glibc libc6-dev-riscv64-cross - - - -)
set(PACKAGES_riscv64_gdb gdb gdb-multiarch gdb gdb gdb-multiarch -)
set(PACKAGES_x86_64_gcc - gcc-x86-64-linux-gnu gcc-x86_64-linux-gnu - - -)
set(PACKAGES_x86_64_libc - libc6-dev-amd64-cross - - - -)
set(PACKAGES_x86_64_gdb gdb gdb-multiarch gdb gdb gdb-multiarch -)
set(PACKAGES_riscv32_gdb gdb gdb-multiarch gdb gdb gdb-multiarch -)

# The directory of the programs that doctor builds, and how long one may run.
set(DOCTOR_DIR "${ROOT_DIR}/build/doctor")
set(DOCTOR_RUN_SECONDS 60)
# The width of the item names in the report. An item line starts with two spaces, and its
# text follows the name and one more space; the lines under an item start where that text does.
set(DOCTOR_LABEL_WIDTH 12)
math(EXPR doctor_indent_width "${DOCTOR_LABEL_WIDTH} + 3")
string(REPEAT " " ${doctor_indent_width} DOCTOR_INDENT)

# Sets <out> to the first package manager of PACKAGE_MANAGERS on this host, or to "".
function(package_manager out)
    foreach(manager IN LISTS PACKAGE_MANAGERS)
        find_program(manager_path "${manager}" NO_CACHE)
        if(manager_path)
            set(${out} "${manager}" PARENT_SCOPE)
            return()
        endif()
    endforeach()
    set(${out} "" PARENT_SCOPE)
endfunction()

# Sets <out> to the command that installs the package <key> of PACKAGES_<key> for <arch>, such
# as "sudo pacman -S --needed ninja", or to the reason why there is none. <fallback> says what
# to do without a package.
function(install_text out key arch fallback)
    package_manager(manager)
    if(manager STREQUAL "")
        set(${out} "no known package manager here, so ${fallback}" PARENT_SCOPE)
        return()
    endif()
    set(package -)
    if(DEFINED PACKAGES_${key})
        list(FIND PACKAGE_MANAGERS ${manager} index)
        list(GET PACKAGES_${key} ${index} package)
        string(REPLACE "@arch@" "${arch}" package "${package}")
    endif()
    if(package STREQUAL "-")
        set(${out} "no ${manager} package provides it, so ${fallback}" PARENT_SCOPE)
        return()
    endif()
    set(sudo "")
    execute_process(COMMAND id -u OUTPUT_VARIABLE user_id OUTPUT_STRIP_TRAILING_WHITESPACE
        ERROR_QUIET
    )
    if(NOT user_id STREQUAL "0" AND NOT host_os STREQUAL "Windows")
        set(sudo "sudo ")
    endif()
    list(JOIN INSTALL_${manager} " " install)
    set(${out} "install: ${sudo}${install} ${package}" PARENT_SCOPE)
endfunction()

# Appends to the variable <report> the item <label> with <text>, and the lines that follow it.
function(doctor_item report label text)
    string(LENGTH "${label}" length)
    math(EXPR gap "${DOCTOR_LABEL_WIDTH} - ${length} + 1")
    string(REPEAT " " ${gap} pad)
    set(item "  ${label}${pad}${text}")
    foreach(line IN LISTS ARGN)
        string(APPEND item "\n${DOCTOR_INDENT}${line}")
    endforeach()
    set(${report} "${${report}}\n${item}" PARENT_SCOPE)
endfunction()

# Builds a small program with the compiler, target, sysroot and flags that the configure of
# <name> would use. Sets <out> to "" when that
# works, else to the cause, and <out>_PROGRAM to the program that it built. The caller removes
# DOCTOR_DIR.
function(doctor_toolchain_check out name compiler)
    preset_value(${name} target cacheVariables CMAKE_C_COMPILER_TARGET)
    preset_value(${name} preset_sysroot cacheVariables CMAKE_SYSROOT)
    preset_value(${name} system_name cacheVariables CMAKE_SYSTEM_NAME)
    preset_value(${name} runtime cacheVariables CMAKE_MSVC_RUNTIME_LIBRARY)
    # The arguments of a configure come after the values of the preset, so they win.
    configure_definitions(definitions)
    preset_environment(${name})
    set(probe_dir "${DOCTOR_DIR}/${name}")
    file(REMOVE_RECURSE "${probe_dir}")
    file(MAKE_DIRECTORY "${probe_dir}")
    execute_process(
        COMMAND "${CMAKE_COMMAND}"
            "-DCMAKE_C_COMPILER=${compiler}"
            "-DCMAKE_C_COMPILER_TARGET=${target}"
            "-DCMAKE_SYSROOT=${preset_sysroot}"
            "-DCMAKE_SYSTEM_NAME=${system_name}"
            "-DCMAKE_SYSTEM_PROCESSOR=${preset_arch}"
            "-DCMAKE_MSVC_RUNTIME_LIBRARY=${runtime}"
            "-DEXPECTED_PRESET=${name}"
            ${definitions}
            "-DTOOLCHAIN_CAUSE_FILE=${probe_dir}/cause.txt"
            -P "${ROOT_DIR}/cmake/toolchain.cmake"
        WORKING_DIRECTORY "${probe_dir}"
        OUTPUT_VARIABLE output
        ERROR_VARIABLE output
        RESULT_VARIABLE result
    )
    set(cause "")
    if(EXISTS "${probe_dir}/cause.txt")
        file(READ "${probe_dir}/cause.txt" cause)
    elseif(NOT result EQUAL 0)
        failure_cause(cause "${output}")
        string(REGEX REPLACE "^\n=> cause:\n *" "" cause "${cause}")
        string(REGEX REPLACE "\n.*" "" cause "${cause}")
    endif()
    set(${out} "${cause}" PARENT_SCOPE)
    set(${out}_PROGRAM "${probe_dir}/CMakeFiles/toolchain-check/probe.out" PARENT_SCOPE)
endfunction()

# Prints what <name> has and lacks here. Sets <out> to TRUE when it builds, and <out>_PROBLEM
# to the first thing that stops its build.
function(doctor_preset out name)
    if(DEFINED selected_compiler AND NOT name STREQUAL selected_preset)
        unset(selected_compiler)
        unset(override_cc)
    endif()
    set(preset ${name})
    string(REGEX MATCH "^([a-z0-9_]+)-([a-z0-9_]+)-([a-z0-9_]+)$" matched "${name}")
    set(preset_arch "${CMAKE_MATCH_1}")
    set(preset_os "${CMAKE_MATCH_2}")
    set(preset_cc "${CMAKE_MATCH_3}")
    set(${out} FALSE PARENT_SCOPE)
    if(NOT name IN_LIST host_presets)
        preset_problem(${name} problem)
        echo_line("${name}: ${problem}")
        set(${out}_PROBLEM "${problem}" PARENT_SCOPE)
        return()
    endif()
    set(is_native FALSE)
    if(preset_os STREQUAL host_os_lower AND preset_arch STREQUAL host_arch)
        set(is_native TRUE)
    endif()
    preset_requirements(${name} need)
    # The first thing that stops the build, and the first that stops the toolchain check, which
    # needs the compiler, the linker and the sysroot but not the generator.
    set(problem "")
    set(toolchain_problem "")
    set(lines "")

    if(NOT need_GENERATOR_NAME STREQUAL "")
        if(NOT need_GENERATOR STREQUAL "")
            doctor_item(lines generator "${need_GENERATOR}")
        else()
            set(problem "${need_GENERATOR_NAME} not found")
            install_text(hint ninja "${preset_arch}" "install ${need_GENERATOR_NAME}")
            doctor_item(lines generator "missing: ${problem}" "${hint}")
        endif()
    endif()

    set(compiler_path "${need_COMPILER}")
    if(NOT compiler_path STREQUAL "")
        doctor_item(lines compiler "${compiler_path}")
    else()
        set(missing "${need_REASON}")
        set(fallback "name a compiler for ${preset_arch}-${preset_os} with CC=<name|path>")
        if(DEFINED override_cc)
            set(hint "CC=${override_cc} names it")
        elseif(host_os_lower STREQUAL "windows")
            # The cause names the Visual Studio component or the LLVM install that provides it.
            set(hint "")
        elseif(preset_cc STREQUAL "clang")
            install_text(hint clang "${preset_arch}" "${fallback}")
        elseif(is_native)
            install_text(hint gcc "${preset_arch}" "${fallback}")
        elseif(preset_os STREQUAL "linux")
            install_text(hint ${preset_arch}_gcc "${preset_arch}"
                "name a ${preset_arch} glibc cross compiler with CC=<name|path>"
            )
        else()
            set(hint "no package provides it, so ${fallback}")
        endif()
        if(problem STREQUAL "")
            set(problem "${missing}")
        endif()
        set(toolchain_problem "${missing}")
        doctor_item(lines compiler "missing: ${missing}" "${hint}")
    endif()

    if(NOT need_LINKER_NAME STREQUAL "")
        if(NOT need_LINKER STREQUAL "")
            doctor_item(lines linker "${need_LINKER}")
        else()
            set(missing "${need_LINKER_NAME} not found")
            if(need_LINKER_NAME MATCHES "lld")
                install_text(hint lld "${preset_arch}" "name a linker with LD=<name|path>")
            else()
                set(hint "name a linker with LD=<name|path>")
            endif()
            if(problem STREQUAL "")
                set(problem "${missing}")
            endif()
            if(toolchain_problem STREQUAL "")
                set(toolchain_problem "${missing}")
            endif()
            doctor_item(lines linker "missing: ${missing}" "${hint}")
        endif()
    else()
        preset_value(${name} compiler_name cacheVariables CMAKE_C_COMPILER)
        if(NOT compiler_path STREQUAL "")
            get_filename_component(compiler_name "${compiler_path}" NAME)
        endif()
        doctor_item(lines linker "the default of ${compiler_name}")
    endif()

    # A clang build for another system takes the headers and libraries from a sysroot; a gcc
    # cross compiler has its own.
    set(runner_sysroot "${sysroot}")
    if(runner_sysroot STREQUAL "")
        set(runner_sysroot "$ENV{SYSROOT}")
    endif()
    if(NOT need_SYSROOT_PROBLEM STREQUAL "")
        # The sysroot of another system holds headers and libraries from an install of it.
        set(hint "")
        if(preset_os STREQUAL "linux")
            install_text(hint ${preset_arch}_libc "${preset_arch}"
                "set SYSROOT=<dir> to a ${preset_arch} glibc sysroot"
            )
        endif()
        if(problem STREQUAL "")
            set(problem "${need_SYSROOT_PROBLEM}")
        endif()
        if(toolchain_problem STREQUAL "")
            set(toolchain_problem "${need_SYSROOT_PROBLEM}")
        endif()
        doctor_item(lines sysroot "missing: ${need_SYSROOT_PROBLEM}" ${hint})
    elseif(NOT need_SYSROOT STREQUAL "")
        set(runner_sysroot "${need_SYSROOT}")
        doctor_item(lines sysroot "${need_SYSROOT}")
    elseif(NOT compiler_path STREQUAL "" AND NOT is_native AND runner_sysroot STREQUAL "")
        execute_process(
            COMMAND "${compiler_path}" -print-sysroot
            OUTPUT_VARIABLE runner_sysroot
            OUTPUT_STRIP_TRAILING_WHITESPACE
            ERROR_QUIET
        )
        if(NOT runner_sysroot STREQUAL "")
            get_filename_component(compiler_name "${compiler_path}" NAME)
            doctor_item(lines sysroot "${runner_sysroot} (of ${compiler_name})")
        endif()
    endif()

    foreach(role IN ITEMS ar nm ranlib strip objcopy objdump readelf profiler)
        if(role STREQUAL "readelf" AND preset_os STREQUAL "windows")
            continue()
        endif()
        family_program(tool "${compiler_path}" "${preset_cc}" "${role}")
        if(tool)
            doctor_item(lines "${role}" "${tool}")
        else()
            doctor_item(lines "${role}" "missing: ${tool_NAME}")
        endif()
    endforeach()

    set(probe_program "")
    if(toolchain_problem STREQUAL "")
        doctor_toolchain_check(cause ${name} "${compiler_path}")
        if(cause STREQUAL "")
            set(probe_program "${cause_PROGRAM}")
            doctor_item(lines "C library" "builds and links a small program")
        else()
            if(problem STREQUAL "")
                set(problem "${cause}")
            endif()
            set(hints "")
            if(preset_os STREQUAL "linux" AND is_native)
                install_text(hint libc "${preset_arch}" "install the C library headers")
                list(APPEND hints "${hint}")
            elseif(preset_os STREQUAL "linux")
                install_text(hint ${preset_arch}_libc "${preset_arch}"
                    "set SYSROOT=<dir> to a ${preset_arch} glibc sysroot"
                )
                list(APPEND hints "${hint}")
                # clang takes the start files and libgcc of the target from its gcc.
                if(preset_cc STREQUAL "clang")
                    install_text(hint ${preset_arch}_gcc "${preset_arch}"
                        "put the start files and libgcc of ${preset_arch} in the sysroot too"
                    )
                    list(APPEND hints "${hint}")
                endif()
            endif()
            doctor_item(lines "C library" "fails: ${cause}" ${hints})
        endif()
    else()
        doctor_item(lines "C library" "not checked, because ${toolchain_problem}")
    endif()

    if(DEFINED qemu_sysroot)
        set(runner_sysroot "${qemu_sysroot}")
    endif()
    if(DEFINED arg_RUNNER)
        resolve_runner(runner "${arg_RUNNER}")
    else()
        set(runner_options "")
        if(DEFINED arg_QEMU_USER AND preset_os STREQUAL "linux")
            list(APPEND runner_options FORCE_QEMU)
        endif()
        select_runner(runner ${preset_arch} ${preset_os} ${host_arch} ${host_os_lower}
            "${runner_sysroot}" ${runner_options}
        )
    endif()
    # The small program of the toolchain check shows whether the runner starts programs of
    # the toolchain; a windows program is left out, because its name lacks .exe.
    set(start_problem "")
    if(NOT probe_program STREQUAL "" AND runner_KIND MATCHES "^(native|qemu-user|emulator)$"
       AND NOT preset_os STREQUAL "windows")
        execute_process(
            COMMAND ${runner_COMMAND} "${probe_program}"
            OUTPUT_QUIET
            ERROR_QUIET
            TIMEOUT ${DOCTOR_RUN_SECONDS}
            RESULT_VARIABLE result
        )
        if(NOT result EQUAL 0)
            exit_text(how "${result}")
            set(start_problem "the small program of the toolchain check ${how}")
        endif()
    endif()
    file(REMOVE_RECURSE "${DOCTOR_DIR}")
    set(start_lines "")
    if(NOT start_problem STREQUAL "")
        set(start_lines "but ${start_problem}")
    endif()
    if(runner_KIND STREQUAL "native")
        doctor_item(lines runner "native" ${start_lines})
        set(run_text "runs natively")
        native_debugger(debugger)
        set(hint "")
        if(NOT debugger AND preset_cc STREQUAL "gcc" AND NOT preset_os MATCHES "^(windows|macos)$")
            install_text(hint gdb "${preset_arch}" "set DEBUGGER=<name|path>")
        endif()
        if(debugger)
            doctor_item(lines debugger "${debugger}")
        else()
            doctor_item(lines debugger "missing: ${debugger_REASON}" ${hint})
        endif()
    elseif(runner_KIND STREQUAL "qemu-user")
        list(JOIN runner_COMMAND " " runner_text)
        doctor_item(lines runner "qemu-user: ${runner_text}" ${start_lines})
        list(GET runner_COMMAND 0 qemu)
        get_filename_component(qemu "${qemu}" NAME)
        set(run_text "runs under ${qemu}")
        qemu_debugger(debugger ${preset_arch})
        if(debugger)
            doctor_item(lines debugger "${debugger} (${preset_arch} through QEMU user mode)")
        elseif(debugger_KIND STREQUAL "lldb")
            doctor_item(lines debugger "missing: ${debugger_REASON}")
        else()
            install_text(hint ${preset_arch}_gdb "${preset_arch}" "set DEBUGGER=<name|path>")
            doctor_item(lines debugger "missing: ${debugger_REASON}" "${hint}")
        endif()
    elseif(runner_KIND STREQUAL "emulator")
        list(JOIN runner_COMMAND " " runner_text)
        doctor_item(lines runner "${runner_text}" ${start_lines})
        set(run_text "runs under ${runner_text}")
    elseif(runner_KIND STREQUAL "none")
        set(run_text "cannot run here")
        if(runner_REASON MATCHES "^qemu-")
            install_text(hint qemu_user "${preset_arch}" "install qemu user mode")
            doctor_item(lines runner "missing: ${runner_REASON}" "${hint}")
        else()
            doctor_item(lines runner "none: ${runner_REASON}")
        endif()
        if(DEFINED arg_RUNNER)
            set(problem "${runner_REASON}")
        endif()
    else()
        message(FATAL_ERROR "internal error: unknown runner '${runner_KIND}' of ${name}")
    endif()
    if(NOT start_problem STREQUAL "")
        set(run_text "but its programs do not run here")
    endif()

    if(problem STREQUAL "")
        echo_line("${name}: builds, ${run_text}${lines}")
        set(${out} TRUE PARENT_SCOPE)
    else()
        echo_line("${name}: cannot build, ${problem}${lines}")
    endif()
    set(${out}_PROBLEM "${problem}" PARENT_SCOPE)
endfunction()

# The doctor command: the named preset, or every preset when none is named. It fails when the
# named preset, or else the default preset, cannot build here.
function(doctor_command)
    package_manager(manager)
    set(manager_text "no known package manager")
    if(NOT manager STREQUAL "")
        set(manager_text "install commands for ${manager}")
    endif()
    say("doctor: cmake ${CMAKE_VERSION} on a ${host_arch} ${host_os_lower} host; ${manager_text}")
    set(names ${PRESETS})
    if(preset_given)
        set(names ${preset})
    endif()
    set(available "")
    foreach(name IN LISTS names)
        doctor_preset(builds ${name})
        if(builds)
            list(APPEND available ${name})
        endif()
        if(name STREQUAL preset)
            set(preset_builds ${builds})
            set(preset_problem_text "${builds_PROBLEM}")
        endif()
    endforeach()
    list(LENGTH names total)
    list(LENGTH available count)
    if(NOT preset_given)
        say("doctor: ${count} of ${total} presets build here")
    endif()
    if(NOT preset_builds)
        fail("doctor: ${preset} cannot build here: ${preset_problem_text}")
    endif()
endfunction()
