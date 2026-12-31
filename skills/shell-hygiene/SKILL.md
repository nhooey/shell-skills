---
name: shell-hygiene
description: Load before shell deletes, process signals, chmod, secrets, sudo/global installs, or writing reusable scripts, Makefiles, and CLI recipes.
tags: [safety, style]
---

# Shell hygiene

_Act only on the processes, paths, permissions, secrets, and project scope you name._

Load the reference for the operation you are about to run.

## Core invariants

- Signal only confirmed literal PIDs (`ps -p <pid>`), never `pkill`/`killall`/`pgrep | xargs kill`.
- Delete only named untracked, unstaged paths after listing, never by glob or unchecked variable; remove anything in version control (including staged, uncommitted paths) with the VCS facility (e.g. `git rm` / `git rm -r`), never `rm` or `trash`.
- Scope recursive searches to the project or a named subdirectory, never `/` or `$HOME` (see [references/scoped-search-paths.md](references/scoped-search-paths.md)).
- Use symbolic `chmod` modes (`u+x`, `go-w`), never octal numbers.
- Route HTTP/API tokens through Credentinel (`credentinel-daemon`) so raw tokens never enter the agent's environment; read non-HTTP local secrets through SecretSpec with a reason at point of use, and never write secrets to disk or env files.
- Keep installs and config project-local; ask before machine-wide changes (`sudo`, `brew`, `npm -g`, `defaults write`, `git config --global`).
- Turn repeated commands into tested CLI tools; use long options in reusable scripts, docs, and Makefiles.
- Group trivial inline Python setup with `;` and use clean indentation for visual coherence so each visual line is one conceptual step.

## Topics

| When you are about to                                                                                    | Load                                                                                 |
| -------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------ |
| Stop, restart, or signal a process, or free a port                                                       | [references/target-processes-by-pid.md](references/target-processes-by-pid.md)       |
| Remove, overwrite, or move files or directories, or clean up after a task                                | [references/delete-named-paths.md](references/delete-named-paths.md)                 |
| Run a recursive search, find, grep, or disk-usage walk                                                   | [references/scoped-search-paths.md](references/scoped-search-paths.md)               |
| Run `sudo`, global installs/upgrades, prunes, service commands, or dotfile edits                         | [references/no-machine-wide-changes.md](references/no-machine-wide-changes.md)       |
| Run `chmod`, `install -m`, `mkdir -m`, `umask`, or write/describe a file mode                            | [references/symbolic-permission-modes.md](references/symbolic-permission-modes.md)   |
| Use an HTTP/API token, read a local secret, edit `secretspec.toml`, or handle a failed `secretspec` read | [references/secrets-through-secretspec.md](references/secrets-through-secretspec.md) |
| Write a repeated script/pipeline, or document a multi-step command recipe                                | [references/commands-as-cli-tools.md](references/commands-as-cli-tools.md)           |
| Write a reusable command in a script, Makefile, CI, doc, commit, or reply                                | [references/long-options.md](references/long-options.md)                             |
| Format an inline Python snippet with conceptual `;` grouping and clean indentation                       | [references/readable-formatting.md](references/readable-formatting.md)               |

## Harness and optional scaffolding

- Claude Code hooks, `command-guard` enforcement, deny rules, and preferences injection: [harness/claude-code.md](harness/claude-code.md)
- Optional worked comparison tables and step-by-step guardrails for smaller or earlier-era models: [model-tiers/standard.md](model-tiers/standard.md)

## Preferences

Read `shell-hygiene.preferences.md` beside this skill's folder, then `.agents/skills/shell-hygiene.preferences.md` in the project, if either exists.
A project's file overrides the user's, and the user's overrides [preferences.defaults.md](preferences.defaults.md).

## Related skills

When one of these applies and appears in your skill listing, load it without asking.
If it is missing, tell the user and ask whether to install it rather than applying it from memory.

- `git-hygiene-and-workflows`: git deletions (`git clean`, `git restore .`, `git reset --hard`).
- `macos-maintenance`: on macOS, send ad-hoc deletes outside repository code to Trash with `/usr/bin/trash`.
- `coding-agent-workflows`: scratchpad contents, naming, one-off inline checks, edit-tool rules, and preferences file resolution.
- `nix-flakes`: dev shell command categories, `help`, sorting, and scripts in their own files.
- `python-hygiene-functional-style`: pure functional core and thin shell for Python tools.
