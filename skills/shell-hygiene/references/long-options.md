# Long options

_Spell out the option, `--recursive`, where the tool has a long form, so a command written down says what it does._

## Scope

Apply to any command someone will read later: scripts, Makefiles, CI files, dev shell commands, documents, READMEs, skills, plans, commit messages, pull request descriptions, and commands suggested to the user.
One-off commands typed in a session and not persisted are exempt.

## Where no long form exists

Check the tool that will actually run (`command -v <tool>`, `--help`, `man`, or `--version`/`--dry-run`).
Keep short options where the target build has no long form; never add `uname` platform branches just to use long options.

These macOS BSD builds reject long options (`illegal option -- -`) while GNU coreutils/findutils accept them:

| macOS tool      | Write there | GNU long form                   |
| --------------- | ----------- | ------------------------------- |
| `/bin/rm`       | `rm -r -f`  | `rm --recursive --force`        |
| `/bin/cp`       | `cp -R -p`  | `cp --recursive --preserve`     |
| `/bin/mv`       | `mv -n`     | `mv --no-clobber`               |
| `/bin/ln`       | `ln -s`     | `ln --symbolic`                 |
| `/bin/mkdir`    | `mkdir -p`  | `mkdir --parents`               |
| `/bin/ls`       | `ls -a`     | `ls --all`                      |
| `/bin/chmod`    | `chmod -R`  | `chmod --recursive`             |
| `/usr/bin/sed`  | `sed -n -E` | `sed --quiet --regexp-extended` |
| `/usr/bin/cut`  | `cut -d ,`  | `cut --delimiter ,`             |
| `/usr/bin/find` | `find -L`   | none in GNU `find` either       |

macOS's `grep`, `sort`, `head`, `xargs`, and `/usr/bin/trash` accept long options.
Scripts running inside a Nix dev shell with GNU coreutils on `PATH` use GNU long options; scripts targeting bare hosts keep short options where any platform lacks the long form.
Standard one-letter flags with no long form anywhere (`ssh -p`, `ssh -i`, `test -f`) stay short.

## Repository-authored tools

Tools committed to a repository define long options only (`--dry-run`, `--parallel 2`), with no one-letter aliases (see [commands-as-cli-tools.md](commands-as-cli-tools.md)).

## Preferences

Read `shell-hygiene-long-options.preferences.md` next to this skill's folder, then `.agents/skills/shell-hygiene-long-options.preferences.md` in the project, if either exists (project overrides user).
See [../harness/claude-code.md](../harness/claude-code.md) for Claude Code automatic injection and `coding-agent-workflows` for preferences conventions.

For short-to-long examples, see [../model-tiers/standard.md](../model-tiers/standard.md).
