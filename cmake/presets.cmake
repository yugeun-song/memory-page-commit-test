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

# The build directory of <preset>, from the binaryDir of the preset.
function(preset_binary_dir out preset)
    preset_value(${preset} dir binaryDir)
    string(REPLACE "\${sourceDir}" "${ROOT_DIR}" dir "${dir}")
    string(REPLACE "\${presetName}" "${preset}" dir "${dir}")
    cmake_path(ABSOLUTE_PATH dir BASE_DIRECTORY "${ROOT_DIR}" NORMALIZE)
    set(${out} "${dir}" PARENT_SCOPE)
endfunction()

# Sets <out> to the build tool of the generator <generator>, as cmake/toolchain.cmake finds it:
# for Ninja, the program that CMake looks for, else on a Windows host the ninja that Visual
# Studio installs with its CMake tools, which <out>_BUNDLED marks. Sets <out> to "" when the tool
# is missing, and <out>_NAME to its name, or to "" when the generator needs no tool that this
# script knows.
function(generator_program out generator)
    string(MAKE_C_IDENTIFIER "${generator}" key)
    get_property(known GLOBAL PROPERTY GENERATOR_PROGRAM_${key} SET)
    if(known)
        get_property(found GLOBAL PROPERTY GENERATOR_PROGRAM_${key})
        get_property(name GLOBAL PROPERTY GENERATOR_PROGRAM_NAME_${key})
        get_property(bundled GLOBAL PROPERTY GENERATOR_PROGRAM_BUNDLED_${key})
        set(${out} "${found}" PARENT_SCOPE)
        set(${out}_NAME "${name}" PARENT_SCOPE)
        set(${out}_BUNDLED "${bundled}" PARENT_SCOPE)
        return()
    endif()
    set(found "")
    set(name "")
    set(bundled FALSE)
    if(generator MATCHES "^Ninja")
        set(name ninja)
        # CMakeNinjaFindMake.cmake looks for these names.
        unset(ninja_path)
        find_program(ninja_path NAMES ninja-build ninja samu NAMES_PER_DIR NO_CACHE)
        if(ninja_path)
            set(found "${ninja_path}")
        elseif(host_os_lower STREQUAL "windows")
            visual_studio_files(studio_ninjas
                "Common7\\IDE\\CommonExtensions\\Microsoft\\CMake\\Ninja\\ninja.exe"
            )
            if(studio_ninjas)
                list(GET studio_ninjas 0 found)
                set(bundled TRUE)
            endif()
        endif()
    endif()
    set_property(GLOBAL PROPERTY GENERATOR_PROGRAM_${key} "${found}")
    set_property(GLOBAL PROPERTY GENERATOR_PROGRAM_NAME_${key} "${name}")
    set_property(GLOBAL PROPERTY GENERATOR_PROGRAM_BUNDLED_${key} "${bundled}")
    set(${out} "${found}" PARENT_SCOPE)
    set(${out}_NAME "${name}" PARENT_SCOPE)
    set(${out}_BUNDLED "${bundled}" PARENT_SCOPE)
endfunction()

