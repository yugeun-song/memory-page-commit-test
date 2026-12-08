# What this host is and which tools it has. The build script and the configure both use these
# functions, so that a preset resolves to the same toolchain whoever configures it: the build
# script, an IDE such as Visual Studio, or cmake --preset.

function(normalize_arch out raw_arch)
    string(TOLOWER "${raw_arch}" arch)
    if(arch MATCHES "^(amd64|x64)$")
        set(arch x86_64)
    elseif(arch MATCHES "^(arm64|evbarm64)$")
        set(arch aarch64)
    endif()
    set(${out} "${arch}" PARENT_SCOPE)
endfunction()

# Sets <out_arch> and <out_os> to the architecture and the operating system of this host in the
# words of the preset names, such as x86_64 and linux, or aarch64 and macos.
function(host_platform out_arch out_os)
    cmake_host_system_information(RESULT raw_arch QUERY OS_PLATFORM)
    cmake_host_system_information(RESULT raw_os QUERY OS_NAME)
    normalize_arch(arch "${raw_arch}")
    string(TOLOWER "${raw_os}" os)
    if(os STREQUAL "darwin")
        set(os macos)
    endif()
    set(${out_arch} "${arch}" PARENT_SCOPE)
    set(${out_os} "${os}" PARENT_SCOPE)
endfunction()

# Sets <out> to the programs on PATH whose file names match the regular expression <regex>, in
# the order of PATH and by name within a directory. <glob> narrows the listing of a directory;
# each glob lists PATH once per run, so callers share a broad one.
function(path_programs out glob regex)
    string(MD5 key "$ENV{PATH}|${glob}")
    get_property(known GLOBAL PROPERTY PATH_PROGRAMS_${key} SET)
    if(NOT known)
        file(TO_CMAKE_PATH "$ENV{PATH}" dirs)
        set(listing "")
        foreach(dir IN LISTS dirs)
            if(dir STREQUAL "" OR NOT IS_DIRECTORY "${dir}")
                continue()
            endif()
            file(GLOB names LIST_DIRECTORIES false RELATIVE "${dir}" "${dir}/${glob}")
            list(SORT names)
            foreach(name IN LISTS names)
                list(APPEND listing "${dir}/${name}")
            endforeach()
        endforeach()
        set_property(GLOBAL PROPERTY PATH_PROGRAMS_${key} "${listing}")
    endif()
    get_property(listing GLOBAL PROPERTY PATH_PROGRAMS_${key})
    # A program that several directories of PATH reach, such as /usr/sbin linked to /usr/bin,
    # appears once.
    set(found "")
    set(real_paths "")
    foreach(program IN LISTS listing)
        get_filename_component(name "${program}" NAME)
        if(name MATCHES "${regex}")
            file(REAL_PATH "${program}" real_path)
            if(NOT real_path IN_LIST real_paths)
                list(APPEND real_paths "${real_path}")
                list(APPEND found "${program}")
            endif()
        endif()
    endforeach()
    set(${out} "${found}" PARENT_SCOPE)
endfunction()

# Sets <out> to the files of the Visual Studio instances that match <pattern>, a path under the
# installation directory with the wildcards of vswhere -find, newest instance first. vswhere is
# the locator of Visual Studio 2017 and later, and the Visual Studio Installer puts it in this
# directory on every such system: https://github.com/microsoft/vswhere/wiki/Installing.
function(visual_studio_files out pattern)
    string(MD5 key "${pattern}")
    get_property(known GLOBAL PROPERTY VISUAL_STUDIO_FILES_${key} SET)
    if(known)
        get_property(files GLOBAL PROPERTY VISUAL_STUDIO_FILES_${key})
        set(${out} "${files}" PARENT_SCOPE)
        return()
    endif()
    set(files "")
    # find_program() keeps a variable that the caller already set, so each one starts unset.
    unset(vswhere_program)
    find_program(vswhere_program vswhere
        PATHS "$ENV{ProgramFiles\(x86\)}/Microsoft Visual Studio/Installer"
        NO_CACHE
    )
    if(vswhere_program)
        execute_process(
            COMMAND "${vswhere_program}" -products * -prerelease -sort -utf8 -find "${pattern}"
            OUTPUT_VARIABLE listing
            RESULT_VARIABLE result
            ERROR_QUIET
        )
        if(result EQUAL 0)
            string(REGEX REPLACE "\r?\n" ";" listing "${listing}")
            foreach(file IN LISTS listing)
                if(NOT file STREQUAL "")
                    file(TO_CMAKE_PATH "${file}" file)
                    list(APPEND files "${file}")
                endif()
            endforeach()
        endif()
    endif()
    set_property(GLOBAL PROPERTY VISUAL_STUDIO_FILES_${key} "${files}")
    set(${out} "${files}" PARENT_SCOPE)
