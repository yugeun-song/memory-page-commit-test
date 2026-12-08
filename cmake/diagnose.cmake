# The causes of failures that build.cmake reports: the first error lines of a failed configure
# or build, how a program ended, and how each failed test ended.

# The most error lines that the cause of a failed configure or build names.
set(CAUSE_LINE_LIMIT 5)
# How long a failed test may take when check runs it again to see how it ends.
set(TEST_RERUN_SECONDS 60)

# The texts that CMake gives the result of a child process that a signal ended, and the signal
# of each text. CMake names other signals SIG<name>.
set(SIGNAL_DESCRIPTIONS
    "Segmentation fault" SEGV
    "Bus error" BUS
    "Floating-point exception" FPE
    "Illegal instruction" ILL
    "User interrupt" INT
    "Subprocess aborted" ABRT
    "Child aborted" ABRT
    "Subprocess killed" KILL
    "Subprocess terminated" TERM
)
# The texts that CMake gives the result of a Windows program that an exception ended, such as
# "Access violation" for STATUS_ACCESS_VIOLATION.
string(CONCAT WINDOWS_EXCEPTIONS
    "^(Access violation|Datatype misalignment|In-page error|Invalid handle|"
    "Noncontinuable exception|Invalid disposition|Array bounds exceeded|Stack overflow|"
    "Illegal instruction|Privileged instruction|Integer divide-by-zero|Integer overflow|"
    "Floating-point [a-z -]+)$"
)

# Appends <text> to the list named <list_name> when it names an error. Lines that only repeat
# an earlier error, such as "collect2: error: ld returned 1 exit status", stay out.
function(append_cause list_name text)
    set(found "${${list_name}}")
    if(text MATCHES "error: (ld returned|linker command failed)|treated as errors")
        return()
    elseif(text MATCHES "(^|[: ])(fatal )?error: |^ninja: error: ")
        list(APPEND found "${text}")
    elseif(text MATCHES "undefined reference to |multiple definition of |cannot find -l")
        list(APPEND found "${text}")
    elseif(text MATCHES "^>>> referenced by " AND found)
        # lld names the file and line of an undefined symbol on the next line.
        list(POP_BACK found last)
        list(APPEND found "${last} ${text}")
    else()
        return()
    endif()
    set(${list_name} "${found}" PARENT_SCOPE)
endfunction()

# Sets <out> to the text that starts with "\n=> cause:" and names the first error lines of
# <log>: compiler and linker errors with their file and line, missing headers and libraries,
# and CMake errors with their file and line.
function(failure_cause out log)
    # A semicolon would split a line of the list below, and a lone square bracket would join
    # the lines up to the next one, so control characters stand for them.
    string(ASCII 31 semicolon)
    string(ASCII 28 open_bracket)
    string(ASCII 29 close_bracket)
    string(REPLACE ";" "${semicolon}" log "${log}")
    string(REPLACE "[" "${open_bracket}" log "${log}")
    string(REPLACE "]" "${close_bracket}" log "${log}")
    string(REPLACE "${ROOT_DIR}/" "" log "${log}")
    string(REPLACE "\n" ";" lines "${log}")
    # CMake prints an error as "CMake Error at <file>:<line> (<command>):" and then the message,
    # indented and wrapped, in paragraphs that empty lines separate. The first paragraph says
    # what is wrong; the others may quote the output of a tool, such as a compiler.
    set(causes "")
    set(error_at "")
    set(paragraphs 0)
    set(paragraph "")
    foreach(line IN LISTS lines)
        string(STRIP "${line}" text)
        if(NOT error_at STREQUAL "" AND line MATCHES "^  ")
            string(APPEND paragraph " ${text}")
            continue()
        endif()
        if(NOT paragraph STREQUAL "")
            string(STRIP "${paragraph}" paragraph)
            if(paragraphs EQUAL 0)
                list(APPEND causes "${error_at}: ${paragraph}")
            else()
                append_cause(causes "${paragraph}")
            endif()
            math(EXPR paragraphs "${paragraphs} + 1")
            set(paragraph "")
        endif()
        if(text STREQUAL "")
            continue()
        endif()
        # A line that is not indented ends the message.
        set(error_at "")
        # The place ends with a line number, then " (<command>):" or, for a parse error, ":".
        if(line MATCHES "^CMake Error (at|in) ([^ ]+[0-9])( \\(|:$)")
            set(error_at "${CMAKE_MATCH_2}")
            set(paragraphs 0)
        elseif(line MATCHES "^CMake Error: ")
            list(APPEND causes "${text}")
        else()
            append_cause(causes "${text}")
        endif()
    endforeach()
    if(NOT paragraph STREQUAL "")
        string(STRIP "${paragraph}" paragraph)
        if(paragraphs EQUAL 0)
            list(APPEND causes "${error_at}: ${paragraph}")
        else()
            append_cause(causes "${paragraph}")
        endif()
    endif()
    list(REMOVE_DUPLICATES causes)
    list(LENGTH causes count)
    if(count EQUAL 0)
        set(${out} "\n=> cause: no error line recognized; the output above shows the failure"
            PARENT_SCOPE
        )
        return()
    endif()
    set(block "\n=> cause:")
    set(shown 0)
    foreach(cause IN LISTS causes)
        if(shown EQUAL CAUSE_LINE_LIMIT)
            math(EXPR rest "${count} - ${shown}")
            string(APPEND block "\n   and ${rest} more error lines above")
            break()
        endif()
        string(APPEND block "\n   ${cause}")
        math(EXPR shown "${shown} + 1")
    endforeach()
    string(REPLACE "${semicolon}" ";" block "${block}")
    string(REPLACE "${open_bracket}" "[" block "${block}")
    string(REPLACE "${close_bracket}" "]" block "${block}")
    set(${out} "${block}" PARENT_SCOPE)
