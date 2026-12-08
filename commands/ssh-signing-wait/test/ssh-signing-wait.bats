#!/usr/bin/env bats

setup() {
  TEST_DIR="$BATS_TEST_TMPDIR"
  STUB_BIN="$TEST_DIR/bin"
  STATE_DIR="$TEST_DIR/state"
  mkdir -p "$STUB_BIN" "$STATE_DIR"

  CLOCK_FILE="$TEST_DIR/clock"
  SLEEP_LOG="$TEST_DIR/sleep.log"
  SOUND_LOG="$TEST_DIR/sound.log"
  NOTIFY_LOG="$TEST_DIR/notify.log"
  SSH_ATTEMPTS_FILE="$TEST_DIR/ssh-attempts"
  IDLE_FILE="$TEST_DIR/idle"
  LOCKED_FILE="$TEST_DIR/locked"
  WATCHER_FILE="$TEST_DIR/watcher-active"

  printf '1000\n' >"$CLOCK_FILE"
  printf '0\n' >"$SSH_ATTEMPTS_FILE"
  printf '0\n' >"$IDLE_FILE"
  printf '0\n' >"$LOCKED_FILE"
  printf '0\n' >"$WATCHER_FILE"
  : >"$SLEEP_LOG"
  : >"$SOUND_LOG"
  : >"$NOTIFY_LOG"

  cat >"$STUB_BIN/fake-now" <<EOF
#!/usr/bin/env sh
cat "$CLOCK_FILE"
EOF
  chmod u+x "$STUB_BIN/fake-now"

  cat >"$STUB_BIN/fake-sleep" <<EOF
#!/usr/bin/env sh
secs="\${1:-0}"
printf '%s\n' "\$secs" >>"$SLEEP_LOG"
cur=\$(cat "$CLOCK_FILE")
printf '%s\n' "\$((cur + secs))" >"$CLOCK_FILE"
EOF
  chmod u+x "$STUB_BIN/fake-sleep"

  cat >"$STUB_BIN/fake-idle" <<EOF
#!/usr/bin/env sh
cat "$IDLE_FILE"
EOF
  chmod u+x "$STUB_BIN/fake-idle"

  cat >"$STUB_BIN/fake-locked" <<EOF
#!/usr/bin/env sh
val=\$(cat "$LOCKED_FILE")
[ "\$val" = "1" ]
EOF
  chmod u+x "$STUB_BIN/fake-locked"

  cat >"$STUB_BIN/fake-watcher" <<EOF
#!/usr/bin/env sh
val=\$(cat "$WATCHER_FILE")
[ "\$val" = "1" ]
EOF
  chmod u+x "$STUB_BIN/fake-watcher"

  cat >"$STUB_BIN/fake-sound" <<EOF
#!/usr/bin/env sh
printf '%s\n' "\$*" >>"$SOUND_LOG"
EOF
  chmod u+x "$STUB_BIN/fake-sound"

  cat >"$STUB_BIN/fake-notify" <<EOF
#!/usr/bin/env sh
printf '%s\n' "\$*" >>"$NOTIFY_LOG"
EOF
  chmod u+x "$STUB_BIN/fake-notify"

  cat >"$STUB_BIN/stub-ssh" <<EOF
#!/usr/bin/env sh
n=\$(cat "$SSH_ATTEMPTS_FILE")
n=\$((n + 1))
printf '%s\n' "\$n" >"$SSH_ATTEMPTS_FILE"
printf 'ok attempt=%s args=%s\n' "\$n" "\$*"
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  export APPROVAL_WAIT_STATE_DIR="$STATE_DIR"
  export APPROVAL_WAIT_NOW_CMD="$STUB_BIN/fake-now"
  export APPROVAL_WAIT_SLEEP_CMD="$STUB_BIN/fake-sleep"
  export APPROVAL_WAIT_IDLE_CMD="$STUB_BIN/fake-idle"
  export APPROVAL_WAIT_LOCKED_CMD="$STUB_BIN/fake-locked"
  export APPROVAL_WAIT_WATCHER_ACTIVE_CMD="$STUB_BIN/fake-watcher"
  export APPROVAL_WAIT_SOUND_CMD="$STUB_BIN/fake-sound"
  export APPROVAL_WAIT_NOTIFY_CMD="$STUB_BIN/fake-notify"
  export SSH_SIGNING_WAIT_REAL_SSH="$STUB_BIN/stub-ssh"
  export SSH_SIGNING_WAIT_CHECKOUT="demo-repo"

  WRAPPER="${SSH_SIGNING_WAIT_BIN_DIR}/ssh-signing-wait"
}

