include(CheckCSourceCompiles)
include(CheckSymbolExists)
set(CMAKE_REQUIRED_QUIET ON)

function(report label)
    list(JOIN ARGN " " text)
    set_property(GLOBAL APPEND PROPERTY CONFIGURE_REPORT "=> ${label}: ${text}")
endfunction()

# Facts that scripts/audit-binaries.py checks each program against. flush_report writes them to
# programs.json in every mode directory of bin/.
function(record_program path)
    cmake_parse_arguments(PARSE_ARGV 1 ARG "NO_GPROF;STATIC;FREESTANDING;NO_C" "" "")
    set(gprof true)
    set(compiled_c true)
    if(ARG_NO_C)
        set(compiled_c false)
    endif()
    set(static false)
    set(hosted true)
    if(ARG_NO_GPROF OR ARG_FREESTANDING OR NOT GPROF_FLAGS)
        set(gprof false)
    endif()
    if(ARG_STATIC OR ARG_FREESTANDING)
        set(static true)
    endif()
    if(ARG_FREESTANDING)
        set(hosted false)
    endif()
    string(CONCAT fact
        "{\"path\": \"${path}\", \"c\": ${compiled_c}, \"gprof\": ${gprof}, "
        "\"static\": ${static}, \"hosted\": ${hosted}}"
    )
    set_property(GLOBAL APPEND PROPERTY PROGRAM_FACTS "${fact}")
endfunction()

function(flush_report)
    get_property(facts GLOBAL PROPERTY PROGRAM_FACTS)
    if(facts)
        list(JOIN facts ",\n    " entries)
        set(manifest "${CMAKE_BINARY_DIR}/programs-$<CONFIG>.json")
        string(CONCAT manifest_body
            "{\n"
            "  \"sanitize\": \"${SANITIZE}\",\n"
            "  \"programs\": [\n"
            "    ${entries}\n"
            "  ]\n"
            "}\n"
        )
        file(GENERATE OUTPUT "${manifest}" CONTENT "${manifest_body}")
        add_custom_command(
            OUTPUT "${BIN_DIR}/programs.json"
            COMMAND "${CMAKE_COMMAND}" -E copy "${manifest}" "${BIN_DIR}/programs.json"
            DEPENDS "${manifest}"
            VERBATIM
        )
        add_custom_target(program_manifest ALL DEPENDS "${BIN_DIR}/programs.json")
    endif()
    get_property(lines GLOBAL PROPERTY CONFIGURE_REPORT)
    list(JOIN lines "\n" text)
    string(MD5 report_id "${text}")
    if(NOT report_id STREQUAL "$CACHE{REPORT_HASH}")
        message(NOTICE "${text}")
        set(REPORT_HASH ${report_id} CACHE INTERNAL "")
    endif()
endfunction()

file(REAL_PATH "${CMAKE_C_COMPILER}" compiler_file)
file(TIMESTAMP "${compiler_file}" compiler_stamp "%s")
string(CONCAT toolchain_sig
    "${compiler_file} ${compiler_stamp} ${CMAKE_C_COMPILER_TARGET} ${CMAKE_SYSROOT} "
    "${CMAKE_C_FLAGS} ${CMAKE_ASM_FLAGS} ${CMAKE_EXE_LINKER_FLAGS} "
    "${CMAKE_MSVC_RUNTIME_LIBRARY}"
)
string(MD5 toolchain_id "${toolchain_sig}")
if(NOT toolchain_id STREQUAL "$CACHE{TOOLCHAIN_HASH}")
    if(DEFINED CACHE{TOOLCHAIN_HASH})
        report("toolchain" "changed since the last configure, probed again")
    endif()
    get_property(cached DIRECTORY PROPERTY CACHE_VARIABLES)
    set(probe_cache_regex
        "^(ARCH_IS_|OS_IS_|ISA_HAS_|ACCEPTS_|LINKS_|HAVE_|IS_|GCC_VERSION_MATCHES|LTO_SUPPORTED$)"
    )
    list(FILTER cached INCLUDE REGEX "${probe_cache_regex}")
    foreach(entry IN LISTS cached)
        unset(${entry} CACHE)
    endforeach()
    set(TOOLCHAIN_HASH ${toolchain_id} CACHE INTERNAL "")
