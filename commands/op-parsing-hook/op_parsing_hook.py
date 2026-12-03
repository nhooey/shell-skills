"""PreToolUse hook that parses Bash commands with `shfmt --to-json` and blocks
`op` invocations that print secrets.

Modes:
  op-parsing-hook [--grammar PATH]
      Claude Code PreToolUse hook mode: reads JSON from stdin, prints a deny
      decision JSON to stdout if a secret-printing `op` call is found, and
      exits 0.

  op-parsing-hook [--grammar PATH] --check COMMAND
      CLI check mode: exits 0 if COMMAND is allowed, 1 (with reason on stderr)
      if blocked.
"""

from __future__ import annotations

import argparse
import json
import os
import shlex
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable

DEFAULT_GRAMMAR = Path(__file__).resolve().parent / "op-grammar.json"

SHELL_NAMES = frozenset({"sh", "bash", "zsh", "dash", "ksh"})
SIMPLE_WRAPPERS = frozenset({"command", "builtin", "exec", "nohup", "time"})
TIMEOUT_VALUE_FLAGS = frozenset({"-k", "--kill-after", "-s", "--signal"})
NICE_VALUE_FLAGS = frozenset({"-n", "--adjustment"})
SUDO_VALUE_FLAGS = frozenset(
    {
        "-u",
        "--user",
        "-g",
        "--group",
        "-C",
        "-h",
        "--host",
        "-p",
        "--prompt",
        "-r",
        "-t",
        "-T",
        "-U",
    }
)
XARGS_VALUE_FLAGS = frozenset(
    {
        "-I",
        "-J",
        "-L",
        "-n",
        "-P",
        "-s",
        "-d",
        "-E",
        "-a",
        "--arg-file",
        "--delimiter",
        "--eof",
        "--max-args",
        "--max-chars",
        "--max-lines",
        "--max-procs",
        "--replace",
    }
)


@dataclass(frozen=True)
class ParsedOpCall:
    command_path: tuple[str, ...]
    flags: dict[str, tuple[str, ...]]
    positionals: tuple[str, ...]


@dataclass(frozen=True)
class Block:
    rule: str
    reason: str


# Pure core: shfmt AST traversal


def _word_parts_text(parts: list[dict[str, Any]]) -> str:
    chunks: list[str] = []
    for part in parts:
        ptype = part.get("Type")
        if ptype == "Lit":
            chunks.append(part.get("Value", ""))
        elif ptype == "SglQuoted":
            chunks.append(part.get("Value", ""))
        elif ptype == "DblQuoted":
            chunks.append(_word_parts_text(part.get("Parts") or []))
        elif ptype == "ParamExp":
            param = (part.get("Param") or {}).get("Value", "")
            chunks.append(f"${param}")
    return "".join(chunks)


def word_to_text(word: dict[str, Any] | None) -> str:
    if not word:
        return ""
    return _word_parts_text(word.get("Parts") or [])


def _collect_substs_from_parts(
    parts: list[dict[str, Any]],
    env: dict[str, str],
) -> tuple[tuple[tuple[str, ...], dict[str, str]], ...]:
    calls: list[tuple[tuple[str, ...], dict[str, str]]] = []
    for part in parts:
        ptype = part.get("Type")
        if ptype in ("CmdSubst", "ProcSubst"):
            calls.extend(extract_calls_from_stmts(part.get("Stmts") or [], env))
        elif ptype == "DblQuoted":
            calls.extend(_collect_substs_from_parts(part.get("Parts") or [], env))
        elif ptype == "ParamExp":
            exp = part.get("Exp") or {}
            if exp.get("Word"):
                calls.extend(
                    _collect_substs_from_parts(exp["Word"].get("Parts") or [], env)
                )
    return tuple(calls)


def _extract_assign_pairs(
    assigns: list[dict[str, Any]],
) -> tuple[tuple[str, str], ...]:
    pairs: list[tuple[str, str]] = []
    for assign in assigns:
        name = (assign.get("Name") or {}).get("Value")
        if name:
            value = word_to_text(assign.get("Value"))
            pairs.append((name, value))
    return tuple(pairs)


