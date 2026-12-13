# Scoped search paths

_Search only the project or named subdirectory you mean, never `/` or `$HOME`._

## Why broad walks fail on macOS

On macOS, Transparency, Consent, and Control (TCC) gates protected directories under `$HOME` such as `Desktop`, `Documents`, `Downloads`, and `Library`.
When a filesystem walker traverses `/` or `$HOME`, macOS attributes the access to the parent terminal application and raises modal privacy prompts that stall unattended runs or grant overly broad permissions to the whole terminal.
Even outside macOS, unbounded walks over `/` or `$HOME` waste I/O across caches, virtual mounts, and unrelated repositories.

## Rules

- **Start from a narrow root.**
  Point search and listing tools at the current repository (`.`) or an explicit subdirectory (such as `~/code` or `~/projects/app`) rather than `/` or `$HOME`.
- **Bound top-level home inspections.**
  When you only need immediate entries under `$HOME`, cap traversal depth explicitly instead of recursing:
  - `fd --max-depth 1 . ~`
  - `find ~ -maxdepth 1 -mindepth 1`
  - `ls -la ~`
- **Target specific paths inside a workspace.**
  Pass concrete directory or file arguments (`rg pattern src/`, `du -sh build/`) rather than running a recursive walker from an enclosing parent directory.

## Enforcement and preferences

The `Scoped search guard` hook enforces these boundaries automatically across recursive filesystem walkers without duplicating the walker list here.
Configure overrides in `shell-hygiene.preferences.md` (project `.agents/skills/shell-hygiene.preferences.md` overrides user `~/.agents/skills/shell-hygiene.preferences.md`, which overrides [../preferences.defaults.md](../preferences.defaults.md)):

- `Scoped search paths`: `block` (default), `remind`, or `off`.
- `Scoped search allow`: optional comma-separated list of extra allowed root paths.