endfunction()

# Sets <out> to the architecture of the Windows program <file>, x86_64 or aarch64, from the
# machine field of its PE header, or to "" for another file. Reading the header tells which
# programs run here without starting one built for another architecture.
function(pe_machine out file)
    set(machine "")
    file(READ "${file}" pointer OFFSET 60 LIMIT 4 HEX)
    if(pointer MATCHES "^(..)(..)(..)(..)$")
        math(EXPR offset "0x${CMAKE_MATCH_4}${CMAKE_MATCH_3}${CMAKE_MATCH_2}${CMAKE_MATCH_1}")
        file(READ "${file}" header OFFSET ${offset} LIMIT 6 HEX)
        # The signature "PE\0\0", then the machine as a little-endian 16-bit number.
        if(header MATCHES "^50450000(..)(..)$")
            set(code "${CMAKE_MATCH_2}${CMAKE_MATCH_1}")
            if(code STREQUAL "8664")
                set(machine x86_64)
            elseif(code STREQUAL "aa64")
                set(machine aarch64)
            endif()
        endif()
    endif()
    set(${out} "${machine}" PARENT_SCOPE)
endfunction()

# Sets <out> to the clang of this Windows host: the one on PATH, else the "C++ Clang Compiler for
# Windows" of the newest Visual Studio, else the clang of the LLVM installer, which records its
# directory in the registry. A Visual Studio holds a clang for each host architecture; the one
# built for this architecture comes first, and an x86_64 one also runs on an aarch64 host through
# the emulation of Windows 11. Sets <out> to "" and <out>_REASON to what was searched when there
# is none.
function(find_windows_clang out)
    get_property(known GLOBAL PROPERTY WINDOWS_CLANG SET)
    if(NOT known)
        host_platform(host_arch host_os)
        set(clang "")
        unset(path_clang)
        find_program(path_clang clang NO_CACHE)
        if(path_clang)
            set(clang "${path_clang}")
        else()
            visual_studio_files(candidates "VC\\Tools\\Llvm\\**\\bin\\clang.exe")
            unset(installer_clang)
            find_program(installer_clang clang
                PATHS "[HKEY_LOCAL_MACHINE\\SOFTWARE\\LLVM\\LLVM]/bin"
                NO_DEFAULT_PATH
                NO_CACHE
            )
            if(installer_clang)
                list(APPEND candidates "${installer_clang}")
            endif()
            set(emulated "")
            foreach(candidate IN LISTS candidates)
                pe_machine(machine "${candidate}")
                if(machine STREQUAL host_arch)
                    set(clang "${candidate}")
                    break()
                elseif(machine STREQUAL "x86_64" AND host_arch STREQUAL "aarch64"
                       AND emulated STREQUAL "")
                    set(emulated "${candidate}")
                endif()
            endforeach()
            if(clang STREQUAL "")
                set(clang "${emulated}")
            endif()
        endif()
        set(reason "")
        if(clang STREQUAL "")
            string(CONCAT reason
                "clang is not on PATH, no Visual Studio here has the C++ Clang Compiler for "
                "Windows (VC\\Tools\\Llvm), and no LLVM install is registered; install that "
                "Visual Studio component or LLVM, or name a clang with CC=<path>"
            )
        endif()
        set_property(GLOBAL PROPERTY WINDOWS_CLANG "${clang}")
        set_property(GLOBAL PROPERTY WINDOWS_CLANG_REASON "${reason}")
    endif()
    get_property(clang GLOBAL PROPERTY WINDOWS_CLANG)
    get_property(reason GLOBAL PROPERTY WINDOWS_CLANG_REASON)
    set(${out} "${clang}" PARENT_SCOPE)
    set(${out}_REASON "${reason}" PARENT_SCOPE)