def extract_calls_from_stmt(
    stmt: dict[str, Any] | None,
    shell_vars: dict[str, str],
    exported_env: dict[str, str],
) -> tuple[
    tuple[tuple[str, ...], dict[str, str]],
    dict[str, str],
    dict[str, str],
]:
    """Return (calls, updated_shell_vars, updated_exported_env) for one Stmt."""
    if not stmt:
        return ((), shell_vars, exported_env)

    calls: list[tuple[tuple[str, ...], dict[str, str]]] = []
    for redir in stmt.get("Redirs") or []:
        word = redir.get("Word")
        if word:
            calls.extend(
                _collect_substs_from_parts(word.get("Parts") or [], exported_env)
            )

    cmd = stmt.get("Cmd")
    if not cmd:
        return (tuple(calls), shell_vars, exported_env)

    ctype = cmd.get("Type")
    if ctype == "CallExpr":
        assigns = cmd.get("Assigns") or []
        args = cmd.get("Args") or []
        for assign in assigns:
            val = assign.get("Value")
            if val:
                calls.extend(
                    _collect_substs_from_parts(val.get("Parts") or [], exported_env)
                )
        for arg in args:
            calls.extend(
                _collect_substs_from_parts(arg.get("Parts") or [], exported_env)
            )
        pairs = _extract_assign_pairs(assigns)
        if not args:
            new_shell = {**shell_vars, **dict(pairs)}
            new_exported = {
                **exported_env,
                **{k: v for k, v in pairs if k in exported_env},
            }
            return (tuple(calls), new_shell, new_exported)

        call_env = {**exported_env, **dict(pairs)}
        argv = tuple(word_to_text(arg) for arg in args)
        calls.append((argv, call_env))
        return (tuple(calls), shell_vars, exported_env)

    if ctype == "DeclClause":
        variant = (cmd.get("Variant") or {}).get("Value", "")
        new_shell = dict(shell_vars)
        new_exported = dict(exported_env)
        for assign in cmd.get("Args") or []:
            val = assign.get("Value")
            if val:
                calls.extend(
                    _collect_substs_from_parts(val.get("Parts") or [], exported_env)
                )
            name = (assign.get("Name") or {}).get("Value")
            if not name:
                continue
            if val is not None:
                text = word_to_text(val)
                new_shell[name] = text
                if variant == "export" or name in new_exported:
                    new_exported[name] = text
            elif variant == "export" and name in new_shell:
                new_exported[name] = new_shell[name]
        return (tuple(calls), new_shell, new_exported)

    if ctype == "BinaryCmd":
        c_x, sv, ev = extract_calls_from_stmt(cmd.get("X"), shell_vars, exported_env)
        c_y, sv, ev = extract_calls_from_stmt(cmd.get("Y"), sv, ev)
        return (tuple(calls) + c_x + c_y, sv, ev)

    if ctype in ("Subshell", "Block"):
        sub_calls = extract_calls_from_stmts(
            cmd.get("Stmts") or [], exported_env, shell_vars
        )
        return (tuple(calls) + sub_calls, shell_vars, exported_env)

    if ctype == "IfClause":
        sub: list[tuple[tuple[str, ...], dict[str, str]]] = list(calls)
        sub.extend(
            extract_calls_from_stmts(cmd.get("Cond") or [], exported_env, shell_vars)
        )
        sub.extend(
            extract_calls_from_stmts(cmd.get("Then") or [], exported_env, shell_vars)
        )
        if cmd.get("Else"):
            c_else, _, _ = extract_calls_from_stmt(
                {"Cmd": cmd["Else"]}, shell_vars, exported_env
            )
            sub.extend(c_else)
        return (tuple(sub), shell_vars, exported_env)

    if ctype in ("WhileClause", "ForClause"):
        sub = list(calls)
        sub.extend(
            extract_calls_from_stmts(cmd.get("Cond") or [], exported_env, shell_vars)
        )
        loop = cmd.get("Loop") or {}
        for item in loop.get("Items") or []:
            sub.extend(
                _collect_substs_from_parts(item.get("Parts") or [], exported_env)
            )
        sub.extend(
            extract_calls_from_stmts(cmd.get("Do") or [], exported_env, shell_vars)
        )
        return (tuple(sub), shell_vars, exported_env)

    if ctype == "CaseClause":
        sub = list(calls)
        if cmd.get("Word"):
            sub.extend(
                _collect_substs_from_parts(cmd["Word"].get("Parts") or [], exported_env)
            )
        for item in cmd.get("Items") or []:
            sub.extend(
                extract_calls_from_stmts(
                    item.get("Stmts") or [], exported_env, shell_vars
                )
            )
        return (tuple(sub), shell_vars, exported_env)

    if ctype == "FuncDecl":
        body_calls, _, _ = extract_calls_from_stmt(
            cmd.get("Body"), shell_vars, exported_env
        )
        return (tuple(calls) + body_calls, shell_vars, exported_env)

    if ctype in ("TimeClause", "CoprocClause"):
        inner_calls, sv, ev = extract_calls_from_stmt(
            cmd.get("Stmt"), shell_vars, exported_env
        )
        return (tuple(calls) + inner_calls, sv, ev)

    return (tuple(calls), shell_vars, exported_env)


