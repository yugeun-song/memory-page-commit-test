cmake_minimum_required(VERSION 3.21)

# Stops the script with "error: <text>" for a user error, such as a wrong argument, a missing
# tool or a failed build: the text says what is wrong, so the call stack that
# message(FATAL_ERROR) prints would only hide it. CMake before 3.29 has no cmake_language(EXIT),
# so there the text goes through FATAL_ERROR. Internal errors of this script keep
# message(FATAL_ERROR "internal error: ..."), whose call stack shows where they happened.
function(fail text)
    if(CMAKE_VERSION VERSION_LESS 3.29)
        message(FATAL_ERROR "${text}")
    endif()
    message(NOTICE "error: ${text}")
    cmake_language(EXIT 1)
endfunction()

set(ROOT_DIR "${CMAKE_CURRENT_LIST_DIR}")
get_filename_component(ROOT_NAME "${ROOT_DIR}" NAME)

include("${ROOT_DIR}/cmake/host.cmake")
cmake_host_system_information(RESULT host_os QUERY OS_NAME)
host_platform(host_arch host_os_lower)

include("${ROOT_DIR}/cmake/presets.cmake")
include("${ROOT_DIR}/cmake/runner.cmake")
include("${ROOT_DIR}/cmake/diagnose.cmake")
include("${ROOT_DIR}/cmake/doctor.cmake")
include("${ROOT_DIR}/cmake/container.cmake")