endfunction()

# Sets <out> to the path of the C compiler <name>, a name or a path: the program on PATH, else
# for clang on a Windows host the one that find_windows_clang finds, and elsewhere the newest
# clang-<version> on PATH, as the packages of LLVM name it. Sets <out> to "" and <out>_REASON
# when there is none.
function(find_compiler_program out name)
    set(reason "")
    unset(program_path)
    find_program(program_path "${name}" NO_CACHE)
    set(found "${program_path}")
    if(NOT program_path)
        set(found "")
        host_platform(host_arch host_os)
        if(name MATCHES "^clang(\\.exe)?$" AND host_os STREQUAL "windows")
            find_windows_clang(found)
            set(reason "${found_REASON}")
        elseif(name STREQUAL "clang")
            path_programs(versions "clang-*" "^clang-[0-9]+$")
            set(newest 0)
            foreach(version_path IN LISTS versions)
                string(REGEX MATCH "[0-9]+$" version "${version_path}")
                if(version GREATER newest)
                    set(newest ${version})
                    set(found "${version_path}")
                endif()
            endforeach()
        endif()
        if(found STREQUAL "" AND reason STREQUAL "" AND IS_ABSOLUTE "${name}")
            set(reason "'${name}' does not exist; name an existing compiler with CC=<name|path>")
        elseif(found STREQUAL "" AND reason STREQUAL "")
            set(reason "'${name}' is not on PATH; install it or set CC=<name|path>")
        endif()
    endif()
    set(${out} "${found}" PARENT_SCOPE)
    set(${out}_REASON "${reason}" PARENT_SCOPE)
endfunction()

# Sets <out> to the <arch>-<os>-<family> that the C compiler <requested> builds programs for,
# with the target <triple> when it is not "", as its predefined macros show, <out>_PLATFORM to
# <arch>-<os> and <out>_COMPILER to its path. Sets <out>_ERROR when the compiler is missing or
# builds for nothing that the presets know. ARGN contains additional compiler flags.
function(detect_compiler_target out requested triple)
    string(MD5 key "${requested}|${triple}|${ARGN}")
    get_property(known GLOBAL PROPERTY COMPILER_TARGET_${key} SET)
    if(NOT known)
        set(target "")
        set(platform "")
        set(error "")
        find_compiler_program(compiler "${requested}")
        if(compiler STREQUAL "")
            set(error "${compiler_REASON}")
        else()
            set(options "")
            if(NOT triple STREQUAL "")
                list(APPEND options "--target=${triple}")
            endif()
            set(empty_input /dev/null)
            if(CMAKE_HOST_WIN32)
                set(empty_input NUL)
            endif()
            execute_process(
                COMMAND "${compiler}" ${options} ${ARGN} -dM -E -x c -
                INPUT_FILE "${empty_input}"
                RESULT_VARIABLE result
                OUTPUT_VARIABLE macros
                ERROR_VARIABLE output
                ERROR_STRIP_TRAILING_WHITESPACE
            )
            compiler_target_from_macros(target error "${compiler}" "${result}" "${macros}"
                "${output}"
            )
            string(REGEX REPLACE "-[^-]+$" "" platform "${target}")
        endif()
        # Separate properties, because the error text may hold semicolons.
        set_property(GLOBAL PROPERTY COMPILER_TARGET_${key} "${target}")
        set_property(GLOBAL PROPERTY COMPILER_PLATFORM_${key} "${platform}")
        set_property(GLOBAL PROPERTY COMPILER_PATH_${key} "${compiler}")
        set_property(GLOBAL PROPERTY COMPILER_ERROR_${key} "${error}")
    endif()
    get_property(target GLOBAL PROPERTY COMPILER_TARGET_${key})
    get_property(platform GLOBAL PROPERTY COMPILER_PLATFORM_${key})
    get_property(compiler GLOBAL PROPERTY COMPILER_PATH_${key})
    get_property(error GLOBAL PROPERTY COMPILER_ERROR_${key})
    set(${out} "${target}" PARENT_SCOPE)
    set(${out}_PLATFORM "${platform}" PARENT_SCOPE)
    if(target MATCHES "^([^-]+)-([^-]+)-([^-]+)$")
        set(${out}_ARCH "${CMAKE_MATCH_1}" PARENT_SCOPE)
        set(${out}_OS "${CMAKE_MATCH_2}" PARENT_SCOPE)
        set(${out}_FAMILY "${CMAKE_MATCH_3}" PARENT_SCOPE)
    endif()
    set(${out}_COMPILER "${compiler}" PARENT_SCOPE)
    set(${out}_ERROR "${error}" PARENT_SCOPE)
