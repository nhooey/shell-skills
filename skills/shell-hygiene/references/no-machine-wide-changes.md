# No machine-wide changes

_Change only the project; ask before anything machine-wide._

## Rules

- **Keep tools, packages, services, and config inside the project.**
  Prefer the project's dev shell, `nix shell`, `npx`, a virtualenv, foreground processes, and project-local config files over machine-wide commands.
- **Ask before running any command that affects other projects or users.**
  This includes `sudo`, recursive `chmod`/`chown` outside the project, `brew install`/`upgrade`/`cleanup`, `npm install -g`, `pip install` outside a venv, `cargo install`, `nix-collect-garbage -d`, `nix store gc`, `docker system prune`/`docker volume prune`, `launchctl`, `systemctl`, `brew services`, `defaults write`, `git config --global`, `npm config set`, and edits under `~` outside the project (`~/.zshrc`, `~/.bashrc`, `~/.config/...`, `~/.ssh/...`).
- **Explain impact and rollback before asking.**
  State what changes beyond the project, why the task needs it, and how to undo it, then wait for approval.
  On declaratively managed machines (Nix, Home Manager, dotfiles repo), make the change in that configuration rather than mutating live state.

When a permission change is agreed, write it symbolically (see [symbolic-permission-modes.md](symbolic-permission-modes.md)).
For worked comparison tables, see [../model-tiers/standard.md](../model-tiers/standard.md).
For Claude Code `command-guard` enforcement, see [../harness/claude-code.md](../harness/claude-code.md).