@test "active user before the run invokes ssh immediately" {
  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok attempt=1 args=git@github.com git-receive-pack repo.git"* ]]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "1" ]
  # Only the 1 s pre-prompt sound pause is slept (no away polling).
  [ "$(cat "$SLEEP_LOG")" = "1" ]
}

@test "idle user waits until input resumes then invokes ssh" {
  cat >"$STUB_BIN/fake-idle" <<EOF
#!/usr/bin/env sh
now=\$(cat "$CLOCK_FILE")
if [ "\$now" -lt 1015 ]; then
  printf '90\n'
else
  printf '5\n'
fi
EOF
  chmod u+x "$STUB_BIN/fake-idle"

  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 0 ]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "1" ]
  # 3 away polls of 5 s (1000 -> 1015), then 1 s sound pause -> 1016.
  [ "$(cat "$CLOCK_FILE")" = "1016" ]
}

@test "locked screen waits until unlocked even when idle time is zero" {
  cat >"$STUB_BIN/fake-locked" <<EOF
#!/usr/bin/env sh
now=\$(cat "$CLOCK_FILE")
[ "\$now" -lt 1010 ]
EOF
  chmod u+x "$STUB_BIN/fake-locked"

  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 0 ]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "1" ]
  # 2 away polls of 5 s (1000 -> 1010), then 1 s sound pause -> 1011.
  [ "$(cat "$CLOCK_FILE")" = "1011" ]
}

@test "away cap gives up after 12 hours away without calling ssh" {
  printf '1\n' >"$LOCKED_FILE"
  # Larger poll interval keeps the fake-clock loop fast while verifying the full 43200 s cap.
  export APPROVAL_WAIT_AWAY_POLL_INTERVAL=3600

  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 124 ]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "0" ]
  # 1000 + 43200 (12 hours) = 44200.
  [ "$(cat "$CLOCK_FILE")" = "44200" ]
}

@test "plays prompt sound and 1 s pause when dialog watcher is inactive" {
  printf '0\n' >"$WATCHER_FILE"

  run "$WRAPPER" git@github.com
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$SOUND_LOG" | tr -d ' ')" = "1" ]
  [ "$(cat "$SLEEP_LOG")" = "1" ]
}

@test "plays no sound when onepassword-dialog-watcher is active" {
  printf '1\n' >"$WATCHER_FILE"

  run "$WRAPPER" git@github.com
  [ "$status" -eq 0 ]
  [ ! -s "$SOUND_LOG" ]
  [ ! -s "$SLEEP_LOG" ]
}

@test "agent refused operation timeout twice then succeeds follows retry schedule" {
  printf '1\n' >"$WATCHER_FILE"
  cat >"$STUB_BIN/stub-ssh" <<EOF
#!/usr/bin/env sh
n=\$(cat "$SSH_ATTEMPTS_FILE")
n=\$((n + 1))
printf '%s\n' "\$n" >"$SSH_ATTEMPTS_FILE"
if [ "\$n" -le 2 ]; then
  # Simulate 30 s prompt timeout (>= 25 s threshold).
  cur=\$(cat "$CLOCK_FILE")
  printf '%s\n' "\$((cur + 30))" >"$CLOCK_FILE"
  printf 'sign_and_send_pubkey: signing failed for ED25519 "key" from agent: agent refused operation\n' >&2
  exit 255
fi
printf 'pushed on attempt %s\n' "\$n"
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 0 ]
  [[ "$output" == *"pushed on attempt 3"* ]]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "3" ]
  expected_sleeps=$(printf '60\n300')
  [ "$(cat "$SLEEP_LOG")" = "$expected_sleeps" ]
}

