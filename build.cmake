cmake_minimum_required(VERSION 3.21)

set(ROOT_DIR "${CMAKE_CURRENT_LIST_DIR}")

cmake_host_system_information(RESULT host_os QUERY OS_NAME)
cmake_host_system_information(RESULT host_arch QUERY OS_PLATFORM)
string(TOLOWER "${host_os}" host_os_lower)
if(host_os_lower STREQUAL "darwin")
    set(host_os_lower macos)
endif()
if(host_arch STREQUAL "amd64" OR host_arch STREQUAL "x64")
    set(host_arch x86_64)
elseif(host_arch STREQUAL "arm64" OR host_arch STREQUAL "evbarm64")
    set(host_arch aarch64)
endif()
if(host_os STREQUAL "Linux")
    set(DEFAULT_PRESET ${host_arch}-linux-gcc)
elseif(host_os STREQUAL "FreeBSD")
    set(DEFAULT_PRESET ${host_arch}-freebsd-clang)
elseif(host_os STREQUAL "OpenBSD")
    set(DEFAULT_PRESET ${host_arch}-openbsd-clang)
elseif(host_os STREQUAL "NetBSD")
    set(DEFAULT_PRESET ${host_arch}-netbsd-gcc)
elseif(host_os STREQUAL "Darwin")
    set(DEFAULT_PRESET aarch64-macos-clang)
elseif(host_os STREQUAL "Windows")
    set(DEFAULT_PRESET x86_64-windows-clang)
else()
    message(FATAL_ERROR
        "unsupported host '${host_os}'; "
        "build on Linux, FreeBSD, OpenBSD, NetBSD, macOS or Windows"
    )
endif()

include("${ROOT_DIR}/cmake/presets.cmake")

set(CONFIGS Debug Sanitize Release)
string(TOLOWER "${CONFIGS}" config_words)
set(COMMANDS
    all
    ${config_words}
    index
    compdb
    clean-index
    clean
    distclean
    unused
    format
    format-check
    check-column-limit
    list
    check-asm
    check-agents
    info
    disasm
    audit
    check
    tidy
    clangd-check
)
set(INDEX_FILES compile_commands.json tags cscope.files cscope.out cscope.in.out cscope.po.out)
set(TOOL_OUTPUTS
    gmon.out
    perf.data
    perf.data.old
    uftrace.data
    uftrace.data.old
    core
    "core.[0-9]*"
    "vgcore.[0-9]*"
    "callgrind.out.[0-9]*"
    "cachegrind.out.[0-9]*"
    "massif.out.[0-9]*"
    "helgrind.out.[0-9]*"
    "drd.out.[0-9]*"
    .cache
)
set(NOT_PROGRAMS "\\.(pdb|ilk|lib|exp|s|disasm|json)$")
set(COLUMN_LIMIT 100)
set(ALL_debug debug sanitize)
set(ALL_release release)
if(NOT DEFINED BUILD_SCRIPT)
    set(BUILD_SCRIPT "cmake -P build.cmake --")
endif()
unset(preset CACHE)
unset(sanitize CACHE)
unset(profile CACHE)
unset(sysroot CACHE)

set(help_hint "${BUILD_SCRIPT} -h")

set(usage [=[
usage: @BUILD_SCRIPT@ [command ...] [preset] [VARIABLE=value ...]

commands:
  all           the debug and sanitize builds, or the release build with PROFILE=release
  debug         -O0, full debug info, -pg, no default hardening, no PIE
  sanitize      the debug flags plus -fsanitize=SANITIZE
  release       -O2, hardened, PIE, link-time optimization (LTO)
  index         compile_commands.json with the PROFILE flags, tags and cscope.out
  compdb        compile_commands.json only (tags and cscope make the other two)
  clean-index   remove compile_commands.json, tags and cscope.*
  clean         remove bin/ and the build products of every configured tree in build/
  distclean     clean, clean-index, build/, tool outputs and .cache/
  unused        unused diagnostics of every source (clang) and unused functions (cppcheck)
  format        clang-format every source in place (format-check only lists the changes)
  check-column-limit
                lines longer than @COLUMN_LIMIT@ columns, tab stops at the clang-format TabWidth
  check-asm     inline assembly (\n\t formatting) and standalone .S style rules
  check-agents  verify AGENTS.md, CLAUDE.md, and GEMINI.md are identical regular files
  info          print target triple, flags, libc, and detected ISA extensions for the preset
  disasm        disassemble built binaries in bin/<preset>-<profile>/ into .disasm files
  audit         verify built ELF binaries match their preset, mode, PIE, RELRO, CET, and GNU_STACK
  check         build every mode the preset can link and run its tests
  tidy          clang-tidy over every source with the PROFILE flags
  clangd-check  clangd parses every source and header and prints its errors
  list          print every program
  -h, --help    print this help

variables:
  PROFILE=debug|release  mode for all, index, unused, tidy, clangd-check, disasm (debug)
  SANITIZE=<list>        sanitizers for sanitize, comma-separated (address,undefined)
  SYSROOT=<dir>          sysroot for cross clang presets (or set SYSROOT env var)
  <preset>               configure preset to build (default @DEFAULT_PRESET@)

@PRESETS_HELP@

Each mode builds into bin/<preset>-<mode>/ from build/<preset>/, where <preset> is named
<arch>-<os>-<cc>, for example bin/@DEFAULT_PRESET@-debug/. Commands run in the order given;
arguments are case-insensitive, except the SANITIZE list.]=])
string(CONFIGURE "${usage}" usage @ONLY)

