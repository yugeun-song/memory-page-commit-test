# Resolve the preset before project(). Only doctor runs the separate runtime check.
include("${CMAKE_CURRENT_LIST_DIR}/host.cmake")
host_platform(toolchain_host_arch toolchain_host_os)

# A preset names its compiler, such as gcc or clang, and leaves out what depends on the host,
# such as the path of the compiler and the sysroot and the linker of a cross build. Every
# configure of a preset finds them here, so that the build script, Visual Studio and cmake
# --preset build it with the same toolchain. PROJECT_CC is a compiler that the user named.
if(EXPECTED_PRESET MATCHES "^[a-z0-9_]+-[a-z0-9_]+-[a-z0-9_]+$")
    resolve_preset_toolchain(toolchain "${EXPECTED_PRESET}" "${CMAKE_C_COMPILER}" "${PROJECT_CC}"
        "${CMAKE_C_COMPILER_TARGET}" "${CMAKE_EXE_LINKER_FLAGS}" "${CMAKE_SYSROOT}"
    )
    if(toolchain_COMPILER STREQUAL "" AND DEFINED TOOLCHAIN_CAUSE_FILE)
        file(WRITE "${TOOLCHAIN_CAUSE_FILE}" "${toolchain_REASON}")
        return()
    elseif(toolchain_COMPILER STREQUAL "")
        message(FATAL_ERROR
            "this toolchain cannot build programs for ${EXPECTED_PRESET}: ${toolchain_REASON}"
        )
    endif()
    set(CMAKE_C_COMPILER "${toolchain_COMPILER}")
    set(CMAKE_EXE_LINKER_FLAGS "${toolchain_LINK_FLAGS}")
    set(CMAKE_SYSROOT "${toolchain_SYSROOT}")
    if(NOT CMAKE_SCRIPT_MODE_FILE AND CMAKE_SYSTEM_NAME MATCHES "^(Linux|FreeBSD|OpenBSD|NetBSD)$")
        string(REGEX REPLACE "^.*-" "" toolchain_family "${EXPECTED_PRESET}")
        foreach(role IN ITEMS ar ranlib nm objcopy objdump readelf strip)
            string(TOUPPER "${role}" variable)
            if(NOT CMAKE_${variable})
                family_program(program "${toolchain_COMPILER}" "${toolchain_family}" "${role}")
                if(NOT program)
                    set(program "${program_NAME}")
                endif()
                set(CMAKE_${variable} "${program}" CACHE FILEPATH "Target ${role}" FORCE)
            endif()
        endforeach()
    endif()
    # The doctor command of build.cmake runs this file as a script, which has no cache.
    if(NOT CMAKE_SCRIPT_MODE_FILE)
        set(CMAKE_C_COMPILER "${toolchain_COMPILER}" CACHE STRING "C compiler" FORCE)
        set(CMAKE_EXE_LINKER_FLAGS "${toolchain_LINK_FLAGS}" CACHE STRING
            "Flags used by the linker during all build types." FORCE
        )
        set(CMAKE_SYSROOT "${toolchain_SYSROOT}" CACHE STRING "Sysroot of the target" FORCE)
        if(NOT toolchain_RC_COMPILER STREQUAL "" AND NOT CMAKE_RC_COMPILER)
            set(CMAKE_RC_COMPILER "${toolchain_RC_COMPILER}" CACHE FILEPATH "RC compiler")
        endif()
    endif()
endif()
# The presets source no developer environment of Visual Studio, which would put its ninja on
# PATH, so a Windows host without another ninja uses the one of the newest Visual Studio.
if(CMAKE_GENERATOR MATCHES "^Ninja" AND NOT CMAKE_MAKE_PROGRAM AND NOT CMAKE_SCRIPT_MODE_FILE)
    unset(toolchain_ninja)
    # CMakeNinjaFindMake.cmake looks for these names.
    find_program(toolchain_ninja NAMES ninja-build ninja samu NAMES_PER_DIR NO_CACHE)
    if(NOT toolchain_ninja AND toolchain_host_os STREQUAL "windows")
        visual_studio_files(toolchain_ninjas
            "Common7\\IDE\\CommonExtensions\\Microsoft\\CMake\\Ninja\\ninja.exe"
        )
        if(toolchain_ninjas)
            list(GET toolchain_ninjas 0 toolchain_ninja)
            set(CMAKE_MAKE_PROGRAM "${toolchain_ninja}" CACHE FILEPATH
                "Program used to build from build.ninja files." FORCE
            )
        endif()
    endif()