endif()

set(KNOWN_OSES Linux FreeBSD OpenBSD NetBSD Darwin Windows)
set(KNOWN_ARCHES x86_64 aarch64 riscv64 riscv32)
if(NOT DEFINED SUPPORTED_OSES)
    set(SUPPORTED_OSES ${KNOWN_OSES})
endif()
if(NOT DEFINED SUPPORTED_ARCHES)
    set(SUPPORTED_ARCHES ${KNOWN_ARCHES})
endif()
if(NOT SUPPORTED_OSES)
    message(FATAL_ERROR "SUPPORTED_OSES must not be empty")
endif()
foreach(os_item IN LISTS SUPPORTED_OSES)
    if(NOT os_item IN_LIST KNOWN_OSES)
        message(FATAL_ERROR "unknown OS '${os_item}' in SUPPORTED_OSES")
    endif()
endforeach()
if(NOT SUPPORTED_ARCHES)
    message(FATAL_ERROR "SUPPORTED_ARCHES must not be empty")
endif()
foreach(arch_item IN LISTS SUPPORTED_ARCHES)
    if(NOT arch_item IN_LIST KNOWN_ARCHES)
        message(FATAL_ERROR "unknown architecture '${arch_item}' in SUPPORTED_ARCHES")
    endif()
endforeach()
if(CMAKE_SYSROOT AND NOT IS_DIRECTORY "${CMAKE_SYSROOT}")
    message(FATAL_ERROR "CMAKE_SYSROOT '${CMAKE_SYSROOT}' is not an existing directory")
endif()
if(NOT CMAKE_SYSTEM_NAME IN_LIST SUPPORTED_OSES)
    list(JOIN SUPPORTED_OSES ", " oses_text)
    message(FATAL_ERROR
        "unsupported target OS '${CMAKE_SYSTEM_NAME}'; this project targets ${oses_text}"
    )
endif()
if(CMAKE_SYSTEM_NAME STREQUAL "Darwin")
    set(TARGET_OS macos)
else()
    string(TOLOWER "${CMAKE_SYSTEM_NAME}" TARGET_OS)
endif()

foreach(os_candidate linux freebsd openbsd netbsd macos windows)
    if(TARGET_OS STREQUAL os_candidate)
        set(IS_${os_candidate} TRUE)
    else()
        set(IS_${os_candidate} FALSE)
    endif()
    string(TOUPPER "${os_candidate}" os_upper)
    set(IS_${os_upper} ${IS_${os_candidate}} CACHE INTERNAL "")
endforeach()
if(TARGET_OS MATCHES "^(freebsd|openbsd|netbsd)$")
    set(IS_BSD TRUE CACHE INTERNAL "")
else()
    set(IS_BSD FALSE CACHE INTERNAL "")
endif()
if(NOT TARGET_OS STREQUAL "windows")
    set(IS_UNIX TRUE CACHE INTERNAL "")
else()
    set(IS_UNIX FALSE CACHE INTERNAL "")
endif()

if(CMAKE_C_COMPILER_ID STREQUAL "GNU")
    set(TARGET_CC gcc)
    set(FLAG_SYNTAX gnu)
elseif((CMAKE_C_COMPILER_ID STREQUAL "Clang" OR CMAKE_C_COMPILER_ID STREQUAL "AppleClang")
       AND CMAKE_C_COMPILER_FRONTEND_VARIANT STREQUAL "GNU")
    set(TARGET_CC clang)
    set(FLAG_SYNTAX gnu)
