# memory-page-commit-test

A C program that shows how Windows (`VirtualAlloc`) and Linux (`mmap`) differ in memory allocation and paging. Its two tests each allocate 4 GiB of virtual memory and report the physical memory in use, first without touching the pages and then after touching every page.

- Read `README.md` first. It lists the supported platforms and the build steps for Windows and for Linux.
- `main.c` is the only source. It holds the Windows and the Linux code side by side, under `#if defined(_WIN64)` and `#elif defined(__linux__)`.
- The second test touches every page, so it commits about 4 GiB of physical memory. The program waits for Enter before that test; give it a newline on standard input when no terminal is attached.
- `./build.sh` (`./build.ps1` on Windows) builds the debug and the sanitize program, and `./build.sh format-check` fails when a file needs reformatting. `build.cmake`, `cmake/` and `CMakePresets.json` are shared with c-programming; put this project's settings in `CMakeLists.txt`. On Windows the `x86_64-windows-clang` preset builds with Clang.
- The code follows the c-programming coding style with one difference, which `README.md` states under "Coding style". `.clang-format` encodes that difference in its include order.
