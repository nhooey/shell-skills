#!/usr/bin/env sh
# Wrapper around the 1Password CLI (`op`) that refuses every call unless
# SecretSpec invokes it through `SECRETSPEC_OPCLI_PATH` as `secretspec-op`.
#
# Installed as both `secretspec-op` (pointed to by `SECRETSPEC_OPCLI_PATH`) and
# `op` (placed first on agents' PATH so direct `op`, `env op`, `secretspec run
# -- op`, and SecretSpec with `SECRETSPEC_OPCLI_PATH` unset all fail closed).
set -eu

BAKED_REAL_OP="@realOp@"
RUNTIME_PATH="@runtimePath@"
if [ -n "$RUNTIME_PATH" ] && [ "$RUNTIME_PATH" != "@""runtimePath@" ]; then
  PATH="${RUNTIME_PATH}:${PATH}:/bin"
  export PATH
fi

refuse() {
  printf 'secretspec-op: %s\n' "$1" >&2
  exit 126
}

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

invoked_as=$(basename -- "$0")

# 1. Fail closed whenever invoked as `op` (or any name other than `secretspec-op`).
if [ "$invoked_as" != "secretspec-op" ]; then
  refuse "refusing direct '${invoked_as}' invocation; read secrets through secretspec (e.g. 'secretspec run --reason \"...\" -- <command>' or 'secretspec get --reason \"...\" KEY')"
fi

# 2. Verify that the immediate parent process is `secretspec`.
parent_comm=$(ps -o comm= -p "$PPID" 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' || true)
parent_name=""
if [ -n "$parent_comm" ]; then
  parent_name=$(basename -- "$parent_comm")
fi

if [ "$parent_name" != "secretspec" ]; then
  refuse "refusing call from parent '${parent_name:-unknown}'; only 'secretspec' may invoke secretspec-op"
fi

check_parent_args() {
  # Inspect whitespace-delimited tokens of the parent command line without
  # clobbering the script's own "$@".
  set -f
  # shellcheck disable=SC2086
  set -- $1
  set +f
  saw_run=0
  saw_dashdash=0
  if [ "$#" -gt 0 ]; then
    shift # skip argv[0] (secretspec)
  fi
  for tok in "$@"; do
    if [ "$saw_dashdash" -eq 1 ]; then
      child_name=$(basename -- "$tok")
      case "$child_name" in
        op | secretspec-op)
          refuse "refusing 'secretspec run -- ${child_name}' child invocation"
          ;;
      esac
      break
    fi
    if [ "$tok" = "--" ]; then
      if [ "$saw_run" -eq 1 ]; then
        saw_dashdash=1
      fi
      continue
    fi
    if [ "$saw_run" -eq 0 ]; then
      case "$tok" in
        -*) ;;
        run) saw_run=1 ;;
        *) break ;;
      esac
    fi
  done
}

# 3. Reject `secretspec run ... -- secretspec-op ...` (and `-- op ...`).
parent_args=$(ps -ww -o args= -p "$PPID" 2>/dev/null || true)
if [ -n "$parent_args" ]; then
  check_parent_args "$parent_args"
fi

# 4. Resolve the real `op` binary.
if [ -n "$BAKED_REAL_OP" ]; then
  real_op="$BAKED_REAL_OP"
else
  real_op="${SECRETSPEC_OP_REAL_BIN:-}"
fi

if [ -z "$real_op" ]; then
  refuse "real 'op' binary is not configured (set SECRETSPEC_OP_REAL_BIN or build with realOp)"
fi

if [ ! -x "$real_op" ]; then
  refuse "real 'op' binary is not executable: ${real_op}"
fi

# 5. Guard against recursive self-invocation.
self_real=$(canonical_path "$0")
target_real=$(canonical_path "$real_op")
if [ "$self_real" = "$target_real" ]; then
  refuse "real 'op' binary resolves to this wrapper: ${real_op}"
fi

exec "$real_op" "$@"
