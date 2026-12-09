cmake_minimum_required(VERSION 3.21)
foreach(policy CMP0137 CMP0138 CMP0174)
    if(POLICY ${policy})
        cmake_policy(SET ${policy} NEW)
    endif()
endforeach()
include(cmake/toolchain.cmake)
project(memory-page-commit-test C)
set_property(GLOBAL PROPERTY USE_FOLDERS ON)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS ON)

set(BUILD_CONFIGS Debug Sanitize Release)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
get_property(IS_MULTI_CONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTI_CONFIG)
    set(CMAKE_CONFIGURATION_TYPES ${BUILD_CONFIGS} CACHE STRING "" FORCE)
else()
    if(NOT CMAKE_BUILD_TYPE)
        list(GET BUILD_CONFIGS 0 default_config)
        set(CMAKE_BUILD_TYPE ${default_config} CACHE STRING "one of ${BUILD_CONFIGS}" FORCE)
    endif()
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS ${BUILD_CONFIGS})
    string(TOUPPER "${BUILD_CONFIGS}" configs_upper)
    string(TOUPPER "${CMAKE_BUILD_TYPE}" build_type_upper)
    if(NOT build_type_upper IN_LIST configs_upper)
        list(JOIN BUILD_CONFIGS ", " configs_text)
        message(FATAL_ERROR "CMAKE_BUILD_TYPE '${CMAKE_BUILD_TYPE}' is none of ${configs_text}")
    endif()
endif()

set(SUPPORTED_OSES Linux Windows)
set(SUPPORTED_ARCHES x86_64 aarch64 riscv64)
include(cmake/platform.cmake)
include(cmake/flags.cmake)

set(BIN_DIR "${CMAKE_SOURCE_DIR}/bin/${TARGET_NAME}/$<LOWER_CASE:$<CONFIG>>")
report("programs" "bin/${TARGET_NAME}/<mode>/")

function(add_program path)
    cmake_parse_arguments(PARSE_ARGV 1 ARG "" "NAME" "")
    if(NOT ARGC EQUAL 3
       OR NOT path MATCHES "^[A-Za-z0-9_+-]+\\.c$"
       OR NOT ARG_NAME MATCHES "^[A-Za-z0-9_+-]+$")
        list(JOIN ARGV " " entry)
        message(FATAL_ERROR "malformed entry: add_program(${entry})")
    endif()
    add_executable(${ARG_NAME} "${path}")
    set_target_properties(${ARG_NAME} PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${BIN_DIR}"
        PDB_OUTPUT_DIRECTORY "${BIN_DIR}"
    )
    target_compile_options(${ARG_NAME} PRIVATE $<$<CONFIG:Debug,Sanitize>:${GPROF_FLAGS}>)
    target_link_options(${ARG_NAME} PRIVATE $<$<CONFIG:Debug,Sanitize>:${GPROF_FLAGS}>)
    if(TARGET sanitize_unsupported)
        add_dependencies(${ARG_NAME} sanitize_unsupported)
    endif()
    if(SANITIZER_RUNTIMES)
        set(copy_runtimes
            "${CMAKE_COMMAND}" -E copy_if_different ${SANITIZER_RUNTIMES}
            "$<TARGET_FILE_DIR:${ARG_NAME}>"
        )
        add_custom_command(TARGET ${ARG_NAME} POST_BUILD
            COMMAND "$<$<CONFIG:Sanitize>:${copy_runtimes}>"
            COMMAND_EXPAND_LISTS
            VERBATIM
        )
    endif()
    record_program("${ARG_NAME}" NO_TEST)
    report("source" "${path} (${ARG_NAME})")
endfunction()

add_program(main.c NAME MemoryPageCommitTest)

flush_report()