function(say text)
    execute_process(COMMAND "${CMAKE_COMMAND}" -E echo "=> ${text}")
endfunction()

function(echo_line text)
    execute_process(COMMAND "${CMAKE_COMMAND}" -E echo "${text}")
endfunction()

function(count_text out count singular plural)
    if(count EQUAL 1)
        set(${out} "1 ${singular}" PARENT_SCOPE)
    else()
        set(${out} "${count} ${plural}" PARENT_SCOPE)
    endif()
endfunction()

set(first ${CMAKE_ARGC})
math(EXPR last "${CMAKE_ARGC} - 1")
foreach(i RANGE ${last})
    if(CMAKE_ARGV${i} STREQUAL "-P")
        math(EXPR first "${i} + 2")
        break()
    elseif(CMAKE_ARGV${i} MATCHES "^-P.")
        math(EXPR first "${i} + 1")
        break()
    endif()
endforeach()
if(first LESS CMAKE_ARGC AND CMAKE_ARGV${first} STREQUAL "--")
    math(EXPR first "${first} + 1")
endif()

set(commands "")
if(first LESS CMAKE_ARGC)
    foreach(i RANGE ${first} ${last})
        string(TOLOWER "${CMAKE_ARGV${i}}" word)
        if(word STREQUAL "-h" OR word STREQUAL "--help" OR word STREQUAL "help")
            echo_line("${usage}")
            return()
        endif()
    endforeach()
    foreach(i RANGE ${first} ${last})
        set(arg "${CMAKE_ARGV${i}}")
        string(TOLOWER "${arg}" word)
        if(word IN_LIST COMMANDS)
            list(APPEND commands ${word})
        elseif(word IN_LIST PRESETS AND NOT DEFINED preset)
            set(preset "${word}")
        elseif(arg MATCHES "^SANITIZE=([a-z0-9,_-]+)$" AND NOT DEFINED sanitize)
            set(sanitize "${CMAKE_MATCH_1}")
        elseif(arg MATCHES "^SYSROOT=(.+)$" AND NOT DEFINED sysroot)
            set(sysroot "${CMAKE_MATCH_1}")
            if(NOT IS_DIRECTORY "${sysroot}")
                message(FATAL_ERROR "SYSROOT '${sysroot}' is not an existing directory")
            endif()
            set(ENV{SYSROOT} "${sysroot}")
        elseif(word MATCHES "^profile=(.*)$" AND NOT DEFINED profile)
            set(profile "${CMAKE_MATCH_1}")
            if(NOT profile MATCHES "^(debug|release)$")
                message(FATAL_ERROR "PROFILE takes debug or release, not '${profile}'")
            endif()
        elseif(word IN_LIST PRESETS OR word MATCHES "^(sanitize|profile|sysroot)=")
            message(FATAL_ERROR
                "'${arg}' repeats or contradicts an earlier word; see '${help_hint}'"
            )
        else()
            message(FATAL_ERROR "unknown argument '${arg}'; see '${help_hint}'")
        endif()
    endforeach()
endif()
if(commands STREQUAL "")
    set(commands all)
endif()
if(NOT DEFINED profile)
    set(profile debug)
endif()
list(FIND config_words "${profile}" profile_index)
if(profile_index EQUAL -1)
    message(FATAL_ERROR "profile '${profile}' has no matching configuration")
endif()
list(GET CONFIGS ${profile_index} profile_config)
list(TRANSFORM commands REPLACE "^all$" "${ALL_${profile}}")
if(NOT DEFINED sanitize)
    set(sanitize address,undefined)
endif()
if(NOT DEFINED preset)
    set(preset ${DEFAULT_PRESET})
endif()
if(NOT preset IN_LIST PRESETS)
    message(FATAL_ERROR "no preset named '${preset}'; see '${help_hint}'")
endif()
if(DEFINED sysroot)
    preset_problem(${preset} PRESET_PROBLEM_${preset})
    if(PRESET_PROBLEM_${preset} STREQUAL "" AND NOT preset IN_LIST PRESETS_AVAILABLE)
        list(APPEND PRESETS_AVAILABLE ${preset})
    endif()
endif()

function(remove_globs)
    foreach(pattern IN LISTS ARGN)
        file(GLOB matches LIST_DIRECTORIES true "${ROOT_DIR}/${pattern}")
        foreach(match IN LISTS matches)
            file(REMOVE_RECURSE "${match}")
        endforeach()
    endforeach()
endfunction()

function(index_sources out)
    execute_process(
        COMMAND git ls-files -- "*.c" "*.h" "*.S"
        WORKING_DIRECTORY "${ROOT_DIR}"
        OUTPUT_VARIABLE files
        RESULT_VARIABLE result
        ERROR_QUIET
    )
    if(NOT result EQUAL 0 OR files STREQUAL "")
        file(GLOB_RECURSE files
            RELATIVE "${ROOT_DIR}"
            "${ROOT_DIR}/*.c"
            "${ROOT_DIR}/*.h"
            "${ROOT_DIR}/*.S"
        )
        list(FILTER files EXCLUDE REGEX "^(build|bin)/")
    else()
        string(REGEX REPLACE "\n$" "" files "${files}")
        string(REPLACE "\n" ";" files "${files}")
    endif()
    set(${out} "${files}" PARENT_SCOPE)
