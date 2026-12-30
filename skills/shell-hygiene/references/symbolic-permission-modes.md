# Symbolic permission modes

_Write the change you mean as a symbolic mode, `ug+rw`, never as a number._

## Rules

- **Use symbolic modes everywhere a tool accepts them.**
  Write `u`/`g`/`o`/`a` with `+`/`-`/`=` and `r`/`w`/`x`/`X`/`s`/`t` so untouched bits stay intact (`chmod u+x script.sh`, `chmod go-w file`, `chmod u=rw,go= key`).
  Avoid octal modes (`755`, `644`, `600`, `775`, `777`), which reset all twelve permission bits at once.
- **Use `=` for exact modes and `X` for recursive changes.**
  Use `chmod u=rw,g=r,o= app.conf` when creating a file with an exact mode.
  Use `X`, never `x`, recursively (`chmod -R u+rwX,go+rX dir`) so directories stay traversable and plain files do not become executable.
- **Apply outside interactive `chmod` too.**
  Use symbolic modes in `install -m`, `mkdir -m`, `umask u=rwx,g=rx,o=`, Ansible (`mode: "u=rw,g=r,o="`), and Dockerfiles (`RUN chmod u+x`).
  Where a format only accepts numbers (Nix `mode = "0600"`, Python `os.chmod`), add a comment with the symbolic meaning (`# u=rw,go=`).
- **Describe permissions symbolically.**
  Report modes as "owner read-write, no access for group or other (`u=rw,go=`)" or quote `ls -l` (`-rw-------`), not `600`.

For recursive changes and permissions outside the project, see [no-machine-wide-changes.md](no-machine-wide-changes.md).
For octal-to-symbolic translation tables, see [../model-tiers/standard.md](../model-tiers/standard.md).
For Claude Code `command-guard` enforcement, see [../harness/claude-code.md](../harness/claude-code.md).
