# Secrets: Credentinel first, SecretSpec for local secrets

_HTTP/API tokens stay behind Credentinel's network boundary; non-HTTP local secrets reach a command only through SecretSpec, with a reason, in that command's own environment, and go nowhere else._

## Credentinel-first boundary

- **HTTP/API tokens route through Credentinel (`credentinel-daemon`).**
  Agent and CLI HTTP/API credentials (GitHub API, MyNixOS API, and other HTTP bearer or API tokens) route outbound authenticated requests through Credentinel's Unix-socket proxy, which injects credentials strictly at the outbound network boundary so raw tokens never enter an agent's environment, transcript, or files.
  Do not inject raw HTTP bearer tokens into agent child environments with `secretspec get` or `secretspec run`.
- **Non-HTTP local secrets stay on SecretSpec.**
  Local credentials that cannot be injected at an HTTP proxy boundary (such as OpenTofu state passphrases, local encryption keys, and SSH private keys for a throwaway `ssh-agent`) stay on `secretspec.toml` and `secretspec run` / `secretspec get`, read at the moment of use.

[SecretSpec](https://secretspec.dev) reads project-declared local secrets (`secretspec.toml`) from the user's store (such as 1Password) at execution time and logs each read with its reason to `~/.local/state/secretspec/audit.log`.
Claims about SecretSpec behaviour are pinned to `cachix/secretspec` tag `v0.21.1` (footnoted below); unfootnoted items are local conventions.

## Reading a local secret

```bash
# Every local secret the profile declares, for one command:
secretspec run --reason "tofu: plan infrastructure changes" -- tofu plan

# One value, into one process's environment:
TOFU_STATE_PASSPHRASE="$(secretspec get --reason "tofu: decrypt local state" TOFU_STATE_PASSPHRASE)" \
  ./scripts/verify-state.sh

# A narrower profile, and a manifest outside the current directory:
secretspec run --file "$root/secretspec.toml" --profile apply \
  --reason "infra: apply state changes" -- tofu apply
```

- **A reason on every read.**
  SecretSpec refuses an AI agent's read without one (`Accessing secrets requires a reason`),[^require-reason] and records it in the audit log.[^audit-reason] State what the command does and why with no secret values (`"tofu plan in infra-state"`, not `"need secret"`).
  Scripts read `SECRETSPEC_REASON` and fall back to a reason naming themselves.
- **Environment only, at moment of use, never shown.**
  Pass local secrets only as environment variables of the consuming command, never as CLI arguments (`--token "$TOKEN"` leaks to `ps`/history), never in `.env`/config/temp files, never in dev shell hooks/`.envrc`, never in commits/logs/replies, and never save `secretspec export` output (pipe directly into one tool only).
  Verify reads by whether the consuming command succeeds, never by `echo`.

## When a checkout needs `secretspec.toml`

- Nothing, or HTTP/API calls (GitHub API, MyNixOS API, or other HTTP bearer/API credentials): no manifest needed; route authenticated HTTP requests through Credentinel (`credentinel-daemon`) instead of injecting raw tokens into the environment.
- Non-HTTP local secrets read by project scripts at one access level (such as OpenTofu state passphrases or local encryption keys): `secretspec.toml` with a `default` profile.
- Separate read vs. write access for local secrets: `secretspec.toml` with one profile per access level.
- GitHub Actions secrets come from repository settings on GitHub, not local SecretSpec.

## User-global provider aliases

SecretSpec reads `~/.config/secretspec/config.toml` on macOS as well as Linux.[^global-path][^macos-path] Its `[defaults.providers]` table defines aliases reusable across projects,[^user-aliases] optionally with a `cache` until `max_age` expires.[^alias-cache] Declare the 1Password vault once there as two aliases so no project stores the vault ID:

```toml
# ~/.config/secretspec/config.toml
[defaults.providers.onepassword]
uri = "onepassword://<vault-id>"
cache = { provider = "keyring://", max_age = "8h" }

[defaults.providers.onepassword-uncached]
uri = "onepassword://<vault-id>"
```

- `onepassword` (login keychain, 8h): read-only credentials.
- `onepassword-uncached` (no cache): credentials that write, change settings, or act as root.
- **Never redeclare these names in a project's `[providers]`.**
  Project aliases override user-global ones,[^alias-precedence] pinning the vault ID in the repo.
- **Keep this file in Home Manager.**
  When Home Manager manages it as a read-only symlink, `secretspec config global init` and `secretspec config global provider add` (which write it)[^cli-writes-global] fail; edit the Home Manager config and switch.
  Ask before changing it (see [no-machine-wide-changes.md](no-machine-wide-changes.md)).

## Writing `secretspec.toml`

```toml
[project]
name = "infra-state"
revision = "1.0"

[profiles.default]
TOFU_STATE_PASSPHRASE = { description = "OpenTofu state passphrase for read-only plans (1Password: OpenTofu State Passphrase: infra-plan)", required = true, providers = ["onepassword"], ref = { item = "<item-id>", field = "password" } }

[profiles.apply]
TOFU_STATE_PASSPHRASE = { description = "OpenTofu state passphrase for state-modifying applies (1Password: OpenTofu State Passphrase: infra-apply)", required = true, providers = ["onepassword-uncached"], ref = { item = "<item-id>", field = "password" } }
```

- **Least privilege and profile separation:** one scoped local credential per project; `default` for read-only, separate uncached profiles (`onepassword-uncached`) for write access; describe capabilities and include `(1Password: <item title>)` in `description`.
- **Reference by item ID and field label:** use 1Password item IDs so renames do not break the manifest; the alias URI names the vault only;[^uri-vault-only] specify `field` by label (`token`, `private key`) or SecretSpec reads the default value/password field.[^ref-field]
- **Commit `secretspec.toml`** (it holds only secret names and item IDs, no values or vault IDs).
- **The user creates every credential:** SecretSpec never creates items via `ref`,[^ref-no-create] and agents never create credentials via `op` or otherwise; the user creates the item in 1Password (e.g. **New Item -> SSH Key -> Generate** or `op item create --category "SSH Key" --ssh-generate-key ed25519`), and the agent looks up its ID with `op item list` (which shows no values).
- **Use `secretspec` from `PATH`:** macOS keychain cache entries trust only the binary that wrote them; packaging a separate `secretspec` build triggers repeated prompts.

## SSH private keys

1Password returns an SSH Key item's `private key` field in PKCS#8 form, which `ssh-add` reads directly.
Load it into a throwaway `ssh-agent` that exits with the script:

```bash
eval "$(ssh-agent -s)" >/dev/null
trap 'ssh-agent -k >/dev/null' EXIT
secretspec get --reason "router-ssh: log in to the router" ROUTER_SSH_KEY | ssh-add -q -
ssh root@192.168.8.1
```

Retrieve the public key safely with `op item get <item-id> --fields "public key"`.

## When a read fails

| SecretSpec says                                    | Do                                                                          |
| -------------------------------------------------- | --------------------------------------------------------------------------- |
| `Accessing secrets requires a reason`              | Add `--reason "…"`, or set `SECRETSPEC_REASON` for a script                 |
| `promptError`, `authorization timeout` (1Password) | Ask the user to approve the 1Password prompt, then try once more            |
| `Failed to get secret` after an outage             | Tell the user; the 1Password app may need restarting                        |
| A macOS keychain prompt every time                 | Check that the `secretspec` on `PATH` is the one that wrote the cache entry |

Never work around a refused read: no `op read`, `op item get --reveal`, `op item get --format json`, `op document get`, `op run`, `op inject`, `gh auth token`, `gh auth status --show-token`, `security find-generic-password -w`, or copying values from another tool's config.
Do not retry in a loop (each retry pops another user prompt).
For Claude Code Safety Net rulebook enforcement and known gaps, see [../harness/claude-code.md](../harness/claude-code.md).

[^alias-cache]: [caching.mdx line 34, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/concepts/providers/caching.mdx?plain=1#L34-L34), unchanged since v0.20.0

[^alias-precedence]: [providers.mdx line 195, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/concepts/providers.mdx?plain=1#L195-L195), unchanged since v0.18.0

[^audit-reason]: [audit.md line 79, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/concepts/audit.md?plain=1#L79-L79), unchanged since v0.12.0

[^cli-writes-global]: [providers.mdx line 247, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/concepts/providers.mdx?plain=1#L247-L247), unchanged since v0.18.0

[^global-path]: [config.rs line 2925, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/secretspec/src/config.rs#L2925-L2925), unchanged since v0.7.2

[^macos-path]: [config.rs line 2978, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/secretspec/src/config.rs#L2978-L2978), unchanged since v0.7.2

[^ref-field]: [onepassword.mdx line 165, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/providers/onepassword.mdx?plain=1#L165-L165), unchanged since v0.18.0

[^ref-no-create]: [onepassword.mdx line 173, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/providers/onepassword.mdx?plain=1#L173-L173), unchanged since v0.18.0

[^require-reason]: [configuration.mdx line 83, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/reference/configuration.mdx?plain=1#L83-L83), unchanged since v0.20.0

[^uri-vault-only]: [onepassword.mdx line 120, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/providers/onepassword.mdx?plain=1#L120-L120), unchanged since v0.18.0

[^user-aliases]: [providers.mdx line 191, v0.21.1](https://github.com/cachix/secretspec/blob/v0.21.1/docs/src/content/docs/concepts/providers.mdx?plain=1#L191-L191), unchanged since v0.18.0