else()
    message(FATAL_ERROR
        "${CMAKE_C_COMPILER} is not GCC or GNU-driver Clang "
        "(CMake ID '${CMAKE_C_COMPILER_ID}' ${CMAKE_C_COMPILER_VERSION}, "
        "frontend '${CMAKE_C_COMPILER_FRONTEND_VARIANT}')"
    )
endif()
get_filename_component(compiler_name "${CMAKE_C_COMPILER}" NAME)
if(TARGET_OS STREQUAL "windows" AND NOT TARGET_CC STREQUAL "clang")
    message(FATAL_ERROR "windows builds use Clang, not ${compiler_name}")
elseif(TARGET_OS STREQUAL "macos" AND NOT TARGET_CC STREQUAL "clang")
    message(FATAL_ERROR "macos builds use Clang, not ${compiler_name}")
endif()
set(KNOWN_DIALECTS gcc clang gnu)
set(C_DIALECTS ${TARGET_CC} ${FLAG_SYNTAX})
list(REMOVE_DUPLICATES C_DIALECTS)

include("${CMAKE_CURRENT_LIST_DIR}/host.cmake")
family_link_flags(CMAKE_EXE_LINKER_FLAGS "${TARGET_CC}" "${TARGET_OS}" "${CMAKE_EXE_LINKER_FLAGS}")
separate_arguments(target_flags NATIVE_COMMAND "${CMAKE_C_COMPILER_ARG1} ${CMAKE_C_FLAGS}")
if(CMAKE_SYSROOT_COMPILE)
    list(APPEND target_flags "--sysroot=${CMAKE_SYSROOT_COMPILE}")
elseif(CMAKE_SYSROOT)
    list(APPEND target_flags "--sysroot=${CMAKE_SYSROOT}")
endif()
if(TARGET_OS STREQUAL "macos")
    foreach(arch IN LISTS CMAKE_OSX_ARCHITECTURES)
        list(APPEND target_flags -arch "${arch}")
    endforeach()
endif()
detect_compiler_target(detected "${CMAKE_C_COMPILER}" "${CMAKE_C_COMPILER_TARGET}" ${target_flags})
if(detected_ERROR)
    message(FATAL_ERROR "${detected_ERROR}")
endif()
if(NOT detected_OS STREQUAL TARGET_OS OR NOT detected_FAMILY STREQUAL TARGET_CC)
    message(FATAL_ERROR
        "${compiler_name} reports ${detected}, but this configure requests ${TARGET_OS}/${TARGET_CC}"
    )
endif()
set(TARGET_ARCH "${detected_ARCH}")
if(NOT TARGET_ARCH IN_LIST SUPPORTED_ARCHES)
    list(JOIN SUPPORTED_ARCHES ", " arches_text)
    message(FATAL_ERROR "unsupported target architecture '${TARGET_ARCH}'; supported: ${arches_text}")
endif()

if(TARGET_OS STREQUAL "windows" AND NOT TARGET_ARCH STREQUAL "x86_64")
    message(FATAL_ERROR
        "unsupported combination: windows on ${TARGET_ARCH}; "
        "windows executable builds target x86_64 only"
    )
elseif(TARGET_OS STREQUAL "macos" AND NOT TARGET_ARCH STREQUAL "aarch64")
    message(FATAL_ERROR
        "unsupported combination: macos on ${TARGET_ARCH}; "
        "macos executable builds target aarch64 only"
    )
endif()

if(TARGET_ARCH STREQUAL "x86_64")
    set(ARCH_PATHS x86_64 common)
elseif(TARGET_ARCH STREQUAL "aarch64")
    set(ARCH_PATHS aarch64 common)
elseif(TARGET_ARCH STREQUAL "riscv64")
    set(ARCH_PATHS riscv/rv64 riscv common)
elseif(TARGET_ARCH STREQUAL "riscv32")
    set(ARCH_PATHS riscv/rv32 riscv common)
else()
    message(FATAL_ERROR "no ARCH_PATHS mapping for target architecture '${TARGET_ARCH}'")
