# CONTAINER: the commands of build.cmake run in a podman (or docker) container, on a copy of
# the sources in a directory of this host that the container mounts at the same path.

# The Containerfiles of the images that CONTAINER=<name> builds, one <name>.Containerfile each.
set(CONTAINER_FILES_DIR "${ROOT_DIR}/containers")
set(DEFAULT_CONTAINER debian)
# The longest that a container may run, in seconds; podman stops it then.
set(CONTAINER_TIMEOUT 7200)
# The platform names of the container engines for the architectures of the presets.
set(CONTAINER_PLATFORM_x86_64 amd64)
set(CONTAINER_PLATFORM_aarch64 arm64)
set(CONTAINER_PLATFORM_riscv64 riscv64)
set(CONTAINER_ARCHES_TEXT "x86_64, aarch64 or riscv64")

file(GLOB container_files
    RELATIVE "${CONTAINER_FILES_DIR}"
    "${CONTAINER_FILES_DIR}/*.Containerfile"
)
list(TRANSFORM container_files REPLACE "\\.Containerfile$" "")
list(SORT container_files)
set(CONTAINER_NAMES ${container_files})
list(JOIN CONTAINER_NAMES ", " CONTAINER_NAMES_TEXT)

# The projects that share this build script share its Containerfiles too. Their images take
# this name instead of a project's, and a tag that holds the hash of the Containerfile, so every
# project and checkout reuses one image per Containerfile.
set(CONTAINER_IMAGE_NAME build-cmake)
set(CONTAINER_LABEL "${CONTAINER_IMAGE_NAME}.managed=true")

# Sets <out> to the path of podman, else of docker, else to "".
function(container_engine out)
    foreach(engine IN ITEMS podman docker)
        find_program(engine_path "${engine}" NO_CACHE)
        if(engine_path)
            set(${out} "${engine_path}" PARENT_SCOPE)
            return()
        endif()
    endforeach()
    set(${out} "" PARENT_SCOPE)
endfunction()

# The help page of a run in a container, for -h CONTAINER[=<image>].
function(container_usage out)
    set(end_text "it ends with the commands")
    if(CONTAINER_ENGINE STREQUAL "podman")
        set(end_text "podman stops it after ${CONTAINER_TIMEOUT} seconds at the latest")
    endif()
    set(text [=[
CONTAINER: the commands of @CONTAINER_ORIGIN@ run in the container @CONTAINER_IMAGE@

Each run copies the files that git tracks or does not ignore into a directory of the host,
@ROOT_DIR@,
and @CONTAINER_ENGINE@ mounts it at the same path in a new container, where the same command runs
with the default preset of this container. The copy keeps build/ and bin/, so builds stay
incremental, and a file deleted in the checkout leaves the copy too. The container sees no other
directory of the host and no network, and @end_text@.

programs  @ROOT_DIR@/bin/<preset>/<mode>/, the same path on the host
needs     cmake, ninja and the compiler of the preset in the image; gdb for the debugger
          command and for the backtrace of a crash. The images of
          containers/<name>.Containerfile have them, and a change to that file builds the
          image again. CONTAINER_ARCH=<arch> runs a container of another architecture through
          the qemu-user binfmt of the host.
images    localhost/@CONTAINER_IMAGE_NAME@-<name>:<arch>-<hash>, labeled @CONTAINER_LABEL@;
          '@CONTAINER_ENGINE@ images --filter label=@CONTAINER_LABEL@' lists them

examples
  @BUILD_SCRIPT@ check
                every mode of the default preset, then its tests
  @BUILD_SCRIPT@ run TARGET=@EXAMPLE_TARGET@
                build one program and run it
  @BUILD_SCRIPT@ debugger TARGET=@EXAMPLE_TARGET@
                start gdb on that program in this terminal
  @BUILD_SCRIPT@ doctor
                what this image lacks for each preset, and how to install it

@PRESETS_HELP@

A preset that is not supported here needs what its line names, in this image.]=])
    string(CONFIGURE "${text}" text @ONLY)
    set(${out} "${text}" PARENT_SCOPE)
endfunction()