def extract_calls_from_stmts(
    stmts: list[dict[str, Any]],
    exported_env: dict[str, str] | None = None,
    shell_vars: dict[str, str] | None = None,
) -> tuple[tuple[tuple[str, ...], dict[str, str]], ...]:
    sv = dict(shell_vars or {})
    ev = dict(exported_env or {})
    collected: list[tuple[tuple[str, ...], dict[str, str]]] = []
    for stmt in stmts:
        stmt_calls, sv, ev = extract_calls_from_stmt(stmt, sv, ev)
        collected.extend(stmt_calls)
    return tuple(collected)


def extract_calls(
    ast: dict[str, Any],
) -> tuple[tuple[tuple[str, ...], dict[str, str]], ...]:
    return extract_calls_from_stmts(ast.get("Stmts") or [])


# Pure core: wrapper unwrapping


def _skip_wrapper_flags(
    args: tuple[str, ...],
    value_flags: frozenset[str],
    extra_positional_count: int = 0,
) -> tuple[str, ...]:
    idx = 0
    while idx < len(args):
        tok = args[idx]
        if tok == "--":
            idx += 1
            break
        if tok in value_flags:
            idx += 2
            continue
        if tok.startswith("-") and tok != "-":
            idx += 1
            continue
        break
    return args[idx + extra_positional_count :]


def _unwrap_env(
    args: tuple[str, ...],
    env: dict[str, str],
) -> tuple[tuple[str, ...], dict[str, str]]:
    new_env = dict(env)
    idx = 0
    while idx < len(args):
        tok = args[idx]
        if tok == "--":
            idx += 1
            break
        if tok in ("-i", "--ignore-environment", "-0", "--null", "-v", "--debug"):
            if tok in ("-i", "--ignore-environment"):
                new_env = {}
            idx += 1
            continue
        if tok in ("-u", "--unset", "-C", "--chdir"):
            if tok in ("-u", "--unset") and idx + 1 < len(args):
                new_env.pop(args[idx + 1], None)
            idx += 2
            continue
        if tok.startswith("--unset="):
            new_env.pop(tok.split("=", 1)[1], None)
            idx += 1
            continue
        if tok in ("-S", "--split-string") and idx + 1 < len(args):
            split_tokens = tuple(shlex.split(args[idx + 1]))
            return _unwrap_env(split_tokens + args[idx + 2 :], new_env)
        if tok.startswith("-") and tok != "-":
            idx += 1
            continue
        if "=" in tok and not tok.startswith("="):
            name, value = tok.split("=", 1)
            if name.replace("_", "").isalnum():
                new_env[name] = value
                idx += 1
                continue
        break
    return (args[idx:], new_env)


