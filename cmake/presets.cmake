file(READ "${ROOT_DIR}/CMakePresets.json" presets_json)
execute_process(
    COMMAND "${CMAKE_COMMAND}" --list-presets
    WORKING_DIRECTORY "${ROOT_DIR}"
    OUTPUT_VARIABLE host_presets
    ERROR_QUIET
)
string(REGEX MATCHALL "\"[^\"]+\"" host_presets "${host_presets}")
list(TRANSFORM host_presets REPLACE "\"" "")

string(JSON preset_count LENGTH "${presets_json}" configurePresets)
math(EXPR preset_last "${preset_count} - 1")
foreach(i RANGE ${preset_last})
    string(JSON name GET "${presets_json}" configurePresets ${i} name)
    set(preset_index_${name} ${i})
endforeach()

function(preset_value preset out)
    string(JSON value
        ERROR_VARIABLE missing
        GET "${presets_json}" configurePresets ${preset_index_${preset}} ${ARGN}
    )
    if(missing)
        set(value "")
        string(JSON parents
            ERROR_VARIABLE orphan
            GET "${presets_json}" configurePresets ${preset_index_${preset}} inherits
        )
        if(NOT orphan)
            string(REGEX MATCHALL "[A-Za-z0-9_.-]+" parents "${parents}")
            foreach(parent IN LISTS parents)
                preset_value(${parent} value ${ARGN})
                if(NOT value STREQUAL "")
                    break()
                endif()
            endforeach()
        endif()
    endif()
    set(${out} "${value}" PARENT_SCOPE)
endfunction()

function(preset_environment preset)
    string(JSON parents
        ERROR_VARIABLE orphan
        GET "${presets_json}" configurePresets ${preset_index_${preset}} inherits
    )
    if(NOT orphan)
        string(REGEX MATCHALL "[A-Za-z0-9_.-]+" parents "${parents}")
        list(REVERSE parents)
        foreach(parent IN LISTS parents)
            preset_environment(${parent})
        endforeach()
    endif()
    string(JSON environment
        ERROR_VARIABLE none
        GET "${presets_json}" configurePresets ${preset_index_${preset}} environment
    )
    if(none)
        return()
    endif()
    string(JSON count LENGTH "${environment}")
    if(count EQUAL 0)
        return()
    endif()
    math(EXPR last "${count} - 1")
    foreach(i RANGE ${last})
        string(JSON name MEMBER "${environment}" ${i})
        string(JSON type TYPE "${environment}" "${name}")
        string(JSON value GET "${environment}" "${name}")
        if(NOT type STREQUAL "STRING" OR value MATCHES "\\$[a-z]*{")
            message(FATAL_ERROR
                "preset '${preset}' sets ${name} to something other than a literal string, "
                "which build.cmake cannot reproduce"
            )
        endif()
        set(ENV{${name}} "${value}")
    endforeach()
endfunction()

# The gcc of a gcc preset on this host. A preset for another system that names gcc (or egcc)
# gets the cross compiler <triple>-gcc. A preset for this host that names <triple>-gcc gets
# gcc when that name is missing, as on Alpine and Fedora, whose gcc has another name.
function(preset_gcc out target_arch target_os is_native compiler)
    set(result "${compiler}")
    preset_cross_gcc("${target_arch}" "${target_os}" cross_name)
    if(NOT is_native AND compiler MATCHES "^(gcc|egcc)$")
        set(result "${cross_name}")
    elseif(is_native AND compiler STREQUAL cross_name)
        find_program(cross_path "${cross_name}" NO_CACHE)
        if(NOT cross_path)
            set(result gcc)
        endif()
    endif()
    set(${out} "${result}" PARENT_SCOPE)
endfunction()

function(preset_cross_gcc target_arch target_os out)
    if(target_os STREQUAL "linux")
        set(triple "${target_arch}-linux-gnu")
    elseif(target_os MATCHES "^(freebsd|openbsd|netbsd)$")
        set(triple "${target_arch}-unknown-${target_os}")
    else()
        set(triple "${target_arch}-${target_os}")
    endif()
    set(${out} "${triple}-gcc" PARENT_SCOPE)
endfunction()

