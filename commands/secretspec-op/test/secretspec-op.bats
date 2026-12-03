#!/usr/bin/env bats

setup() {
  TEST_TMP=$(mktemp -d)
  BIN_DIR="${SECRETSPEC_OP_BIN_DIR:?SECRETSPEC_OP_BIN_DIR must be set}"

  # Stub real `op` that records its invocation and echoes args + stdin.
  REAL_OP="$TEST_TMP/real-op"
  cat >"$REAL_OP" <<'EOF'
#!/usr/bin/env sh
printf 'real-op-called:%s\n' "$*"
if [ ! -t 0 ]; then
  cat
fi
EOF
  chmod u+x "$REAL_OP"

  # Symlink /bin/sh as `secretspec` so `ps -o comm= -p $PPID` reports `secretspec`.
  FAKE_SECRETSPEC="$TEST_TMP/secretspec"
  ln -s /bin/sh "$FAKE_SECRETSPEC"
}

teardown() {
  rm -rf "$TEST_TMP"
}

@test "direct op invocation is refused without running real op" {
  run env SECRETSPEC_OP_REAL_BIN="$REAL_OP" "$BIN_DIR/op" --version
  [ "$status" -eq 126 ]
  [[ "$output" == *"refusing direct 'op' invocation"* ]]
  [[ "$output" != *"real-op-called"* ]]
}

@test "direct secretspec-op invocation from shell is refused" {
  run env SECRETSPEC_OP_REAL_BIN="$REAL_OP" "$BIN_DIR/secretspec-op" --version
  [ "$status" -eq 126 ]
  [[ "$output" == *"only 'secretspec' may invoke secretspec-op"* ]]
  [[ "$output" != *"real-op-called"* ]]
}

@test "secretspec calling op (unconfigured SECRETSPEC_OPCLI_PATH) fails closed" {
  run "$FAKE_SECRETSPEC" -c "SECRETSPEC_OP_REAL_BIN='$REAL_OP' '$BIN_DIR/op' vault list --format json; status=\$?; exit \$status"
  [ "$status" -eq 126 ]
  [[ "$output" == *"refusing direct 'op' invocation"* ]]
  [[ "$output" != *"real-op-called"* ]]
}

@test "secretspec calling secretspec-op passes args and stdin through to real op" {
  run "$FAKE_SECRETSPEC" -c "printf 'stdin-payload' | SECRETSPEC_OP_REAL_BIN='$REAL_OP' '$BIN_DIR/secretspec-op' vault list --format json; status=\$?; exit \$status"
  [ "$status" -eq 0 ]
  [[ "$output" == *"real-op-called:vault list --format json"* ]]
  [[ "$output" == *"stdin-payload"* ]]
}

@test "secretspec run -- secretspec-op is refused" {
  # Simulate parent argv: `.../secretspec run -- secretspec-op read op://v/i/f`
  # Passing `-c ...` before `run` wouldn't put `run` at argv[1], so invoke
  # via a small wrapper script? No: use `sh` symlink where argv[1] is a script
  # named `run` inside TEST_TMP!
  cat >"$TEST_TMP/run" <<EOF
#!/usr/bin/env sh
SECRETSPEC_OP_REAL_BIN="$REAL_OP" "$BIN_DIR/secretspec-op" read op://vault/item/field
status=\$?
exit \$status
EOF
  chmod u+x "$TEST_TMP/run"
  run sh -c "cd '$TEST_TMP' && '$FAKE_SECRETSPEC' run -- secretspec-op read op://vault/item/field"
  [ "$status" -eq 126 ]
  [[ "$output" == *"refusing 'secretspec run -- secretspec-op' child invocation"* ]]
  [[ "$output" != *"real-op-called"* ]]
}

@test "secretspec run -- other-command still allows provider call to secretspec-op" {
  cat >"$TEST_TMP/run" <<EOF
#!/usr/bin/env sh
SECRETSPEC_OP_REAL_BIN="$REAL_OP" "$BIN_DIR/secretspec-op" vault list --format json
status=\$?
exit \$status
EOF
  chmod u+x "$TEST_TMP/run"
  run sh -c "cd '$TEST_TMP' && '$FAKE_SECRETSPEC' run -- curl https://example.com"
  [ "$status" -eq 0 ]
  [[ "$output" == *"real-op-called:vault list --format json"* ]]
}

@test "missing SECRETSPEC_OP_REAL_BIN refuses cleanly" {
  run "$FAKE_SECRETSPEC" -c "unset SECRETSPEC_OP_REAL_BIN; '$BIN_DIR/secretspec-op' vault list; status=\$?; exit \$status"
  [ "$status" -eq 126 ]
  [[ "$output" == *"real 'op' binary is not configured"* ]]
}

@test "self-referential SECRETSPEC_OP_REAL_BIN refuses instead of recursing" {
  run "$FAKE_SECRETSPEC" -c "SECRETSPEC_OP_REAL_BIN='$BIN_DIR/op' '$BIN_DIR/secretspec-op' vault list; status=\$?; exit \$status"
  [ "$status" -eq 126 ]
  [[ "$output" == *"resolves to this wrapper"* ]]
}