endfunction()

# Sets <out_target> to <arch>-<os>-<family> from the predefined macros of <compiler>, or
# <out_error> to why they name nothing that the presets know. <result> and <output> are the
# exit status and the error output of the compiler.
function(compiler_target_from_macros out_target out_error compiler result macros output)
    set(${out_target} "" PARENT_SCOPE)
    if(NOT result STREQUAL "0")
        set(${out_error} "${compiler} could not report its C target (${result}): ${output}"
            PARENT_SCOPE
        )
        return()
    endif()
    if(macros MATCHES "#define __clang__ 1(\n|$)")
        set(family clang)
    elseif(macros MATCHES "#define __GNUC__ [0-9]+(\n|$)")
        set(family gcc)
    else()
        set(${out_error} "${compiler} is not GCC or GNU-driver Clang" PARENT_SCOPE)
        return()
    endif()
    if(macros MATCHES "#define __x86_64__ 1(\n|$)")
        set(arch x86_64)
    elseif(macros MATCHES "#define __aarch64__ 1(\n|$)")
        set(arch aarch64)
    elseif(macros MATCHES "#define __riscv_xlen (32|64)(\n|$)")
        set(arch riscv${CMAKE_MATCH_1})
    else()
        set(${out_error} "${compiler} targets an unsupported CPU architecture" PARENT_SCOPE)
        return()
    endif()

    set(os_macros linux __linux__ freebsd __FreeBSD__ openbsd __OpenBSD__
        netbsd __NetBSD__ macos __APPLE__ windows _WIN32)
    set(os "")
    while(os_macros)
        list(POP_FRONT os_macros candidate macro)
        if(macros MATCHES "#define ${macro} [^\n]+")
            set(os ${candidate})
            break()
        endif()
    endwhile()
    if(os STREQUAL "")
        set(${out_error} "${compiler} targets an unsupported operating system" PARENT_SCOPE)
        return()
    endif()
    if(os STREQUAL "windows" AND NOT macros MATCHES "#define _MSC_VER [0-9]+")
        set(${out_error}
            "${compiler} does not target the Windows MSVC ABI required by this project"
            PARENT_SCOPE
        )
        return()
    endif()
    set(${out_target} "${arch}-${os}-${family}" PARENT_SCOPE)
    set(${out_error} "" PARENT_SCOPE)
endfunction()

