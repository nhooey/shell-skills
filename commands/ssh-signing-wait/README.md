# ssh-signing-wait

Wraps `ssh` so Git pushes and plain `ssh` calls wait when the user is away, serialise concurrent 1Password SSH signing prompts across checkouts, collate notifications, and retry prompt timeouts and `Broken pipe` errors without retrying user refusals.

## Usage

For Git, point `GIT_SSH_COMMAND` at `ssh-signing-wait`:

```bash
export GIT_SSH_COMMAND="ssh-signing-wait"
```

For plain `ssh` as well, prepend either the package's `bin` directory or its isolated `share/ssh-signing-wait/shim` directory to `PATH`.
The wrapper forwards all arguments, stdin, stdout, and exit codes unchanged to the real `ssh` binary.

## Behaviour

- **Away detection:** 60 s without input (`HIDIdleTime`) or a locked screen counts as away, waiting until the user returns and giving up after 12 hours away (`124`).
- **Pre-prompt sound:** plays the prompt sound and pauses 1 s before invoking `ssh`, unless `onepassword-dialog-watcher` is running (in which case the watcher supersedes the wrapper's sound).
- **Machine-wide lock:** concurrent signing requests take a single machine-wide lock so 1Password prompts never steal focus from one another.
- **Collation and notification:** concurrent waiters across checkouts are collated into one macOS notification (`terminal-notifier` group `ssh-signing-wait`) titled `SSH · <checkout>` (or `SSH · <checkout1>, <checkout2>`), subtitled with the remote host, and with the `ssh` destination as the message.
- **Retries and refusals:** retries on the `0, 1, 5, 10, 30` minute schedule for `agent refused operation` prompt timeouts and `Broken pipe` errors.
  Failures returning faster than `SSH_SIGNING_WAIT_PROMPT_TIMEOUT` (default 25 s) count as user refusals and exit immediately without retrying.

## Layout

- `lib/approval-wait.sh`: reusable shell library for away detection, dialog-watcher check, prompt sound, machine-wide lock, waiter collation, notifications, and retry scheduling.
- `ssh-signing-wait.sh`: the `ssh` wrapper script.
- `test/ssh-signing-wait.bats`: bats test suite using a stub `ssh` and a fake clock.
- `package.nix`: Nix package that installs `bin/ssh-signing-wait`, the `bin/ssh` and `share/ssh-signing-wait/shim/ssh` `PATH` shims, and `lib/approval-wait/approval-wait.sh`, and runs `shellcheck` and `bats`.
