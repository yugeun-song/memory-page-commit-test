# memory-page-commit-test

Demonstrates lazy virtual-memory allocation versus physical page commitment on Windows (`VirtualAlloc`) and Linux (`mmap`).

## Targets

- **Linux**: `x86_64`, `aarch64`, `riscv64` with GCC or Clang (`Ninja Multi-Config`)
- **Windows**: `x86_64` with GNU-driver Clang (`x86_64-windows-clang` preset against the Windows SDK / UCRT)

Run `./build.sh -h` (`./build.ps1 -h` on Windows) to see which presets are available on the current host.

The build scripts, IDEs, and `cmake --preset` use the same toolchain discovery.
A Linux cross preset selects the matching GCC toolchain or uses its sysroot with
Clang and lld. Override the sysroot with `SYSROOT=<dir>` in the build script or
`-DCMAKE_SYSROOT=<dir>` in CMake. On Windows, the configure can find Clang and
Ninja through Visual Studio when they are missing from PATH.

## Toolchain families

GCC presets use GNU BFD, GNU binary utilities, GDB and gprof.
Clang presets use LLD, LLVM binary utilities and LLDB. The Windows preset uses the
MSVC ABI and the LLVM tools for that format. Use `doctor` to inspect the
resolved tools. LLDB under QEMU user mode needs its qemu-user platform plugin.

GCC Debug and Sanitize enable gprof where the target runtime supports it.
For Clang timing traces, set `CFLAGS=-fxray-instrument` and
`LDFLAGS=-fxray-instrument` on an XRay-capable target. Run the binary with
`XRAY_OPTIONS="patch_premain=true xray_mode=xray-basic"` and analyze the trace
with `llvm-xray account --instr_map=<binary> <trace>`. To include functions
below the default compiler size threshold, add `-fxray-instruction-threshold=<count>`
to `CFLAGS`.

Explicit linker, assembler and debugger overrides select the requested tool.
A linker or assembler must compile and link the actual target. GDB and LLDB
must be able to load its symbols to start a debugging session. Object-format
compatibility does not imply support for every instruction, relocation, debug
format or LTO representation. Share ordinary ELF objects or archives between
families only when the target ABI and the options used by both drivers agree.
LTO requires a pipeline that understands the compiler’s intermediate format.
Clang can use BFD for ThinLTO when a compatible LLVMgold plugin is installed.
Use `LTO=off` for a mixed link that works only with ordinary objects.
An explicit `LTO=on` fails if CMake cannot link with LTO.

## Layout

| Path | Contents |
|---|---|
| `main.c` | 4 GiB lazy-allocation and force-commit test (`MemoryPageCommitTest`) |
| `CMakeLists.txt`, `CMakePresets.json` | target configuration and presets |
| `build.cmake`, `build.sh`, `build.ps1`, `debug.sh`, `debug.ps1`, `build-debug.sh`, `build-debug.ps1`, `cmake/`, `containers/` | CMake build driver, debug wrappers, target probes, flag tables and build container images shared with `c-programming` |
| `scripts/` | binary audits, source checks, and the QEMU debugger launcher |

Built binaries go to `bin/<preset>/<mode>/MemoryPageCommitTest` (`.exe` and `.pdb` on Windows) and intermediates to `build/<preset>/`.

## Build and run

```bash
./build.sh                        # debug and sanitize builds (one Ninja job per CPU)
./build.sh release                # -O2, hardened, PIE, LTO
./build.sh x86_64-linux-clang     # select another preset
python3 scripts/tools.py index    # editor indexes from an existing build
./build.sh doctor                 # what each preset lacks here, with install commands
./build.sh all CONTAINER=alpine   # build in an Alpine (musl) container; also debian, fedora
./build.sh -h                     # list all commands, variables, and host presets

./bin/x86_64-linux-gcc/debug/MemoryPageCommitTest [size_in_bytes]
```

On Windows, `./build.ps1` takes the same commands and defaults to `x86_64-windows-clang`; Visual Studio 2022+ can also open the root as a CMake folder. `#pragma comment(lib, "psapi.lib")` in `main.c` links the Windows process status API.

With no preset, the build driver selects the actual host architecture, OS,
and native compiler. POSIX hosts use the configured `CC` or the system `cc`.
Windows uses GNU-driver Clang by default. A missing native preset or tool
makes the build fail with its cause. For a cross build, name the target preset
or give `CC=<compiler>` or a Clang `TRIPLE=` explicitly. The compiler reports
the architecture, OS and toolchain family. CMake and the real build report
any missing headers or libraries.

