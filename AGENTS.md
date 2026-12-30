# shell-skills

Coding-agent skills for shell commands that act only on what they name, packaged as a Nix flake.
Each skill is a directory under `skills/` with a `SKILL.md`, built by `agent-skills-nix`.
Declarative `norma` v`1.0` check catalogs live under `linters/<skill>/check-fragments.yaml` and are exposed via singular `passthru.checkFragments` on single-skill packages (`packages.<system>.agent-skill-nhooey-shell-hygiene`) and lossless `passthru.checkFragmentsBySkill` (`{ shell-hygiene = ...; }`) on the multi-skill aggregate (`packages.<system>.default` / `packages.<system>.agent-skills-nhooey-shell-all`).
Upstream citations and offline snapshots live under `citena/` (`kind: vcs_file` witnesses) and are verified with `citena`.

## Build and test

- `nix develop`: enter the dev shell; `menu` lists its commands.
  Project AI skills are declared in `.agents/skills.yaml` (sync with `nix run github:nhooey/agent-skills-nix#reconcile`).
- `nix fmt`: nixfmt over `*.nix`, ruff over `*.py`, yamlfmt over `*.yaml`/`*.yml`, and `markdown-sentence-per-line` over `*.md` (excluding `citena/snapshots/**`).
- `citena verify --project citena --full-audit --public-only`: verify all `citena/` citation manifests and offline snapshots.
- `check-fragments verify`: validate `linters/shell-hygiene/check-fragments.yaml` against `norma`'s Draft 2020-12 schema, run `norma resolve` and `norma check`, validate emitted `command-guard.yaml` and ShellCheck configs, and verify `norma audit-wiring` `external_enforcers` detection against `tests/fixtures/wiring/`.
- `nix flake check`: `treefmt`, skill package builds, `check-fragments-passthru`, `skill-lock`, `skill-public-leak`, `skill-shipped-links`, `skills-manifest-schema`, `citena-verify`, `norma-check-fragments`, and Python unit tests in `tests/`.
- `skill-checks.toml`: read by `agent-skills-nix`'s `skill-description` check.
  The skills in its `trigger-first` list under `[description]` open their description on "Load" and keep it within 500 characters.