# Sets <out> to the gcc that builds programs for <arch>-<os> on this host. It tries <requested>,
# the compiler that the preset names, then the usual name of a cross compiler for that system
# (<arch>-linux-gnu-gcc, <arch>-unknown-<os>-gcc), on a host of that system its own gcc or egcc,
# and last any other <arch>-...-<os>...-gcc on PATH, such as a crossdev or musl toolchain. A gcc
# builds only for the system that it was built for, so the predefined macros of each candidate
# must name <arch>-<os>. Sets <out> to "" when none fits, <out>_REASON to the candidates and why
# each one failed, and <out>_SUMMARY to the compiler that the host usually lacks then.
function(find_target_gcc out arch os requested)
    string(MD5 key "${arch}|${os}|${requested}|$ENV{PATH}")
    get_property(known GLOBAL PROPERTY TARGET_GCC_${key} SET)
    if(NOT known)
        host_platform(host_arch host_os)
        if(os STREQUAL "linux")
            set(cross_name "${arch}-linux-gnu-gcc")
        else()
            set(cross_name "${arch}-unknown-${os}-gcc")
        endif()
        set(candidates ${requested} ${cross_name})
        set(summary "${cross_name} not found")
        if(arch STREQUAL host_arch AND os STREQUAL host_os)
            list(APPEND candidates gcc egcc)
            set(summary "gcc not found")
        endif()
        list(REMOVE_DUPLICATES candidates)
        set(found "")
        set(tried "")
        set(tried_paths "")
        set(scanned FALSE)
        while(candidates OR NOT scanned)
            if(NOT candidates)
                set(scanned TRUE)
                path_programs(scanned_programs "*-*gcc*"
                    "^${arch}-([a-z0-9_]*-)*${os}[a-z0-9_.]*(-[a-z0-9_]+)*-gcc(\\.exe)?$"
                )
                foreach(program IN LISTS scanned_programs)
                    file(REAL_PATH "${program}" real_path)
                    if(NOT real_path IN_LIST tried_paths)
                        list(APPEND candidates "${program}")
                    endif()
                endforeach()
                continue()
            endif()
            list(POP_FRONT candidates candidate)
            detect_compiler_target(target "${candidate}" "")
            if(target STREQUAL "${arch}-${os}-gcc")
                set(found "${target_COMPILER}")
                break()
            endif()
            get_filename_component(candidate_name "${candidate}" NAME)
            if(target_COMPILER STREQUAL "")
                list(APPEND tried "${candidate_name} (not found)")
                continue()
            elseif(NOT target_ERROR STREQUAL "")
                list(APPEND tried "${candidate_name} (${target_ERROR})")
            else()
                list(APPEND tried "${candidate_name} (builds for ${target_PLATFORM})")
            endif()
            file(REAL_PATH "${target_COMPILER}" real_path)
            list(APPEND tried_paths "${real_path}")
        endwhile()
        set(reason "")
        if(found STREQUAL "")
            list(JOIN tried ", " tried_text)
            set(reason "no gcc here builds programs for ${arch}-${os}: ${tried_text}")
        else()
            set(summary "")
        endif()
        set_property(GLOBAL PROPERTY TARGET_GCC_${key} "${found}")
        set_property(GLOBAL PROPERTY TARGET_GCC_REASON_${key} "${reason}")
        set_property(GLOBAL PROPERTY TARGET_GCC_SUMMARY_${key} "${summary}")
    endif()
    get_property(found GLOBAL PROPERTY TARGET_GCC_${key})
    get_property(reason GLOBAL PROPERTY TARGET_GCC_REASON_${key})
    get_property(summary GLOBAL PROPERTY TARGET_GCC_SUMMARY_${key})
    set(${out} "${found}" PARENT_SCOPE)
    set(${out}_REASON "${reason}" PARENT_SCOPE)
    set(${out}_SUMMARY "${summary}" PARENT_SCOPE)
endfunction()