endfunction()

# Asks the shell for the name of each signal number until it finds <name> ($1). POSIX defines
# "kill -l <number>"; some shells, such as dash, do not take a name there.
set(SIGNAL_NUMBER_SCRIPT [=[
n=1
while name=$(kill -l "$n" 2>/dev/null); do
    if [ "$name" = "$1" ]; then
        echo "$n"
        exit 0
    fi
    n=$((n + 1))
done
exit 1
]=])

# The sanitizer runtime of clang prints a report with bare addresses unless it finds
# llvm-symbolizer, which turns them into functions and source lines. The runtime looks on PATH
# only, so these variables also name the symbolizer next to the compiler of the build, such as
# /usr/lib/llvm-<version>/bin/llvm-symbolizer on Debian. Windows keeps its own symbolizer.
function(set_symbolizer_environment)
    if(preset_os STREQUAL "windows")
        return()
    endif()
    find_program(symbolizer llvm-symbolizer NO_CACHE)
    if(NOT symbolizer)
        cache_entry(compiler CMAKE_C_COMPILER)
        execute_process(
            COMMAND "${compiler}" -print-prog-name=llvm-symbolizer
            OUTPUT_VARIABLE candidate
            OUTPUT_STRIP_TRAILING_WHITESPACE
            ERROR_QUIET
        )
        if(IS_ABSOLUTE "${candidate}" AND EXISTS "${candidate}")
            set(symbolizer "${candidate}")
        endif()
    endif()
    if(NOT symbolizer)
        return()
    endif()
    foreach(name IN ITEMS ASAN_SYMBOLIZER_PATH UBSAN_SYMBOLIZER_PATH)
        if(NOT DEFINED ENV{${name}})
            set(ENV{${name}} "${symbolizer}")
        endif()
    endforeach()
endfunction()

# Sets <out> to the number of the signal SIG<name> on this host, or to "" when no shell knows.
function(signal_number out name)
    set(number "")
    find_program(sh_tool sh NO_CACHE)
    if(sh_tool)
        execute_process(
            COMMAND "${sh_tool}" -c "${SIGNAL_NUMBER_SCRIPT}" sh "${name}"
            OUTPUT_VARIABLE number
            OUTPUT_STRIP_TRAILING_WHITESPACE
            ERROR_QUIET
        )
    endif()
    if(NOT number MATCHES "^[0-9]+$")
        set(number "")
    endif()
    set(${out} "${number}" PARENT_SCOPE)
endfunction()