@test "all timeouts exhaust full 0 1 5 10 30 minute retry schedule" {
  printf '1\n' >"$WATCHER_FILE"
  cat >"$STUB_BIN/stub-ssh" <<EOF
#!/usr/bin/env sh
n=\$(cat "$SSH_ATTEMPTS_FILE")
n=\$((n + 1))
printf '%s\n' "\$n" >"$SSH_ATTEMPTS_FILE"
cur=\$(cat "$CLOCK_FILE")
printf '%s\n' "\$((cur + 30))" >"$CLOCK_FILE"
printf 'agent refused operation\n' >&2
exit 255
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 255 ]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "5" ]
  expected_sleeps=$(printf '60\n300\n600\n1800')
  [ "$(cat "$SLEEP_LOG")" = "$expected_sleeps" ]
}

@test "fast user refusal exits immediately without retrying" {
  printf '1\n' >"$WATCHER_FILE"
  cat >"$STUB_BIN/stub-ssh" <<EOF
#!/usr/bin/env sh
n=\$(cat "$SSH_ATTEMPTS_FILE")
n=\$((n + 1))
printf '%s\n' "\$n" >"$SSH_ATTEMPTS_FILE"
# Returns in 2 s (< 25 s prompt timeout) -> user clicked Cancel.
cur=\$(cat "$CLOCK_FILE")
printf '%s\n' "\$((cur + 2))" >"$CLOCK_FILE"
printf 'sign_and_send_pubkey: signing failed for ED25519 "key" from agent: agent refused operation\n' >&2
exit 255
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 255 ]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "1" ]
  [ ! -s "$SLEEP_LOG" ]
}

@test "Broken pipe retries even when fast and succeeds on retry" {
  printf '1\n' >"$WATCHER_FILE"
  cat >"$STUB_BIN/stub-ssh" <<EOF
#!/usr/bin/env sh
n=\$(cat "$SSH_ATTEMPTS_FILE")
n=\$((n + 1))
printf '%s\n' "\$n" >"$SSH_ATTEMPTS_FILE"
if [ "\$n" -eq 1 ]; then
  printf 'client_loop: send disconnect: Broken pipe\n' >&2
  exit 255
fi
printf 'recovered\n'
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  run "$WRAPPER" git@github.com git-receive-pack repo.git
  [ "$status" -eq 0 ]
  [[ "$output" == *"recovered"* ]]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "2" ]
  [ "$(cat "$SLEEP_LOG")" = "60" ]
}

@test "non-retryable ssh failure exits immediately with original exit code" {
  printf '1\n' >"$WATCHER_FILE"
  cat >"$STUB_BIN/stub-ssh" <<EOF
#!/usr/bin/env sh
n=\$(cat "$SSH_ATTEMPTS_FILE")
n=\$((n + 1))
printf '%s\n' "\$n" >"$SSH_ATTEMPTS_FILE"
printf 'ssh: Could not resolve hostname nope.invalid\n' >&2
exit 255
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  run "$WRAPPER" nope.invalid
  [ "$status" -eq 255 ]
  [ "$(cat "$SSH_ATTEMPTS_FILE")" = "1" ]
  [ ! -s "$SLEEP_LOG" ]
}

@test "preserves stdin, stdout, arguments, and non-zero exit code untouched" {
  printf '1\n' >"$WATCHER_FILE"
  cat >"$STUB_BIN/stub-ssh" <<'EOF'
#!/usr/bin/env sh
printf 'ARGS:%s\n' "$*"
cat
exit 42
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  stdout_file="$TEST_DIR/out.txt"
  stderr_file="$TEST_DIR/err.txt"
  set +e
  printf 'line-one\nline-two\n' \
    | "$WRAPPER" -o SendEnv=GIT_PROTOCOL git@github.com "git-upload-pack 'a/b.git'" \
      >"$stdout_file" 2>"$stderr_file"
  rc=$?
  set -e

  [ "$rc" -eq 42 ]
  expected_stdout=$(printf "ARGS:-o SendEnv=GIT_PROTOCOL git@github.com git-upload-pack 'a/b.git'\nline-one\nline-two")
  [ "$(cat "$stdout_file")" = "$expected_stdout" ]
}

