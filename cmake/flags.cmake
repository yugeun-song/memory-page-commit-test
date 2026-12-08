include(CMakeCheckCompilerFlagCommonPatterns)
check_compiler_flag_common_patterns(flag_fail_patterns)
# The clang driver only warns about a link flag that the target ignores, and -Werror does not
# reach the link step of a probe.
list(APPEND flag_fail_patterns FAIL_REGEX "argument unused during compilation")

set(gnu_strict -Werror)
# lld-link takes MSVC options, so it ignores --fatal-warnings with a warning of its own.
if(CMAKE_C_SIMULATE_ID STREQUAL "MSVC")
    set(gnu_strict_link -Wl,-WX)
else()
    set(gnu_strict_link -Wl,--fatal-warnings)
endif()
set(gnu_common
    -Wall
    -Wextra
    -pedantic
    -Wshadow
    -Wno-unused-parameter
    -Wformat
    -Werror=format-security
)
if(CMAKE_C_COMPILER_ID MATCHES "Clang")
    list(APPEND gnu_common -Wno-language-extension-token)
endif()
set(gnu_debug
    -O0
    -ggdb3
    -fdebug-macro
    -fno-builtin
    -fno-inline
    -fno-omit-frame-pointer
    -mno-omit-leaf-frame-pointer
    -fno-optimize-sibling-calls
    -fasynchronous-unwind-tables
    -fno-stack-protector
    -fno-stack-clash-protection
    -fcf-protection=none
    -mbranch-protection=none
    -fno-ret-protector
    -U_FORTIFY_SOURCE
    -ffp-contract=off
    -mno-relax
    -fno-eliminate-unused-debug-types
    -fkeep-inline-functions
    -fkeep-static-functions
    -fkeep-persistent-storage-variables
    -grecord-gcc-switches
    -fno-pie
)
set(gnu_debug_link -no-pie -rdynamic -Wl,--build-id)
set(gnu_gprof -pg)
set(gnu_release
    -O2
    -g
    -fexceptions
    -fasynchronous-unwind-tables
    -fstack-protector-strong
    -fstack-clash-protection
    -fno-omit-frame-pointer
    -mno-omit-leaf-frame-pointer
    -fcf-protection=full
    -mbranch-protection=standard
    -U_FORTIFY_SOURCE
    -D_FORTIFY_SOURCE=3
    -fPIE
)
set(gnu_release_pie_link -pie)
set(gnu_release_link
    -Wl,-z,relro
    -Wl,-z,now
    -Wl,-z,noexecstack
    -Wl,-z,pack-relative-relocs
    -Wl,--as-needed
    -Wl,--build-id
)
set(gnu_optimized -O2)
set(gnu_nostdlib_compile -ffreestanding -fno-stack-protector -fno-pie -fno-sanitize=all)
set(gnu_nostdlib_link -nostdlib -static -fno-sanitize=all)

option(ENABLE_LTO "link-time optimization in the release build" ON)
set(sanitize_doc "sanitizers of the sanitize build, comma separated")
set(SANITIZE address,undefined CACHE STRING "${sanitize_doc}")
if(SANITIZE STREQUAL "")
    set(SANITIZE address,undefined CACHE STRING "${sanitize_doc}" FORCE)
endif()
set(gnu_sanitize ${gnu_debug} -fsanitize=${SANITIZE} -fno-sanitize-recover=all)
set(gnu_sanitize_link ${gnu_debug_link} -fsanitize=${SANITIZE})

function(probe_flags out config)
    cmake_parse_arguments(PARSE_ARGV 2 ARG "LINK" "" "CONTEXT;LINK_CONTEXT;FLAGS")
    # try_compile forwards CMAKE_C_FLAGS_<config>; probe in that config with the defaults cleared
    set(try_config ${config})
    if(NOT config MATCHES "^(Debug|Release)$")
        set(try_config Debug)
    endif()
    string(TOUPPER ${try_config} config_upper)
    set(CMAKE_TRY_COMPILE_CONFIGURATION ${try_config})
    set(CMAKE_C_FLAGS_${config_upper} "")
    set(accepted "")
    foreach(flag IN LISTS ARG_FLAGS)
        list(JOIN ARG_CONTEXT " " context)
        list(JOIN accepted " " prefix)
        list(JOIN ARG_LINK_CONTEXT " " link_context)
        string(CONCAT hash_input
            "${config} ${flag} ${gnu_strict} ${gnu_strict_link} "
            "${context} ${link_context} ${prefix}"
        )
        string(MD5 context_id "${hash_input}")
        string(SUBSTRING ${context_id} 0 8 context_id)
        if(ARG_LINK)
            string(MAKE_C_IDENTIFIER "LINKS_${flag}_${context_id}" probe)
            set(CMAKE_REQUIRED_LINK_OPTIONS ${gnu_strict_link} ${ARG_CONTEXT} ${accepted} ${flag})
        else()
            string(MAKE_C_IDENTIFIER "ACCEPTS_${flag}_${context_id}" probe)
            set(CMAKE_REQUIRED_FLAGS "${gnu_strict} ${context} ${prefix} ${flag}")
            set(CMAKE_REQUIRED_LINK_OPTIONS ${ARG_LINK_CONTEXT})
        endif()
        check_c_source_compiles("int main(void) { return 0; }" ${probe} ${flag_fail_patterns})
        if(${probe})
            list(APPEND accepted "${flag}")
        endif()
    endforeach()
    set(${out} "${accepted}" PARENT_SCOPE)