endif()
if(NOT DEFINED TOOLCHAIN_CAUSE_FILE OR NOT CMAKE_C_COMPILER)
    return()
endif()

set(toolchain_target "${CMAKE_C_COMPILER_TARGET}")
if(toolchain_target STREQUAL "")
    set(toolchain_target "${EXPECTED_PRESET}")
endif()
if(toolchain_target STREQUAL "")
    set(toolchain_target "${CMAKE_SYSTEM_PROCESSOR}-${CMAKE_SYSTEM_NAME}")
endif()
set(toolchain_title "this toolchain cannot build programs for ${toolchain_target}")
find_program(toolchain_compiler "${CMAKE_C_COMPILER}" NO_CACHE)
if(NOT toolchain_compiler)
    message(FATAL_ERROR
        "${toolchain_title}: the C compiler '${CMAKE_C_COMPILER}' is not on PATH; "
        "install it or name it with CC=<name|path>"
    )
endif()
get_filename_component(toolchain_compiler_name "${toolchain_compiler}" NAME_WE)

separate_arguments(toolchain_compile_flags NATIVE_COMMAND "${CMAKE_C_FLAGS}")
set(toolchain_target_flags ${toolchain_compile_flags})
if(CMAKE_SYSROOT)
    list(APPEND toolchain_target_flags "--sysroot=${CMAKE_SYSROOT}")
endif()
detect_compiler_target(toolchain_actual "${toolchain_compiler}" "${CMAKE_C_COMPILER_TARGET}"
    ${toolchain_target_flags}
)
if(toolchain_actual_ERROR)
    file(WRITE "${TOOLCHAIN_CAUSE_FILE}" "${toolchain_actual_ERROR}")
    return()
elseif(EXPECTED_PRESET AND NOT toolchain_actual STREQUAL EXPECTED_PRESET)
    file(WRITE "${TOOLCHAIN_CAUSE_FILE}"
        "${toolchain_compiler} reports ${toolchain_actual}, but ${EXPECTED_PRESET} was requested"
    )
    return()
endif()
set(toolchain_dir "${CMAKE_BINARY_DIR}/CMakeFiles/toolchain-check")
file(MAKE_DIRECTORY "${toolchain_dir}")
file(WRITE "${toolchain_dir}/probe.c"
    "#include <stdio.h>\n\nint main(void)\n{\n    return puts(\"\") == EOF;\n}\n"
)
set(toolchain_command "${toolchain_compiler}")
if(CMAKE_C_COMPILER_TARGET)
    list(APPEND toolchain_command "--target=${CMAKE_C_COMPILER_TARGET}")
endif()
separate_arguments(toolchain_link_flags NATIVE_COMMAND "${CMAKE_EXE_LINKER_FLAGS}")
list(APPEND toolchain_command ${toolchain_target_flags} ${toolchain_link_flags})
set(is_windows_target FALSE)
if(CMAKE_SYSTEM_NAME STREQUAL "Windows"
   AND (toolchain_compiler_name MATCHES "^clang" OR EXPECTED_PRESET MATCHES "-windows-clang$"))
    set(is_windows_target TRUE)
    if(CMAKE_MSVC_RUNTIME_LIBRARY MATCHES "DLL$")
        list(APPEND toolchain_command -fms-runtime-lib=dll)
    else()
        list(APPEND toolchain_command -fms-runtime-lib=static)
    endif()
endif()
list(APPEND toolchain_command probe.c -o probe.out)
execute_process(
    COMMAND ${toolchain_command}
    WORKING_DIRECTORY "${toolchain_dir}"
    OUTPUT_VARIABLE toolchain_output
    ERROR_VARIABLE toolchain_output
    RESULT_VARIABLE toolchain_result
)
if(toolchain_result EQUAL 0)
    return()
endif()