def _unwrap_nix(args: tuple[str, ...]) -> tuple[str, ...] | None:
    if not args:
        return None
    idx = 0
    # Skip nix global flags before subcommand
    while idx < len(args) and args[idx].startswith("-"):
        tok = args[idx]
        if tok in (
            "--option",
            "--extra-experimental-features",
            "--experimental-features",
        ):
            idx += 3 if tok == "--option" else 2
        else:
            idx += 1
    if idx >= len(args):
        return None
    sub = args[idx]
    rest = args[idx + 1 :]

    if sub in ("develop", "shell"):
        for pos, tok in enumerate(rest):
            if tok in ("--command", "-c") and pos + 1 < len(rest):
                return rest[pos + 1 :]
        return None

    if sub == "run":
        ref = ""
        dash_idx = -1
        for pos, tok in enumerate(rest):
            if tok == "--":
                dash_idx = pos
                break
            if not tok.startswith("-") and not ref:
                ref = tok
        if ref and (
            "_1password-cli" in ref or ref.endswith("#op") or ref.endswith("/op")
        ):
            op_args = rest[dash_idx + 1 :] if dash_idx != -1 else ()
            return ("op", *op_args)
    return None


def _unwrap_secretspec(args: tuple[str, ...]) -> tuple[str, ...] | None:
    if not args:
        return None
    # Find `run` then `--`
    saw_run = False
    for pos, tok in enumerate(args):
        if tok == "--" and saw_run and pos + 1 < len(args):
            return args[pos + 1 :]
        if not saw_run and not tok.startswith("-"):
            if tok == "run":
                saw_run = True
            else:
                return None
    return None


def _extract_shell_c_script(args: tuple[str, ...]) -> str | None:
    idx = 0
    while idx < len(args):
        tok = args[idx]
        if tok == "--":
            return None
        if tok == "-c" and idx + 1 < len(args):
            return args[idx + 1]
        if tok.startswith("-") and not tok.startswith("--") and "c" in tok[1:]:
            if idx + 1 < len(args):
                return args[idx + 1]
        if not tok.startswith("-"):
            return None
        idx += 1
    return None


def unwrap_to_op_calls(
    argv: tuple[str, ...],
    env: dict[str, str],
    parse_shell: Callable[[str], dict[str, Any] | None],
    depth: int = 0,
) -> tuple[tuple[tuple[str, ...], dict[str, str]], ...]:
    """Unwrap wrappers and nested `sh -c` scripts to find all `op` invocations."""
    if not argv or depth > 8:
        return ()

    cmd_name = os.path.basename(argv[0])
    rest = argv[1:]

    if cmd_name == "op":
        return ((argv, env),)

    if cmd_name == "env":
        inner_argv, inner_env = _unwrap_env(rest, env)
        return unwrap_to_op_calls(inner_argv, inner_env, parse_shell, depth + 1)

    if cmd_name in SIMPLE_WRAPPERS:
        inner_argv = _skip_wrapper_flags(rest, frozenset())
        return unwrap_to_op_calls(inner_argv, env, parse_shell, depth + 1)

    if cmd_name == "nice":
        inner_argv = _skip_wrapper_flags(rest, NICE_VALUE_FLAGS)
        return unwrap_to_op_calls(inner_argv, env, parse_shell, depth + 1)

    if cmd_name == "sudo":
        inner_argv = _skip_wrapper_flags(rest, SUDO_VALUE_FLAGS)
        return unwrap_to_op_calls(inner_argv, env, parse_shell, depth + 1)

    if cmd_name == "timeout":
        inner_argv = _skip_wrapper_flags(
            rest, TIMEOUT_VALUE_FLAGS, extra_positional_count=1
        )
        return unwrap_to_op_calls(inner_argv, env, parse_shell, depth + 1)

    if cmd_name == "xargs":
        inner_argv = _skip_wrapper_flags(rest, XARGS_VALUE_FLAGS)
        return unwrap_to_op_calls(inner_argv, env, parse_shell, depth + 1)

    if cmd_name == "nix":
        inner_argv = _unwrap_nix(rest)
        if inner_argv:
            return unwrap_to_op_calls(inner_argv, env, parse_shell, depth + 1)
        return ()

    if cmd_name == "secretspec":
        inner_argv = _unwrap_secretspec(rest)
        if inner_argv:
            return unwrap_to_op_calls(inner_argv, env, parse_shell, depth + 1)
        return ()

    if cmd_name in SHELL_NAMES:
        script = _extract_shell_c_script(rest)
        if script:
            nested_ast = parse_shell(script)
            if nested_ast:
                nested_calls = extract_calls_from_stmts(
                    nested_ast.get("Stmts") or [], exported_env=env
                )
                results: list[tuple[tuple[str, ...], dict[str, str]]] = []
                for n_argv, n_env in nested_calls:
                    results.extend(
                        unwrap_to_op_calls(n_argv, n_env, parse_shell, depth + 1)
                    )
                return tuple(results)

    return ()


