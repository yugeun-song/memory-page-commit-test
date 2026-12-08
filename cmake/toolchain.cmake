# project() checks the compiler with a small program and fails with a generic message when the
# toolchain cannot build for the target. This check runs before project(): it builds a small
# program with the compiler, target, sysroot and flags of the build, and when that fails, it
# stops the configure with what the toolchain lacks and the output of the compiler.
if(NOT CMAKE_C_COMPILER)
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

set(toolchain_dir "${CMAKE_BINARY_DIR}/CMakeFiles/toolchain-check")
file(MAKE_DIRECTORY "${toolchain_dir}")
include("${CMAKE_CURRENT_LIST_DIR}/host.cmake")
preset_source_guard(preset_guard "${EXPECTED_PRESET}")
file(WRITE "${toolchain_dir}/probe.c"
    "${preset_guard}#include <stdio.h>\n\nint main(void)\n{\n    return puts(\"\") == EOF;\n}\n"
)
set(toolchain_command "${toolchain_compiler}")
if(CMAKE_C_COMPILER_TARGET)
    list(APPEND toolchain_command "--target=${CMAKE_C_COMPILER_TARGET}")
endif()
if(CMAKE_SYSROOT)
    list(APPEND toolchain_command "--sysroot=${CMAKE_SYSROOT}")
endif()
separate_arguments(toolchain_flags NATIVE_COMMAND
    "${CMAKE_C_FLAGS} ${CMAKE_EXE_LINKER_FLAGS}"
)
list(APPEND toolchain_command ${toolchain_flags})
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
# The doctor command of build.cmake runs this file as a script and reads the cause from there.
if(DEFINED TOOLCHAIN_CAUSE_FILE)
    file(WRITE "${TOOLCHAIN_CAUSE_FILE}" "${toolchain_cause}")
    return()
endif()
list(JOIN toolchain_command " " toolchain_text)
message(FATAL_ERROR
    "${toolchain_title}: ${toolchain_cause}.\n"
    "The check ran: ${toolchain_text}\n"
    "${toolchain_output}"
)