# Describes how a child process ended, from the RESULT_VARIABLE of execute_process(). Sets
# <out> to "exited with status <n>", "was killed by SIG<name> (signal <n>)" or the text of
# CMake, <out>_SIGNAL to whether a signal ended it, and <out>_SHORT to "status <n>",
# "SIG<name>" or the text of CMake.
function(exit_text out result)
    if(result MATCHES "^-?[0-9]+$")
        set(${out} "exited with status ${result}" PARENT_SCOPE)
        set(${out}_SHORT "status ${result}" PARENT_SCOPE)
        set(${out}_SIGNAL FALSE PARENT_SCOPE)
        return()
    endif()
    set(signal "")
    set(number "")
    set(pairs ${SIGNAL_DESCRIPTIONS})
    while(pairs)
        list(POP_FRONT pairs description name)
        if(result STREQUAL description)
            set(signal ${name})
            break()
        endif()
    endwhile()
    if(signal STREQUAL "" AND result MATCHES "^SIG([A-Z0-9]+)$")
        set(signal ${CMAKE_MATCH_1})
    elseif(signal STREQUAL "" AND result MATCHES "^Signal ([0-9]+)$")
        set(number ${CMAKE_MATCH_1})
        find_program(sh_tool sh NO_CACHE)
        if(sh_tool)
            execute_process(
                COMMAND "${sh_tool}" -c "kill -l \"$1\"" sh "${number}"
                OUTPUT_VARIABLE signal
                OUTPUT_STRIP_TRAILING_WHITESPACE
                ERROR_QUIET
            )
        endif()
        string(REGEX REPLACE "^SIG" "" signal "${signal}")
    endif()
    # A program that cannot start gets the error of the system, such as "no such file or
    # directory"; other texts come from Windows, such as "Access violation".
    if(signal STREQUAL "" AND result MATCHES "^no such file or directory$")
        string(CONCAT text
            "could not start: no such file or directory, so the program or the dynamic loader "
            "that it names is missing here"
        )
        set(${out} "${text}" PARENT_SCOPE)
        set(${out}_SHORT "not started" PARENT_SCOPE)
        set(${out}_SIGNAL FALSE PARENT_SCOPE)
        return()
    elseif(signal STREQUAL "" AND result MATCHES "^(exec format error|permission denied)$")
        set(${out} "could not start: ${result}" PARENT_SCOPE)
        set(${out}_SHORT "not started" PARENT_SCOPE)
        set(${out}_SIGNAL FALSE PARENT_SCOPE)
        return()
    elseif(signal STREQUAL "" AND CMAKE_HOST_WIN32 AND result MATCHES "${WINDOWS_EXCEPTIONS}")
        # A Windows program that crashes ends with an exception, which CMake names.
        set(${out} "crashed: ${result}" PARENT_SCOPE)
        set(${out}_SHORT "${result}" PARENT_SCOPE)
        set(${out}_SIGNAL TRUE PARENT_SCOPE)
        return()
    elseif(signal STREQUAL "")
        set(${out} "ended abnormally: ${result}" PARENT_SCOPE)
        set(${out}_SHORT "${result}" PARENT_SCOPE)
        set(${out}_SIGNAL FALSE PARENT_SCOPE)
        return()
    endif()
    if(number STREQUAL "")
        signal_number(number ${signal})
    endif()
    set(text "was killed by SIG${signal}")
    if(NOT number STREQUAL "")
        string(APPEND text " (signal ${number})")
    endif()
    set(${out} "${text}" PARENT_SCOPE)
    set(${out}_SHORT "SIG${signal}" PARENT_SCOPE)
    set(${out}_SIGNAL TRUE PARENT_SCOPE)
endfunction()

