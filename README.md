# memory-page-commit-test

Demonstrates lazy virtual-memory allocation versus physical page commitment on Windows (`VirtualAlloc`) and Linux (`mmap`).

## Targets

- **Linux**: `x86_64`, `aarch64`, `riscv64` with GCC or Clang (`Ninja Multi-Config`)
- **Windows**: `x86_64` with GNU-driver Clang (`x86_64-windows-clang` preset against the Windows SDK / UCRT)

Run `./build.sh -h` (`./build.ps1 -h` on Windows) to see which presets are available on the current host.

## Layout

| Path | Contents |
|---|---|
| `main.c` | 4 GiB lazy-allocation and force-commit test (`MemoryPageCommitTest`) |
| `CMakeLists.txt`, `CMakePresets.json` | target configuration and presets |
| `build.cmake`, `build.sh`, `build.ps1`, `cmake/`, `containers/` | shared CMake build driver, target probes, flag tables, runners, and container images (identical to `c-programming`) |
| `scripts/` | `audit-binaries.py`, `check-asm.py`, `check-column-limit.py`, `target-info.py` |

Built binaries go to `bin/<preset>-<mode>/MemoryPageCommitTest` (`.exe` and `.pdb` on Windows) and intermediates to `build/<preset>/`.

## Build and run

```bash
./build.sh                        # debug and sanitize builds (one Ninja job per CPU)
./build.sh release                # -O2, hardened, PIE, LTO
./build.sh x86_64-linux-clang     # select another preset
./build.sh index                  # compile_commands.json, tags, cscope.out
./build.sh doctor                 # what each preset lacks here, with install commands
./build.sh all CONTAINER=alpine   # build in an Alpine (musl) container; also debian, fedora
./build.sh -h                     # list all commands, variables, and host presets

./bin/x86_64-linux-gcc-debug/MemoryPageCommitTest
```

On Windows, `./build.ps1` takes the same commands and defaults to `x86_64-windows-clang`; Visual Studio 2022+ can also open the root as a CMake folder. `#pragma comment(lib, "psapi.lib")` in `main.c` links the Windows process status API.

### Build types

Compiles as GNU11 (`-std=gnu11`) with `-Wall -Wextra -pedantic -Wshadow -Wno-unused-parameter -Wformat -Werror=format-security`.

- **Debug**: `-O0 -ggdb3`, `-pg`, frame pointers, no default hardening, `-no-pie -rdynamic`.
- **Sanitize**: Debug plus `-fsanitize=<SANITIZE> -fno-sanitize-recover=all` (`address,undefined` by default).
- **Release**: `-O2 -g -fexceptions`, stack/CFI hardening, `_FORTIFY_SOURCE=3`, PIE, full RELRO, and LTO (`-DENABLE_LTO=OFF` disables LTO).

### Commands

`all`, `debug`, `sanitize`, `release`, `run`, `debugger`, `index`, `compdb`, `clean-index`, `clean`, `distclean`, `unused`, `format`, `format-check`, `check-column-limit`, `check-asm`, `check-agents`, `info`, `disasm`, `audit`, `check`, `tidy`, `clangd-check`, `doctor`, `list`, and `-h`. A wrong argument ends with one `error:` line, a failed build ends with a `=> cause:` block, and a crash under `run` prints the signal and a gdb backtrace (through `qemu-<arch> -g` for `aarch64` and `riscv64`). The `c-programming` README describes these and `CONTAINER` in full. Once `index` writes `compile_commands.json`, later builds refresh it automatically when flags change.

## Verification

- `./build.sh audit format-check check-column-limit tidy clangd-check` checks binary properties, formatting, and static diagnostics.
- `MemoryPageCommitTest` is interactive (`getchar()` between phases) and commits 4 GiB of RAM, so `./build.sh check` builds all linkable modes without auto-running it.

## Test phases

1. **Lazy Allocation Test**: allocates 4 GiB of virtual memory (`mmap` / `VirtualAlloc`) and reports physical memory (RSS / Working Set) before touching pages.
2. **Force Commit Test**: touches one byte per 4 KiB page to trigger page faults and commit physical memory, then releases the mapping.

## Coding style

Follows [`c-programming/docs/coding-style.en.md`](https://github.com/yugeun-song/c-programming/blob/main/docs/coding-style.en.md) ([Korean edition](https://github.com/yugeun-song/c-programming/blob/main/docs/coding-style.ko.md)), with one exception: `<psapi.h>` follows `<windows.h>` because it depends on types defined there.