endfunction()

function(profile_compdb out)
    if(NOT EXISTS "${binary_dir}/compile_commands.json")
        message(FATAL_ERROR
            "${binary_dir_rel} has no compile_commands.json; "
            "the generator of ${preset} writes none"
        )
    endif()
    file(READ "${binary_dir}/compile_commands.json" compdb)
    string(JSON count LENGTH "${compdb}")
    math(EXPR last_entry "${count} - 1")
    set(kept "")
    foreach(i RANGE ${last_entry})
        string(JSON entry GET "${compdb}" ${i})
        string(JSON file ERROR_VARIABLE no_file GET "${entry}" file)
        if(file MATCHES "\\.S$")
            continue()
        endif()
        string(JSON output ERROR_VARIABLE no_output GET "${entry}" output)
        if(output MATCHES "/${profile_config}/")
            string(APPEND kept ",\n${entry}")
        endif()
    endforeach()
    if(kept STREQUAL "")
        message(FATAL_ERROR "${binary_dir_rel}/compile_commands.json has no ${profile} entries")
    endif()
    string(SUBSTRING "${kept}" 2 -1 kept)
    foreach(flag -fkeep-inline-functions -fkeep-static-functions)
        string(REPLACE " ${flag}" "" kept "${kept}")
    endforeach()
    file(WRITE "${binary_dir}/compile_commands.${profile}.json" "[\n${kept}\n]\n")
    set(${out} "[\n${kept}\n]" PARENT_SCOPE)
endfunction()

function(merge_compdb out compdb_file)
    set(merged "${${out}}")
    file(READ "${compdb_file}" other_json)
    string(JSON other_count LENGTH "${other_json}")
    if(other_count GREATER 0)
        math(EXPR other_last "${other_count} - 1")
        foreach(j RANGE ${other_last})
            string(JSON other_entry GET "${other_json}" ${j})
            string(JSON other_file ERROR_VARIABLE no_f GET "${other_entry}" file)
            string(JSON other_out ERROR_VARIABLE no_o GET "${other_entry}" output)
            if(NOT other_file MATCHES "\\.S$" AND other_out MATCHES "/${profile_config}/")
                string(FIND "${merged}" "\"${other_file}\"" already_in)
                if(already_in EQUAL -1)
                    foreach(flag -fkeep-inline-functions -fkeep-static-functions)
                        string(REPLACE " ${flag}" "" other_entry "${other_entry}")
                    endforeach()
                    string(APPEND merged ",\n${other_entry}")
                endif()
            endif()
        endforeach()
    endif()
    set(${out} "${merged}" PARENT_SCOPE)
endfunction()

