# Claude Code harness notes

## Command-guard enforcement

Shell-safety and secret-printing rules for `shell-hygiene` live declaratively in `linters/shell-hygiene/check-fragments.yaml` (`norma` v`1.0` `command-guard` rules with `parser: shell_ast`) and are enforced at `PreToolUse` by standalone `bin/command-guard` hook binaries alongside CC Safety Net's built-in `rm -rf` (outside the working directory) and `find -delete` blocks:

- Process targeting and destructive deletes: blocks `pkill`, `killall`, `xargs kill`/`pkill`/`killall`, and `rsync --delete`.
- Permissions and machine-wide scope: blocks recursive `chmod`/`chown`, common octal `chmod` modes (such as `755` or `0644`), Homebrew mutations and `brew services`, global `npm`, Nix garbage collection, `docker ... prune`, `launchctl`/`systemctl` unit mutations, and `defaults write`.
- Secret-printing commands: blocks `op read`, `op run`, `op inject`, `op document get`, `op signin --raw`, `op item --reveal`/`--otp`, `op item get`/`create`/`edit --format` (while allowing `op item list --format json`), `gh auth token`, `gh auth status --show-token`/`-t`, `gh config get oauth_token`, `security -w`/`-g`/`dump-keychain`, `secretspec run -- env`/`printenv`/`op`, and secret-printing `nix run` invocations.

Take the alternative the block names rather than working around it.

Known gaps not caught by `command-guard` (still governed by the skill rules):

- `kill $(pgrep -f ...)` and `rm -rf "$DIR"/` with an empty variable.
- `secretspec run -- sh -c 'echo ...'` and `op --account my item get X --format json`.

## Deny rules

Claude Code deny rules may block any `kill` command containing `$` or a backtick so `kill` only receives a literal PID number.

## Preferences injection

Claude Code evaluates `!` command blocks to load user and project preferences next to the skill directory (`${CLAUDE_SKILL_DIR}`) and in `${CLAUDE_PROJECT_DIR}/.agents/skills/`:

- `shell-hygiene-commands-as-cli-tools.preferences.md`
- `shell-hygiene-long-options.preferences.md`

When a harness does not evaluate `!` blocks, read those files directly if they exist; the project file overrides the user file, and the user file overrides the defaults in each reference.