# After ctest failed for <config> in binary_dir: runs each failed test again to see how it
# ends, prints that, and prints the backtrace of the first test that a signal ended. Sets <out>
# to a summary, such as "std_hello_world (SIGSEGV), gcc_likely (status 3)", or to "" when
# ctest named no failed test. <label> starts each line of this script.
function(explain_test_failures out config label)
    set(failed_log "${binary_dir}/Testing/Temporary/LastTestsFailed.log")
    set(${out} "" PARENT_SCOPE)
    if(NOT EXISTS "${failed_log}")
        return()
    endif()
    file(STRINGS "${failed_log}" entries)
    get_filename_component(cmake_bin_dir "${CMAKE_COMMAND}" DIRECTORY)
    execute_process(
        COMMAND "${cmake_bin_dir}/ctest" --test-dir "${binary_dir}" -C ${config}
            --show-only=json-v1
        OUTPUT_VARIABLE tests_json
        ERROR_QUIET
    )
    string(JSON test_count ERROR_VARIABLE json_error LENGTH "${tests_json}" tests)
    if(json_error)
        set(test_count 0)
    endif()
    list(LENGTH run_command prefix_length)
    say("${label}: how each failed test ends when it runs again:")
    set(summary "")
    set(crash_program "")
    foreach(entry IN LISTS entries)
        string(REGEX REPLACE "^[0-9]+:" "" name "${entry}")
        set(index -1)
        if(test_count GREATER 0)
            math(EXPR last "${test_count} - 1")
            foreach(i RANGE ${last})
                string(JSON test_name GET "${tests_json}" tests ${i} name)
                if(test_name STREQUAL name)
                    set(index ${i})
                    break()
                endif()
            endforeach()
        endif()
        if(index EQUAL -1)
            echo_line("   ${name}: failed; ctest lists no command for it")
            list(APPEND summary "${name}")
            continue()
        endif()
        string(JSON word_count LENGTH "${tests_json}" tests ${index} command)
        math(EXPR last_word "${word_count} - 1")
        set(command "")
        foreach(w RANGE ${last_word})
            string(JSON word GET "${tests_json}" tests ${index} command ${w})
            list(APPEND command "${word}")
        endforeach()
        set(working_dir "${binary_dir}")
        set(environment "")
        string(JSON property_count ERROR_VARIABLE none LENGTH "${tests_json}" tests ${index}
            properties
        )
        if(none)
            set(property_count 0)
        endif()
        if(property_count GREATER 0)
            math(EXPR last_property "${property_count} - 1")
            foreach(p RANGE ${last_property})
                string(JSON property GET "${tests_json}" tests ${index} properties ${p} name)
                if(property STREQUAL "WORKING_DIRECTORY")
                    string(JSON working_dir GET "${tests_json}" tests ${index} properties ${p}
                        value
                    )
                elseif(property STREQUAL "ENVIRONMENT")
                    string(JSON value_count LENGTH "${tests_json}" tests ${index} properties ${p}
                        value
                    )
                    math(EXPR last_value "${value_count} - 1")
                    foreach(v RANGE ${last_value})
                        string(JSON setting GET "${tests_json}" tests ${index} properties ${p}
                            value ${v}
                        )
                        list(APPEND environment "${setting}")
                    endforeach()
                endif()
            endforeach()
        endif()
        # The test runs directly, because a wrapper such as cmake -E env would turn a signal
        # into an exit status; the environment of this script carries its ENVIRONMENT.
        set(restore "")
        foreach(setting IN LISTS environment)
            string(REGEX MATCH "^([^=]+)=(.*)$" ignored "${setting}")
            set(variable "${CMAKE_MATCH_1}")
            set(value "${CMAKE_MATCH_2}")
            if(DEFINED ENV{${variable}})
                list(APPEND restore "${variable}=$ENV{${variable}}")
            else()
                list(APPEND restore "${variable}")
            endif()
            set(ENV{${variable}} "${value}")
        endforeach()
        execute_process(
            COMMAND ${command}
            WORKING_DIRECTORY "${working_dir}"
            OUTPUT_QUIET
            ERROR_QUIET
            TIMEOUT ${TEST_RERUN_SECONDS}
            RESULT_VARIABLE result
        )
        foreach(setting IN LISTS restore)
            if(setting MATCHES "^([^=]+)=(.*)$")
                set(ENV{${CMAKE_MATCH_1}} "${CMAKE_MATCH_2}")
            else()
                unset(ENV{${setting}})
            endif()
        endforeach()
        if(result EQUAL 0)
            set(how "passed when it ran again, so it fails only now and then")
            set(how_SHORT "flaky")
            set(how_SIGNAL FALSE)
        elseif(result MATCHES "timeout")
            set(how "did not end within ${TEST_RERUN_SECONDS} s when it ran again")
            set(how_SHORT "timeout")
            set(how_SIGNAL FALSE)
        else()
            exit_text(how "${result}")
        endif()
        echo_line("   ${name}: ${how}")
        list(APPEND summary "${name} (${how_SHORT})")
        if(how_SIGNAL AND crash_program STREQUAL "")
            list(SUBLIST command ${prefix_length} -1 crash_command)
            list(POP_FRONT crash_command crash_program)
            set(crash_args ${crash_command})
            set(crash_dir "${working_dir}")
            set(crash_name "${name}")
        endif()
    endforeach()
    if(NOT crash_program STREQUAL "")
        print_backtrace("${label}: ${crash_name}" "${crash_dir}" "${crash_program}" ${crash_args})
    endif()
    list(LENGTH summary count)
    if(count GREATER CAUSE_LINE_LIMIT)
        list(SUBLIST summary 0 ${CAUSE_LINE_LIMIT} summary)
        math(EXPR rest "${count} - ${CAUSE_LINE_LIMIT}")
        list(APPEND summary "${rest} more")
    endif()
    list(JOIN summary ", " summary_text)
    set(${out} "${summary_text}" PARENT_SCOPE)
endfunction()