set(configured FALSE)
macro(configure_preset)
    if(NOT configured)
        if(NOT preset IN_LIST PRESETS_AVAILABLE)
            message(FATAL_ERROR "preset '${preset}' is unavailable: ${PRESET_PROBLEM_${preset}}")
        endif()
        preset_value(${preset} binary_dir binaryDir)
        string(REPLACE "\${sourceDir}" "${ROOT_DIR}" binary_dir "${binary_dir}")
        string(REPLACE "\${presetName}" "${preset}" binary_dir "${binary_dir}")
        cmake_path(ABSOLUTE_PATH binary_dir BASE_DIRECTORY "${ROOT_DIR}" NORMALIZE)
        cmake_path(IS_PREFIX binary_dir "${ROOT_DIR}" NORMALIZE contains_root)
        if(binary_dir MATCHES "\\$[a-z]*{" OR contains_root)
            message(FATAL_ERROR "preset '${preset}' has an unusable binaryDir '${binary_dir}'")
        endif()
        file(RELATIVE_PATH binary_dir_rel "${ROOT_DIR}" "${binary_dir}")
        preset_environment(${preset})
        preset_value(${preset} generator generator)
        set(verbose "")
        if(generator MATCHES "^Ninja")
            set(verbose -- -v)
        endif()
        set(cached_sanitize "")
        if(EXISTS "${binary_dir}/CMakeCache.txt")
            file(STRINGS "${binary_dir}/CMakeCache.txt" cached_sanitize REGEX "^SANITIZE:STRING=")
            string(REGEX REPLACE "^SANITIZE:STRING=" "" cached_sanitize "${cached_sanitize}")
        endif()
        if(
            NOT cached_sanitize STREQUAL sanitize
            OR NOT EXISTS "${binary_dir}/CMakeFiles/cmake.check_cache"
            OR "${ROOT_DIR}/CMakePresets.json" IS_NEWER_THAN "${binary_dir}/CMakeCache.txt"
            OR "${ROOT_DIR}/CMakeLists.txt" IS_NEWER_THAN "${binary_dir}/CMakeCache.txt"
        )
            set(extra_configure_args "")
            if(DEFINED sysroot)
                list(APPEND extra_configure_args "-DCMAKE_SYSROOT=${sysroot}")
            elseif(DEFINED ENV{SYSROOT} AND NOT "$ENV{SYSROOT}" STREQUAL "")
                if(NOT IS_DIRECTORY "$ENV{SYSROOT}")
                    message(FATAL_ERROR
                        "SYSROOT '$ENV{SYSROOT}' is not an existing directory"
                    )
                endif()
                list(APPEND extra_configure_args "-DCMAKE_SYSROOT=$ENV{SYSROOT}")
            endif()
            string(REGEX MATCH "^([a-z0-9_]+)-([a-z0-9_]+)-([a-z0-9_]+)$" _pm "${preset}")
            if(NOT _pm)
                message(FATAL_ERROR "preset '${preset}' does not match <arch>-<os>-<cc>")
            endif()
            set(_t_arch "${CMAKE_MATCH_1}")
            set(_t_os "${CMAKE_MATCH_2}")
            set(_t_cc "${CMAKE_MATCH_3}")
            if(NOT (_t_os STREQUAL host_os_lower AND _t_arch STREQUAL host_arch))
                preset_value(${preset} _p_cc cacheVariables CMAKE_C_COMPILER)
                if(_t_cc STREQUAL "gcc" AND _p_cc MATCHES "^(gcc|egcc)$")
                    preset_cross_gcc("${_t_arch}" "${_t_os}" _cross_gcc)
                    list(APPEND extra_configure_args
                        "-DCMAKE_C_COMPILER=${_cross_gcc}"
                        "-DCMAKE_ASM_COMPILER=${_cross_gcc}"
                    )
                endif()
            endif()
            execute_process(
                COMMAND "${CMAKE_COMMAND}" --preset ${preset} -DSANITIZE=${sanitize}
                    ${extra_configure_args} --log-level=NOTICE
                WORKING_DIRECTORY "${ROOT_DIR}"
                OUTPUT_VARIABLE configure_log
                ERROR_VARIABLE configure_log
                RESULT_VARIABLE result
            )
            set(preset_dump_regex
                "(^|\n)(Preset CMake variables|Preset environment variables):\n\n([^\n]+\n)*\n"
            )
            set(status_line_regex
                "(^|\n)-- (Configuring done|Generating done|Build files have been written to)[^\n]*"
            )
            string(REGEX REPLACE "${preset_dump_regex}" "\\1" configure_log "${configure_log}")
            string(REGEX REPLACE "${status_line_regex}" "" configure_log "${configure_log}")
            string(STRIP "${configure_log}" configure_log)
            if(NOT configure_log STREQUAL "")
                echo_line("${configure_log}")
            endif()
            if(NOT result EQUAL 0)
                message(FATAL_ERROR "configuring ${preset} failed")
            endif()
        endif()
        file(STRINGS "${binary_dir}/CMakeCache.txt" sanitize_ok REGEX "^SANITIZE_OK:INTERNAL=")
        string(REGEX REPLACE "^SANITIZE_OK:INTERNAL=" "" sanitize_ok "${sanitize_ok}")
        set(configured TRUE)
    endif()
endmacro()

macro(build_config config word)
    execute_process(
        COMMAND "${CMAKE_COMMAND}" --build "${binary_dir}" --config ${config} --parallel ${verbose}
        RESULT_VARIABLE result
    )
    if(NOT result EQUAL 0)
        message(FATAL_ERROR "building ${preset} (${word}) failed")
    endif()
endmacro()

