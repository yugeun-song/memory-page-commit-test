#!/usr/bin/env python3
"""Build one hosted executable and debug it."""

import argparse
import re
import sys
from pathlib import PurePosixPath

from build import build
from runtime import MODES, PRESET_PATTERN, ROOT, execute, parse_args, validate_args, wsl_options


def main(argv=None):
    words = sys.argv[1:] if argv is None else argv
    end = words.index('--') if '--' in words else len(words)
    parser = argparse.ArgumentParser(
        description=__doc__,
        usage='%(prog)s PRESET TARGET [--profile MODE] [runtime debug options] [-- ARGS ...]',
        epilog='See scripts/runtime.py debug --help for debugger and runner options.',
        allow_abbrev=False,
    )
    parser.add_argument('preset', metavar='PRESET')
    parser.add_argument('target', metavar='TARGET')
    parser.add_argument('--profile', choices=MODES, default='debug')
    args, debug_options = parser.parse_known_args(words[:end])
    if not re.fullmatch(PRESET_PATTERN, args.preset):
        parser.error(f'invalid preset: {args.preset}')
    target = PurePosixPath(args.target)
    if (
        not re.fullmatch(r'[A-Za-z0-9_+./-]+', args.target)
        or args.target.startswith(('/', '-'))
        or '..' in target.parts
        or args.target != target.as_posix()
        or not target.name
    ):
        parser.error(f'invalid program target: {args.target}')
    preset_os = args.preset.split('-')[1]
    suffix = '.exe' if preset_os == 'windows' else ''
    binary = f'bin/{args.preset}/{args.profile}/{target}{suffix}'
    debug_argv = ['debug', binary, *debug_options, *words[end:]]
    debug = parse_args(debug_argv)
    if debug.preset:
        parser.error('pass the build preset as the first argument')
    try:
        validate_args(debug)
        use_wsl, distro = wsl_options(debug)
        if (use_wsl or distro) and preset_os != 'linux':
            raise ValueError('build-debug with WSL requires a Linux preset')
        build_args = [args.profile, args.preset, f'TARGET={target}']
        if use_wsl or distro:
            build_args.append(f'WSL={distro}' if distro else 'WSL')
            if debug.wsl_dir is not None:
                build_args.append(f'WSL_DIR={debug.wsl_dir}')
        else:
            debug.program = ROOT / binary
        status = build(build_args)
        return status if status else execute(debug, debug_argv)
    except (OSError, ValueError, KeyError) as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == '__main__':
    sys.exit(main())