endif()

set(TARGET_NAME ${TARGET_ARCH}-${TARGET_OS}-${TARGET_CC})
if(EXPECTED_PRESET AND NOT EXPECTED_PRESET STREQUAL TARGET_NAME)
    message(FATAL_ERROR "preset ${EXPECTED_PRESET} resolved to ${TARGET_NAME}")
endif()

# The runner of cmake/runner.cmake decides how the tests run: directly on a host of the same OS
# and architecture, and under QEMU user mode for a Linux build of another architecture, which
# finds the dynamic loader and libraries of the target in its sysroot.
include("${CMAKE_CURRENT_LIST_DIR}/runner.cmake")
host_platform(host_arch host_os)
if(NOT EXPECTED_PRESET AND NOT CMAKE_CROSSCOMPILING AND NOT CMAKE_OSX_ARCHITECTURES
   AND NOT TARGET_ARCH STREQUAL host_arch)
    message(FATAL_ERROR
        "native configure on ${host_arch} selected a compiler for ${TARGET_ARCH}. "
        "Choose a native compiler or pass an explicit cross preset or toolchain file"
    )
endif()
if(CMAKE_CROSSCOMPILING AND NOT EXPECTED_PRESET AND CMAKE_SYSTEM_PROCESSOR)
    normalize_arch(requested_arch "${CMAKE_SYSTEM_PROCESSOR}")
    if(NOT TARGET_ARCH STREQUAL requested_arch)
        message(FATAL_ERROR
            "cross configure requested ${requested_arch}, but the compiler targets ${TARGET_ARCH}"
        )
    endif()
endif()
set(runner_sysroot "${CMAKE_SYSROOT}")
if(PROJECT_QEMU_SYSROOT)
    get_filename_component(runner_sysroot "${PROJECT_QEMU_SYSROOT}" ABSOLUTE
        BASE_DIR "${CMAKE_SOURCE_DIR}"
    )
    if(NOT IS_DIRECTORY "${runner_sysroot}")
        message(FATAL_ERROR "QEMU_SYSROOT is not an existing directory: '${runner_sysroot}'")
    endif()
elseif(NOT runner_sysroot AND NOT TARGET_ARCH STREQUAL host_arch)
    execute_process(
        COMMAND "${CMAKE_C_COMPILER}" -print-sysroot
        OUTPUT_VARIABLE runner_sysroot
        OUTPUT_STRIP_TRAILING_WHITESPACE
        ERROR_QUIET
    )
endif()
set(force_qemu "${PROJECT_QEMU_USER}")
if(PROJECT_RUNNER)
    resolve_runner(runner "${PROJECT_RUNNER}")
    if(runner_KIND STREQUAL "none")
        message(FATAL_ERROR "${runner_REASON}")
    endif()
elseif(force_qemu)
    select_runner(runner ${TARGET_ARCH} ${TARGET_OS} ${host_arch} ${host_os} "${runner_sysroot}"
        FORCE_QEMU
    )
elseif(DEFINED CMAKE_CROSSCOMPILING_EMULATOR)
    set(runner_KIND emulator)
    set(runner_COMMAND "${CMAKE_CROSSCOMPILING_EMULATOR}")
    set(runner_REASON "")
else()
    select_runner(runner ${TARGET_ARCH} ${TARGET_OS} ${host_arch} ${host_os} "${runner_sysroot}")
endif()
if(runner_KIND MATCHES "^(qemu-user|emulator)$")
    set(CMAKE_CROSSCOMPILING_EMULATOR ${runner_COMMAND})
    list(JOIN CMAKE_CROSSCOMPILING_EMULATOR " " emulator_text)
    report("test emulator" "${emulator_text}")
elseif(runner_KIND STREQUAL "none")
    report("test runner" "none, ${runner_REASON}, so check cannot run the tests")
endif()
if(runner_KIND STREQUAL "none")
    set(CAN_RUN_PROGRAMS FALSE)