# Fails unless binfmt_misc runs programs of <arch> through qemu with the F flag, which opens
# the interpreter when it is registered, so that it works inside a container too.
function(check_binfmt arch)
    set(entry "/proc/sys/fs/binfmt_misc/qemu-${arch}")
    set(usable FALSE)
    if(EXISTS "${entry}")
        file(READ "${entry}" registration)
        if(registration MATCHES "^enabled\n" AND registration MATCHES "\nflags: [A-Z]*F")
            set(usable TRUE)
        endif()
    endif()
    if(NOT usable)
        install_text(hint qemu_binfmt "${arch}" "register a static qemu-${arch} there")
        fail("CONTAINER_ARCH=${arch} needs ${entry}, enabled with the F flag; ${hint}")
    endif()
endfunction()

# Sets <out> to the image of CONTAINER=<name> for <platform>, and builds it from
# containers/<name>.Containerfile when the engine lacks it. The tag holds the architecture and
# a hash of the Containerfile, so a change to the file builds a new image.
function(container_image out engine name arch platform)
    set(containerfile "${CONTAINER_FILES_DIR}/${name}.Containerfile")
    file(SHA256 "${containerfile}" hash)
    string(SUBSTRING "${hash}" 0 12 hash)
    set(image "localhost/${CONTAINER_IMAGE_NAME}-${name}:${arch}-${hash}")
    execute_process(
        COMMAND "${engine}" image inspect "${image}"
        OUTPUT_QUIET
        ERROR_QUIET
        RESULT_VARIABLE missing
    )
    if(NOT missing EQUAL 0)
        say("CONTAINER: building ${image} from containers/${name}.Containerfile")
        execute_process(
            COMMAND "${engine}" build --platform "${platform}" --label "${CONTAINER_LABEL}"
                --tag "${image}" --file "${containerfile}" "${CONTAINER_FILES_DIR}"
            RESULT_VARIABLE result
        )
        if(NOT result EQUAL 0)
            fail("building ${image} from containers/${name}.Containerfile failed; see above")
        endif()
    endif()
    set(${out} "${image}" PARENT_SCOPE)
endfunction()