# What <preset> needs on this host. Sets <prefix>_GENERATOR (ninja for a Ninja generator, else
# ""), <prefix>_COMPILER, <prefix>_LINKER (the linker program that the link flags name, else
# ""), and, for a clang build for another system, <prefix>_SYSROOT (the sysroot, else "") and
# <prefix>_SYSROOT_PROBLEM (why the sysroot is unusable, else "").
function(preset_requirements preset prefix)
    string(REGEX MATCH "^([a-z0-9_]+)-([a-z0-9_]+)-([a-z0-9_]+)$" _matched "${preset}")
    if(NOT _matched)
        message(FATAL_ERROR "preset '${preset}' does not match <arch>-<os>-<cc>")
    endif()
    set(target_arch "${CMAKE_MATCH_1}")
    set(target_os "${CMAKE_MATCH_2}")
    set(target_cc "${CMAKE_MATCH_3}")

    set(is_native FALSE)
    if(target_os STREQUAL host_os_lower AND target_arch STREQUAL host_arch)
        set(is_native TRUE)
    endif()

    preset_value(${preset} generator generator)
    preset_value(${preset} compiler cacheVariables CMAKE_C_COMPILER)
    preset_value(${preset} target_triple cacheVariables CMAKE_C_COMPILER_TARGET)
    preset_value(${preset} linker cacheVariables CMAKE_EXE_LINKER_FLAGS)
    preset_value(${preset} preset_sysroot cacheVariables CMAKE_SYSROOT)

    # build.cmake sets override_cc and override_ld from CC= and LD= on its command line.
    set(effective_compiler "${compiler}")
    if(target_cc STREQUAL "gcc")
        preset_gcc(effective_compiler ${target_arch} ${target_os} ${is_native} "${compiler}")
    endif()
    if(DEFINED override_cc)
        set(effective_compiler "${override_cc}")
    endif()

    set(generator_tool "")
    if(generator MATCHES "^Ninja")
        set(generator_tool ninja)
    endif()
    if(DEFINED override_ld)
        set(linker "-fuse-ld=${override_ld}")
    elseif(DEFINED selected_compiler AND is_native AND target_os STREQUAL "linux")
        set(linker "")
    endif()
    set(linker_tool "")
    if(linker MATCHES "-fuse-ld=([^ ]+)")
        set(linker_name "${CMAKE_MATCH_1}")
        if(linker_name MATCHES "[/\\]")
            set(linker_tool "${linker_name}")
        elseif(target_os STREQUAL "windows" AND linker_name STREQUAL "lld")
            set(linker_tool lld-link)
        else()
            set(linker_tool ld.${linker_name})
        endif()
    elseif(NOT is_native
           AND target_cc STREQUAL "clang"
           AND target_os MATCHES "^(linux|freebsd|openbsd|netbsd)$")
        set(linker_tool ld.lld)
    endif()

    set(effective_sysroot "")
    set(sysroot_problem "")
    if(NOT is_native AND target_cc STREQUAL "clang")
        if(DEFINED ENV{SYSROOT} AND NOT "$ENV{SYSROOT}" STREQUAL "")
            set(effective_sysroot "$ENV{SYSROOT}")
        elseif(preset_sysroot)
            set(effective_sysroot "${preset_sysroot}")
        endif()
        if(effective_sysroot STREQUAL "" AND target_os STREQUAL "windows")
            set(sysroot_problem
                "needs SYSROOT=<dir> with the VC/ and Windows Kits/ of a Visual Studio install"
            )
        elseif(effective_sysroot STREQUAL "")
            set(sysroot_problem "needs SYSROOT=<dir> for ${target_triple}")
        elseif(NOT IS_DIRECTORY "${effective_sysroot}")
            set(sysroot_problem "${effective_sysroot} not found (or set SYSROOT=<dir>)")
        endif()
    endif()

    set(${prefix}_GENERATOR "${generator_tool}" PARENT_SCOPE)
    set(${prefix}_COMPILER "${effective_compiler}" PARENT_SCOPE)
    set(${prefix}_LINKER "${linker_tool}" PARENT_SCOPE)
    set(${prefix}_SYSROOT "${effective_sysroot}" PARENT_SCOPE)
    set(${prefix}_SYSROOT_PROBLEM "${sysroot_problem}" PARENT_SCOPE)
endfunction()

# Sets <out> to the first thing that <preset> lacks on this host, or to "".
function(preset_problem preset out)
    if(NOT preset IN_LIST host_presets)
        set(${out} "disabled on this host" PARENT_SCOPE)
        return()
    endif()
    preset_requirements(${preset} need)
    set(problem "")
    foreach(tool IN ITEMS "${need_GENERATOR}" "${need_COMPILER}" "${need_LINKER}")
        if(tool STREQUAL "")
            continue()
        endif()
        unset(tool_path)
        find_program(tool_path "${tool}" NO_CACHE)
        if(NOT tool_path)
            set(problem "${tool} not found")
            break()
        endif()
    endforeach()
    if(problem STREQUAL "")
        set(problem "${need_SYSROOT_PROBLEM}")
    endif()
    set(${out} "${problem}" PARENT_SCOPE)
endfunction()

set(PRESETS "")
set(PRESETS_AVAILABLE "")
set(width 0)
foreach(i RANGE ${preset_last})
    string(JSON name GET "${presets_json}" configurePresets ${i} name)
    string(JSON hidden
        ERROR_VARIABLE ignored
        GET "${presets_json}" configurePresets ${i} hidden
    )
    if(hidden)
        continue()
    endif()
    list(APPEND PRESETS ${name})
    preset_problem(${name} PRESET_PROBLEM_${name})
    if(PRESET_PROBLEM_${name} STREQUAL "")
        list(APPEND PRESETS_AVAILABLE ${name})
    endif()
    string(LENGTH "${name}" length)
    if(length GREATER width)
        set(width ${length})
    endif()
endforeach()

list(LENGTH PRESETS total)
list(LENGTH PRESETS_AVAILABLE available)
set(PRESETS_HELP "presets (${available} of ${total} with their tools found here):")
foreach(name IN LISTS PRESETS_AVAILABLE)
    string(APPEND PRESETS_HELP "\n  ${name}")
endforeach()
if(available LESS total)
    string(APPEND PRESETS_HELP
        "\nnot supported here (each one still configures and stops with the exact cause):"
    )
endif()
foreach(name IN LISTS PRESETS)
    if(NOT name IN_LIST PRESETS_AVAILABLE)
        string(LENGTH "${name}" length)
        math(EXPR gap "${width} - ${length} + 2")
        string(REPEAT " " ${gap} pad)
        string(APPEND PRESETS_HELP "\n  ${name}${pad}${PRESET_PROBLEM_${name}}")
    endif()
endforeach()
