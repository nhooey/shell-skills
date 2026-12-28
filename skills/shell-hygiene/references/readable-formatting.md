# Readable inline snippet formatting

_Shape inline snippets with conceptual grouping and consistent indentation so each visual line represents one logical step, readable at a glance._

## Conceptual grouping with `;` in inline Python

In short inline `python3 -c` snippets, avoid wasting vertical lines on uninteresting ceremony such as separate lines for trivial imports or one-variable assignments.
Group tightly related boilerplate on a single line with `;` so each visual line corresponds to one conceptual step (load, transform, output), making the snippet immediately understandable at a glance.

- **Group trivial setup with `;`:** combine imports and simple path/load bindings on one line when they carry no branching or subtlety.
- **Keep each conceptual step on its own line:** separate loading, filtering/mutation, and writing/printing onto distinct lines.
- **Use indentation for aesthetics and visual coherence:** keep block indentation clean and consistent so nested steps and visual hierarchy scan cleanly at a glance.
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
with open(path) as f:
  data = json.load(f)
print(data.get("editorMode"), data.get("vimInsertFirst"))
'
```
