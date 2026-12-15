# Readable command formatting

_Shape shell commands and inline snippets so each visual line represents one conceptual step, readable at a glance._

## Multi-line shell commands with `\` and indentation

Wrap long shell commands across multiple lines with trailing `\` instead of emitting horizontal walls of flags and arguments.
Use consistent 2-space continuation indentation so the command hierarchy reads top-to-bottom with visual coherence.

- **Break on semantic boundaries:** keep each flag and its value together on one line (`--repo owner/repo \`), never split an option from its argument.
- **Indent consistently:** align continuation lines 2 spaces under the command, and indent nested subcommands or grouped arguments another 2 spaces when it clarifies structure.
- **One pipeline or chain stage per line:** place `|` and `&&` transitions on fresh lines so data flow is obvious at a glance.
- **Do not over-wrap short commands:** keep a brief command with one or two short flags on a single line.

Before:

```sh
git -C /path/to/repo worktree add -b feat-branch /path/to/repo.worktrees/feat-branch origin/master && gh pr view 42 --repo owner/repo --json state,title,url
```

After:

```sh
git -C /path/to/repo \
  worktree add \
    --branch feat-branch \
    /path/to/repo.worktrees/feat-branch \
    origin/master \
  && gh pr view 42 \
    --repo owner/repo \
    --json state,title,url
```

## Conceptual grouping with `;` in inline Python

In short inline `python3 -c` snippets, avoid wasting vertical lines on uninteresting ceremony such as separate lines for trivial imports or one-variable assignments.
Group tightly related boilerplate on a single line with `;` so each visual line corresponds to one conceptual step (load, transform, output), making the snippet immediately understandable at a glance.

- **Group trivial setup with `;`:** combine imports and simple path/load bindings on one line when they carry no branching or subtlety.
- **Keep each conceptual step on its own line:** separate loading, filtering/mutation, and writing/printing onto distinct indented lines.
- **Promote once control flow grows:** never cram nested loops or conditionals onto one line; switch to a `python3 - <<'PYEOF'` heredoc or a standalone script once the snippet exceeds a few conceptual lines.

Before:

```sh
python3 -c '
import json
import os
path = os.path.expanduser("~/.config/app/settings.json")
with open(path) as f:
    data = json.load(f)
print(data.get("editorMode"))
print(data.get("vimInsertFirst"))
'
```

After:

```sh
python3 -c '
import json, os; path = os.path.expanduser("~/.config/app/settings.json")
data = json.load(open(path))
print(data.get("editorMode"), data.get("vimInsertFirst"))
'
```

## Interaction with prefix-matchable tool allowlists

Multi-line `\` continuations keep the binary and subcommand at the start of the command, preserving prefix-matchable allowlists.
When a sandboxed runner requires standalone single commands for allowlist matching, keep each allowlisted invocation separate rather than chaining with `&&` or `|`.
