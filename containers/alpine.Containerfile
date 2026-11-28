# The image of CONTAINER=alpine: Alpine with musl, gcc and clang, llvm-symbolizer for the
# sanitizer reports, and gdb for the debugger command and the backtraces of crashes. samurai
# provides the ninja command.
FROM docker.io/library/alpine:latest
RUN apk add --no-cache \
        clang \
        cmake \
        compiler-rt \
        gcc \
        gdb \
        lld \
        llvm \
        musl-dev \
        python3 \
        samurai