### Shell completion

Run `source scripts/shell-completion.sh` in Bash or Zsh from the repository, or
`. .\scripts\shell-completion.ps1` in PowerShell. Then use Tab after `build.sh`
or `build.ps1` for commands, presets, options and values such as `TARGET=` and
`PROFILE=`. Bash and Zsh also complete paths for image and SDK options.

With `argcomplete` installed, the same Bash or Zsh script enables Tab completion
for `./scripts/runtime.py` and `./scripts/tools.py` when run from the checkout.

### Build types

Compiles as GNU11 (`-std=gnu11`) with `-Wall -Wextra -pedantic -Wshadow -Wno-unused-parameter -Wformat -Werror=format-security`.

- **Debug**: `-O0 -ggdb3`, `-pg`, frame pointers, no default hardening, `-no-pie -rdynamic`.
- **Sanitize**: Debug plus `-fsanitize=<SANITIZE> -fno-sanitize-recover=all` (`address,undefined` by default).
- **Release**: `-O2 -g -fexceptions`, stack/CFI hardening, `_FORTIFY_SOURCE=3`, PIE, full RELRO, and LTO (`-DENABLE_LTO=OFF` disables LTO).

### Commands

Use `./build.sh -h` for build profiles and options. `check` builds every
supported profile. Use `python3 scripts/runtime.py --help` for execution and
debugging and `python3 scripts/tools.py --help` for source and binary checks.
A failed build reports the cause from the compiler or linker.
Python users can pass the same build arguments to `python3 scripts/build.py`.

### Cross-architecture runs and debugging

Use `doctor` to check the compiler and SDK. Build the executable before starting the debugger.
On a Linux host, `scripts/runtime.py` starts QEMU user mode automatically for a different CPU.

```sh
./build.sh doctor aarch64-linux-clang
./build.sh debug aarch64-linux-clang
python3 scripts/runtime.py debug bin/aarch64-linux-clang/debug/MemoryPageCommitTest
```

Use `debug.sh` or `debug.ps1` for an existing binary. Use `build-debug.sh`,
`build-debug.ps1`, or `python3 scripts/build_debug.py` with a preset and
`MemoryPageCommitTest` to build and debug in one step. Use `--profile` to change
the build profile from Debug, and append `-- 4096` to test with 4096 bytes.

On Windows, the runtime CLI runs Windows executables directly. For a Linux
build made with `build.ps1 WSL`, pass `--wsl` or `--wsl-distro <name>` to
`scripts/runtime.py` or a debug wrapper. Supply a Linux path relative to the
WSL copy, and pass `--wsl-dir <dir>` if the build used a custom `WSL_DIR`.
To copy, build and debug in one command, run
`.\build-debug.ps1 x86_64-linux-gcc MemoryPageCommitTest --wsl -- 4096`.

Set `--sysroot <dir>` when the guest libraries are separate from the compiler
sysroot. `--qemu-user` also emulates a matching Linux CPU. `--runner <command>` selects a launcher such as Wine. The project has no registered runtime
tests, so `check` still builds `MemoryPageCommitTest` without running it.

To attach a debugger in a second terminal, pass `--socket <new path>` to the runtime CLI. The command prints the socket and the executable path. Break at `main`
to inspect the program before it allocates pages. For measurements of physical
memory on another architecture, run the program in the target OS, for example in
a full-system guest with enough memory for the 4 GiB commit phase.

## Verification

- `python3 scripts/tools.py --help` lists binary, formatting, and static checks.
- `MemoryPageCommitTest` is interactive (`getchar()` between phases) and defaults to 4 GiB of RAM (pass an optional byte count as the first argument to override the allocation size), so use `scripts/runtime.py run <path>` when you are ready to run it manually.

## Test phases

1. **Lazy Allocation Test**: allocates 4 GiB by default (or the byte size passed in `argv[1]`) of virtual memory (`mmap` / `VirtualAlloc`) and reports physical memory (`/proc/self/smaps_rollup` RSS and PSS with `/proc/self/statm` fallback on Linux; `Working Set` on Windows) before touching pages.
2. **Force Commit Test**: touches one byte per 4 KiB page to trigger page faults and commit physical memory, then releases the mapping.

## Coding style

Follows [`c-programming/docs/coding-style.en.md`](https://github.com/yugeun-song/c-programming/blob/main/docs/coding-style.en.md) ([Korean edition](https://github.com/yugeun-song/c-programming/blob/main/docs/coding-style.ko.md)), with one exception: `<psapi.h>` follows `<windows.h>` because it depends on types defined there.