# Copies the sources into a directory of this host, starts a container of the image of
# CONTAINER that mounts it, and runs this script there with the same arguments, except
# CONTAINER and CONTAINER_ARCH.
function(run_in_container)
    if(NOT host_os STREQUAL "Linux")
        fail("CONTAINER works on a linux host, not on ${host_os}")
    endif()
    refuse_local_commands("a container")
    container_engine(engine)
    if(engine STREQUAL "")
        install_text(hint podman "${host_arch}" "install podman")
        fail("CONTAINER needs podman or docker, and neither is on PATH; ${hint}")
    endif()
    get_filename_component(engine_name "${engine}" NAME)

    set(name "${arg_CONTAINER}")
    set(container_word CONTAINER)
    if(name STREQUAL "")
        set(name ${DEFAULT_CONTAINER})
    else()
        set(container_word "CONTAINER=${name}")
    endif()
    set(arch "${host_arch}")
    if(DEFINED arg_CONTAINER_ARCH)
        set(arch "${arg_CONTAINER_ARCH}")
        string(APPEND container_word " CONTAINER_ARCH=${arch}")
    endif()
    if(NOT DEFINED CONTAINER_PLATFORM_${arch})
        fail("CONTAINER_ARCH takes ${CONTAINER_ARCHES_TEXT}, not '${arch}'")
    endif()
    if(NOT arch STREQUAL host_arch)
        check_binfmt(${arch})
    endif()
    set(platform "linux/${CONTAINER_PLATFORM_${arch}}")

    # An image of containers/ needs no registry; another image comes from its registry once.
    if(name IN_LIST CONTAINER_NAMES)
        container_image(image "${engine}" ${name} ${arch} "${platform}")
        set(pull --pull=never)
        set(slug "${name}-${arch}")
    elseif(name MATCHES "[/:]" AND NOT name MATCHES "^-")
        set(image "${name}")
        set(pull "")
        string(REGEX REPLACE "[^A-Za-z0-9_.-]" "_" slug "${name}-${arch}")
    else()
        string(CONCAT text
            "CONTAINER takes ${CONTAINER_NAMES_TEXT} or an image reference such as "
            "docker.io/library/ubuntu:24.04, not '${name}'"
        )
        fail("${text}")
    endif()

    set(cache_home "$ENV{XDG_CACHE_HOME}")
    if(NOT cache_home MATCHES "^/")
        set(cache_home "$ENV{HOME}/.cache")
    endif()
    set(copy "${cache_home}/${ROOT_NAME}/container/${slug}")
    # The volume option of the engines separates its fields with colons.
    if(copy MATCHES ":")
        fail("CONTAINER: the copy directory '${copy}' holds a colon; set XDG_CACHE_HOME elsewhere")
    endif()
    set(stage "${ROOT_DIR}/build/container")
    pack_sources("${stage}" file_count)
    executable_files(executables)
    execute_process(
        COMMAND sh -c "${SYNC_SCRIPT}" sh "${copy}" "${ROOT_DIR}" .container-source
            "remove that directory to start a new copy" ${executables}
        INPUT_FILE "${stage}/sources.tar"
        OUTPUT_QUIET
        ERROR_VARIABLE sync_error
        ERROR_STRIP_TRAILING_WHITESPACE
        RESULT_VARIABLE result
    )
    file(REMOVE "${stage}/sources.tar")
    if(NOT result EQUAL 0 AND NOT sync_error STREQUAL "")
        fail("CONTAINER: ${sync_error}")
    elseif(NOT result EQUAL 0)
        fail("CONTAINER: copying the sources into ${copy} failed")
    endif()
    count_text(files_text ${file_count} file files)
    say("CONTAINER: ${files_text} copied to ${copy}")

    # The container sees only the copy, and the user of this host owns what it writes there:
    # rootless podman maps root in the container to this user, and docker gets this user.
    set(run_options
        --rm
        --interactive
        --label "${CONTAINER_LABEL}"
        --network none
        --volume "${copy}:${copy}:z"
        --workdir "${copy}"
        ${pull}
    )
    # The platform option makes the engine check the registry for an image of that platform,
    # so only another architecture than the host's passes it.
    if(NOT arch STREQUAL host_arch)
        list(APPEND run_options --platform "${platform}")
    endif()
    if(engine_name STREQUAL "podman")
        list(APPEND run_options --timeout ${CONTAINER_TIMEOUT})
    else()
        execute_process(COMMAND id -u OUTPUT_VARIABLE user_id OUTPUT_STRIP_TRAILING_WHITESPACE)
        execute_process(COMMAND id -g OUTPUT_VARIABLE group_id OUTPUT_STRIP_TRAILING_WHITESPACE)
        list(APPEND run_options --user "${user_id}:${group_id}" --env HOME=/tmp)
    endif()
    # A terminal on both ends gives the container one too, so that gdb and colors work.
    execute_process(COMMAND sh -c "test -t 0 && test -t 1" RESULT_VARIABLE no_terminal)
    if(no_terminal EQUAL 0)
        list(APPEND run_options --tty)
    endif()
    say("CONTAINER: ${engine_name} runs the commands in ${image}")
    execute_process(
        COMMAND "${engine}" run ${run_options} "${image}"
            cmake "-DBUILD_SCRIPT=${BUILD_SCRIPT} ${container_word}"
            "-DCONTAINER_ORIGIN=${ROOT_DIR}" "-DCONTAINER_IMAGE=${image}"
            "-DCONTAINER_ENGINE=${engine_name}" -P build.cmake -- ${forward_args}
        RESULT_VARIABLE status
    )
    # The engines exit with 125 when they cannot start the container, and with 127 when the
    # image has no such command.
    if(status EQUAL 0)
        return()
    elseif(status EQUAL 1 AND NOT CMAKE_VERSION VERSION_LESS 3.29)
        # This script in the container printed the error already.
        cmake_language(EXIT 1)
    elseif(status EQUAL 127)
        fail("${image} has no cmake; CONTAINER=<image> needs cmake, ninja and a C compiler")
    elseif(status EQUAL 125)
        fail("${engine_name} could not start ${image}; its message above names the cause")
    else()
        fail("the commands in ${image} failed")
    endif()
endfunction()