endfunction()

set(common ${gnu_common})
set(OPTIMIZED_FLAGS ${gnu_optimized})
set(NOSTDLIB_COMPILE_FLAGS ${gnu_nostdlib_compile})
set(NOSTDLIB_LINK_FLAGS ${gnu_nostdlib_link})
foreach(config IN LISTS BUILD_CONFIGS)
    string(TOLOWER ${config} table)
    string(TOUPPER ${config} config_upper)
    if(NOT DEFINED gnu_${table} OR NOT DEFINED gnu_${table}_link)
        message(FATAL_ERROR "no gnu flag table for ${config}")
    endif()
    set(flag_vars
        CMAKE_C_FLAGS_${config_upper}
        CMAKE_ASM_FLAGS_${config_upper}
        CMAKE_EXE_LINKER_FLAGS_${config_upper}
    )
    foreach(variable IN LISTS flag_vars)
        string(STRIP "$CACHE{${variable}}" cached)
        string(STRIP "${${variable}_INIT}" initial)
        if(NOT cached STREQUAL initial)
            message(WARNING
                "${variable} is ignored: flags come from cmake/flags.cmake, "
                "extra ones go in CMAKE_C_FLAGS"
            )
        endif()
    endforeach()
    probe_flags(common ${config} FLAGS ${common})
    probe_flags(link ${config} LINK FLAGS ${gnu_${table}_link})
    probe_flags(compile ${config}
        CONTEXT ${common}
        LINK_CONTEXT ${link}
        FLAGS ${gnu_${table}}
    )
    probe_flags(OPTIMIZED_FLAGS ${config}
        CONTEXT ${common} ${compile}
        LINK_CONTEXT ${link}
        FLAGS ${OPTIMIZED_FLAGS}
    )
    if(table STREQUAL "debug")
        if(TARGET_CC STREQUAL "gcc")
            probe_flags(GPROF_FLAGS ${config}
                CONTEXT ${common} ${compile}
                LINK_CONTEXT ${link}
                FLAGS ${gnu_gprof}
            )
        endif()
        probe_flags(NOSTDLIB_COMPILE_FLAGS ${config}
            CONTEXT ${common}
            FLAGS ${NOSTDLIB_COMPILE_FLAGS}
        )
    elseif(table STREQUAL "release")
        probe_flags(RELEASE_PIE_LINK_FLAGS ${config}
            LINK
            CONTEXT ${link}
            FLAGS ${gnu_release_pie_link}
        )
    elseif(table STREQUAL "sanitize")
        set(sanitize_ok FALSE)
        foreach(flag IN LISTS compile)
            if(flag MATCHES "^-fsanitize=")
                set(sanitize_ok TRUE)
            endif()
        endforeach()
        set(SANITIZE_OK ${sanitize_ok} CACHE INTERNAL "")
    else()
        message(FATAL_ERROR "unhandled build configuration '${config}' (table '${table}')")
    endif()
    list(JOIN compile " " CMAKE_C_FLAGS_${config_upper})
    set(PROBED_C_FLAGS_${config_upper} "${CMAKE_C_FLAGS_${config_upper}}" CACHE INTERNAL "")
    set(asm_compile ${compile})
    list(FILTER asm_compile EXCLUDE REGEX "^(-fkeep-|-fno-builtin|-ffp-contract)")
    list(JOIN asm_compile " " CMAKE_ASM_FLAGS_${config_upper})
    set(PROBED_ASM_FLAGS_${config_upper} "${CMAKE_ASM_FLAGS_${config_upper}}" CACHE INTERNAL "")
    list(JOIN link " " CMAKE_EXE_LINKER_FLAGS_${config_upper})
    set(PROBED_LINK_FLAGS_${config_upper}
        "${CMAKE_EXE_LINKER_FLAGS_${config_upper}}" CACHE INTERNAL ""
    )
    set(dropped ${gnu_${table}} ${gnu_${table}_link})
    foreach(flag IN LISTS compile link)
        list(REMOVE_ITEM dropped "${flag}")
    endforeach()
    report("${table}" ${compile})
    report("${table} link" ${link})
    if(dropped)
        report("${table} dropped" ${dropped})
    endif()