# Pure core: op grammar-driven argv parsing


def _build_flag_lookup(
    global_flags: dict[str, dict[str, Any]],
    local_flags: dict[str, dict[str, Any]],
) -> tuple[dict[str, bool], dict[str, tuple[str, bool]]]:
    """Return (long_takes_value, short_to_long_and_takes_value)."""
    long_map: dict[str, bool] = {}
    short_map: dict[str, tuple[str, bool]] = {}
    for source in (global_flags, local_flags):
        for long_name, spec in source.items():
            takes = bool(spec.get("takes_value"))
            long_map[long_name] = takes
            short_name = spec.get("short")
            if short_name:
                short_map[short_name] = (long_name, takes)
    return (long_map, short_map)


def parse_op_argv(argv: tuple[str, ...], grammar: dict[str, Any]) -> ParsedOpCall:
    """Parse an `op` invocation against `op-grammar.json`."""
    global_flags: dict[str, dict[str, Any]] = grammar.get("global_flags") or {}
    current_node: dict[str, Any] = grammar
    command_path: list[str] = []
    flags: dict[str, list[str]] = {}
    positionals: list[str] = []

    tokens = argv[1:]
    idx = 0
    end_of_flags = False

    while idx < len(tokens):
        tok = tokens[idx]
        if end_of_flags:
            positionals.append(tok)
            idx += 1
            continue

        if tok == "--":
            end_of_flags = True
            idx += 1
            continue

        local_flags: dict[str, dict[str, Any]] = current_node.get("flags") or {}
        long_map, short_map = _build_flag_lookup(global_flags, local_flags)

        if tok.startswith("--"):
            if "=" in tok:
                flag_name, value = tok.split("=", 1)
                flags.setdefault(flag_name, []).append(value)
                idx += 1
                continue
            takes_value = long_map.get(tok, False)
            if takes_value and idx + 1 < len(tokens):
                flags.setdefault(tok, []).append(tokens[idx + 1])
                idx += 2
            else:
                flags.setdefault(tok, []).append("true")
                idx += 1
            continue

        if tok.startswith("-") and len(tok) > 1:
            if tok in short_map:
                long_name, takes_value = short_map[tok]
                if takes_value and idx + 1 < len(tokens):
                    flags.setdefault(long_name, []).append(tokens[idx + 1])
                    idx += 2
                else:
                    flags.setdefault(long_name, []).append("true")
                    idx += 1
                continue
            # Bundled short flags (e.g. -hf)
            for ch in tok[1:]:
                short_key = f"-{ch}"
                if short_key in short_map:
                    long_name, _ = short_map[short_key]
                    flags.setdefault(long_name, []).append("true")
                else:
                    flags.setdefault(short_key, []).append("true")
            idx += 1
            continue

        subcommands: dict[str, Any] = current_node.get("commands") or {}
        if not positionals and tok in subcommands:
            command_path.append(tok)
            current_node = subcommands[tok]
        else:
            positionals.append(tok)
        idx += 1

    return ParsedOpCall(
        command_path=tuple(command_path),
        flags={k: tuple(v) for k, v in flags.items()},
        positionals=tuple(positionals),
    )


# Pure core: secret-printing policy


def _effective_format(parsed: ParsedOpCall, env: dict[str, str]) -> str:
    fmt_values = parsed.flags.get("--format")
    if fmt_values:
        return fmt_values[-1].lower()
    return env.get("OP_FORMAT", "").lower()


