# secretspec-op

A 1Password CLI (`op`) wrapper that refuses every invocation unless SecretSpec
calls it through `SECRETSPEC_OPCLI_PATH`.

## How it works

The package installs one program under two names:

- `bin/secretspec-op` — configured in `SECRETSPEC_OPCLI_PATH` so SecretSpec's
  1Password provider runs it.
- `bin/op` — symlinked to `secretspec-op` and placed first on agents' `PATH`.

When invoked:

1. Any call invoked as `op` (direct `op`, `env op`, `secretspec run -- op`, or
   SecretSpec running with `SECRETSPEC_OPCLI_PATH` unset) exits `126` without
   running the real `op`.
2. Any call invoked as `secretspec-op` checks that its immediate parent process
   is `secretspec` and that the parent is not `secretspec run ... -- secretspec-op`.
3. Passing calls `exec` the real `op` binary with all arguments and stdio
   unchanged.

## Configuring the real `op` binary

Because `_1password-cli` in nixpkgs is unfree, the default flake package leaves
the real `op` path unbaked and reads `SECRETSPEC_OP_REAL_BIN` at runtime.

In a Nix configuration with unfree packages enabled, override `realOp` to bake
the Nix store path in directly:

```nix
shell-skills.packages.${system}.secretspec-op.override {
  realOp = pkgs._1password-cli;
}
```