foreach(command IN LISTS commands)
    if(command IN_LIST config_words)
        configure_preset()
        list(FIND config_words "${command}" index)
        list(GET CONFIGS ${index} config)
        set(label "${command}")
        if(config STREQUAL "Sanitize")
            set(label "sanitize (${sanitize})")
            if(NOT sanitize_ok)
                say("${label}: skipped, ${preset} cannot link -fsanitize=${sanitize}")
                continue()
            endif()
        endif()
        build_config(${config} ${command})
        file(GLOB_RECURSE programs
            LIST_DIRECTORIES false
            "${ROOT_DIR}/bin/${preset}-${command}/*"
        )
        list(FILTER programs EXCLUDE REGEX "${NOT_PROGRAMS}")
        list(LENGTH programs program_count)
        count_text(programs_text ${program_count} program programs)
        say("${label}: ${programs_text} in bin/${preset}-${command}/")
    elseif(command STREQUAL "index" OR command STREQUAL "compdb")
        configure_preset()
        foreach(arch_prefix aarch64 riscv64 riscv32 x86_64)
            set(cross_chosen "")
            foreach(cc_suffix clang gcc)
                set(cand "${arch_prefix}-${host_os_lower}-${cc_suffix}")
                if(cand IN_LIST PRESETS_AVAILABLE AND NOT cand STREQUAL preset)
                    set(cross_chosen "${cand}")
                    break()
                endif()
            endforeach()
            if(cross_chosen)
                preset_value(${cross_chosen} cross_bin binaryDir)
                string(REPLACE "\${sourceDir}" "${ROOT_DIR}" cross_bin "${cross_bin}")
                string(REPLACE "\${presetName}" "${cross_chosen}" cross_bin "${cross_bin}")
                if(NOT EXISTS "${cross_bin}/compile_commands.json")
                    execute_process(
                        COMMAND "${CMAKE_COMMAND}" --preset ${cross_chosen} -DSANITIZE=${sanitize}
                        WORKING_DIRECTORY "${ROOT_DIR}"
                        OUTPUT_QUIET
                        ERROR_QUIET
                    )
                endif()
            endif()
        endforeach()
        profile_compdb(entries)
        string(REGEX REPLACE "\n\\]$" "" merged "${entries}")
        set(extra_compdbs "")
        foreach(p IN LISTS PRESETS_AVAILABLE)
            if(p MATCHES "-clang$" AND NOT p STREQUAL preset)
                list(APPEND extra_compdbs "${ROOT_DIR}/build/${p}/compile_commands.json")
            endif()
        endforeach()
        foreach(p IN LISTS PRESETS_AVAILABLE)
            if(NOT p MATCHES "-clang$" AND NOT p STREQUAL preset)
                list(APPEND extra_compdbs "${ROOT_DIR}/build/${p}/compile_commands.json")
            endif()
        endforeach()
        foreach(extra_db IN LISTS extra_compdbs)
            if(NOT EXISTS "${extra_db}")
                continue()
            endif()
            merge_compdb(merged "${extra_db}")
        endforeach()
        set(entries "${merged}\n]")
        file(WRITE "${binary_dir}/compile_commands.${profile}.json" "${entries}\n")
        string(JSON entry_count LENGTH "${entries}")
        count_text(entries_text ${entry_count} entry entries)
        set(state written)
        if(EXISTS "${ROOT_DIR}/compile_commands.json")
            file(SHA256 "${ROOT_DIR}/compile_commands.json" old_hash)
            file(SHA256 "${binary_dir}/compile_commands.${profile}.json" new_hash)
            if(old_hash STREQUAL new_hash)
                set(state unchanged)
            endif()
        endif()
        file(COPY_FILE
            "${binary_dir}/compile_commands.${profile}.json"
            "${ROOT_DIR}/compile_commands.json"
            ONLY_IF_DIFFERENT
        )
        say("compile_commands.json: ${entries_text} with the ${profile} flags, ${state}")
        if(command STREQUAL "compdb")
            continue()
        endif()
        index_sources(sources)
        list(LENGTH sources source_count)
        count_text(files_text ${source_count} file files)
        find_program(ctags_tool ctags NO_CACHE)
        find_program(cscope_tool cscope NO_CACHE)
        if(ctags_tool)
            execute_process(
                COMMAND "${ctags_tool}" -f tags ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
            )
            say("tags: ${files_text}")
        else()
            say("tags: skipped, ctags not found")
        endif()
        if(cscope_tool)
            list(JOIN sources "\n" listing)
            file(WRITE "${ROOT_DIR}/cscope.files" "${listing}\n")
            execute_process(
                COMMAND "${cscope_tool}" -bkqu -i cscope.files
                WORKING_DIRECTORY "${ROOT_DIR}"
            )
            say("cscope.out: ${files_text}")
        else()
            say("cscope.out: skipped, cscope not found")
        endif()
    elseif(command STREQUAL "unused")
        configure_preset()
        profile_compdb(entries)
        find_program(clang_tool clang NO_CACHE)
        find_program(cppcheck_tool cppcheck NO_CACHE)
        string(JSON entry_count LENGTH "${entries}")
        math(EXPR last_entry "${entry_count} - 1")
        set(sources "")
        set(cppcheck_standard "")
        foreach(i RANGE ${last_entry})
            string(JSON file GET "${entries}" ${i} file)
            if(NOT file MATCHES "\\.c$")
                continue()
            endif()
            if(file IN_LIST sources)
                continue()
            endif()
            string(JSON compile_command GET "${entries}" ${i} command)
            separate_arguments(words UNIX_COMMAND "${compile_command}")
            foreach(word IN LISTS words)
                if(word MATCHES "^-std=(c|gnu)([0-9]+)$")
                    set(cppcheck_standard "--std=c${CMAKE_MATCH_2}")
                endif()
            endforeach()
            list(FILTER words INCLUDE
                REGEX "^(--target=|-march=|-mabi=|--sysroot=|-std=|-D|-U|-I|-isystem)"
            )
            list(APPEND sources "${file}")
            if(clang_tool)
                execute_process(
                    COMMAND "${clang_tool}" -fsyntax-only ${words}
                        -Wno-everything -Wunused -Wunused-parameter -Wunused-macros "${file}"
                    WORKING_DIRECTORY "${ROOT_DIR}"
                )
            endif()
        endforeach()
        list(LENGTH sources c_source_count)
        count_text(sources_text ${c_source_count} source sources)
        if(clang_tool)
            string(CONCAT unused_text
                "unused (clang): -Wunused -Wunused-parameter -Wunused-macros "
                "over ${sources_text} with the ${profile} definitions"
            )
            say("${unused_text}")
        else()
            say("unused (clang): skipped, clang not found")
        endif()
        if(cppcheck_tool AND sources)
            say("unused (cppcheck): unusedFunction over ${sources_text}")
            execute_process(
                COMMAND "${cppcheck_tool}" ${cppcheck_standard} --enable=unusedFunction --quiet
                    "--template={file}:{line}:{column}: {severity}: {message} [{id}]" ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                OUTPUT_VARIABLE report
                ERROR_VARIABLE report
            )
            string(REGEX MATCHALL "[^\n]*\\[unusedFunction\\]" findings "${report}")
            foreach(finding IN LISTS findings)
                echo_line("${finding}")
            endforeach()
        else()
            say("unused (cppcheck): skipped, cppcheck not found")
        endif()
    elseif(command STREQUAL "format" OR command STREQUAL "format-check")
        index_sources(sources)
        list(FILTER sources EXCLUDE REGEX "\\.S$")
        find_program(clang_format_tool clang-format NO_CACHE)
        if(NOT clang_format_tool)
            message(FATAL_ERROR "clang-format not found")
        endif()
        list(LENGTH sources source_count)
        count_text(files_text ${source_count} file files)
        if(command STREQUAL "format")
            execute_process(
                COMMAND "${clang_format_tool}" -i ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                message(FATAL_ERROR "clang-format failed with exit status ${status}")
            endif()
            say("format: ${files_text} formatted in place")
        else()
            execute_process(
                COMMAND "${clang_format_tool}" --dry-run --Werror ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                message(FATAL_ERROR "clang-format would change the files listed above")
            endif()
            say("format-check: ${files_text} already formatted")
        endif()
    elseif(command STREQUAL "list")
        file(STRINGS "${ROOT_DIR}/CMakeLists.txt" entries REGEX "^add_program\\(")
        foreach(entry IN LISTS entries)
            if(entry MATCHES " NAME ([^ )]+)")
                set(program "${CMAKE_MATCH_1}")
            else()
                string(REGEX REPLACE
                    "^add_program\\(([^ )]+)\\.[cS][ )].*$" "\\1"
                    program "${entry}"
                )
            endif()
            echo_line("${program}")
        endforeach()
    elseif(command STREQUAL "check-column-limit")
        index_sources(sources)
        find_program(python_tool NAMES python3 python NAMES_PER_DIR NO_CACHE)
        find_program(clang_format_tool clang-format NO_CACHE)
        if(NOT python_tool)
            say("check-column-limit: skipped, python3 not found")
        elseif(NOT clang_format_tool)
            say("check-column-limit: skipped, clang-format not found")
        else()
            execute_process(
                COMMAND "${python_tool}" -I "${ROOT_DIR}/scripts/check-column-limit.py"
                    ${COLUMN_LIMIT} "${clang_format_tool}" ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                message(FATAL_ERROR "check-column-limit failed with exit status ${status}")
            endif()
        endif()
    elseif(command STREQUAL "check-asm")
        index_sources(sources)
        find_program(python_tool NAMES python3 python NAMES_PER_DIR NO_CACHE)
        if(NOT python_tool)
            say("check-asm: skipped, python3 not found")
        else()
            execute_process(
                COMMAND "${python_tool}" -I "${ROOT_DIR}/scripts/check-asm.py" ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                message(FATAL_ERROR "check-asm failed with exit status ${status}")
            endif()
        endif()
    elseif(command STREQUAL "check-agents")
        set(agent_files AGENTS.md CLAUDE.md GEMINI.md)
        set(ref_hash "")
        set(ref_name "")
        foreach(agent_file IN LISTS agent_files)
            set(full_path "${ROOT_DIR}/${agent_file}")
            if(NOT EXISTS "${full_path}")
                message(FATAL_ERROR "check-agents: missing ${agent_file}")
            endif()
            if(IS_SYMLINK "${full_path}")
                message(FATAL_ERROR
                    "check-agents: ${agent_file} must be a regular file, not a symlink"
                )
            endif()
            file(SHA256 "${full_path}" file_hash)
            if(ref_hash STREQUAL "")
                set(ref_hash "${file_hash}")
                set(ref_name "${agent_file}")
            elseif(NOT file_hash STREQUAL ref_hash)
                message(FATAL_ERROR "check-agents: ${agent_file} differs from ${ref_name}")
            endif()
        endforeach()
        say("check-agents: AGENTS.md, CLAUDE.md, and GEMINI.md are identical regular files")
    elseif(command STREQUAL "audit")
        find_program(python_tool NAMES python3 python NAMES_PER_DIR NO_CACHE)
        if(NOT python_tool)
            say("audit: skipped, python3 not found")
        elseif(NOT EXISTS "${ROOT_DIR}/scripts/audit-binaries.py")
            say("audit: skipped, this project has no scripts/audit-binaries.py")
        else()
            execute_process(
                COMMAND "${python_tool}" -I "${ROOT_DIR}/scripts/audit-binaries.py"
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                message(FATAL_ERROR "audit failed with exit status ${status}")
            endif()
        endif()
    elseif(command STREQUAL "info")
        configure_preset()
        find_program(python_tool NAMES python3 python NAMES_PER_DIR NO_CACHE)
        if(python_tool AND EXISTS "${ROOT_DIR}/scripts/target-info.py")
            execute_process(
                COMMAND "${python_tool}" -I "${ROOT_DIR}/scripts/target-info.py"
                    "${binary_dir}" "${profile}"
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                message(FATAL_ERROR "info failed with exit status ${status}")
            endif()
        else()
            say("info: target=${preset}, build=${binary_dir_rel}, profile=${profile}")
        endif()
    elseif(command STREQUAL "disasm")
        configure_preset()
        build_config(${profile_config} ${profile})
        find_program(objdump_tool NAMES llvm-objdump objdump NO_CACHE)
        if(NOT objdump_tool)
            say("disasm: skipped, llvm-objdump or objdump not found")
        else()
            file(GLOB_RECURSE programs
                LIST_DIRECTORIES false
                "${ROOT_DIR}/bin/${preset}-${profile}/*"
            )
            list(FILTER programs EXCLUDE REGEX "${NOT_PROGRAMS}")
            set(disasm_count 0)
            foreach(prog IN LISTS programs)
                execute_process(
                    COMMAND "${objdump_tool}" -d --source "${prog}"
                    OUTPUT_FILE "${prog}.disasm"
                    ERROR_QUIET
                    RESULT_VARIABLE res
                )
                if(res EQUAL 0)
                    math(EXPR disasm_count "${disasm_count} + 1")
                endif()
            endforeach()
            count_text(disasm_text ${disasm_count} disassembly disassemblies)
            say("disasm: ${disasm_text} written in bin/${preset}-${profile}/ (*.disasm)")
        endif()
    elseif(command STREQUAL "check")
        configure_preset()
        get_filename_component(cmake_bin_dir "${CMAKE_COMMAND}" DIRECTORY)
        set(passed "")
        foreach(config IN LISTS CONFIGS)
            string(TOLOWER "${config}" word)
            if(config STREQUAL "Sanitize" AND NOT sanitize_ok)
                say("check (sanitize): skipped, ${preset} cannot link -fsanitize=${sanitize}")
                continue()
            endif()
            build_config(${config} ${word})
            execute_process(
                COMMAND "${cmake_bin_dir}/ctest" --test-dir "${binary_dir}" -C ${config} -N
                OUTPUT_VARIABLE listing
            )
            string(REGEX MATCH "Total Tests: ([0-9]+)" ignored "${listing}")
            set(test_count "${CMAKE_MATCH_1}")
            if(test_count STREQUAL "" OR test_count EQUAL 0)
                say("check (${word}): no tests defined")
                continue()
            endif()
            count_text(tests_text ${test_count} test tests)
            say("check (${word}): ctest runs ${tests_text} in ${binary_dir_rel}/")
            set(ENV{ASAN_OPTIONS} "detect_leaks=1")
            set(ENV{UBSAN_OPTIONS} "print_stacktrace=1")
            execute_process(
                COMMAND "${cmake_bin_dir}/ctest" --test-dir "${binary_dir}" -C ${config}
                    --output-on-failure
                RESULT_VARIABLE result
            )
            if(NOT result EQUAL 0)
                message(FATAL_ERROR "tests of ${preset} (${word}) failed")
            endif()
            list(APPEND passed ${word})
        endforeach()
        if(passed)
            list(JOIN passed ", " passed_text)
            say("check: the ${passed_text} tests passed")
        else()
            say("check: built every mode, no tests to run")
        endif()
    elseif(command STREQUAL "tidy" OR command STREQUAL "clangd-check")
        configure_preset()
        profile_compdb(entries)
        string(REGEX REPLACE "\n\\]$" "" merged "${entries}")
        file(GLOB extra_compdbs "${ROOT_DIR}/build/*/compile_commands.json")
        foreach(extra_db IN LISTS extra_compdbs)
            if(extra_db STREQUAL "${binary_dir}/compile_commands.json")
                continue()
            endif()
            merge_compdb(merged "${extra_db}")
        endforeach()
        set(clang_compdb "${merged}\n]\n")
        set(clang_dir "${binary_dir}/${profile}-compdb")
        file(MAKE_DIRECTORY "${clang_dir}")
        file(WRITE "${clang_dir}/compile_commands.json" "${clang_compdb}")
        string(JSON entry_count LENGTH "${entries}")
        math(EXPR last_entry "${entry_count} - 1")
        set(sources "")
        foreach(i RANGE ${last_entry})
            string(JSON file GET "${entries}" ${i} file)
            if(file MATCHES "\\.c$" AND NOT file IN_LIST sources)
                list(APPEND sources "${file}")
            endif()
        endforeach()
        list(LENGTH sources c_entry_count)
        if(command STREQUAL "tidy")
            find_program(tidy_tool clang-tidy NO_CACHE)
            if(NOT tidy_tool)
                message(FATAL_ERROR "clang-tidy not found")
            endif()
            set(checks "")
            set(checks_text "the checks of .clang-tidy")
            if(NOT EXISTS "${ROOT_DIR}/.clang-tidy")
                set(checks
                    "--checks=clang-analyzer-*,clang-diagnostic-*,"
                    "-clang-analyzer-security.insecureAPI.DeprecatedOrUnsafeBufferHandling"
                )
                string(CONCAT checks ${checks})
                set(checks_text "clang-analyzer-* and clang-diagnostic-*")
            endif()
            count_text(sources_text ${c_entry_count} source sources)
            say("tidy: ${checks_text} over ${sources_text} with the ${profile} flags")
            execute_process(
                COMMAND "${tidy_tool}" -p "${clang_dir}" --quiet
                    --extra-arg=-Wno-language-extension-token ${checks} ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE result
            )
            if(NOT result EQUAL 0)
                message(FATAL_ERROR "clang-tidy reported errors")
            endif()
            say("tidy: no errors")
        else()
            find_program(clangd_tool clangd NO_CACHE)
            if(NOT clangd_tool)
                message(FATAL_ERROR "clangd not found")
            endif()
            string(JSON merged_count LENGTH "${clang_compdb}")
            math(EXPR merged_last "${merged_count} - 1")
            set(check_files "")
            foreach(i RANGE ${merged_last})
                string(JSON file GET "${clang_compdb}" ${i} file)
                if(file MATCHES "\\.c$" AND NOT file IN_LIST check_files)
                    list(APPEND check_files "${file}")
                endif()
            endforeach()
            # A header belongs to this build when its directory holds no C source or holds one that
            # the compile database compiles; the headers of a tree for another OS stay out.
            index_sources(indexed)
            set(built_dirs "")
            set(source_dirs "")
            foreach(file IN LISTS indexed)
                if(file MATCHES "\\.c$")
                    get_filename_component(dir "${file}" DIRECTORY)
                    list(APPEND source_dirs "${dir}")
                    if("${ROOT_DIR}/${file}" IN_LIST check_files)
                        list(APPEND built_dirs "${dir}")
                    endif()
                endif()
            endforeach()
            foreach(header IN LISTS indexed)
                if(header MATCHES "\\.h$")
                    get_filename_component(dir "${header}" DIRECTORY)
                    if(dir IN_LIST built_dirs OR NOT dir IN_LIST source_dirs)
                        list(APPEND check_files "${header}")
                    endif()
                endif()
            endforeach()
            list(LENGTH check_files file_count)
            count_text(files_text ${file_count} file files)
            say("clangd-check: clangd over ${files_text} with the ${profile} flags")
            set(errors 0)
            foreach(file IN LISTS check_files)
                execute_process(
                    COMMAND "${clangd_tool}" "--compile-commands-dir=${clang_dir}" "--check=${file}"
                    WORKING_DIRECTORY "${ROOT_DIR}"
                    OUTPUT_VARIABLE out
                    ERROR_VARIABLE out
                )
                string(REGEX MATCHALL "E\\[[^\n]*" lines "${out}")
                list(FILTER lines EXCLUDE REGEX "tweak:|Failed to resolve URI")
                list(LENGTH lines found)
                if(found GREATER 0)
                    math(EXPR errors "${errors} + ${found}")
                    echo_line("${file}:")
                    foreach(line IN LISTS lines)
                        echo_line("  ${line}")
                    endforeach()
                endif()
            endforeach()
            if(errors GREATER 0)
                message(FATAL_ERROR "clangd reported ${errors} errors")
            endif()
            say("clangd-check: no errors")
        endif()
    elseif(command STREQUAL "clean-index")
        remove_globs(${INDEX_FILES})
        say("clean-index: removed compile_commands.json, tags and cscope.*")
    elseif(command STREQUAL "clean")
        file(GLOB trees LIST_DIRECTORIES true "${ROOT_DIR}/build" "${ROOT_DIR}/build/*")
        foreach(tree IN LISTS trees)
            if(EXISTS "${tree}/CMakeCache.txt")
                foreach(config IN LISTS CONFIGS)
                    execute_process(
                        COMMAND "${CMAKE_COMMAND}" --build "${tree}" --config ${config}
                            --target clean
                        OUTPUT_QUIET
                        ERROR_QUIET
                    )
                endforeach()
                file(RELATIVE_PATH tree_rel "${ROOT_DIR}" "${tree}")
                say("clean: removed the build products of ${tree_rel}/")
            endif()
        endforeach()
        file(REMOVE_RECURSE "${ROOT_DIR}/bin")
        say("clean: removed bin/")
    elseif(command STREQUAL "distclean")
        file(REMOVE_RECURSE "${ROOT_DIR}/bin" "${ROOT_DIR}/build")
        remove_globs(${INDEX_FILES} ${TOOL_OUTPUTS})
        set(removed "bin/, build/, compile_commands.json, tags, cscope.*, tool outputs")
        string(APPEND removed " (gmon.out, perf.data, uftrace.data, core, valgrind) and .cache/")
        say("distclean: removed ${removed}")
    else()
        message(FATAL_ERROR "unhandled command '${command}'")
    endif()
endforeach()

if(configured AND EXISTS "${ROOT_DIR}/compile_commands.json" AND NOT "index" IN_LIST commands)
    profile_compdb(entries)
    string(REGEX REPLACE "\n\\]$" "" merged "${entries}")
    file(GLOB extra_compdbs "${ROOT_DIR}/build/*/compile_commands.json")
    foreach(extra_db IN LISTS extra_compdbs)
        if(extra_db STREQUAL "${binary_dir}/compile_commands.json")
            continue()
        endif()
        merge_compdb(merged "${extra_db}")
    endforeach()
    set(entries "${merged}\n]")
    file(WRITE "${binary_dir}/compile_commands.${profile}.json" "${entries}\n")
    file(SHA256 "${ROOT_DIR}/compile_commands.json" old_hash)
    file(SHA256 "${binary_dir}/compile_commands.${profile}.json" new_hash)
    if(NOT old_hash STREQUAL new_hash)
        file(COPY_FILE
            "${binary_dir}/compile_commands.${profile}.json"
            "${ROOT_DIR}/compile_commands.json"
        )
        string(JSON entry_count LENGTH "${entries}")
        count_text(entries_text ${entry_count} entry entries)
        say("compile_commands.json: ${entries_text} with the ${profile} flags, written")
    endif()
endif()

if(configured)
    foreach(word IN LISTS config_words)
        file(GLOB_RECURSE leftovers "${ROOT_DIR}/bin/${preset}-${word}/*")
        if(leftovers STREQUAL "" AND IS_DIRECTORY "${ROOT_DIR}/bin/${preset}-${word}")
            file(REMOVE_RECURSE "${ROOT_DIR}/bin/${preset}-${word}")
        endif()
    endforeach()
endif()
