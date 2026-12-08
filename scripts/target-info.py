#!/usr/bin/env python3
"""Print the triple, flags, libc and detected ISA extensions of a configured preset."""

import os
import re
import subprocess
import sys
from pathlib import Path


def parse_cmake_cache(cache_path: Path) -> dict[str, str]:
    entries: dict[str, str] = {}
    if not cache_path.is_file():
        return entries
    for raw_line in cache_path.read_text(encoding='utf-8', errors='replace').splitlines():
        line = raw_line.strip()
        if not line or line.startswith('//') or line.startswith('#'):
            continue
        match = re.match(r'^([A-Za-z0-9_.-]+):[A-Z_]+=(.*)$', line)
        if match:
            entries[match.group(1)] = match.group(2)
    return entries


def query_compiler_macros(
    compiler: str, target: str, sysroot: str, march: str = ''
) -> dict[str, str]:
    if not compiler:
        return {}
    cmd = [compiler]
    if target:
        cmd.append(f'--target={target}')
    if sysroot:
        cmd.append(f'--sysroot={sysroot}')
    if march:
        cmd.append(f'-march={march}')
    cmd.extend(['-dM', '-E', '-x', 'c', os.devnull])
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True)
    except OSError:
        return {}
    macros: dict[str, str] = {}
    if proc.returncode != 0:
        return macros
    for line in proc.stdout.splitlines():
        parts = line.split(' ', 2)
        if len(parts) >= 2 and parts[0] == '#define':
            macros[parts[1]] = parts[2] if len(parts) == 3 else '1'
    return macros


def main() -> int:
    if len(sys.argv) < 2:
        sys.exit('usage: target-info.py <build_dir> [profile]')

    build_dir = Path(sys.argv[1]).resolve()
    profile = sys.argv[2].lower() if len(sys.argv) > 2 else 'debug'
    profile_upper = profile.upper()

    cache = parse_cmake_cache(build_dir / 'CMakeCache.txt')
    if not cache:
        sys.exit(f'no CMakeCache.txt in {build_dir}')

    preset = cache.get('EXPECTED_PRESET', build_dir.name)
    compiler = cache.get('CMAKE_C_COMPILER', '')
    compiler_id = cache.get('CMAKE_C_COMPILER_ID', '')
    target_triple = cache.get('CMAKE_C_COMPILER_TARGET', '')
    sysroot = cache.get('CMAKE_SYSROOT', '')
    system_name = cache.get('CMAKE_SYSTEM_NAME', '')
    c_standard = cache.get('CMAKE_C_STANDARD', '11')
    c_ext = cache.get('CMAKE_C_EXTENSIONS', 'ON')
    dialect_flag = f'gnu{c_standard}' if c_ext == 'ON' else f'c{c_standard}'

    c_flags = cache.get(
        f'PROBED_C_FLAGS_{profile_upper}', cache.get(f'CMAKE_C_FLAGS_{profile_upper}', '')
    )
    asm_flags = cache.get(
        f'PROBED_ASM_FLAGS_{profile_upper}', cache.get(f'CMAKE_ASM_FLAGS_{profile_upper}', '')
    )
    link_flags = cache.get(
        f'PROBED_LINK_FLAGS_{profile_upper}',
        cache.get(f'CMAKE_EXE_LINKER_FLAGS_{profile_upper}', ''),
    )

    isa_cached = sorted(
        key.removeprefix('ISA_HAS_')
        for key, val in cache.items()
        if key.startswith('ISA_HAS_') and val in ('1', 'TRUE', 'ON')
    )

    macros = query_compiler_macros(compiler, target_triple, sysroot)
    riscv_exts: list[str] = []
    x86_exts: list[str] = []
    arm_exts: list[str] = []

    for name, val in sorted(macros.items()):
        if name.startswith('__riscv_'):
            suffix = name.removeprefix('__riscv_')
            if suffix not in (
                'xlen',
                'flen',
                'abi_rve',
                'float_abi_soft',
                'float_abi_single',
                'float_abi_double',
                'cmodel_medlow',
                'cmodel_medany',
                'cmodel_pic',
                'arch_test',
                'mul',
                'muldiv',
                'atomic',
                'fdiv',
                'fsqrt',
                'compressed',
            ):
                riscv_exts.append(f'{suffix}({val})' if val != '1' and len(val) > 3 else suffix)
        elif name in (
            '__SSE__',
            '__SSE2__',
            '__SSE3__',
            '__SSSE3__',
            '__SSE4_1__',
            '__SSE4_2__',
            '__AVX__',
            '__AVX2__',
            '__AVX512F__',
            '__BMI__',
            '__BMI2__',
            '__POPCNT__',
            '__AES__',
            '__PCLMUL__',
            '__FMA__',
            '__MOVBE__',
        ):
            x86_exts.append(name.strip('_').lower())
        elif name.startswith('__ARM_FEATURE_') or name == '__ARM_NEON':
            arm_exts.append(name.removeprefix('__ARM_FEATURE_').removeprefix('__ARM_').lower())

    print(f'=> info ({preset}, profile={profile}):')
    print(f'  preset          : {preset}')
    print(f'  target OS       : {system_name or "host"}')
    compiler_display = f'{compiler} ({compiler_id})' if compiler_id else compiler
    print(f'  compiler        : {compiler_display}')
    if target_triple:
        print(f'  target triple   : {target_triple}')
    if sysroot:
        print(f'  sysroot         : {sysroot}')
    print(f'  C dialect       : -std={dialect_flag}')
    print(f'  C flags         : {c_flags}')
    if asm_flags:
        print(f'  ASM flags       : {asm_flags}')
    print(f'  link flags      : {link_flags}')
    if isa_cached:
        print(f'  probed ISA tags : {" ".join(isa_cached)}')
    if x86_exts:
        print(f'  x86_64 macros   : {" ".join(x86_exts)}')
    if arm_exts:
        print(f'  aarch64 macros  : {" ".join(arm_exts)}')
    if riscv_exts:
        xlen = macros.get('__riscv_xlen', '?')
        flen = macros.get('__riscv_flen', '0')
        print(f'  riscv XLEN/FLEN : XLEN={xlen}, FLEN={flen}')
        print(f'  riscv extensions: {" ".join(riscv_exts)}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
