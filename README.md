# shell-skills

Coding-agent skills for shell commands that act only on what they name, packaged as a Nix flake.

An agent shares its machine with the user, other agent sessions and other projects.
A command that acts on everything matching a pattern — `pkill -f`, `rm -rf *`, `brew upgrade` — reaches all of them, not just the one thing the agent meant.
Each skill here names those commands, what they reach, and the narrower command to run instead.

Each skill is a self-contained directory under [`skills/`](skills/) with a `SKILL.md` that an agent loads on demand.
Skills are built by [`agent-skills-nix`](https://github.com/nhooey/agent-skills-nix) and expose their declarative [`norma`](https://github.com/nhooey/norma) v`1.0` check catalog via `passthru.checkFragments`.
Git commands have their own skill, [`git-hygiene-avoid-sweeping-operations`](https://github.com/nhooey/git-skills/tree/master/skills/git-hygiene-avoid-sweeping-operations) in git-skills.

## Skills

[`shell-hygiene`](skills/shell-hygiene/SKILL.md) routes to topic references loaded on demand, plus Claude Code harness notes ([`harness/claude-code.md`](skills/shell-hygiene/harness/claude-code.md)) and optional worked tables ([`model-tiers/standard.md`](skills/shell-hygiene/model-tiers/standard.md)):

| Topic                                                                                         | What it does                                                                                                                                                   |
| --------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`target-processes-by-pid`](skills/shell-hygiene/references/target-processes-by-pid.md)       | Signal only the PID you started or confirmed; no `pkill`, `killall`, `pgrep -f \| xargs kill` or port-based kills.                                             |
| [`delete-named-paths`](skills/shell-hygiene/references/delete-named-paths.md)                 | List, then delete the paths you created by name; no globs, unchecked variables or unseen `find -delete`.                                                       |
| [`scoped-search-paths`](skills/shell-hygiene/references/scoped-search-paths.md)               | Scope recursive searches, `find`, `grep`, and disk-usage walks to the project or a named subdirectory, never `/` or `$HOME`.                                   |
| [`no-machine-wide-changes`](skills/shell-hygiene/references/no-machine-wide-changes.md)       | Keep changes in the project; ask before `sudo`, global installs and upgrades, pruning, services and dotfiles.                                                  |
| [`symbolic-permission-modes`](skills/shell-hygiene/references/symbolic-permission-modes.md)   | Write permissions as symbolic modes such as `ug+rw`, never octal numbers like `755`, which reset every bit.                                                    |
| [`secrets-through-secretspec`](skills/shell-hygiene/references/secrets-through-secretspec.md) | Route HTTP/API tokens through Credentinel (`credentinel-daemon`); read non-HTTP local secrets through SecretSpec with a reason into one command's environment. |
| [`commands-as-cli-tools`](skills/shell-hygiene/references/commands-as-cli-tools.md)           | A command run twice becomes a committed tool with commands, options and a dev shell entry; documents name it.                                                  |
| [`long-options`](skills/shell-hygiene/references/long-options.md)                             | Written commands use `--recursive`, not `-r`, where the tool has it; macOS's BSD tools often don't.                                                            |
| [`readable-formatting`](skills/shell-hygiene/references/readable-formatting.md)               | Group trivial inline Python setup with `;` and keep clean indentation so each visual line is one conceptual step.                                              |

## Norma check fragments

[`linters/shell-hygiene/check-fragments.yaml`](linters/shell-hygiene/check-fragments.yaml) defines `shell-hygiene`'s declarative `norma` v`1.0` `command-guard` (`parser: shell_ast`) and `shellcheck` rules.
Both `packages.<system>.agent-skill-nhooey-shell-hygiene` and `packages.<system>.default` attach it via `passthru.checkFragments` so downstream flakes can pass the skill package directly to `norma.catalogs`.

## CC Safety Net rulebooks

Two rulebooks enforce these skills with [CC Safety Net](https://github.com/kenryu42/claude-code-safety-net), on top of its built-in `rm` and `find -delete` rules:

- [`shell-hygiene`](rulebooks/shell-hygiene/rulebook.json) blocks `pkill`, `killall`, `xargs kill`, `rsync --delete`, recursive `chmod` / `chown`, Homebrew and global npm changes, Nix garbage collection, `docker ... prune`, service changes, `defaults write`, `chmod` with a common numeric mode, and the commands that print a secret into the session: `op read`, `op item get --reveal`, `gh auth token`, `gh auth status --show-token`, `gh config get oauth_token`, `security find-generic-password -w`, `secretspec run -- env` and every `secretspec run -- op ...`.
  `op read` and `op item --reveal` stay at `rulebook_version` 1, which sees past an `op` global option such as `--account my`.
- [`shell-hygiene-secrets`](rulebooks/shell-hygiene-secrets/rulebook.json), a `rulebook_version` 2 rulebook whose rules match a command path, blocks the other `op` commands that print a secret: `op item get --format json` (while `op item list --format json` still works), `op document get`, `op run`, `op inject` and `op signin --raw`; and a secret-printing `op`, `gh` or `security` command run through `nix run`.

```bash
cc-safety-net rule add nhooey/shell-skills --only shell-hygiene --global
cc-safety-net rule add nhooey/shell-skills --only shell-hygiene-secrets --global
```

List `nix` under `transparent_wrappers` in CC Safety Net's `rules/rule.json`, so both rulebooks' rules also block their commands run through `nix develop --command` or `nix shell ... --command`:

```json
{ "transparent_wrappers": ["nix"] }
```

`nix` is the only transparent wrapper.
`secretspec` isn't one, since it runs `op` itself on the agent's behalf, so the `secretspec-run-op` rule blocks `secretspec run -- op ...` whatever `op` does.

`sudo` can't be blocked from a rulebook, because CC Safety Net analyzes the command it wraps.
The `op` rules miss 4 spellings, which their fixtures keep as known misses:

- an `op` global option that takes a value, before the subcommand:
  - `op --account my item get X --format json`;
  - `op --format json item get X`;
- `--format=JSON`;
- an `OP_FORMAT=json` prefix.

## Install

```bash
# Preview what installing every skill would change, without writing anything
nix run github:nhooey/shell-skills#preview

# Install all skills into the agent's skill directory
nix run github:nhooey/shell-skills#install
```

Package outputs:

- `agent-skills-nhooey-shell-all` — the aggregate of every skill (also `default`)
- `agent-skill-nhooey-shell-hygiene`

## Development

```bash
nix develop      # enter the dev shell; run `menu` to list commands
nix fmt          # nixfmt over *.nix, ruff over *.py, yamlfmt over *.yaml / *.yml, sentence-per-line over *.md
rulebook test --transparent-wrapper nix  # run the CC Safety Net rulebooks' fixtures through the pinned plugin's hook
citena verify --project citena --full-audit --public-only  # verify upstream citations and offline snapshots
nix flake check  # treefmt, skill package builds, skill checks, citena-verify, norma-check-fragments, rulebook fixtures, and unit tests
```