# The compiler and the linker name the first header, file or library that they miss. The
# patterns match a lower-case copy, because lld-link may print library names in upper case.
# string(CONCAT) takes quoted pieces, because a list would drop the semicolons of the text.
string(TOLOWER "${toolchain_output}" toolchain_text)
set(header_missing "('[a-z_0-9/.+-]+\\.h' file not found|[a-z_0-9/.+-]+\\.h: no such file)")
if(is_windows_target)
    set(sysroot_hint "or set SYSROOT=<dir> to a directory that holds VC/ and Windows Kits/")
else()
    set(sysroot_hint "or set SYSROOT=<dir> to a sysroot of ${toolchain_target}")
endif()
if(toolchain_text MATCHES "unknown target triple|no available targets are compatible")
    string(CONCAT toolchain_cause
        "${CMAKE_C_COMPILER} has no backend for ${toolchain_target}; use a compiler built "
        "with it and name it with CC=<name|path>"
    )
elseif(is_windows_target AND toolchain_text MATCHES "'vcruntime[a-z_0-9]*\\.h' file not found")
    string(CONCAT toolchain_cause
        "the headers of the MSVC C runtime (vcruntime.h) are missing; install the MSVC build "
        "tools of Visual Studio, name them with VCTOOLS=<dir>, ${sysroot_hint}"
    )
elseif(is_windows_target AND toolchain_text MATCHES "${header_missing}")
    string(CONCAT toolchain_cause
        "the headers of the Windows SDK (UCRT, such as stdio.h) are missing; install a Windows "
        "SDK, name it with WINSDK=<dir>, ${sysroot_hint}"
    )
elseif(is_windows_target
       AND toolchain_text MATCHES "could not open '(lib)?(msvcrt|vcruntime|libcmt|oldnames)")
    string(CONCAT toolchain_cause
        "the libraries of the MSVC C runtime are missing; install the MSVC build tools of "
        "Visual Studio, name them with VCTOOLS=<dir>, ${sysroot_hint}"
    )
elseif(is_windows_target AND toolchain_text MATCHES "could not open '(lib)?(ucrt|kernel32|uuid)")
    string(CONCAT toolchain_cause
        "the libraries of the Windows SDK are missing; install a Windows SDK, name it with "
        "WINSDK=<dir>, ${sysroot_hint}"
    )
elseif(toolchain_text MATCHES "${header_missing}")
    string(CONCAT toolchain_cause
        "the C library headers of ${toolchain_target} (such as stdio.h) are missing; install "
        "the C library of the target for this compiler, ${sysroot_hint}"
    )
elseif(toolchain_text MATCHES "could not open '([^']+)'")
    set(toolchain_cause "the linker cannot find ${CMAKE_MATCH_1}")
elseif(toolchain_text MATCHES "invalid linker name|unable to execute command|cannot find '?ld'?")
    string(CONCAT toolchain_cause
        "the compiler cannot start a linker for ${toolchain_target}; install one, such as lld, "
        "or name it with LD=<name|path>"
    )
elseif(toolchain_text MATCHES "crt1\\.o|crti\\.o|crtbegin|(cannot find|library) -lc[: \n]|-lgcc")
    string(CONCAT toolchain_cause
        "the C runtime start files or libraries of ${toolchain_target} are missing; install "
        "the C library of the target for this compiler, ${sysroot_hint}"
    )
elseif(toolchain_output MATCHES "(cannot find|unable to find library) -l([A-Za-z0-9_+.-]+)")
    string(CONCAT toolchain_cause
        "the linker cannot find the library -l${CMAKE_MATCH_2} for ${toolchain_target}; check "
        "LDFLAGS, or install that library for the target"
    )
elseif(toolchain_output MATCHES "cannot open ([^ :']+): [Nn]o such file")
    string(CONCAT toolchain_cause
        "the linker cannot find ${CMAKE_MATCH_1} of ${toolchain_target}; install the C library "
        "of the target for this compiler, ${sysroot_hint}"
    )
else()
    set(toolchain_cause "${CMAKE_C_COMPILER} cannot build a small program")
endif()
file(WRITE "${TOOLCHAIN_CAUSE_FILE}" "${toolchain_cause}")