endforeach()
add_compile_options(${common})
add_compile_definitions($<$<CONFIG:Release>:NDEBUG>)
report("common flags" ${common})
if(GPROF_FLAGS)
    report("debug and sanitize gprof instrumentation" ${GPROF_FLAGS})
endif()
if(SANITIZE_OK)
    report("sanitize runtime" "links -fsanitize=${SANITIZE}")
else()
    report("sanitize runtime"
        "${compiler_name} cannot link -fsanitize=${SANITIZE}, so the sanitize build is skipped"
    )
endif()

# Without the sanitizer runtime, the Sanitize configuration would build programs without
# sanitizers. Every program depends on this target, which stops that build with the reason;
# the other configurations run cmake -E true, because the Ninja generator on Windows cannot run
# a custom target whose commands are all empty. A comma in a generator expression separates
# arguments, so the text spells it $<COMMA>.
if(NOT SANITIZE_OK)
    string(CONCAT sanitize_refusal
        "${compiler_name} cannot link -fsanitize=${SANITIZE}, so ${TARGET_NAME} has no "
        "sanitize build in this environment"
    )
    string(REPLACE "," "$<COMMA>" sanitize_refusal "${sanitize_refusal}")
    add_custom_target(sanitize_unsupported
        COMMAND "${CMAKE_COMMAND}" -E "$<IF:$<CONFIG:Sanitize>,echo,true>"
            "$<$<CONFIG:Sanitize>:${sanitize_refusal}>"
        COMMAND "${CMAKE_COMMAND}" -E "$<IF:$<CONFIG:Sanitize>,false,true>"
        VERBATIM
    )
endif()

# A Windows program loads the dynamic AddressSanitizer runtime from its own directory or from
# PATH, and clang keeps that runtime in its resource directory, which is on neither.
set(SANITIZER_RUNTIMES "")
string(REPLACE "," ";" sanitizer_list "${SANITIZE}")
if(SANITIZE_OK AND TARGET_OS STREQUAL "windows" AND "address" IN_LIST sanitizer_list)
    set(target_option "")
    if(CMAKE_C_COMPILER_TARGET)
        set(target_option "--target=${CMAKE_C_COMPILER_TARGET}")
    endif()
    execute_process(
        COMMAND "${CMAKE_C_COMPILER}" ${target_option} -print-runtime-dir
        OUTPUT_VARIABLE runtime_dir
        OUTPUT_STRIP_TRAILING_WHITESPACE
        ERROR_QUIET
    )
    file(TO_CMAKE_PATH "${runtime_dir}" runtime_dir)
    set(asan_runtime "${runtime_dir}/clang_rt.asan_dynamic-${TARGET_ARCH}.dll")
    if(EXISTS "${asan_runtime}")
        set(SANITIZER_RUNTIMES "${asan_runtime}")
        report("sanitize runtime copy" "${asan_runtime} next to each program")
    else()
        report("sanitize runtime copy"
            "none, ${asan_runtime} not found, so sanitize programs need it on PATH"
        )
    endif()
endif()
set(dropped ${gnu_common} ${gnu_optimized})
foreach(flag IN LISTS common OPTIMIZED_FLAGS)
    list(REMOVE_ITEM dropped "${flag}")
endforeach()
if(dropped)
    report("common flags dropped" ${dropped})
endif()
set(CMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE OFF)
if(ENABLE_LTO)
    if(NOT DEFINED CACHE{LTO_SUPPORTED})
        include(CheckIPOSupported)
        list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES CMAKE_EXE_LINKER_FLAGS)
        check_ipo_supported(RESULT supported OUTPUT ipo_error LANGUAGES C)
        list(POP_BACK CMAKE_TRY_COMPILE_PLATFORM_VARIABLES)
        set(LTO_SUPPORTED ${supported} CACHE INTERNAL "")
        string(REPLACE "\n" " | " ipo_error "${ipo_error}")
        set(LTO_CHECK_ERROR "${ipo_error}" CACHE INTERNAL "")
    endif()
    if(LTO_SUPPORTED)
        set(CMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE ON)
        report("release link-time optimization (LTO)" ${CMAKE_C_COMPILE_OPTIONS_IPO})
    elseif(PROJECT_REQUIRE_LTO)
        message(FATAL_ERROR
            "LTO=on requires a compiler and linker that can link the same LTO representation. "
            "${CMAKE_C_COMPILER} with '${CMAKE_EXE_LINKER_FLAGS}' failed CMake's IPO check.\n"
            "${LTO_CHECK_ERROR}"
        )
    else()
        report("release link-time optimization (LTO) dropped"
            "${compiler_name} fails check_ipo_supported"
        )
    endif()
else()
    report("release link-time optimization (LTO)" "off, ENABLE_LTO is OFF")
endif()
