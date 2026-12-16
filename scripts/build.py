#!/usr/bin/env python3
"""Build with the project's CMake driver."""

import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def find_cmake():
    if path := shutil.which('cmake'):
        return path
    if os.name == 'nt':
        base = os.environ.get('ProgramFiles(x86)')
        if base:
            vswhere = Path(base, 'Microsoft Visual Studio', 'Installer', 'vswhere.exe')
            if vswhere.is_file():
                result = subprocess.run(
                    [
                        vswhere,
                        '-products',
                        '*',
                        '-prerelease',
                        '-sort',
                        '-utf8',
                        '-find',
                        r'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe',
                    ],
                    capture_output=True,
                    encoding='utf-8',
                    check=False,
                )
                if result.returncode == 0:
                    for line in result.stdout.splitlines():
                        if line.strip() and Path(line.strip()).is_file():
                            return line.strip()
        raise ValueError('CMake is missing from PATH and Visual Studio')
    raise ValueError('cmake is not on PATH')


def build(args):
    if '' in args:
        raise ValueError("unknown argument ''; see 'scripts/build.py -h'")
    command = [
        find_cmake(),
        '-D',
        'BUILD_SCRIPT=python3 scripts/build.py',
        '-P',
        ROOT / 'build.cmake',
        '--',
        *args,
    ]
    return subprocess.run(command, check=False).returncode


def main():
    try:
        return build(sys.argv[1:])
    except (OSError, ValueError) as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == '__main__':
    sys.exit(main())