set(CONFIGS Debug Sanitize Release)
string(TOLOWER "${CONFIGS}" config_words)
set(COMMANDS
    all
    ${config_words}
    run
    debugger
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
    doctor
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
set(VARIABLES
    PROFILE
    SANITIZE
    CC
    TRIPLE
    SYSROOT
    LD
    CFLAGS
    LDFLAGS
    LTO
    CRT
    VCTOOLS
    VCTOOLS_VERSION
    WINSDK
    WINSDK_VERSION
    TARGET
    ARGS
    DEBUGGER
    RUNNER
    QEMU_USER
    QEMU_SYSROOT
    GDB_SOCKET
    JOBS
    WSL
    WSL_DIR
    CONTAINER
    CONTAINER_ARCH
)
# Variables that may be given without a value.
set(EMPTY_VARIABLES CFLAGS LDFLAGS ARGS WSL CONTAINER)
set(WINDOWS_VARIABLES CRT VCTOOLS VCTOOLS_VERSION WINSDK WINSDK_VERSION)
# Commands that write files for this checkout, which a copy in WSL or in a container cannot do.
# The files that they would write there name the paths of the copy, so they stay unusable here.
set(LOCAL_COMMANDS format index compdb clean-index)
set(CRT_dynamic "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")
set(CRT_static "MultiThreaded$<$<CONFIG:Debug>:Debug>")
set(NOT_PROGRAMS "\\.(pdb|ilk|lib|exp|dll|s|disasm|json)$")
set(COLUMN_LIMIT 100)
set(ALL_debug debug sanitize)
set(ALL_sanitize sanitize)
set(ALL_release release)
if(NOT DEFINED BUILD_SCRIPT)
    set(BUILD_SCRIPT "cmake -P build.cmake --")
endif()
unset(preset CACHE)
unset(sanitize CACHE)
unset(profile CACHE)
unset(sysroot CACHE)
foreach(variable IN LISTS VARIABLES)
    unset(arg_${variable} CACHE)
endforeach()

set(help_hint "${BUILD_SCRIPT} -h")

set(usage [=[
usage: @BUILD_SCRIPT@ [command ...] [preset] [VARIABLE=value ...]

commands:
  all           the debug and sanitize builds, or only the PROFILE build when PROFILE is
                sanitize or release
  debug         -O0, full debug info, -pg, no default hardening, no PIE
  sanitize      the debug flags plus -fsanitize=SANITIZE
  release       -O2, hardened, PIE, link-time optimization (LTO)
  run           build the PROFILE build of TARGET and run it with ARGS
  debugger      build TARGET and start the debugger, or wait for an external client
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
  disasm        disassemble built binaries in bin/<preset>/<profile>/ into .disasm files
  audit         verify built ELF binaries match their preset, mode, PIE, RELRO, CET, and GNU_STACK
  check         build every mode the preset can link and run its tests
  tidy          clang-tidy over every source with the PROFILE flags
  clangd-check  clangd parses every source and header and prints its errors
  doctor        what this host has and lacks to build, run and debug the preset (every preset
                when none is named), with the install command of each missing tool; exits
                non-zero when the named preset, or else the default one, cannot build
  list          print every program
  -h, --help    print this help; with WSL or CONTAINER, the page about the runs there

variables (an unset variable keeps the value of the preset, else the default in parentheses,
else the choice of the toolchain):
  PROFILE=debug|sanitize|release
                         mode for all, run, debugger, index, unused, tidy, clangd-check and
                         disasm (debug)
  SANITIZE=<list>        sanitizers for sanitize, comma-separated (address,undefined)
  CC=<name|path>         C compiler
  TRIPLE=<triple>        target triple of a clang preset
  SYSROOT=<dir>          target sysroot (or the SYSROOT environment variable); for windows,
                         the directory that holds VC/ and Windows Kits/
  LD=<name|path>         linker for -fuse-ld
  CFLAGS=<flags>         compile flags after those of the preset
  LDFLAGS=<flags>        link flags after those of the preset
  LTO=on|off             link-time optimization in release (on)
  CRT=dynamic|static     C runtime of windows programs (dynamic)
  VCTOOLS=<dir>          windows: VC tools directory, such as VC/Tools/MSVC/<version>
  VCTOOLS_VERSION=<ver>  windows: VC tools version under SYSROOT
  WINSDK=<dir>           windows: Windows SDK directory, such as Windows Kits/10
  WINSDK_VERSION=<ver>   windows: Windows SDK version
  TARGET=<dir>/<name>    the one program for the build commands, check, run and debugger
  ARGS=<arguments>       arguments of the program for run and debugger
  DEBUGGER=<name|path>   debugger override (default: GCC uses GDB, Clang uses LLDB);
                         LLDB under QEMU needs its qemu-user platform plugin
  RUNNER=<command>      prefix for run and registered tests of check, for example wine;
                         receives the executable and its arguments as separate words
  QEMU_USER=on          use QEMU for Linux programs even when the CPU matches the host
  QEMU_SYSROOT=<dir>    locate the guest loader and libraries separately from SYSROOT
  GDB_SOCKET=<path>     debugger: start QEMU user mode and wait on a new Unix socket
  JOBS=<n>               parallel build jobs, and parallel tests of check (Ninja's default)
  WSL[=<distro>]         on windows, copy the sources into WSL and run the commands there
                         (the default distribution)
  WSL_DIR=<dir>          absolute or ~/ path of that copy (~/.cache/@ROOT_NAME@)
  CONTAINER[=<image>]    on linux, copy the sources into a podman (or docker) container and run
                         the commands there; <image> is @CONTAINER_NAMES_TEXT@ (a Containerfile
                         in containers/) or an image reference such as
                         docker.io/library/ubuntu:24.04 (@DEFAULT_CONTAINER@)
  CONTAINER_ARCH=<arch>  architecture of that container, @CONTAINER_ARCHES_TEXT@; another one
                         than the host's runs through qemu-user binfmt (the host's)
  <preset>               configure preset to build (default: host architecture, OS and compiler)

@PRESETS_HELP@

Each mode builds into bin/<preset>/<mode>/ from build/<preset>/, where <preset> is named
<arch>-<os>-<cc>, for example bin/x86_64-linux-gcc/debug/.
With WSL or CONTAINER, these directories are in the copy, and the default preset is that of the
distribution.
Commands run in the order given. Commands, presets and variable names are case-insensitive;
values keep their case, except those of PROFILE, LTO and CRT.]=])
string(CONFIGURE "${usage}" usage @ONLY)
string(APPEND usage "\n\nTab completion: source scripts/shell-completion.sh in Bash or Zsh. "
    "In PowerShell, dot-source scripts/shell-completion.ps1.")
# On a windows host with WSL, the help names the page about the runs in WSL.
if(host_os STREQUAL "Windows" AND NOT DEFINED WSL_ORIGIN)
    find_program(help_wsl_tool wsl NO_CACHE)
    if(help_wsl_tool)
        string(APPEND usage
            "\n\nWSL is installed: '${BUILD_SCRIPT} -h WSL[=<distro>]' explains how the commands "
            "run in a WSL\ndistribution and lists the presets that the tools there build."
        )
    endif()
endif()
# On a linux host with a container engine, the help names the page about the runs in a container.
if(host_os STREQUAL "Linux" AND NOT DEFINED CONTAINER_ORIGIN)
    container_engine(help_engine)
    if(help_engine)
        get_filename_component(help_engine_name "${help_engine}" NAME)
        string(APPEND usage
            "\n\n${help_engine_name} is installed: '${BUILD_SCRIPT} -h CONTAINER[=<image>]' "
            "explains how the commands run in a\ncontainer and lists the presets that the tools "
            "there build."
        )
    endif()
endif()

# The <dir>/<name> of every add_program() line in CMakeLists.txt.
function(program_names out)
    file(STRINGS "${ROOT_DIR}/CMakeLists.txt" entries REGEX "^add_program\\(")
    set(names "")
    foreach(entry IN LISTS entries)
        if(entry MATCHES " NAME ([^ )]+)")
            list(APPEND names "${CMAKE_MATCH_1}")
        else()
            string(REGEX REPLACE "^add_program\\(([^ )]+)\\.[cS][ )].*$" "\\1" name "${entry}")
            list(APPEND names "${name}")
        endif()
    endforeach()
    set(${out} "${names}" PARENT_SCOPE)
endfunction()

# The program that the examples of the help pages name: the first one of this project.
program_names(example_programs)
set(EXAMPLE_TARGET "<dir>/<name>")
if(example_programs)
    list(GET example_programs 0 EXAMPLE_TARGET)
endif()
if("std/hello_world" IN_LIST example_programs)
    set(EXAMPLE_TARGET std/hello_world)
endif()
set(start_here [=[

Start here:
  @BUILD_SCRIPT@ doctor
                Check the compiler, C runtime, runner and debugger.
  @BUILD_SCRIPT@ list
                Find the executable name to pass to TARGET.
  @BUILD_SCRIPT@ check
                Configure and build all linkable modes. Run registered tests when possible.
  @BUILD_SCRIPT@ debugger TARGET=@EXAMPLE_TARGET@
                Build and open a debugger. Cross-CPU Linux builds start QEMU automatically.
  @BUILD_SCRIPT@ debugger TARGET=@EXAMPLE_TARGET@ DEBUGGER=lldb QEMU_USER=on
                On Linux, build, start QEMU, and connect LLDB in this terminal.
]=])
string(CONFIGURE "${start_here}" start_here @ONLY)
string(APPEND usage "${start_here}")

# The help page of a run in WSL: the copy, and the presets as this distribution sees them.
if(DEFINED WSL_ORIGIN)
    set(wsl_distro "$ENV{WSL_DISTRO_NAME}")
    get_filename_component(origin_name "${WSL_ORIGIN}" NAME)
    string(REPLACE "/" "\\" windows_copy "${ROOT_DIR}")
    set(windows_copy "\\\\wsl.localhost\\${wsl_distro}${windows_copy}")
    set(wsl_usage [=[
WSL: the commands of @WSL_ORIGIN@ run in the distribution @wsl_distro@

Each run copies the files that git tracks or does not ignore into @ROOT_DIR@
through a pipe, never through /mnt/c, and runs the same command there, with the default preset
of this distribution. The copy keeps build/ and bin/, so builds stay incremental, and a file
deleted on Windows leaves the copy too. WSL_DIR=<dir> puts the copy elsewhere.

programs  @ROOT_DIR@/bin/<preset>/<mode>/
          @windows_copy@\bin\<preset>\<mode>\ from Windows
needs     cmake, ninja and the compiler of the preset in this distribution; gdb for the
          debugger command; qemu-<arch> for check and run of another architecture

examples
  @BUILD_SCRIPT@ check
                every mode of the default preset, then its tests
  @BUILD_SCRIPT@ run TARGET=@EXAMPLE_TARGET@
                build one program and run it
  @BUILD_SCRIPT@ debugger TARGET=@EXAMPLE_TARGET@
                start gdb on that program in this terminal
  @BUILD_SCRIPT@ check aarch64-linux-gcc
                a cross build, tested under qemu-aarch64
  @BUILD_SCRIPT@ debug x86_64-windows-clang SYSROOT=<dir>
                a windows build, where <dir> holds VC and "Windows Kits", such as links to
                "/mnt/c/Program Files/Microsoft Visual Studio/<version>/<edition>/VC" and
                "/mnt/c/Program Files (x86)/Windows Kits"; only the headers and libraries
                come from /mnt/c

Visual Studio: pick the target system 'WSL: @wsl_distro@'. It keeps its own copy in
~/.vs/@origin_name@ and debugs through gdb's MI interpreter, so a gdb init file that fails
under MI (gdb --interpreter=mi shows it) stops every debug session.

@PRESETS_HELP@

A preset that is not supported here needs what its line names, in this distribution.]=])
    string(CONFIGURE "${wsl_usage}" wsl_usage @ONLY)
endif()
if(DEFINED CONTAINER_ORIGIN)
    container_usage(container_usage)
endif()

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

# Sets <out> to the LLVM tool <name>, such as clang-format: the one on PATH, else the one next
# to the compiler of the configured build, else the one next to the clang that
# find_compiler_program finds, such as the clang of Visual Studio. Sets <out> to "" when none
# exists.
function(find_llvm_tool out name)
    # find_program() keeps a variable that the caller already set, so each one starts unset.
    unset(tool)
    find_program(tool "${name}" NO_CACHE)
    if(NOT tool)
        set(tool "")
        set(compilers "")
        if(configured)
            cache_entry(configured_compiler CMAKE_C_COMPILER)
            list(APPEND compilers "${configured_compiler}")
        endif()
        find_compiler_program(clang clang)
        list(APPEND compilers "${clang}")
        foreach(compiler IN LISTS compilers)
            if(compiler STREQUAL "")
                continue()
            endif()
            get_filename_component(compiler_dir "${compiler}" DIRECTORY)
            unset(neighbor)
            find_program(neighbor "${name}" PATHS "${compiler_dir}" NO_DEFAULT_PATH NO_CACHE)
            if(neighbor)
                set(tool "${neighbor}")
                break()
            endif()
        endforeach()
    endif()
    set(${out} "${tool}" PARENT_SCOPE)
endfunction()

# Sets <out> to the command of a Python 3 interpreter that runs: python3 or python on PATH, else
# the py launcher of Windows. The python3 of the Windows App Execution Aliases only offers the
# Microsoft Store when no Python is installed, so each candidate must run first.
function(find_python out)
    path_programs(candidates "python*" "^python3?(\\.exe)?$")
    unset(launcher)
    find_program(launcher py NO_CACHE)
    if(launcher)
        list(APPEND candidates "${launcher}|-3")
    endif()
    foreach(candidate IN LISTS candidates)
        string(REPLACE "|" ";" command "${candidate}")
        execute_process(
            COMMAND ${command} -c "import sys; sys.exit(sys.version_info[0] != 3)"
            RESULT_VARIABLE result
            OUTPUT_QUIET
            ERROR_QUIET
        )
        if(result EQUAL 0)
            set(${out} "${command}" PARENT_SCOPE)
            return()
        endif()
    endforeach()
    set(${out} "" PARENT_SCOPE)
endfunction()

# The files of this checkout that a copy needs: tracked files and untracked ones that git does
# not ignore, or every file outside the build and tool directories when git is unavailable.
function(source_files out)
    execute_process(
        COMMAND git -c core.quotePath=false ls-files --cached --others --exclude-standard
        WORKING_DIRECTORY "${ROOT_DIR}"
        OUTPUT_VARIABLE listing
        RESULT_VARIABLE result
        ERROR_QUIET
    )
    if(result EQUAL 0 AND NOT listing STREQUAL "")
        string(REGEX REPLACE "\n$" "" listing "${listing}")
        string(REPLACE "\n" ";" files "${listing}")
    else()
        file(GLOB_RECURSE files LIST_DIRECTORIES false RELATIVE "${ROOT_DIR}" "${ROOT_DIR}/*")
        list(FILTER files EXCLUDE REGEX "^(\\.git|\\.vs|build|bin|out)/")
    endif()
    set(kept "")
    foreach(file IN LISTS files)
        # A tracked file that the working tree deleted is not copied.
        if(EXISTS "${ROOT_DIR}/${file}" AND NOT IS_DIRECTORY "${ROOT_DIR}/${file}")
            list(APPEND kept "${file}")
        endif()
    endforeach()
    set(${out} "${kept}" PARENT_SCOPE)
endfunction()

# Sets <out> to the files that git records as executable (mode 100755), such as build.sh. The
# archive of a Windows checkout loses that mode, because Windows files have none.
function(executable_files out)
    execute_process(
        COMMAND git -c core.quotePath=false ls-files --stage
        WORKING_DIRECTORY "${ROOT_DIR}"
        OUTPUT_VARIABLE listing
        RESULT_VARIABLE result
        ERROR_QUIET
    )
    set(files "")
    if(result EQUAL 0)
        string(REGEX MATCHALL "(^|\n)100755 [0-9a-f]+ [0-9]+\t[^\n]+" entries "${listing}")
        foreach(entry IN LISTS entries)
            string(REGEX REPLACE "^\n?100755 [0-9a-f]+ [0-9]+\t" "" file "${entry}")
            if(EXISTS "${ROOT_DIR}/${file}")
                list(APPEND files "${file}")
            endif()
        endforeach()
    endif()
    set(${out} "${files}" PARENT_SCOPE)
endfunction()

# Runs where the copy lives, in WSL or on this host for a container, with the tar archive of the
# sources on stdin. It resolves the directory argument ($1), refuses a nonempty directory that
# another checkout ($2) did not fill with the advice $4, unpacks the archive, deletes the files
# that the checkout no longer has, makes the files that follow $4 executable, and prints the
# directory. The stamp file $3 records the checkout. The build and bin directories of the copy
# stay, so the builds there are incremental.
set(SYNC_SCRIPT [=[
set -eu
export LC_ALL=C
case $1 in
    "~") dir=$HOME ;;
    "~/"*) dir=$HOME/${1#"~/"} ;;
    /*) dir=$1 ;;
    *) echo "internal error: '$1' is not an absolute path" >&2; exit 2 ;;
esac
stamp=$dir/$3
mkdir -p "$dir"
if [ -n "$(ls -A "$dir")" ] && [ "$(cat "$stamp" 2>/dev/null)" != "$2" ]; then
    echo "$dir holds files that did not come from $2; $4" >&2
    exit 3
fi
printf '%s\n' "$2" > "$stamp"
cd "$dir"
cat > "$3.tar"
tar -xf "$3.tar"
tar -tf "$3.tar" | sort > "$3.list"
find . -type f ! -path './build/*' ! -path './bin/*' ! -name "$3*" |
    sed 's|^\./||' | sort | comm -23 - "$3.list" |
    while IFS= read -r stale; do rm -f -- "$stale"; done
find . -mindepth 1 -type d -empty ! -path './build*' ! -path './bin*' -delete
rm -f "$3.tar" "$3.list"
shift 4
for file do
    if [ -f "$file" ]; then
        chmod +x -- "$file"
    fi
done
printf '%s' "$dir"
]=])

# Refuses the commands of LOCAL_COMMANDS in a copy, named by <where>.
function(refuse_local_commands where)
    foreach(command IN LISTS commands)
        if(command IN_LIST LOCAL_COMMANDS)
            fail("'${command}' writes files for this checkout, so it does not run in ${where}")
        endif()
    endforeach()
endfunction()

# Writes <stage>/sources.tar with the files of source_files() and sets <out_count> to their
# number. The caller removes the archive.
function(pack_sources stage out_count)
    source_files(files)
    list(LENGTH files file_count)
    file(MAKE_DIRECTORY "${stage}")
    list(JOIN files "\n" listing)
    file(WRITE "${stage}/files.txt" "${listing}\n")
    execute_process(
        COMMAND "${CMAKE_COMMAND}" -E tar cf "${stage}/sources.tar" --format=gnutar
            "--files-from=${stage}/files.txt"
        WORKING_DIRECTORY "${ROOT_DIR}"
        RESULT_VARIABLE result
    )
    file(REMOVE "${stage}/files.txt")
    if(NOT result EQUAL 0)
        fail("packing the sources into ${stage}/sources.tar failed")
    endif()
    set(${out_count} ${file_count} PARENT_SCOPE)
endfunction()

# Copies the sources into WSL over a pipe, so that nothing goes through the slow /mnt/c mount,
# and runs this script there with the same arguments, except WSL and WSL_DIR.
function(run_in_wsl)
    if(NOT host_os STREQUAL "Windows")
        fail("WSL works on a windows host; run ${BUILD_SCRIPT} in the distribution")
    endif()
    refuse_local_commands(WSL)
    find_program(wsl_tool wsl NO_CACHE)
    if(NOT wsl_tool)
        fail("WSL: wsl.exe not found")
    endif()
    # wsl.exe prints its own messages, such as an unknown distribution, in UTF-16 unless this
    # variable asks for UTF-8, which the terminal can show.
    set(ENV{WSL_UTF8} 1)
    set(wsl "${wsl_tool}")
    set(wsl_word WSL)
    set(distro_text "the default WSL distribution")
    if(NOT arg_WSL STREQUAL "")
        list(APPEND wsl -d "${arg_WSL}")
        set(wsl_word "WSL=${arg_WSL}")
        set(distro_text "WSL distribution ${arg_WSL}")
    endif()
    set(remote_dir "~/.cache/${ROOT_NAME}")
    if(DEFINED arg_WSL_DIR)
        set(remote_dir "${arg_WSL_DIR}")
        string(APPEND wsl_word " WSL_DIR=${arg_WSL_DIR}")
    endif()
    if(NOT remote_dir MATCHES "^(~|~/.*|/.*)$")
        fail("WSL_DIR must be an absolute path or start with ~/, not '${remote_dir}'")
    endif()

    set(stage "${ROOT_DIR}/build/wsl")
    pack_sources("${stage}" file_count)
    executable_files(executables)
    execute_process(
        COMMAND ${wsl} -e sh -c "${SYNC_SCRIPT}" sh "${remote_dir}" "${ROOT_DIR}" .wsl-source
            "set WSL_DIR to another directory" ${executables}
        INPUT_FILE "${stage}/sources.tar"
        OUTPUT_VARIABLE remote_dir
        RESULT_VARIABLE result
    )
    file(REMOVE "${stage}/sources.tar")
    if(NOT result EQUAL 0)
        # wsl.exe prints why it cannot start the distribution on its standard output.
        string(STRIP "${remote_dir}" wsl_message)
        string(REGEX REPLACE "[\r\n]+" " " wsl_message "${wsl_message}")
        if(NOT wsl_message STREQUAL "")
            set(wsl_message ": ${wsl_message}")
        endif()
        fail("WSL: copying the sources into ${distro_text} failed${wsl_message}")
    endif()
    count_text(files_text ${file_count} file files)
    say("WSL: ${files_text} copied to ${remote_dir} in ${distro_text}")
    # The shell reports a distribution without cmake with its own exit status, 127.
    set(start_cmake [=[command -v cmake >/dev/null 2>&1 || exit 127; exec cmake "$@"]=])
    execute_process(
        COMMAND ${wsl} --cd "${remote_dir}" -e sh -c "${start_cmake}" sh
            "-DBUILD_SCRIPT=${BUILD_SCRIPT} ${wsl_word}" "-DWSL_ORIGIN=${ROOT_DIR}"
            -P build.cmake -- ${forward_args}
        RESULT_VARIABLE result
    )
    if(result EQUAL 127)
        string(CONCAT text
            "${distro_text} has no cmake on its PATH; install cmake, ninja and a C compiler "
            "there, such as with its package manager"
        )
        fail("${text}")
    elseif(result EQUAL 1 AND NOT CMAKE_VERSION VERSION_LESS 3.29)
        # This script in the distribution printed the error already.
        cmake_language(EXIT 1)
    elseif(NOT result EQUAL 0)
        fail("the commands in ${distro_text} failed")
    endif()
endfunction()

function(print_cli_completions prefix)
    string(TOUPPER "${prefix}" prefix_upper)
    if(prefix_upper MATCHES "^([A-Z_]+)=")
        set(key "${CMAKE_MATCH_1}")
        if(NOT key IN_LIST VARIABLES)
            return()
        endif()
        if(key STREQUAL "TARGET")
            program_names(values)
        elseif(key STREQUAL "PROFILE")
            set(values ${config_words})
        elseif(key STREQUAL "DEBUGGER")
            set(values gdb lldb)
        elseif(key STREQUAL "QEMU_ACCEL")
            set(values tcg kvm hvf whpx)
        elseif(key STREQUAL "BARE_MODE")
            set(values kernel hypervisor)
        elseif(key STREQUAL "AS")
            set(values integrated external)
        elseif(key STREQUAL "LIBC")
            set(values glibc musl)
        elseif(key STREQUAL "CRT")
            set(values dynamic static)
        elseif(key STREQUAL "LTO")
            set(values on off)
        elseif(key MATCHES "^(QEMU_USER|QEMU_VIRT|QEMU_GRAPHICS)$")
            set(values on)
        else()
            return()
        endif()
        list(TRANSFORM values PREPEND "${key}=")
    else()
        set(values ${VARIABLES})
        list(TRANSFORM values APPEND "=")
        list(PREPEND values ${COMMANDS} ${PRESETS} -h --help)
    endif()
    set(matches "")
    foreach(value IN LISTS values)
        string(TOUPPER "${value}" value_upper)
        string(FIND "${value_upper}" "${prefix_upper}" start)
        if(start EQUAL 0)
            list(APPEND matches "${value}")
        endif()
    endforeach()
    if(matches)
        list(JOIN matches "\n" completions)
        echo_line("${completions}")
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

if(first LESS CMAKE_ARGC AND CMAKE_ARGV${first} STREQUAL "--completion-list")
    math(EXPR prefix_index "${first} + 1")
    print_cli_completions("${CMAKE_ARGV${prefix_index}}")
    return()
endif()

set(commands "")
set(forward_args "")
set(help_requested FALSE)
if(first LESS CMAKE_ARGC)
    foreach(i RANGE ${first} ${last})
        set(arg "${CMAKE_ARGV${i}}")
        string(TOLOWER "${arg}" word)
        set(key "")
        set(value "")
        if(word MATCHES "^(-h|--help|help)$")
            set(help_requested TRUE)
            list(APPEND forward_args "${arg}")
            continue()
        elseif(word STREQUAL "wsl")
            set(key WSL)
        elseif(word STREQUAL "container")
            set(key CONTAINER)
        elseif(arg MATCHES "^([A-Za-z_]+)=(.*)$")
            string(TOUPPER "${CMAKE_MATCH_1}" key)
            set(value "${CMAKE_MATCH_2}")
        endif()
        if(word IN_LIST COMMANDS)
            list(APPEND commands ${word})
        elseif(word IN_LIST PRESETS AND NOT DEFINED preset)
            set(preset "${word}")
        elseif(key IN_LIST VARIABLES AND NOT DEFINED arg_${key})
            if(value STREQUAL "" AND NOT key IN_LIST EMPTY_VARIABLES)
                fail("${key} needs a value; see '${help_hint}'")
            endif()
            set(arg_${key} "${value}")
        elseif(word IN_LIST PRESETS)
            fail("a second preset '${word}' after '${preset}'; name one preset")
        elseif(key IN_LIST VARIABLES)
            fail("${key} is given twice, as '${arg_${key}}' and as '${value}'")
        elseif(NOT key STREQUAL "")
            fail("unknown variable '${key}' in '${arg}'; see '${help_hint}'")
        elseif(word MATCHES "^[a-z0-9_]+-[a-z0-9_]+-[a-z0-9_]+$")
            fail("no preset named '${arg}'; '${help_hint}' lists the presets")
        else()
            fail("unknown argument '${arg}'; see '${help_hint}'")
        endif()
        if(NOT key MATCHES "^(WSL(_DIR)?|CONTAINER(_ARCH)?)$")
            list(APPEND forward_args "${arg}")
        endif()
    endforeach()
endif()
if(DEFINED arg_WSL AND DEFINED arg_CONTAINER)
    fail("WSL and CONTAINER exclude each other; give one of them")
endif()
# Help with WSL or CONTAINER describes the copy there, so the copy prints it: a run in WSL
# defines WSL_ORIGIN, a run in a container CONTAINER_ORIGIN, and its help is the page about it.
if(help_requested AND DEFINED arg_WSL)
    run_in_wsl()
    return()
elseif(help_requested AND DEFINED arg_CONTAINER)
    run_in_container()
    return()
elseif(help_requested AND DEFINED WSL_ORIGIN)
    echo_line("${wsl_usage}")
    return()
elseif(help_requested AND DEFINED CONTAINER_ORIGIN)
    echo_line("${container_usage}")
    return()
elseif(help_requested)
    echo_line("${usage}")
    return()
endif()
if(commands STREQUAL "")
    set(commands all)
endif()

set(profile debug)
if(DEFINED arg_PROFILE)
    string(TOLOWER "${arg_PROFILE}" profile)
    if(NOT profile IN_LIST config_words)
        fail("PROFILE takes debug, sanitize or release, not '${arg_PROFILE}'")
    endif()
endif()
list(FIND config_words "${profile}" profile_index)
if(profile_index EQUAL -1)
    message(FATAL_ERROR "internal error: profile '${profile}' has no matching configuration")
endif()
list(GET CONFIGS ${profile_index} profile_config)
# A sanitize build that the command line asks for stops when the toolchain cannot link the
# sanitizers; all and check, which include it on their own, skip it with a note instead.
set(sanitize_requested FALSE)
if("sanitize" IN_LIST commands OR profile STREQUAL "sanitize")
    set(sanitize_requested TRUE)
endif()
list(TRANSFORM commands REPLACE "^all$" "${ALL_${profile}}")

set(sanitize address,undefined)
if(DEFINED arg_SANITIZE)
    if(NOT arg_SANITIZE MATCHES "^[a-z0-9_-]+(,[a-z0-9_-]+)*$")
        fail("SANITIZE takes a list such as address,undefined, not '${arg_SANITIZE}'")
    endif()
    set(sanitize "${arg_SANITIZE}")
endif()

set(lto ON)
if(DEFINED arg_LTO)
    string(TOUPPER "${arg_LTO}" lto)
    if(NOT lto MATCHES "^(ON|OFF)$")
        fail("LTO takes on or off, not '${arg_LTO}'")
    endif()
endif()

set(crt dynamic)
if(DEFINED arg_CRT)
    string(TOLOWER "${arg_CRT}" crt)
    if(NOT DEFINED CRT_${crt})
        fail("CRT takes dynamic or static, not '${arg_CRT}'")
    endif()
endif()

if(DEFINED arg_JOBS AND NOT arg_JOBS MATCHES "^[1-9][0-9]*$")
    fail("JOBS takes a positive number, not '${arg_JOBS}'")
endif()

if(DEFINED arg_TARGET)
    program_names(programs)
    if(NOT arg_TARGET IN_LIST programs)
        fail("no program named '${arg_TARGET}'; '${BUILD_SCRIPT} list' prints the <dir>/<name>s")
    endif()
    string(REPLACE "/" "_" target_name "${arg_TARGET}")
endif()
foreach(command IN ITEMS run debugger)
    if(command IN_LIST commands AND NOT DEFINED arg_TARGET)
        fail("${command} needs TARGET=<dir>/<name>; '${BUILD_SCRIPT} list' prints them")
    endif()
endforeach()

if(DEFINED arg_WSL_DIR AND NOT DEFINED arg_WSL)
    fail("WSL_DIR needs WSL; see '${help_hint}'")
endif()
if(DEFINED arg_CONTAINER_ARCH AND NOT DEFINED arg_CONTAINER)
    fail("CONTAINER_ARCH needs CONTAINER; see '${help_hint}'")
endif()
if(DEFINED arg_WSL)
    run_in_wsl()
    return()
endif()
if(DEFINED arg_CONTAINER)
    run_in_container()
    return()
endif()

if(DEFINED arg_SYSROOT)
    set(sysroot "${arg_SYSROOT}")
    set(ENV{SYSROOT} "${sysroot}")
endif()
if(NOT "$ENV{SYSROOT}" STREQUAL "" AND NOT IS_DIRECTORY "$ENV{SYSROOT}")
    fail("SYSROOT '$ENV{SYSROOT}' is not an existing directory")
endif()
if(DEFINED arg_CC)
    set(override_cc "${arg_CC}")
endif()
if(DEFINED arg_LD)
    set(override_ld "${arg_LD}")
endif()

set(preset_given TRUE)
if(NOT DEFINED preset)
    set(preset_given FALSE)
    set(requests_build ${commands})
    list(FILTER requests_build INCLUDE REGEX "^(debug|sanitize|release|check|run|debugger|index|compdb|info|disasm|unused|tidy|clangd-check|bare-build|doctor)$")
    if(requests_build)
        select_default_preset(preset)
        if(preset_ERROR)
            fail("default target on ${host_arch}-${host_os_lower}: ${preset_ERROR}")
        endif()
        set(selected_compiler "${preset_COMPILER}")
        set(selected_preset "${preset}")
        if(DEFINED arg_CC OR DEFINED arg_TRIPLE)
            set(preset_given TRUE)
        endif()
        set(override_cc "${selected_compiler}")
        say("target: ${preset} (${selected_compiler})")
    else()
        set(candidates ${PRESETS})
        list(FILTER candidates INCLUDE REGEX "^${host_arch}-${host_os_lower}-")
        if(NOT candidates AND ("qemu-system" IN_LIST commands OR "bare-run" IN_LIST commands))
            fail("no native preset exists for ${host_arch}-${host_os_lower}. Name the guest preset")
        endif()
        if(NOT candidates)
            set(candidates ${PRESETS})
        endif()
        list(GET candidates 0 preset)
    endif()
endif()
if(NOT preset IN_LIST PRESETS)
    fail("no preset '${preset}'; see '${help_hint}'")
endif()
string(REGEX MATCH "^([a-z0-9_]+)-([a-z0-9_]+)-([a-z0-9_]+)$" preset_parts "${preset}")
if(NOT preset_parts)
    message(FATAL_ERROR "internal error: preset '${preset}' does not match <arch>-<os>-<cc>")
endif()
set(preset_arch "${CMAKE_MATCH_1}")
set(preset_os "${CMAKE_MATCH_2}")
set(preset_cc "${CMAKE_MATCH_3}")
if(DEFINED arg_RUNNER)
    if(NOT ("run" IN_LIST commands OR "check" IN_LIST commands OR "doctor" IN_LIST commands))
        fail("RUNNER needs run, check, or doctor")
    endif()
    if(DEFINED arg_QEMU_USER)
        fail("choose RUNNER or QEMU_USER for program execution")
    endif()
endif()
if(DEFINED arg_QEMU_USER)
    if(NOT arg_QEMU_USER STREQUAL "on")
        fail("QEMU_USER takes on, got '${arg_QEMU_USER}'")
    endif()
    if(NOT ("run" IN_LIST commands OR "check" IN_LIST commands OR "debugger" IN_LIST commands
           OR "doctor" IN_LIST commands))
        fail("QEMU_USER needs run, check, debugger, or doctor")
    endif()
endif()
if(DEFINED arg_GDB_SOCKET)
    if(NOT "debugger" IN_LIST commands OR DEFINED arg_DEBUGGER)
        fail("use GDB_SOCKET with debugger and choose the client in a second terminal")
    endif()
endif()
if((DEFINED arg_QEMU_USER OR DEFINED arg_GDB_SOCKET)
   AND NOT (preset_os STREQUAL "linux" AND host_os_lower STREQUAL "linux"))
    fail("QEMU user-mode options require a Linux host and a Linux preset")
endif()
if(DEFINED arg_QEMU_SYSROOT)
    if(NOT preset_os STREQUAL "linux")
        fail("QEMU_SYSROOT requires a Linux preset")
    endif()
    get_filename_component(qemu_sysroot "${arg_QEMU_SYSROOT}" ABSOLUTE BASE_DIR "${ROOT_DIR}")
    if(NOT IS_DIRECTORY "${qemu_sysroot}")
        fail("QEMU_SYSROOT '${qemu_sysroot}' is not an existing directory")
    endif()
endif()
# The environment of sanitize programs that check and run start. Windows has no LeakSanitizer,
# and AddressSanitizer there stops at detect_leaks.
set(sanitizer_options UBSAN_OPTIONS print_stacktrace=1)
if(NOT preset_os STREQUAL "windows")
    list(APPEND sanitizer_options ASAN_OPTIONS detect_leaks=1)
endif()
foreach(variable IN LISTS WINDOWS_VARIABLES)
    if(DEFINED arg_${variable} AND NOT preset_os STREQUAL "windows")
        fail("${variable} applies to windows presets, not to ${preset}")
    endif()
endforeach()
# clang takes the VC tools and the Windows SDK from a windows sysroot and ignores the options
# that name them one by one; it reads the VC tools version only with a sysroot.
if(preset_os STREQUAL "windows")
    if(NOT "$ENV{SYSROOT}" STREQUAL "" AND (DEFINED arg_VCTOOLS OR DEFINED arg_WINSDK))
        string(CONCAT text
            "SYSROOT names the VC tools and the Windows SDK, so it excludes VCTOOLS and WINSDK; "
            "pick versions under it with VCTOOLS_VERSION and WINSDK_VERSION"
        )
        fail("${text}")
    endif()
    if(DEFINED arg_VCTOOLS_VERSION AND "$ENV{SYSROOT}" STREQUAL "")
        string(CONCAT text
            "VCTOOLS_VERSION picks a version under SYSROOT; without SYSROOT, name the "
            "directory with VCTOOLS=<dir>"
        )
        fail("${text}")
    endif()
endif()
if(DEFINED arg_TRIPLE AND NOT preset_cc STREQUAL "clang")
    fail("TRIPLE applies to clang presets; ${preset} names its target by CC")
endif()
if(DEFINED sysroot OR DEFINED override_cc OR DEFINED override_ld)
    preset_problem(${preset} PRESET_PROBLEM_${preset})
    list(REMOVE_ITEM PRESETS_AVAILABLE ${preset})
    if(PRESET_PROBLEM_${preset} STREQUAL "")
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
        fail("${binary_dir_rel} has no compile_commands.json; the generator of ${preset} has none")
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
        fail("${binary_dir_rel}/compile_commands.json has no ${profile} entries")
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

# The value of a cache entry of the configured tree. file(STRINGS) escapes the semicolons of a
# list value as \;, and the replacement turns the value back into a list.
function(cache_entry out name)
    file(STRINGS "${binary_dir}/CMakeCache.txt" line REGEX "^${name}:[A-Z]+=")
    string(REGEX REPLACE "^${name}:[A-Z]+=" "" value "${line}")
    string(REPLACE "\\;" ";" value "${value}")
    set(${out} "${value}" PARENT_SCOPE)
endfunction()

# Reads the runner that the configure chose for the programs of this build, as
# cmake/runner.cmake describes it, into run_kind, run_command, run_sysroot and run_reason.
macro(load_runner)
    cache_entry(run_kind RUN_KIND)
    cache_entry(run_command RUN_COMMAND)
    cache_entry(run_sysroot RUN_SYSROOT)
    cache_entry(run_reason RUN_REASON)
endmacro()

function(analysis_program out name)
    preset_value(${preset} binary_dir binaryDir)
    string(REPLACE "\${sourceDir}" "${ROOT_DIR}" binary_dir "${binary_dir}")
    string(REPLACE "\${presetName}" "${preset}" binary_dir "${binary_dir}")
    cmake_path(ABSOLUTE_PATH binary_dir BASE_DIRECTORY "${ROOT_DIR}" NORMALIZE)
    set(compiler "")
    if(EXISTS "${binary_dir}/CMakeCache.txt")
        cache_entry(compiler CMAKE_C_COMPILER)
    endif()
    if(compiler STREQUAL "")
        preset_requirements(${preset} need)
        set(compiler "${need_COMPILER}")
    endif()
    family_program(tool "${compiler}" "${preset_cc}" "${name}")
    set(${out} "${tool}" PARENT_SCOPE)
    set(${out}_NAME "${tool_NAME}" PARENT_SCOPE)
endfunction()

# A path in a flag string, quoted when it holds a space.
function(flag_path out path)
    file(TO_CMAKE_PATH "${path}" path)
    if(path MATCHES "[ \t]")
        set(path "\"${path}\"")
    endif()
    set(${out} "${path}" PARENT_SCOPE)
endfunction()

# The -D arguments of a configure: the variables of the command line over the values of the
# preset. Each argument goes to every configure, so a variable that a later command line omits
# returns to the value of the preset.
function(configure_definitions out)
    set(require_lto OFF)
    if(DEFINED arg_LTO AND lto)
        set(require_lto ON)
    endif()
    set(definitions "-DSANITIZE=${sanitize}" "-DENABLE_LTO=${lto}" "-DPROJECT_REQUIRE_LTO=${require_lto}")
    string(REPLACE ";" "\\;" runner_spec "${arg_RUNNER}")
    list(APPEND definitions
        "-DPROJECT_RUNNER=${runner_spec}"
        "-DPROJECT_QEMU_USER=${arg_QEMU_USER}"
        "-DPROJECT_QEMU_SYSROOT=${qemu_sysroot}"
    )

    # The configure finds the compiler that the preset names (cmake/toolchain.cmake). A compiler
    # that CC= names, or that the selection of the default preset found, goes to it as
    # PROJECT_CC, which it uses as it is.
    set(compiler "")
    if(DEFINED arg_CC)
        set(compiler "${arg_CC}")
    elseif(DEFINED selected_compiler)
        set(compiler "${selected_compiler}")
    endif()
    list(APPEND definitions "-DPROJECT_CC=${compiler}")
    if(DEFINED selected_compiler AND NOT DEFINED arg_TRIPLE AND NOT preset_os STREQUAL "windows")
        list(APPEND definitions "-DCMAKE_C_COMPILER_TARGET=")
    elseif(DEFINED arg_TRIPLE)
        list(APPEND definitions "-DCMAKE_C_COMPILER_TARGET=${arg_TRIPLE}")
        # A project with assembly sources names the target of its ASM compiler in the presets;
        # a C-only project does not, and CMake warns about a variable that it never reads.
        preset_value(${preset} asm_target cacheVariables CMAKE_ASM_COMPILER_TARGET)
        if(NOT asm_target STREQUAL "")
            list(APPEND definitions "-DCMAKE_ASM_COMPILER_TARGET=${arg_TRIPLE}")
        endif()
    endif()

    preset_value(${preset} c_flags cacheVariables CMAKE_C_FLAGS)
    preset_value(${preset} link_flags cacheVariables CMAKE_EXE_LINKER_FLAGS)
    set(target_sysroot "")
    if(DEFINED sysroot)
        set(target_sysroot "${sysroot}")
    elseif(NOT "$ENV{SYSROOT}" STREQUAL "")
        set(target_sysroot "$ENV{SYSROOT}")
    endif()
    if(NOT target_sysroot STREQUAL "" AND NOT IS_DIRECTORY "${target_sysroot}")
        fail("SYSROOT '${target_sysroot}' is not an existing directory")
    endif()
    if(preset_os STREQUAL "windows")
        # Without these options, clang finds the VC tools and the Windows SDK by itself.
        set(windows_options
            target_sysroot -Xmicrosoft-windows-sys-root
            arg_VCTOOLS -Xmicrosoft-visualc-tools-root
            arg_VCTOOLS_VERSION -Xmicrosoft-visualc-tools-version
            arg_WINSDK -Xmicrosoft-windows-sdk-root
            arg_WINSDK_VERSION -Xmicrosoft-windows-sdk-version
        )
        while(windows_options)
            list(POP_FRONT windows_options variable option)
            if(NOT "${${variable}}" STREQUAL "")
                flag_path(value "${${variable}}")
                string(APPEND c_flags " ${option} ${value}")
            endif()
        endwhile()
        list(APPEND definitions "-DCMAKE_MSVC_RUNTIME_LIBRARY=${CRT_${crt}}")
    elseif(NOT target_sysroot STREQUAL "")
        list(APPEND definitions "-DCMAKE_SYSROOT=${target_sysroot}")
    endif()

    if(DEFINED arg_LD)
        flag_path(linker "${arg_LD}")
        string(REGEX REPLACE "(^| )-fuse-ld=[^ ]*" "" link_flags "${link_flags}")
        string(APPEND link_flags " -fuse-ld=${linker}")
    endif()
    if(DEFINED arg_CFLAGS)
        string(APPEND c_flags " ${arg_CFLAGS}")
    endif()
    if(DEFINED arg_LDFLAGS)
        string(APPEND link_flags " ${arg_LDFLAGS}")
    endif()
    string(STRIP "${c_flags}" c_flags)
    string(STRIP "${link_flags}" link_flags)
    list(APPEND definitions
        "-DCMAKE_C_FLAGS=${c_flags}"
        "-DCMAKE_EXE_LINKER_FLAGS=${link_flags}"
    )
    set(${out} "${definitions}" PARENT_SCOPE)
endfunction()

set(configured FALSE)
macro(configure_preset)
    if(NOT configured)
        # Try the requested configure even when the availability summary lists a missing tool.
        set(unsupported "")
        if(NOT preset IN_LIST PRESETS_AVAILABLE)
            set(unsupported "${PRESET_PROBLEM_${preset}}")
            say("${preset}: ${unsupported}")
        endif()
        preset_binary_dir(binary_dir ${preset})
        cmake_path(IS_PREFIX binary_dir "${ROOT_DIR}" NORMALIZE contains_root)
        if(binary_dir MATCHES "\\$[a-z]*{" OR contains_root)
            fail("preset '${preset}' has an unusable binaryDir '${binary_dir}'")
        endif()
        file(RELATIVE_PATH binary_dir_rel "${ROOT_DIR}" "${binary_dir}")
        preset_environment(${preset})
        preset_value(${preset} generator generator)
        set(verbose "")
        if(generator MATCHES "^Ninja")
            set(verbose -- -v)
        endif()
        configure_definitions(configure_args)
        # The record of the arguments of the last configure by this script. A cache newer than
        # the record means that another tool, such as Visual Studio, configured the tree since.
        set(record "${binary_dir}/build-driver.args")
        list(JOIN configure_args "\n" record_text)
        set(recorded_text "")
        if(EXISTS "${record}")
            file(READ "${record}" recorded_text)
        endif()
        if(
            NOT recorded_text STREQUAL record_text
            OR NOT EXISTS "${binary_dir}/CMakeFiles/cmake.check_cache"
            OR "${binary_dir}/CMakeCache.txt" IS_NEWER_THAN "${record}"
            OR "${ROOT_DIR}/CMakePresets.json" IS_NEWER_THAN "${binary_dir}/CMakeCache.txt"
            OR "${ROOT_DIR}/CMakeLists.txt" IS_NEWER_THAN "${binary_dir}/CMakeCache.txt"
        )
            file(REMOVE "${record}")
            execute_process(
                COMMAND "${CMAKE_COMMAND}" --preset ${preset} ${configure_args}
                    --log-level=NOTICE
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
                failure_cause(cause "${configure_log}")
                if(NOT unsupported STREQUAL "")
                    string(CONCAT text
                        "${preset} is not supported here: ${unsupported}${cause}\n"
                        "=> '${BUILD_SCRIPT} doctor ${preset}' names what this host lacks"
                    )
                    fail("${text}")
                endif()
                fail("configuring ${preset} failed${cause}")
            endif()
            file(WRITE "${record}" "${record_text}")
        endif()
        cache_entry(sanitize_ok SANITIZE_OK)
        if(DEFINED arg_TARGET)
            cache_entry(skipped SKIPPED_PROGRAMS)
            foreach(entry IN LISTS skipped)
                string(FIND "${entry}" "${arg_TARGET}: " position)
                if(position EQUAL 0)
                    string(REPLACE "${arg_TARGET}: " "" reason "${entry}")
                    fail("${preset} does not build ${arg_TARGET}: it ${reason}")
                endif()
            endforeach()
        endif()
        set(configured TRUE)
    endif()
endmacro()

macro(build_config config word)
    set(build_options --parallel ${arg_JOBS})
    if(DEFINED target_name)
        list(APPEND build_options --target ${target_name} program_manifest)
    endif()
    # The output goes to the terminal as it comes, and the copy names the cause of a failure.
    execute_process(
        COMMAND "${CMAKE_COMMAND}" --build "${binary_dir}" --config ${config} ${build_options}
            ${verbose}
        OUTPUT_VARIABLE build_log
        ERROR_VARIABLE build_log
        ECHO_OUTPUT_VARIABLE
        ECHO_ERROR_VARIABLE
        RESULT_VARIABLE result
    )
    if(NOT result EQUAL 0)
        failure_cause(cause "${build_log}")
        fail("building ${preset} (${word}) failed${cause}")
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
            if(NOT sanitize_ok AND sanitize_requested)
                fail("${preset} cannot link -fsanitize=${sanitize}, so it has no sanitize build")
            elseif(NOT sanitize_ok)
                say("${label}: skipped, ${preset} cannot link -fsanitize=${sanitize}")
                continue()
            endif()
        endif()
        build_config(${config} ${command})
        file(GLOB_RECURSE programs
            LIST_DIRECTORIES false
            "${ROOT_DIR}/bin/${preset}/${command}/*"
        )
        list(FILTER programs EXCLUDE REGEX "${NOT_PROGRAMS}")
        list(LENGTH programs program_count)
        count_text(programs_text ${program_count} program programs)
        say("${label}: ${programs_text} in bin/${preset}/${command}/")
    elseif(command STREQUAL "index" OR command STREQUAL "compdb")
        configure_preset()
        # One preset of each other architecture of this OS, clang first, adds the compile
        # commands of the sources that only that architecture builds.
        set(index_arches "")
        foreach(name IN LISTS PRESETS)
            string(REGEX MATCH "^[a-z0-9_]+" name_arch "${name}")
            list(APPEND index_arches "${name_arch}")
        endforeach()
        list(REMOVE_DUPLICATES index_arches)
        foreach(arch_prefix IN LISTS index_arches)
            set(cross_chosen "")
            foreach(cc_suffix clang gcc)
                set(cand "${arch_prefix}-${host_os_lower}-${cc_suffix}")
                if(cand IN_LIST PRESETS_AVAILABLE AND NOT cand STREQUAL preset)
                    set(cross_chosen "${cand}")
                    break()
                endif()
            endforeach()
            if(cross_chosen)
                preset_binary_dir(cross_bin ${cross_chosen})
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
                preset_binary_dir(extra_dir ${p})
                list(APPEND extra_compdbs "${extra_dir}/compile_commands.json")
            endif()
        endforeach()
        foreach(p IN LISTS PRESETS_AVAILABLE)
            if(NOT p MATCHES "-clang$" AND NOT p STREQUAL preset)
                preset_binary_dir(extra_dir ${p})
                list(APPEND extra_compdbs "${extra_dir}/compile_commands.json")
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
        find_compiler_program(clang_tool clang)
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
            set(kept_words "")
            set(take_next FALSE)
            foreach(word IN LISTS words)
                if(take_next)
                    list(APPEND kept_words "${word}")
                    set(take_next FALSE)
                    continue()
                endif()
                if(word MATCHES "^-std=(c|gnu)([0-9]+)$")
                    set(cppcheck_standard "--std=c${CMAKE_MATCH_2}")
                endif()
                if(word STREQUAL "-isystem" OR word STREQUAL "-I"
                   OR word MATCHES "^-Xmicrosoft-")
                    list(APPEND kept_words "${word}")
                    set(take_next TRUE)
                elseif(word MATCHES "^(--target=|-march=|-mabi=|--sysroot=|-std=|-D|-U|-I|-isystem)")
                    list(APPEND kept_words "${word}")
                endif()
            endforeach()
            set(words "${kept_words}")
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
        find_llvm_tool(clang_format_tool clang-format)
        if(NOT clang_format_tool)
            fail("${command}: clang-format not found")
        endif()
        # An older clang-format stops at an option of .clang-format that it does not know, and
        # would report every file as unformatted.
        execute_process(
            COMMAND "${clang_format_tool}" --dump-config
            WORKING_DIRECTORY "${ROOT_DIR}"
            OUTPUT_QUIET
            ERROR_VARIABLE style_error
            RESULT_VARIABLE style_result
        )
        if(NOT style_result EQUAL 0)
            string(REGEX MATCH "[^\n]*error:[^\n]*" style_error "${style_error}")
            string(CONCAT text
                "${command}: ${clang_format_tool} cannot read .clang-format (${style_error}); "
                "put a clang-format that knows its options on PATH"
            )
            fail("${text}")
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
                fail("clang-format failed with exit status ${status}")
            endif()
            say("format: ${files_text} formatted in place")
        else()
            execute_process(
                COMMAND "${clang_format_tool}" --dry-run --Werror ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                fail("format-check: clang-format would change the files listed above")
            endif()
            say("format-check: ${files_text} already formatted")
        endif()
    elseif(command STREQUAL "run" OR command STREQUAL "debugger")
        configure_preset()
        if(profile STREQUAL "sanitize" AND NOT sanitize_ok)
            fail("${command}: ${preset} cannot link -fsanitize=${sanitize}")
        endif()
        build_config(${profile_config} ${profile})
        load_runner()
        set(program_rel "bin/${preset}/${profile}/${arg_TARGET}")
        if(preset_os STREQUAL "windows")
            string(APPEND program_rel ".exe")
        endif()
        set(program "${ROOT_DIR}/${program_rel}")
        if(NOT EXISTS "${program}")
            string(CONCAT text
                "${command}: ${preset} does not build ${arg_TARGET}; "
                "its configure lists the reason in a 'source skipped' line"
            )
            fail("${text}")
        endif()
        separate_arguments(program_args NATIVE_COMMAND "${arg_ARGS}")
        if(profile STREQUAL "sanitize")
            set_symbolizer_environment()
            set(options ${sanitizer_options})
            while(options)
                list(POP_FRONT options name value)
                if(NOT DEFINED ENV{${name}})
                    set(ENV{${name}} "${value}")
                endif()
            endwhile()
        endif()
        if(command STREQUAL "run")
            runner_prefix(prefix)
            if(prefix)
                list(JOIN prefix " " runner_text)
                say("run: using ${runner_text}")
            endif()
            say("run: ${program_rel} ${arg_ARGS}")
            execute_process(
                COMMAND ${prefix} "${program}" ${program_args}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                exit_text(how "${status}")
                if(how_SIGNAL)
                    print_backtrace(run "${ROOT_DIR}" "${program}" ${program_args})
                endif()
                fail("run: ${program_rel} ${how}")
            endif()
            say("run: ${program_rel} exited with 0")
        else()
            start_debugger("${program}" ${program_args})
        endif()
    elseif(command STREQUAL "doctor")
        doctor_command()
    elseif(command STREQUAL "list")
        program_names(programs)
        foreach(program IN LISTS programs)
            echo_line("${program}")
        endforeach()
    elseif(command STREQUAL "check-column-limit")
        index_sources(sources)
        find_python(python_tool)
        find_llvm_tool(clang_format_tool clang-format)
        if(NOT python_tool)
            say("check-column-limit: skipped, python3 not found")
        elseif(NOT clang_format_tool)
            say("check-column-limit: skipped, clang-format not found")
        else()
            execute_process(
                COMMAND ${python_tool} -I "${ROOT_DIR}/scripts/check-column-limit.py"
                    ${COLUMN_LIMIT} "${clang_format_tool}" ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                fail("check-column-limit failed with exit status ${status}")
            endif()
        endif()
    elseif(command STREQUAL "check-asm")
        index_sources(sources)
        find_python(python_tool)
        if(NOT python_tool)
            say("check-asm: skipped, python3 not found")
        else()
            execute_process(
                COMMAND ${python_tool} -I "${ROOT_DIR}/scripts/check-asm.py" ${sources}
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                fail("check-asm failed with exit status ${status}")
            endif()
        endif()
    elseif(command STREQUAL "check-agents")
        set(agent_files AGENTS.md CLAUDE.md GEMINI.md)
        set(ref_hash "")
        set(ref_name "")
        foreach(agent_file IN LISTS agent_files)
            set(full_path "${ROOT_DIR}/${agent_file}")
            if(NOT EXISTS "${full_path}")
                fail("check-agents: missing ${agent_file}")
            endif()
            if(IS_SYMLINK "${full_path}")
                fail("check-agents: ${agent_file} must be a regular file, not a symlink")
            endif()
            file(SHA256 "${full_path}" file_hash)
            if(ref_hash STREQUAL "")
                set(ref_hash "${file_hash}")
                set(ref_name "${agent_file}")
            elseif(NOT file_hash STREQUAL ref_hash)
                fail("check-agents: ${agent_file} differs from ${ref_name}")
            endif()
        endforeach()
        say("check-agents: AGENTS.md, CLAUDE.md, and GEMINI.md are identical regular files")
    elseif(command STREQUAL "audit")
        find_python(python_tool)
        if(NOT python_tool)
            say("audit: skipped, python3 not found")
        elseif(NOT EXISTS "${ROOT_DIR}/scripts/audit-binaries.py")
            say("audit: skipped, this project has no scripts/audit-binaries.py")
        else()
            execute_process(
                COMMAND ${python_tool} -I "${ROOT_DIR}/scripts/audit-binaries.py"
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                fail("audit failed with exit status ${status}")
            endif()
        endif()
    elseif(command STREQUAL "info")
        configure_preset()
        find_python(python_tool)
        if(python_tool AND EXISTS "${ROOT_DIR}/scripts/target-info.py")
            execute_process(
                COMMAND ${python_tool} -I "${ROOT_DIR}/scripts/target-info.py"
                    "${binary_dir}" "${profile}"
                WORKING_DIRECTORY "${ROOT_DIR}"
                RESULT_VARIABLE status
            )
            if(NOT status EQUAL 0)
                fail("info failed with exit status ${status}")
            endif()
        else()
            say("info: target=${preset}, build=${binary_dir_rel}, profile=${profile}")
        endif()
    elseif(command STREQUAL "disasm")
        configure_preset()
        build_config(${profile_config} ${profile})
        analysis_program(objdump_tool objdump)
        if(NOT objdump_tool)
            fail("disasm: ${objdump_tool_NAME} is required for ${preset}")
        else()
            say("disasm: using ${objdump_tool}")
            file(GLOB_RECURSE programs
                LIST_DIRECTORIES false
                "${ROOT_DIR}/bin/${preset}/${profile}/*"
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
            say("disasm: ${disasm_text} written in bin/${preset}/${profile}/ (*.disasm)")
        endif()
    elseif(command STREQUAL "check")
        configure_preset()
        get_filename_component(cmake_bin_dir "${CMAKE_COMMAND}" DIRECTORY)
        set(test_options "")
        if(DEFINED target_name)
            list(APPEND test_options -R "^${target_name}$")
        endif()
        if(DEFINED arg_JOBS)
            list(APPEND test_options --parallel ${arg_JOBS})
        endif()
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
                    ${test_options}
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
            set_symbolizer_environment()
            set(options ${sanitizer_options})
            while(options)
                list(POP_FRONT options name value)
                set(ENV{${name}} "${value}")
            endwhile()
            execute_process(
                COMMAND "${cmake_bin_dir}/ctest" --test-dir "${binary_dir}" -C ${config}
                    --output-on-failure ${test_options}
                RESULT_VARIABLE result
            )
            if(NOT result EQUAL 0)
                load_runner()
                explain_test_failures(failures ${config} "check (${word})")
                if(failures STREQUAL "")
                    fail("tests of ${preset} (${word}) failed")
                endif()
                fail("tests of ${preset} (${word}) failed: ${failures}")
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
            find_llvm_tool(tidy_tool clang-tidy)
            if(NOT tidy_tool)
                fail("tidy: clang-tidy not found")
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
                fail("tidy: clang-tidy reported the errors above")
            endif()
            say("tidy: no errors")
        else()
            find_llvm_tool(clangd_tool clangd)
            if(NOT clangd_tool)
                fail("clangd-check: clangd not found")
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
                fail("clangd-check: clangd reported the ${errors} errors above")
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
        message(FATAL_ERROR "internal error: unhandled command '${command}'")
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
        file(GLOB_RECURSE leftovers "${ROOT_DIR}/bin/${preset}/${word}/*")
        if(leftovers STREQUAL "" AND IS_DIRECTORY "${ROOT_DIR}/bin/${preset}/${word}")
            file(REMOVE_RECURSE "${ROOT_DIR}/bin/${preset}/${word}")
        endif()
    endforeach()
endif()
