"""Generate the `op` CLI grammar JSON from `op --help` and subcommand `--help`.

Usage:
  python3 generate_grammar.py [--op-bin PATH] [--output PATH]

The grammar records global flags, subcommands, and per-subcommand flags (with
short aliases and whether each flag takes a value argument), so
`op_parsing_hook.py` can parse any `op` invocation accurately without hardcoding
flag lists.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

# Pure core

_SECTION_RE = re.compile(r"^([A-Za-z][A-Za-z0-9 ]*):$")
_COMMAND_LINE_RE = re.compile(r"^  ([a-z0-9][a-z0-9-]*)\s{2,}")
_FLAG_LINE_RE = re.compile(
    r"^\s{2,6}"
    r"(?:(?P<short>-[A-Za-z0-9]),\s+)?"
    r"(?P<long>--[a-z0-9][a-z0-9-]*)"
    r"(?:\s(?P<arg>[A-Za-z0-9_<>|-]+))?"
    r"(?:\s{2,}|$)"
)


def parse_help(text: str) -> dict[str, Any]:
    """Parse Cobra `--help` output into subcommands, local flags, and global flags."""
    section: str | None = None
    subcommands: list[str] = []
    flags: dict[str, dict[str, Any]] = {}
    global_flags: dict[str, dict[str, Any]] = {}

    for line in text.splitlines():
        section_match = _SECTION_RE.match(line)
        if section_match:
            section = section_match.group(1)
            continue

        if not line.strip():
            continue

        if section in ("Management Commands", "Commands", "Available Commands"):
            cmd_match = _COMMAND_LINE_RE.match(line)
            if cmd_match:
                name = cmd_match.group(1)
                if name != "help" and name not in subcommands:
                    subcommands.append(name)
        elif section in ("Flags", "Global Flags"):
            flag_match = _FLAG_LINE_RE.match(line)
            if flag_match:
                long_name = flag_match.group("long")
                short_name = flag_match.group("short")
                arg_type = flag_match.group("arg")
                spec = {
                    "short": short_name,
                    "takes_value": arg_type is not None,
                }
                if section == "Global Flags":
                    global_flags[long_name] = spec
                else:
                    flags[long_name] = spec

    return {
        "subcommands": tuple(subcommands),
        "flags": flags,
        "global_flags": global_flags,
    }


# Effectful shell


def _run_op(op_bin: str, args: tuple[str, ...]) -> str:
    result = subprocess.run(
        [op_bin, *args],
        capture_output=True,
        text=True,
        check=False,
    )
    return result.stdout or result.stderr


def _collect_command_tree(op_bin: str, path: tuple[str, ...]) -> dict[str, Any]:
    parsed = parse_help(_run_op(op_bin, (*path, "--help")))
    commands = {
        sub: _collect_command_tree(op_bin, (*path, sub))
        for sub in parsed["subcommands"]
    }
    return {
        "flags": dict(sorted(parsed["flags"].items())),
        "commands": dict(sorted(commands.items())),
    }


def collect_grammar(op_bin: str) -> dict[str, Any]:
    """Walk `op --help` and every subcommand's `--help` to build the grammar."""
    version = _run_op(op_bin, ("--version",)).strip()
    root_parsed = parse_help(_run_op(op_bin, ("--help",)))
    commands = {
        sub: _collect_command_tree(op_bin, (sub,)) for sub in root_parsed["subcommands"]
    }
    return {
        "op_version": version,
        "global_flags": dict(sorted(root_parsed["global_flags"].items())),
        "commands": dict(sorted(commands.items())),
    }


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="op-grammar-gen",
        description="Generate op-grammar.json from `op --help`.",
    )
    parser.add_argument(
        "--op-bin",
        default="op",
        help="path to the real `op` binary (default: op)",
    )
    parser.add_argument(
        "--output",
        default="-",
        help="output JSON path, or '-' for stdout (default: -)",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    grammar = collect_grammar(args.op_bin)
    rendered = json.dumps(grammar, indent=2, sort_keys=False) + "\n"
    if args.output == "-":
        sys.stdout.write(rendered)
    else:
        Path(args.output).write_text(rendered, encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
