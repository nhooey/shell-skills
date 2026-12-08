#!/usr/bin/env sh
# Wrapper around `ssh` that waits while the user is away, serialises concurrent
# 1Password SSH signing prompts across checkouts with collated notifications,
# and retries prompt timeouts and Broken pipe errors without retrying refusals.
set -eu

APPROVAL_WAIT_LIB="@approvalWaitLib@"
BAKED_REAL_SSH="@realSsh@"
RUNTIME_PATH="@runtimePath@"

if [ -n "$RUNTIME_PATH" ] && [ "$RUNTIME_PATH" != "@""runtimePath@" ]; then
  PATH="${PATH}:${RUNTIME_PATH}"
  export PATH
fi

canonical_path() {
  target="$1"
  if command -v realpath >/dev/null 2>&1; then
    realpath "$target" 2>/dev/null || printf '%s\n' "$target"
    return
  fi
  dir=$(dirname -- "$target")
  base=$(basename -- "$target")
  (
    cd -- "$dir" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$base"
  ) || printf '%s\n' "$target"
}

resolve_real_ssh() {
  self_real=$(canonical_path "$0")

  if [ -n "${SSH_SIGNING_WAIT_REAL_SSH:-}" ]; then
    candidate="$SSH_SIGNING_WAIT_REAL_SSH"
  elif [ -n "$BAKED_REAL_SSH" ] && [ "$BAKED_REAL_SSH" != "@""realSsh@" ]; then
    candidate="$BAKED_REAL_SSH"
  else
    candidate=""
    old_ifs="$IFS"
    IFS=:
    for dir in $PATH; do
      [ -n "$dir" ] || continue
      if [ -x "$dir/ssh" ] && [ ! -d "$dir/ssh" ]; then
        cand_real=$(canonical_path "$dir/ssh")
        if [ "$cand_real" != "$self_real" ]; then
          candidate="$dir/ssh"
          break
        fi
      fi
    done
    IFS="$old_ifs"
    if [ -z "$candidate" ] && [ -x /usr/bin/ssh ]; then
      candidate="/usr/bin/ssh"
    fi
  fi

  if [ -z "$candidate" ]; then
    printf 'ssh-signing-wait: real ssh binary not found\n' >&2
    exit 126
  fi
  if [ ! -x "$candidate" ]; then
    printf 'ssh-signing-wait: real ssh binary is not executable: %s\n' "$candidate" >&2
    exit 126
  fi
  cand_real=$(canonical_path "$candidate")
  if [ "$cand_real" = "$self_real" ]; then
    printf 'ssh-signing-wait: real ssh binary resolves to this wrapper: %s\n' "$candidate" >&2
    exit 126
  fi
  printf '%s\n' "$candidate"
}

# Parse ssh arguments to find the destination without modifying "$@".
# Sets SSH_DESTINATION and SSH_PASSTHROUGH_ONLY (1 for -V/-G/-Q or no host).
parse_ssh_args() {
  SSH_DESTINATION=""
  SSH_PASSTHROUGH_ONLY=0
  expect_value=0
  after_dashdash=0

  for arg in "$@"; do
    if [ "$after_dashdash" -eq 1 ]; then
      SSH_DESTINATION="$arg"
      return 0
    fi
    if [ "$expect_value" -eq 1 ]; then
      expect_value=0
      continue
    fi
    case "$arg" in
      --)
        after_dashdash=1
        ;;
      -V | -G | -Q)
        SSH_PASSTHROUGH_ONLY=1
        return 0
        ;;
      -B | -b | -c | -D | -E | -e | -F | -I | -i | -J | -L | -l | -m | -O | -o | -P | -p | -R | -S | -W | -w)
        expect_value=1
        ;;
      -*)
        # Option with attached argument (e.g. -oFoo=bar, -p2222) or flag cluster.
        case "$arg" in
          -*V* | -*G*)
            case "$arg" in
              -B* | -b* | -c* | -D* | -E* | -e* | -F* | -I* | -i* | -J* | -L* | -l* | -m* | -O* | -o* | -P* | -p* | -Q* | -R* | -S* | -W* | -w*) ;;
              *)
                SSH_PASSTHROUGH_ONLY=1
                return 0
                ;;
            esac
            ;;
        esac
        ;;
      *)
        SSH_DESTINATION="$arg"
        return 0
        ;;
    esac
  done

  if [ -z "$SSH_DESTINATION" ]; then
    SSH_PASSTHROUGH_ONLY=1
  fi
}

extract_remote_host() {
  dest="$1"
  host="${dest#ssh://}"
  host="${host#*@}"
  host="${host%%/*}"
  host="${host%%:*}"
  printf '%s\n' "$host"
}

detect_checkout_name() {
  if [ -n "${SSH_SIGNING_WAIT_CHECKOUT:-}" ]; then
    printf '%s\n' "$SSH_SIGNING_WAIT_CHECKOUT"
    return
  fi
  if command -v git >/dev/null 2>&1; then
    top=$(git rev-parse --show-toplevel 2>/dev/null || true)
    if [ -n "$top" ]; then
      basename -- "$top"
      return
    fi
  fi
  basename -- "$PWD"
}

REAL_SSH=$(resolve_real_ssh)

parse_ssh_args "$@"
if [ "$SSH_PASSTHROUGH_ONLY" -eq 1 ]; then
  exec "$REAL_SSH" "$@"
fi

if [ "$APPROVAL_WAIT_LIB" = "@""approvalWaitLib@" ]; then
  script_dir=$(dirname -- "$(canonical_path "$0")")
  APPROVAL_WAIT_LIB="$script_dir/lib/approval-wait.sh"
fi

# shellcheck source=lib/approval-wait.sh
. "$APPROVAL_WAIT_LIB"

APPROVAL_WAIT_NOTIFY_GROUP="${SSH_SIGNING_WAIT_NOTIFY_GROUP:-ssh-signing-wait}"
APPROVAL_WAIT_NOTIFY_PREFIX="SSH"
SSH_SIGNING_WAIT_PROMPT_TIMEOUT="${SSH_SIGNING_WAIT_PROMPT_TIMEOUT:-25}"

ssh_classify_failure() {
  _rc="$1"
  stderr_file="$2"
  elapsed="$3"

  if grep -qiE 'broken pipe' "$stderr_file"; then
    return 0
  fi

  if grep -qiE 'agent refused operation|sign_and_send_pubkey: signing failed' "$stderr_file"; then
    if [ "$elapsed" -ge "$SSH_SIGNING_WAIT_PROMPT_TIMEOUT" ]; then
      return 0
    fi
    return 1
  fi

  return 1
}

checkout=$(detect_checkout_name)
remote=$(extract_remote_host "$SSH_DESTINATION")

approval_run_with_retries "$checkout" "$remote" "$SSH_DESTINATION" ssh_classify_failure -- "$REAL_SSH" "$@"
