# The image of CONTAINER=fedora: Fedora with glibc, gcc and clang, the sanitizer runtimes of
# both, llvm-symbolizer for the sanitizer reports, and gdb for the debugger command and the
# backtraces of crashes.
FROM registry.fedoraproject.org/fedora:latest
RUN dnf install --assumeyes --setopt=install_weak_deps=False \
        clang \
        cmake \
        compiler-rt \
        gcc \
        gdb \
        glibc-devel \
        libasan \
        libubsan \
        lld \
        llvm \
        ninja-build \
        python3 \
    && dnf clean all