def evaluate_op_call(parsed: ParsedOpCall, env: dict[str, str]) -> Block | None:
    """Return a Block if the parsed `op` call prints a secret, else None."""
    if "--help" in parsed.flags or "--version" in parsed.flags:
        return None

    path = parsed.command_path
    if not path:
        return None

    if path[0] == "read":
        return Block(
            rule="op-read",
            reason=(
                "Prints a secret into the session. Read it through SecretSpec "
                'into the one command that needs it: `secretspec get --reason "…" KEY`.'
            ),
        )

    if path[0] == "item":
        if "--reveal" in parsed.flags or "--otp" in parsed.flags:
            return Block(
                rule="op-item-reveal",
                reason=(
                    "Prints a concealed field or a one-time code into the session. "
                    'Read it through SecretSpec: `secretspec get --reason "…" KEY`. '
                    "`op item get <id> --fields <field>` still shows a field that isn't concealed."
                ),
            )
        sub = path[1] if len(path) > 1 else ""
        if sub != "list" and _effective_format(parsed, env) == "json":
            return Block(
                rule="op-item-format",
                reason=(
                    "`op item` with JSON output prints concealed fields. "
                    'Read the secret through SecretSpec: `secretspec get --reason "…" KEY`. '
                    "`op item list --format json` still works."
                ),
            )

    if path[:2] == ("document", "get"):
        return Block(
            rule="op-document-get",
            reason=(
                "Prints a stored document into the session or writes it to a file. "
                "Ask the user, or read it through SecretSpec into the one command that needs it."
            ),
        )

    if path[0] == "run":
        return Block(
            rule="op-run",
            reason=(
                "Loads secrets into a command, and `--no-masking` or any change "
                "to a value gets them past its output masking. "
                'Use `secretspec run --reason "…" -- <command>`.'
            ),
        )

    if path[0] == "inject":
        return Block(
            rule="op-inject",
            reason=(
                "Writes every secret a template names into the session or a file. "
                "Read each through SecretSpec into the one command that needs it: "
                '`secretspec get --reason "…" KEY`.'
            ),
        )

    if path[0] == "signin" and "--raw" in parsed.flags:
        return Block(
            rule="op-signin-raw",
            reason=(
                "Prints a 1Password session token into the session. "
                "Let SecretSpec talk to 1Password."
            ),
        )

    return None


def check_command(
    command: str,
    grammar: dict[str, Any],
    parse_shell: Callable[[str], dict[str, Any] | None],
) -> Block | None:
    """Parse a Bash command string and return the first blocking violation, if any."""
    ast = parse_shell(command)
    if not ast:
        return None

    for argv, env in extract_calls(ast):
        for op_argv, op_env in unwrap_to_op_calls(argv, env, parse_shell):
            parsed = parse_op_argv(op_argv, grammar)
            block = evaluate_op_call(parsed, op_env)
            if block is not None:
                return block
    return None


def hook_decision(
    payload: dict[str, Any],
    grammar: dict[str, Any],
    parse_shell: Callable[[str], dict[str, Any] | None],
) -> dict[str, Any] | None:
    """Evaluate a Claude Code PreToolUse payload and return a deny response or None."""
    if payload.get("tool_name") != "Bash":
        return None
    command = (payload.get("tool_input") or {}).get("command")
    if not isinstance(command, str) or not command.strip():
        return None
    block = check_command(command, grammar, parse_shell)
    if block is None:
        return None
    return {
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": f"Blocked by op-parsing-hook ({block.rule}): {block.reason}",
        }
    }


# Effectful shell


def parse_shell_with_shfmt(command: str) -> dict[str, Any] | None:
    result = subprocess.run(
        ["shfmt", "--to-json"],
        input=command,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0 or not result.stdout.strip():
        return None
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError:
        return None


def load_grammar(path: Path) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="op-parsing-hook",
        description="PreToolUse hook that parses Bash commands and blocks secret-printing `op` calls.",
    )
    parser.add_argument(
        "--grammar",
        type=Path,
        default=DEFAULT_GRAMMAR,
        help="path to op-grammar.json (default: bundled grammar)",
    )
    parser.add_argument(
        "--check",
        metavar="COMMAND",
        help="check a single shell command instead of reading PreToolUse JSON from stdin",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    grammar = load_grammar(args.grammar)

    if args.check is not None:
        block = check_command(args.check, grammar, parse_shell_with_shfmt)
        if block is None:
            return 0
        sys.stderr.write(f"Blocked ({block.rule}): {block.reason}\n")
        return 1

    raw = sys.stdin.read()
    if not raw.strip():
        return 0
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        return 0

    decision = hook_decision(payload, grammar, parse_shell_with_shfmt)
    if decision is not None:
        sys.stdout.write(json.dumps(decision) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