# What <preset> needs on this host, as the configure resolves it with resolve_preset_toolchain
# of cmake/host.cmake. build.cmake sets override_cc and override_ld from CC= and LD= on its
# command line, and the SYSROOT environment variable from SYSROOT=. Sets:
#   <prefix>_GENERATOR       the path of the build tool of the generator, or ""
#   <prefix>_GENERATOR_NAME  its name, or "" when the generator needs none
#   <prefix>_COMPILER        the path of the compiler, or "" with <prefix>_REASON and the
#                            shorter <prefix>_SUMMARY
#   <prefix>_LINKER          the path of the linker that the link flags name, or ""
#   <prefix>_LINKER_NAME     its name, or "" for the default linker of the compiler
#   <prefix>_SYSROOT         the sysroot of a build for another system, or ""
#   <prefix>_SYSROOT_PROBLEM why that sysroot seems to be missing, or ""
function(preset_requirements preset prefix)
    if(NOT preset MATCHES "^([a-z0-9_]+)-([a-z0-9_]+)-([a-z0-9_]+)$")
        message(FATAL_ERROR "preset '${preset}' does not match <arch>-<os>-<cc>")
    endif()
    set(target_os "${CMAKE_MATCH_2}")
    preset_value(${preset} generator generator)
    preset_value(${preset} compiler cacheVariables CMAKE_C_COMPILER)
    preset_value(${preset} triple cacheVariables CMAKE_C_COMPILER_TARGET)
    preset_value(${preset} link_flags cacheVariables CMAKE_EXE_LINKER_FLAGS)
    preset_value(${preset} sysroot cacheVariables CMAKE_SYSROOT)
    set(given "")
    if(DEFINED override_cc)
        set(given "${override_cc}")
    endif()
    if(DEFINED arg_TRIPLE)
        set(triple "${arg_TRIPLE}")
    endif()
    if(DEFINED override_ld)
        string(REGEX REPLACE "(^| )-fuse-ld=[^ ]*" "" link_flags "${link_flags}")
        string(APPEND link_flags " -fuse-ld=${override_ld}")
    endif()
    if(NOT "$ENV{SYSROOT}" STREQUAL "")
        set(sysroot "$ENV{SYSROOT}")
    endif()
    resolve_preset_toolchain(toolchain ${preset} "${compiler}" "${given}" "${triple}"
        "${link_flags}" "${sysroot}"
    )
    generator_program(generator_path "${generator}")

    set(linker_name "")
    set(linker_path "")
    if(toolchain_LINK_FLAGS MATCHES "(^| )-fuse-ld=([^ ]+)")
        set(linker_name "${CMAKE_MATCH_2}")
        if(linker_name MATCHES "[/\\]")
            if(EXISTS "${linker_name}")
                set(linker_path "${linker_name}")
            endif()
        else()
            if(target_os STREQUAL "windows" AND linker_name STREQUAL "lld")
                set(linker_name lld-link)
            else()
                set(linker_name ld.${linker_name})
            endif()
            compiler_program(linker_path "${toolchain_COMPILER}" "${linker_name}")
        endif()
    endif()

    set(${prefix}_GENERATOR "${generator_path}" PARENT_SCOPE)
    set(${prefix}_GENERATOR_NAME "${generator_path_NAME}" PARENT_SCOPE)
    set(${prefix}_COMPILER "${toolchain_COMPILER}" PARENT_SCOPE)
    set(${prefix}_REASON "${toolchain_REASON}" PARENT_SCOPE)
    set(${prefix}_SUMMARY "${toolchain_SUMMARY}" PARENT_SCOPE)
    set(${prefix}_LINKER "${linker_path}" PARENT_SCOPE)
    set(${prefix}_LINKER_NAME "${linker_name}" PARENT_SCOPE)
    set(${prefix}_SYSROOT "${toolchain_SYSROOT}" PARENT_SCOPE)
    set(${prefix}_SYSROOT_PROBLEM "${toolchain_SYSROOT_PROBLEM}" PARENT_SCOPE)
endfunction()

# Sets <out> to the first thing that <preset> lacks on this host, or to "".
function(preset_problem preset out)
    if(NOT preset IN_LIST host_presets)
        set(${out} "disabled on this host" PARENT_SCOPE)
        return()
    endif()
    preset_requirements(${preset} need)
    if(need_GENERATOR STREQUAL "" AND NOT need_GENERATOR_NAME STREQUAL "")
        set(problem "${need_GENERATOR_NAME} not found")
    elseif(need_COMPILER STREQUAL "")
        set(problem "${need_SUMMARY}")
    elseif(need_LINKER STREQUAL "" AND NOT need_LINKER_NAME STREQUAL "")
        set(problem "${need_LINKER_NAME} not found")
    else()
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
