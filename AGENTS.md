# shell-skills

Coding-agent skills for shell commands that act only on what they name, packaged as a Nix flake.
Each skill is a directory under `skills/` with a `SKILL.md`, built by `agent-skills-nix`.
Declarative `norma` v`1.0` check catalogs live under `linters/<skill>/check-fragments.yaml` and are exposed via `passthru.checkFragments`.
The rulebooks in `rulebooks/` hold the CC Safety Net rules that enforce them: `shell-hygiene` (`rulebook_version` 1) and `shell-hygiene-secrets` (`rulebook_version` 2, for rules that need a command path).
Upstream citations and offline snapshots live under `citena/` and are verified with `citena`.

## Build and test

- `nix develop`: enter the dev shell; `menu` lists its commands.
  Project AI skills are declared in `.agents/skills.yaml` (sync with `nix run github:nhooey/agent-skills-nix#reconcile`).
- `nix fmt`: nixfmt over `*.nix`, ruff over `*.py`, yamlfmt over `*.yaml`/`*.yml`, and `markdown-sentence-per-line` over `*.md` (excluding `citena/snapshots/**`).
- `citena verify --project citena --full-audit --public-only`: verify all `citena/` citation manifests and offline snapshots.
- `check-fragments verify`: validate `linters/shell-hygiene/check-fragments.yaml` against `norma`'s Draft 2020-12 schema, resolve staged configs, and run `command-guard` fixtures in `tests/fixtures/command-guard-fixtures.json`.
- `rulebook test --transparent-wrapper nix`: run each CC Safety Net rulebook's `tests` fixtures through the pinned plugin's hook (`scripts/rulebook.py`), with `nix` as a transparent wrapper as the checks run them.
  Add a fixture to the rulebook's `tests` for each rule, `block_args`, or `any_args` entry you add.
- `nix flake check`: `treefmt`, skill package builds, `skill-lock`, `skill-public-leak`, `skill-shipped-links`, `skills-manifest-schema`, `citena-verify`, `norma-check-fragments`, `cc-safety-net-rulebook-*`, and Python unit tests in `tests/`.
- `skill-checks.toml`: read by `agent-skills-nix`'s `skill-description` check.
  The skills in its `trigger-first` list under `[description]` open their description on "Load" and keep it within 500 characters.