else()
    set(CAN_RUN_PROGRAMS TRUE)
endif()
# The run, debugger and check commands of build.cmake read these from the cache.
set(RUN_KIND "${runner_KIND}" CACHE INTERNAL "")
set(RUN_COMMAND "${runner_COMMAND}" CACHE INTERNAL "")
set(RUN_SYSROOT "${runner_sysroot}" CACHE INTERNAL "")
set(RUN_REASON "${runner_REASON}" CACHE INTERNAL "")

set(isa_predicates "")
if(TARGET_ARCH STREQUAL "x86_64")
    set(isa_predicates
        SSE2 "defined(__SSE2__)"
        SSE4_2 "defined(__SSE4_2__)"
        AVX "defined(__AVX__)"
        AVX2 "defined(__AVX2__)"
        AVX512F "defined(__AVX512F__)"
        BMI "defined(__BMI__)"
        BMI2 "defined(__BMI2__)"
        POPCNT "defined(__POPCNT__)"
        AES "defined(__AES__)"
    )
elseif(TARGET_ARCH STREQUAL "aarch64")
    set(isa_predicates
        NEON "defined(__ARM_NEON)"
        FP "defined(__ARM_FP)"
        LSE "defined(__ARM_FEATURE_ATOMICS)"
        CRC32 "defined(__ARM_FEATURE_CRC32)"
        CRYPTO "defined(__ARM_FEATURE_CRYPTO)"
        DOTPROD "defined(__ARM_FEATURE_DOTPROD)"
        SVE "defined(__ARM_FEATURE_SVE)"
    )
elseif(TARGET_ARCH MATCHES "^riscv")
    set(isa_predicates
        RV_I "defined(__riscv_i)"
        RV_M "defined(__riscv_m) || defined(__riscv_mul)"
        RV_A "defined(__riscv_a) || defined(__riscv_atomic)"
        RV_F "defined(__riscv_f) || defined(__riscv_flen) && __riscv_flen >= 32"
        RV_D "defined(__riscv_d) || defined(__riscv_flen) && __riscv_flen >= 64"
        RV_C "defined(__riscv_c) || defined(__riscv_compressed)"
        RV_V "defined(__riscv_v)"
        RV_ZICSR "defined(__riscv_zicsr)"
        RV_ZIFENCEI "defined(__riscv_zifencei)"
        RV_ZBA "defined(__riscv_zba)"
        RV_ZBB "defined(__riscv_zbb)"
        RV_ZBC "defined(__riscv_zbc)"
        RV_ZBS "defined(__riscv_zbs)"
    )
else()
    message(FATAL_ERROR "no ISA probe table for target architecture '${TARGET_ARCH}'")
endif()
set(DETECTED_ISA_EXTENSIONS "")
while(isa_predicates)
    list(POP_FRONT isa_predicates ext predicate)
    set(isa_probe "#if !(${predicate})\n#error\n#endif\nint main(void) { return 0; }")
    check_c_source_compiles("${isa_probe}" ISA_HAS_${ext})
    if(ISA_HAS_${ext})
        list(APPEND DETECTED_ISA_EXTENSIONS ${ext})
    endif()
endwhile()

check_symbol_exists(__GLIBC__ "features.h" HAVE_GLIBC)
check_symbol_exists(__FreeBSD__ "sys/param.h" HAVE_FREEBSD_LIBC)
check_symbol_exists(__OpenBSD__ "sys/param.h" HAVE_OPENBSD_LIBC)
check_symbol_exists(__NetBSD__ "sys/param.h" HAVE_NETBSD_LIBC)
check_symbol_exists(__APPLE__ "TargetConditionals.h" HAVE_DARWIN_LIBC)
check_symbol_exists(_UCRT "corecrt.h" HAVE_UCRT)
set(CMAKE_REQUIRED_DEFINITIONS -D_POSIX_C_SOURCE=199309L)
check_symbol_exists(clock_gettime "time.h" HAVE_CLOCK_GETTIME)
unset(CMAKE_REQUIRED_DEFINITIONS)