# Sets <out> to the sysroot of the Linux system <arch>-linux for a clang on another system: the
# sysroot that the gcc of that system was built with, else the directory that holds the C library
# that this gcc links, such as /usr/aarch64-linux-gnu of the cross packages of Debian. The gcc of
# that system also provides the start files and libgcc that clang links. Sets <out> to "", and
# <out>_PROBLEM when there is no such gcc; a gcc that links the multiarch libraries of this host
# needs no sysroot.
function(find_target_sysroot out arch)
    set(sysroot "")
    set(problem "")
    find_target_gcc(gcc ${arch} linux "")
    if(gcc STREQUAL "")
        string(CONCAT problem
            "needs SYSROOT=<dir> with the C library of ${arch}-linux, or the gcc of that "
            "system, whose sysroot it uses (${gcc_REASON})"
        )
    else()
        execute_process(
            COMMAND "${gcc}" -print-sysroot
            OUTPUT_VARIABLE printed
            OUTPUT_STRIP_TRAILING_WHITESPACE
            RESULT_VARIABLE result
            ERROR_QUIET
        )
        if(result EQUAL 0 AND IS_DIRECTORY "${printed}" AND NOT printed STREQUAL "/")
            file(TO_CMAKE_PATH "${printed}" sysroot)
        else()
            execute_process(
                COMMAND "${gcc}" -print-file-name=libc.so
                OUTPUT_VARIABLE libc
                OUTPUT_STRIP_TRAILING_WHITESPACE
                ERROR_QUIET
            )
            if(IS_ABSOLUTE "${libc}" AND EXISTS "${libc}")
                cmake_path(NORMAL_PATH libc)
                if(libc MATCHES "^(.*)/usr/lib(32|64)?(/[^/]+)?/libc\\.so$")
                    set(sysroot "${CMAKE_MATCH_1}")
                elseif(libc MATCHES "^(.*)/lib(32|64)?(/[^/]+)?/libc\\.so$")
                    set(sysroot "${CMAKE_MATCH_1}")
                endif()
            endif()
        endif()
    endif()
    set(${out} "${sysroot}" PARENT_SCOPE)
    set(${out}_PROBLEM "${problem}" PARENT_SCOPE)
endfunction()

# Sets <out> to the path of the program <name> that <compiler> runs, such as the linker lld-link
# or ld.lld next to clang, else to the one on PATH, else to "". The answer is kept for the run.
function(compiler_program out compiler name)
    string(MD5 key "${compiler}|${name}|$ENV{PATH}")
    get_property(known GLOBAL PROPERTY COMPILER_PROGRAM_${key} SET)
    if(known)
        get_property(found GLOBAL PROPERTY COMPILER_PROGRAM_${key})
        set(${out} "${found}" PARENT_SCOPE)
        return()
    endif()
    set(found "")
    if(NOT compiler STREQUAL "")
        execute_process(
            COMMAND "${compiler}" -print-prog-name=${name}
            OUTPUT_VARIABLE printed
            OUTPUT_STRIP_TRAILING_WHITESPACE
            RESULT_VARIABLE result
            ERROR_QUIET
        )
        file(TO_CMAKE_PATH "${printed}" printed)
        if(result EQUAL 0 AND IS_ABSOLUTE "${printed}")
            foreach(file IN ITEMS "${printed}" "${printed}.exe")
                if(EXISTS "${file}" AND NOT IS_DIRECTORY "${file}")
                    set(found "${file}")
                    break()
                endif()
            endforeach()
        endif()
    endif()
    if(found STREQUAL "")
        unset(path_program)
        find_program(path_program "${name}" NO_CACHE)
        if(path_program)
            set(found "${path_program}")
        endif()
    endif()
    set_property(GLOBAL PROPERTY COMPILER_PROGRAM_${key} "${found}")
    set(${out} "${found}" PARENT_SCOPE)
endfunction()

