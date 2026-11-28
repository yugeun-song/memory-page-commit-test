# The image of CONTAINER=debian: Debian stable with glibc, gcc and clang, the sanitizer
# runtimes of both, llvm-symbolizer for the sanitizer reports, and gdb for the debugger
# command and the backtraces of crashes.
FROM docker.io/library/debian:stable-slim
RUN apt-get update \
    && apt-get install --yes --no-install-recommends \
        clang \
        cmake \
        gcc \
        gdb \
        libc6-dev \
        libclang-rt-dev \
        lld \
        llvm \
        ninja-build \
        python3 \
    && rm -rf /var/lib/apt/lists/*
