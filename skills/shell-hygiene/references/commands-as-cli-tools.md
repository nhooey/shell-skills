# Commands as command-line tools

_A command worth running twice is worth a name._

## Core rules

1. **Run twice, make it a tool.**
   Any command, pipeline, or script run a second time — or expected to run again — becomes a committed tool named for what it does, with a docstring/header documenting usage.
   Code backing a committed file becomes a tool even after one run; a probe behind a documented behaviour becomes a test or eval example.
   Project-agnostic tools go in a skill's `scripts/`.
   Nothing reusable lives in a scratchpad, shell history, or pasted reply blocks.
2. **Grow the existing tool.**
   Before creating a new script, check existing project tools, dev shell commands, `Makefile` targets, or package scripts and add a subcommand or option there.
   Prefer a few multi-command tools over many one-purpose scripts.
3. **Documents name the command.**
   READMEs, `AGENTS.md`, `CLAUDE.md`, skills, CI workflows, and plans invoke `tool sync --dry-run` rather than spelling out multi-line recipes.
   Simple self-evident single commands (`git log --oneline -5`, `nix flake check`) stay inline.
4. **Scratchpad holds data, not programs.**
   Follow `coding-agent-workflows` for scratchpad contents, naming, one-off inline checks, and file edits.

## Tool shape

- **Commands and options:** one executable per project area, subcommand tokens (`tool prepare`, `tool run`, `tool report`), long options only (`--parallel 2`, `--dry-run`, no one-letter aliases; see [long-options.md](long-options.md)), positional arguments only for targets, no hidden env-var behaviour absent from `--help`.
- **`--help` at every level:** tool and subcommands document purpose, arguments, and an example; module docstring or script header matches.
- **Language:** use the project's language; otherwise stdlib Python, or POSIX `sh` under ~30 lines when only composing commands; Bash only via `writeShellApplication` (explicit dependencies and `set -euo pipefail`).
- **Pure core, thin shell:** parsing, deciding, and formatting live in pure functions; I/O, subprocesses, printing, and exit live in a thin shell (for Python, follow `python-hygiene-functional-style`).
- **Tests and behaviour:** test the core in the project's suite (`nix flake check` where present); human output to stdout, diagnostics to stderr, `--json` for machine consumers; exit `0` success, `1` failure, `2` bad usage; mutating commands support `--dry-run` and never prompt interactively.
- **Layout:** place in the project's tool directory (`tools/`, `scripts/`, `cmd/`) with a descriptive name (`release-notes`, `cross_repo_wave.py`), never `run.sh`, `helper.py`, or `t2.py`.

## Dev shell integration

Where a project uses a Nix dev shell:

- Expose one dev shell command per entry point with a lowercase category and one-line `help` (see `nix-flakes`) so `menu` lists it.
- Keep the tool in its own file (`builtins.readFile`, `writeShellApplication`, or language packaging), never inline in a Nix `''...''` string.
- Supply dependencies from the dev shell (never instruct global installs) and run its tests in `nix flake check`.

Without Nix, commit and name the tool and list it in the README's development section.

## Preferences

Read `shell-hygiene-commands-as-cli-tools.preferences.md` next to this skill's folder, then `.agents/skills/shell-hygiene-commands-as-cli-tools.preferences.md` in the project, if either exists (project overrides user, user overrides defaults).
See [../harness/claude-code.md](../harness/claude-code.md) for Claude Code automatic injection and `coding-agent-workflows` for preferences conventions.

Defaults:

```markdown
- Tools folder: the project's existing one; `tools/` in a project without one
- Fallback language: Python, standard library only
```