# Resolves the toolchain of the preset <name> on this host. A preset names its toolchain as the
# usual host of a cross build names it: a compiler (gcc, egcc, clang or the cross gcc of a Linux
# target), the target triple of clang, link flags and a sysroot. <requested> is the compiler of
# the preset, <given> a compiler that the user named, which is used as it is, and <triple>,
# <link_flags> and <sysroot> are the values of the configure. Sets:
#   <prefix>_COMPILER        the path of the compiler, or "" with <prefix>_REASON, which names
#                            every candidate, and <prefix>_SUMMARY, which names the usual one
#   <prefix>_LINK_FLAGS      <link_flags>, plus -fuse-ld=lld for a clang build for another Unix
#                            system, whose programs the linker of this host cannot link
#   <prefix>_SYSROOT         <sysroot>, else for a clang build for another Linux system the one
#                            of find_target_sysroot
#   <prefix>_SYSROOT_PROBLEM why a clang build for another system seems to lack its sysroot
#   <prefix>_RC_COMPILER     the llvm-rc of a clang build for Windows, else ""
#   <prefix>_NATIVE          whether the preset builds for this host
function(resolve_preset_toolchain prefix name requested given triple link_flags sysroot)
    if(NOT name MATCHES "^([a-z0-9_]+)-([a-z0-9_]+)-([a-z0-9_]+)$")
        message(FATAL_ERROR "internal error: preset '${name}' does not match <arch>-<os>-<cc>")
    endif()
    set(arch "${CMAKE_MATCH_1}")
    set(os "${CMAKE_MATCH_2}")
    set(cc "${CMAKE_MATCH_3}")
    host_platform(host_arch host_os)
    set(native FALSE)
    if(arch STREQUAL host_arch AND os STREQUAL host_os)
        set(native TRUE)
    endif()

    if(NOT given STREQUAL "")
        find_compiler_program(compiler "${given}")
        set(reason "CC=${given}: ${compiler_REASON}")
        set(summary "${reason}")
    elseif(cc STREQUAL "gcc")
        find_target_gcc(compiler ${arch} ${os} "${requested}")
        set(reason "${compiler_REASON}")
        set(summary "${compiler_SUMMARY}")
    else()
        find_compiler_program(compiler "${requested}")
        set(reason "${compiler_REASON}")
        set(summary "${compiler_REASON}")
    endif()
    if(NOT compiler STREQUAL "")
        set(reason "")
        set(summary "")
    elseif(NOT native)
        string(APPEND reason
            "; this ${host_arch}-${host_os} host builds natively with the presets named "
            "${host_arch}-${host_os}-<compiler>"
        )
    endif()

    family_link_flags(link_flags "${cc}" "${os}" "${link_flags}")
    set(sysroot_problem "")
    if(cc STREQUAL "clang" AND NOT native AND NOT os MATCHES "^(windows|macos)$")
        if(sysroot STREQUAL "" AND os STREQUAL "linux")
            find_target_sysroot(sysroot ${arch})
            set(sysroot_problem "${sysroot_PROBLEM}")
        elseif(sysroot STREQUAL "")
            set(sysroot_problem "needs SYSROOT=<dir> for ${triple}")
        endif()
    elseif(os STREQUAL "windows" AND NOT native AND sysroot STREQUAL "")
        set(sysroot_problem
            "needs SYSROOT=<dir> with the VC/ and Windows Kits/ of a Visual Studio install"
        )
    endif()
    if(sysroot_problem STREQUAL "" AND NOT sysroot STREQUAL "" AND NOT IS_DIRECTORY "${sysroot}")
        set(sysroot_problem "${sysroot} not found (or set SYSROOT=<dir>)")
    endif()
    # CMake enables the resource compiler for a clang build for Windows and looks for llvm-rc on
    # PATH only, unlike the archiver and the linker, which it also looks for next to the compiler.
    set(rc_compiler "")
    if(os STREQUAL "windows" AND cc STREQUAL "clang" AND NOT compiler STREQUAL "")
        compiler_program(rc_compiler "${compiler}" llvm-rc)
    endif()

    set(${prefix}_COMPILER "${compiler}" PARENT_SCOPE)
    set(${prefix}_RC_COMPILER "${rc_compiler}" PARENT_SCOPE)
    set(${prefix}_REASON "${reason}" PARENT_SCOPE)
    set(${prefix}_SUMMARY "${summary}" PARENT_SCOPE)
    set(${prefix}_LINK_FLAGS "${link_flags}" PARENT_SCOPE)
    set(${prefix}_SYSROOT "${sysroot}" PARENT_SCOPE)
    set(${prefix}_SYSROOT_PROBLEM "${sysroot_problem}" PARENT_SCOPE)
    set(${prefix}_NATIVE "${native}" PARENT_SCOPE)
