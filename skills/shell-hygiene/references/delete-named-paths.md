# Delete named paths

_List first, then delete the paths you created, by name._

## Rules

- **Use version control for tracked or staged paths.**
  Remove files and directories managed by version control (including staged, uncommitted paths) with the VCS facility (for example `git rm <path>` or `git rm -r <dir>`), never `rm` or `trash`, so every `rm` and `trash` invocation operates strictly on untracked, unstaged paths.
- **Delete named paths only.**
  Never delete with globs (`rm -rf *`, `.*`, `./*`, `/tmp/*`), unchecked variables (`rm -rf "$DIR"/`), or unseen `find ... -delete` / `find ... -exec rm`.
  Guard variable paths with `${DIR:?}/name` so an empty variable aborts.
  Run `find ... -print` first, read the output, then delete named paths.
- **Preview destructive syncs and avoid clobbering.**
  Run `rsync --dry-run --delete` before `rsync --delete`, or sync into a fresh directory.
  Use `mv -n` / `cp -n` (or `--no-clobber` with GNU coreutils) or check with `ls` before overwriting; never truncate an existing file you did not create with `> file`.
- **Isolate temporary files.**
  Put temporary files in the session's scratch directory or one `mktemp -d` directory you record, so cleanup is `rm -rf` of that single recorded path.
- **Broad deletes require user review.**
  Show the listing (`ls`, `find -print`, `du -sh`), file count, and total size, and delete only after approval.
  "Clean up" means only the paths you created, not the enclosing directory.

Note: `rm`, `mv`, `cp`, `du`, and `mktemp` stay short on macOS BSD builds; use `--recursive --force` and `--no-clobber` where GNU coreutils runs (see [long-options.md](long-options.md)).

Related peer skills: `git-hygiene-and-workflows` (git deletions) and `macos-maintenance` (`/usr/bin/trash` for ad-hoc macOS deletes outside repository code).
For worked comparison tables, see [../model-tiers/standard.md](../model-tiers/standard.md).
For Claude Code `command-guard` enforcement, see [../harness/claude-code.md](../harness/claude-code.md).