if(HAVE_GLIBC)
    set(TARGET_LIBC "glibc")
elseif(HAVE_FREEBSD_LIBC)
    set(TARGET_LIBC "FreeBSD libc")
elseif(HAVE_OPENBSD_LIBC)
    set(TARGET_LIBC "OpenBSD libc")
elseif(HAVE_NETBSD_LIBC)
    set(TARGET_LIBC "NetBSD libc")
elseif(HAVE_DARWIN_LIBC)
    set(TARGET_LIBC "Darwin libSystem")
elseif(HAVE_UCRT)
    set(TARGET_LIBC "Windows UCRT")
else()
    set(TARGET_LIBC "standard C runtime")
endif()

list(JOIN C_DIALECTS "," dialects_shown)
list(JOIN DETECTED_ISA_EXTENSIONS " " isa_shown)
if(isa_shown STREQUAL "")
    set(isa_shown "base")
endif()
report("target"
    "${TARGET_NAME}, ${compiler_name} ${CMAKE_C_COMPILER_VERSION},"
    "${TARGET_LIBC}, ${FLAG_SYNTAX} flag syntax, dialects ${dialects_shown}"
)
report("baseline ISA extensions" "${isa_shown}")
# cmake/toolchain.cmake finds the sysroot and the linker of a clang build for another system.
if(CMAKE_SYSROOT)
    report("sysroot" "${CMAKE_SYSROOT}")
endif()
if(CMAKE_EXE_LINKER_FLAGS MATCHES "(^| )-fuse-ld=([^ ]+)")
    report("linker" "-fuse-ld=${CMAKE_MATCH_2}")
endif()

# CMake leaves the implicit include directories of a clang with the MSVC ABI empty, and Visual
# Studio IntelliSense does not load system headers from toolchains-v1.json alone when vcvarsall
# is not sourced. Discovering clang's real search list and passing it to include_directories(SYSTEM)
# exposes the SDK and CRT headers in each target's File API compile group without hardcoding paths.
if(TARGET_OS STREQUAL "windows" AND "${CMAKE_C_IMPLICIT_INCLUDE_DIRECTORIES}" STREQUAL "")
    set(search_probe "${CMAKE_BINARY_DIR}/CMakeFiles/include-search.c")
    file(WRITE "${search_probe}" "")
    set(search_command "${CMAKE_C_COMPILER}")
    if(CMAKE_C_COMPILER_TARGET)
        list(APPEND search_command "--target=${CMAKE_C_COMPILER_TARGET}")
    endif()
    separate_arguments(search_flags NATIVE_COMMAND "${CMAKE_C_FLAGS}")
    execute_process(
        COMMAND ${search_command} ${search_flags} -E -v "${search_probe}"
        OUTPUT_QUIET
        ERROR_VARIABLE search_output
        RESULT_VARIABLE search_result
    )
    string(REPLACE "\r\n" "\n" search_output "${search_output}")
    set(search_dirs "")
    if(search_result EQUAL 0
       AND search_output MATCHES "search starts here:[ \t]*\n(.*)\n[ \t]*End of search list")
        string(REPLACE "\n" ";" search_lines "${CMAKE_MATCH_1}")
        foreach(line IN LISTS search_lines)
            string(STRIP "${line}" line)
            file(TO_CMAKE_PATH "${line}" line)
            if(IS_DIRECTORY "${line}")
                list(APPEND search_dirs "${line}")
            endif()
        endforeach()
    endif()
    if(search_dirs)
        include_directories(SYSTEM ${search_dirs})
    else()
        list(JOIN search_command " " search_command_text)
        message(WARNING
            "could not detect Windows system include directories from "
            "'${search_command_text} -E -v' (exit ${search_result}); "
            "IDE IntelliSense may not find standard headers"
        )
    endif()
endif()