endfunction()

function(select_default_preset out)
    set(platform "${host_arch}-${host_os_lower}")
    if(NOT DEFINED arg_CC AND NOT DEFINED arg_TRIPLE AND
       NOT "${platform}-gcc" IN_LIST PRESETS AND NOT "${platform}-clang" IN_LIST PRESETS)
        set(${out}_ERROR "no native build preset exists for ${platform}. Use ${BUILD_SCRIPT} -h to list targets"
            PARENT_SCOPE)
        return()
    endif()

    if(DEFINED arg_CC)
        set(requested "${arg_CC}")
    elseif(DEFINED arg_TRIPLE)
        set(requested clang)
    elseif(NOT "$ENV{CC}" STREQUAL "")
        set(requested "$ENV{CC}")
    elseif(host_os_lower STREQUAL "windows")
        set(requested clang)
    else()
        set(requested cc)
    endif()
    detect_compiler_target(target "${requested}" "${arg_TRIPLE}")
    if(target_ERROR)
        set(${out}_ERROR "${target_ERROR}" PARENT_SCOPE)
    elseif(NOT DEFINED arg_CC AND NOT DEFINED arg_TRIPLE AND NOT target_PLATFORM STREQUAL platform)
        set(${out}_ERROR "${target_COMPILER} targets ${target_PLATFORM}. The host is ${platform}; choose a native compiler or name a cross preset"
            PARENT_SCOPE)
    elseif(NOT target IN_LIST PRESETS)
        set(${out}_ERROR "no build preset exists for ${target} (${target_COMPILER})" PARENT_SCOPE)
    else()
        set(${out} "${target}" PARENT_SCOPE)
        set(${out}_COMPILER "${target_COMPILER}" PARENT_SCOPE)
        set(${out}_ERROR "" PARENT_SCOPE)
    endif()
endfunction()

function(family_link_flags out family os flags)
    if(NOT flags MATCHES "(^|[ \t])-fuse-ld=")
        if(family STREQUAL "clang" AND NOT os STREQUAL "macos")
            string(STRIP "${flags} -fuse-ld=lld" flags)
        elseif(family STREQUAL "gcc")
            string(STRIP "${flags} -fuse-ld=bfd" flags)
        endif()
    endif()
    set(${out} "${flags}" PARENT_SCOPE)
endfunction()

function(family_program out compiler family role)
    if(family STREQUAL "clang")
        if(role STREQUAL "debugger")
            set(name lldb)
        elseif(role STREQUAL "profiler")
            set(name llvm-xray)
        else()
            set(name "llvm-${role}")
        endif()
    elseif(role STREQUAL "debugger")
        set(name gdb)
    elseif(role STREQUAL "profiler")
        set(name gprof)
    else()
        set(name "${role}")
    endif()

    set(tool "")
    if(family STREQUAL "clang" AND compiler MATCHES "clang-([0-9]+)(\\.exe)?$")
        compiler_program(tool "${compiler}" "${name}-${CMAKE_MATCH_1}")
    endif()
    if(tool STREQUAL "")
        compiler_program(tool "${compiler}" "${name}")
    endif()
    if(tool STREQUAL "" AND family STREQUAL "clang")
        path_programs(versioned "${name}-*" "^${name}-[0-9]+(\\.exe)?$")
        if(versioned)
            list(SORT versioned COMPARE NATURAL ORDER DESCENDING)
            list(GET versioned 0 tool)
        endif()
    endif()
    set(${out} "${tool}" PARENT_SCOPE)
    set(${out}_NAME "${name}" PARENT_SCOPE)
endfunction()
