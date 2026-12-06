# Claude Code harness notes

## CC Safety Net rulebooks

[CC Safety Net](https://github.com/kenryu42/claude-code-safety-net) enforces built-in `rm -rf` (outside the working directory) and `find -delete` blocks, plus two rulebooks from `nhooey/shell-skills`:

- `shell-hygiene`: blocks `pkill`, `killall`, `xargs kill`, `rsync --delete`, recursive `chmod`/`chown`, Homebrew and global npm changes, Nix garbage collection, `docker ... prune`, service changes, `defaults write`, `chmod` with common numeric modes (e.g. `755`, `0644`), `op read`, `op item get --reveal`, `gh auth token`, `gh auth status --show-token`, `gh config get oauth_token`, `security find-generic-password -w`, `secretspec run -- env`, and `secretspec run -- op ...`.
- `shell-hygiene-secrets`: blocks `op item get --format json`, `op document get`, `op run`, `op inject`, `op signin --raw`, and secret-printing `op`, `gh`, or `security` commands run through `nix run`.

A block reason tagged `[shell-hygiene/<rule>]` comes from these rulebooks.
Take the alternative the block names rather than working around it.

Known gaps not caught by the rulebooks (still governed by the skill rules):

- `sudo` (CC Safety Net analyzes the wrapped command instead of blocking `sudo`).
- `kill $(pgrep -f ...)` and `rm -rf "$DIR"/` with an empty variable.
- `secretspec run -- sh -c 'echo ...'` and `op --account my item get X --format json`.

## Deny rules

Claude Code deny rules may block any `kill` command containing `$` or a backtick so `kill` only receives a literal PID number.

## Preferences injection

Claude Code evaluates `!` command blocks to load user and project preferences next to the skill directory (`${CLAUDE_SKILL_DIR}`) and in `${CLAUDE_PROJECT_DIR}/.agents/skills/`:

- `shell-hygiene-commands-as-cli-tools.preferences.md`
- `shell-hygiene-long-options.preferences.md`

When a harness does not evaluate `!` blocks, read those files directly if they exist; the project file overrides the user file, and the user file overrides the defaults in each reference.
