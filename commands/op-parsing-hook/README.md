# op-parsing-hook

A Claude Code `PreToolUse` hook that parses Bash commands with `shfmt --to-json`
and evaluates every `op` invocation against a grammar generated from `op --help`,
blocking calls that print secrets.

## Why

Word-matching rules miss valid `op` spellings such as:

- `op --account my item get abc --format json`
- `op --format json item get abc`
- `op item get abc --format=JSON`
- `OP_FORMAT=json op item get abc`

Parsing shell syntax with `shfmt --to-json` and `op`'s arguments against its own
flag grammar handles pipes, subshells, command substitutions, `env` prefixes,
`export`, quoting, `sh -c`, `nix develop`/`shell`/`run`, and `secretspec run --`.

## Usage

As a `PreToolUse` hook (reads JSON on stdin, emits a deny decision JSON on
stdout when blocked):

```bash
op-parsing-hook
```

Check a single command from the CLI (exits `0` if allowed, `1` if blocked):

```bash
op-parsing-hook --check 'OP_FORMAT=json op item get abc'
```

Regenerate `op-grammar.json` after upgrading `op`:

```bash
op-grammar-gen --op-bin /path/to/op --output commands/op-parsing-hook/op-grammar.json
```