@test "PATH shim resolves real ssh without self-recursion" {
  printf '1\n' >"$WATCHER_FILE"
  REAL_SSH_DIR="$TEST_DIR/real-ssh-bin"
  mkdir -p "$REAL_SSH_DIR"
  cat >"$REAL_SSH_DIR/ssh" <<'EOF'
#!/usr/bin/env sh
printf 'real-ssh:%s\n' "$*"
EOF
  chmod u+x "$REAL_SSH_DIR/ssh"

  unset SSH_SIGNING_WAIT_REAL_SSH
  run env PATH="${SSH_SIGNING_WAIT_SHIM_DIR}:${REAL_SSH_DIR}:${PATH}" \
    ssh git@github.com echo hi
  [ "$status" -eq 0 ]
  [ "$output" = "real-ssh:git@github.com echo hi" ]
}

@test "single checkout sends expected notification and removes it when done" {
  printf '1\n' >"$WATCHER_FILE"

  run "$WRAPPER" -o BatchMode=no git@github.com git-receive-pack repo.git
  [ "$status" -eq 0 ]

  first_line=$(sed -n '1p' "$NOTIFY_LOG")
  second_line=$(sed -n '2p' "$NOTIFY_LOG")
  [ "$first_line" = "-title SSH · demo-repo -subtitle github.com -message git@github.com -group ssh-signing-wait" ]
  [ "$second_line" = "-remove ssh-signing-wait" ]
}

@test "collates two concurrent checkouts under one lock and names both in notification" {
  printf '1\n' >"$WATCHER_FILE"
  # Use real short sleeps for the concurrency test so background processes can coordinate.
  unset APPROVAL_WAIT_SLEEP_CMD
  export APPROVAL_WAIT_LOCK_POLL_INTERVAL=0.05

  TRACE_FILE="$TEST_DIR/trace.log"
  ALPHA_READY="$TEST_DIR/alpha.ready"
  : >"$TRACE_FILE"

  cat >"$STUB_BIN/stub-ssh" <<EOF
#!/usr/bin/env sh
printf 'start:%s\n' "\$SSH_SIGNING_WAIT_CHECKOUT" >>"$TRACE_FILE"
if [ "\$SSH_SIGNING_WAIT_CHECKOUT" = "checkout-alpha" ]; then
  : >"$ALPHA_READY"
  # Wait until beta has registered and triggered the collated notification (up to 5 s).
  i=0
  while [ "\$i" -lt 100 ]; do
    if grep -q 'SSH · checkout-alpha, checkout-beta' "$NOTIFY_LOG"; then
      break
    fi
    sleep 0.05
    i=\$((i + 1))
  done
fi
printf 'end:%s\n' "\$SSH_SIGNING_WAIT_CHECKOUT" >>"$TRACE_FILE"
EOF
  chmod u+x "$STUB_BIN/stub-ssh"

  SSH_SIGNING_WAIT_CHECKOUT="checkout-alpha" \
    "$WRAPPER" git@github.com git-receive-pack alpha.git &
  pid_alpha=$!

  # Wait until alpha holds the lock and is inside stub-ssh.
  i=0
  while [ ! -f "$ALPHA_READY" ] && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
  done
  [ -f "$ALPHA_READY" ]

  SSH_SIGNING_WAIT_CHECKOUT="checkout-beta" \
    "$WRAPPER" git@github.com git-receive-pack beta.git &
  pid_beta=$!

  wait "$pid_alpha"
  rc_alpha=$?
  wait "$pid_beta"
  rc_beta=$?

  [ "$rc_alpha" -eq 0 ]
  [ "$rc_beta" -eq 0 ]

  # Verify strict serialisation: alpha starts and finishes before beta starts.
  expected_trace=$(printf 'start:checkout-alpha\nend:checkout-alpha\nstart:checkout-beta\nend:checkout-beta')
  [ "$(cat "$TRACE_FILE")" = "$expected_trace" ]

  # Verify collated notification names both checkouts in the shared group.
  grep -qx -- \
    '-title SSH · checkout-alpha, checkout-beta -subtitle github.com -message git@github.com -group ssh-signing-wait' \
    "$NOTIFY_LOG"

  # Final notification action clears the group once both finish.
  [ "$(tail -n 1 "$NOTIFY_LOG")" = "-remove ssh-signing-wait" ]
}
