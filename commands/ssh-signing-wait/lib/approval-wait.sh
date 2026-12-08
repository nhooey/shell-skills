# Reusable approval-waiting shell library for interactive 1Password prompts.
#
# Provides away detection (idle + screen lock) with a 12-hour cap, dialog
# watcher detection and pre-prompt sound + pause, a machine-wide lock,
# cross-checkout waiter collation with macOS notifications, and a configurable
# retry schedule with a caller-supplied failure classifier.

APPROVAL_WAIT_IDLE_THRESHOLD="${APPROVAL_WAIT_IDLE_THRESHOLD:-60}"
APPROVAL_WAIT_AWAY_CAP="${APPROVAL_WAIT_AWAY_CAP:-43200}"
APPROVAL_WAIT_AWAY_POLL_INTERVAL="${APPROVAL_WAIT_AWAY_POLL_INTERVAL:-5}"
APPROVAL_WAIT_SOUND_PAUSE="${APPROVAL_WAIT_SOUND_PAUSE:-1}"
APPROVAL_WAIT_LOCK_POLL_INTERVAL="${APPROVAL_WAIT_LOCK_POLL_INTERVAL:-1}"
APPROVAL_WAIT_RETRY_SCHEDULE="${APPROVAL_WAIT_RETRY_SCHEDULE:-0 60 300 600 1800}"
APPROVAL_WAIT_SOUND_FILE="${APPROVAL_WAIT_SOUND_FILE:-/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/AlertTones/EncoreInfinitum/Antic-EncoreInfinitum.caf}"
APPROVAL_WAIT_STATE_DIR="${APPROVAL_WAIT_STATE_DIR:-${TMPDIR:-/tmp}/approval-wait-$(id -u)}"
APPROVAL_WAIT_NOTIFY_GROUP="${APPROVAL_WAIT_NOTIFY_GROUP:-approval-wait}"
APPROVAL_WAIT_NOTIFY_PREFIX="${APPROVAL_WAIT_NOTIFY_PREFIX:-Approval}"

APPROVAL_WAIT_LOCK_HELD=0
APPROVAL_WAIT_WAITER_REGISTERED=0
APPROVAL_WAIT_TMP_DIR=""

approval_now() {
  if [ -n "${APPROVAL_WAIT_NOW_CMD:-}" ]; then
    "$APPROVAL_WAIT_NOW_CMD"
    return
  fi
  date +%s
}

approval_sleep() {
  seconds="$1"
  case "$seconds" in
    "" | 0 | -*) return 0 ;;
  esac
  if [ -n "${APPROVAL_WAIT_SLEEP_CMD:-}" ]; then
    "$APPROVAL_WAIT_SLEEP_CMD" "$seconds"
    return
  fi
  sleep "$seconds"
}

approval_idle_seconds() {
  if [ -n "${APPROVAL_WAIT_IDLE_CMD:-}" ]; then
    "$APPROVAL_WAIT_IDLE_CMD"
    return
  fi
  if command -v ioreg >/dev/null 2>&1; then
    ioreg -c IOHIDSystem -d 4 2>/dev/null \
      | awk '/"HIDIdleTime" = / { printf "%.0f\n", int($NF / 1000000000); found = 1; exit } END { if (!found) print 0 }'
    return
  fi
  printf '0\n'
}

approval_is_locked() {
  if [ -n "${APPROVAL_WAIT_LOCKED_CMD:-}" ]; then
    "$APPROVAL_WAIT_LOCKED_CMD"
    return
  fi
  if command -v ioreg >/dev/null 2>&1; then
    ioreg -n Root -d1 2>/dev/null \
      | grep -qE '"?CGSSessionScreenIsLocked"?[[:space:]]*=[[:space:]]*(Yes|1|true)'
    return
  fi
  return 1
}

approval_is_away() {
  if approval_is_locked; then
    return 0
  fi
  idle=$(approval_idle_seconds)
  [ "${idle:-0}" -ge "$APPROVAL_WAIT_IDLE_THRESHOLD" ]
}

approval_wait_until_active() {
  start_ts=$(approval_now)
  while approval_is_away; do
    now_ts=$(approval_now)
    elapsed=$((now_ts - start_ts))
    if [ "$elapsed" -ge "$APPROVAL_WAIT_AWAY_CAP" ]; then
      printf '%s: user away for %s s (cap %s s); giving up\n' \
        "$APPROVAL_WAIT_NOTIFY_PREFIX" "$elapsed" "$APPROVAL_WAIT_AWAY_CAP" >&2
      return 124
    fi
    remaining=$((APPROVAL_WAIT_AWAY_CAP - elapsed))
    step="$APPROVAL_WAIT_AWAY_POLL_INTERVAL"
    if [ "$remaining" -lt "$step" ]; then
      step="$remaining"
    fi
    approval_sleep "$step"
  done
  return 0
}

approval_dialog_watcher_active() {
  if [ -n "${APPROVAL_WAIT_WATCHER_ACTIVE_CMD:-}" ]; then
    "$APPROVAL_WAIT_WATCHER_ACTIVE_CMD"
    return
  fi
  ps -ax -o comm= 2>/dev/null \
    | awk -F/ '$NF == "onepassword-dialog-watcher" { found = 1; exit } END { exit (found ? 0 : 1) }'
}

approval_play_prompt_sound() {
  if approval_dialog_watcher_active; then
    return 0
  fi
  if [ -n "${APPROVAL_WAIT_SOUND_CMD:-}" ]; then
    "$APPROVAL_WAIT_SOUND_CMD" "$APPROVAL_WAIT_SOUND_FILE" >/dev/null 2>&1 || true
  elif [ -x /usr/bin/afplay ]; then
    sound="$APPROVAL_WAIT_SOUND_FILE"
    if [ ! -f "$sound" ] && [ -f /System/Library/Sounds/Ping.aiff ]; then
      sound="/System/Library/Sounds/Ping.aiff"
    fi
    if [ -f "$sound" ]; then
      /usr/bin/afplay "$sound" >/dev/null 2>&1 &
    fi
  fi
  approval_sleep "$APPROVAL_WAIT_SOUND_PAUSE"
}

approval_lock_acquire() {
  mkdir -p "$APPROVAL_WAIT_STATE_DIR"
  lock_dir="$APPROVAL_WAIT_STATE_DIR/lock"
  while true; do
    if mkdir "$lock_dir" 2>/dev/null; then
      printf '%s\n' "$$" >"$lock_dir/pid"
      APPROVAL_WAIT_LOCK_HELD=1
      return 0
    fi
    if [ -f "$lock_dir/pid" ]; then
      holder_pid=$(cat "$lock_dir/pid" 2>/dev/null || true)
      if [ -n "$holder_pid" ] && ! kill -0 "$holder_pid" 2>/dev/null; then
        rm -f "$lock_dir/pid" 2>/dev/null || true
        rmdir "$lock_dir" 2>/dev/null || true
        continue
      fi
    fi
    approval_sleep "$APPROVAL_WAIT_LOCK_POLL_INTERVAL"
  done
}

approval_lock_release() {
  if [ "${APPROVAL_WAIT_LOCK_HELD:-0}" -eq 1 ]; then
    lock_dir="$APPROVAL_WAIT_STATE_DIR/lock"
    rm -f "$lock_dir/pid" 2>/dev/null || true
    rmdir "$lock_dir" 2>/dev/null || true
    APPROVAL_WAIT_LOCK_HELD=0
  fi
}

approval_notify_lock_acquire() {
  mkdir -p "$APPROVAL_WAIT_STATE_DIR"
  nlock="$APPROVAL_WAIT_STATE_DIR/notify.lock"
  attempts=0
  while ! mkdir "$nlock" 2>/dev/null; do
    attempts=$((attempts + 1))
    if [ "$attempts" -ge 50 ]; then
      rmdir "$nlock" 2>/dev/null || true
    fi
    sleep 0.02 2>/dev/null || sleep 1
  done
}

approval_notify_lock_release() {
  rmdir "$APPROVAL_WAIT_STATE_DIR/notify.lock" 2>/dev/null || true
}

approval_notify_send() {
  title="$1"
  subtitle="$2"
  message="$3"
  if [ -n "${APPROVAL_WAIT_NOTIFY_CMD:-}" ]; then
    "$APPROVAL_WAIT_NOTIFY_CMD" \
      -title "$title" \
      -subtitle "$subtitle" \
      -message "$message" \
      -group "$APPROVAL_WAIT_NOTIFY_GROUP" >/dev/null 2>&1 || true
    return 0
  fi
  if command -v terminal-notifier >/dev/null 2>&1; then
    terminal-notifier \
      -title "$title" \
      -subtitle "$subtitle" \
      -message "$message" \
      -group "$APPROVAL_WAIT_NOTIFY_GROUP" >/dev/null 2>&1 || true
    return 0
  fi
  if [ -x /usr/bin/osascript ]; then
    /usr/bin/osascript -e \
      "display notification \"${message}\" with title \"${title}\" subtitle \"${subtitle}\"" \
      >/dev/null 2>&1 || true
  fi
}

approval_notify_remove() {
  if [ -n "${APPROVAL_WAIT_NOTIFY_CMD:-}" ]; then
    "$APPROVAL_WAIT_NOTIFY_CMD" -remove "$APPROVAL_WAIT_NOTIFY_GROUP" >/dev/null 2>&1 || true
    return 0
  fi
  if command -v terminal-notifier >/dev/null 2>&1; then
    terminal-notifier -remove "$APPROVAL_WAIT_NOTIFY_GROUP" >/dev/null 2>&1 || true
  fi
}

approval_waiter_register() {
  checkout="$1"
  subtitle="$2"
  message="$3"
  waiters_dir="$APPROVAL_WAIT_STATE_DIR/waiters"
  mkdir -p "$waiters_dir"
  tmp_entry="$waiters_dir/.tmp.$$"
  printf '%s\n%s\n%s\n' "$checkout" "$subtitle" "$message" >"$tmp_entry"
  mv "$tmp_entry" "$waiters_dir/$$.entry"
  APPROVAL_WAIT_WAITER_REGISTERED=1
}

approval_waiter_unregister() {
  if [ "${APPROVAL_WAIT_WAITER_REGISTERED:-0}" -eq 1 ]; then
    rm -f "$APPROVAL_WAIT_STATE_DIR/waiters/$$.entry" 2>/dev/null || true
    APPROVAL_WAIT_WAITER_REGISTERED=0
    approval_notify_collated
  fi
}

approval_notify_collated() {
  waiters_dir="$APPROVAL_WAIT_STATE_DIR/waiters"
  last_file="$APPROVAL_WAIT_STATE_DIR/last-notification"
  approval_notify_lock_acquire

  checkouts_file="$APPROVAL_WAIT_STATE_DIR/.checkouts.$$"
  subtitles_file="$APPROVAL_WAIT_STATE_DIR/.subtitles.$$"
  messages_file="$APPROVAL_WAIT_STATE_DIR/.messages.$$"
  : >"$checkouts_file"
  : >"$subtitles_file"
  : >"$messages_file"

  count=0
  if [ -d "$waiters_dir" ]; then
    for entry in "$waiters_dir"/*.entry; do
      [ -f "$entry" ] || continue
      base=$(basename -- "$entry")
      wpid="${base%.entry}"
      if ! kill -0 "$wpid" 2>/dev/null; then
        rm -f "$entry" 2>/dev/null || true
        continue
      fi
      w_checkout=$(sed -n '1p' "$entry")
      w_subtitle=$(sed -n '2p' "$entry")
      w_message=$(sed -n '3p' "$entry")
      [ -n "$w_checkout" ] && printf '%s\n' "$w_checkout" >>"$checkouts_file"
      [ -n "$w_subtitle" ] && printf '%s\n' "$w_subtitle" >>"$subtitles_file"
      [ -n "$w_message" ] && printf '%s\n' "$w_message" >>"$messages_file"
      count=$((count + 1))
    done
  fi

  if [ "$count" -eq 0 ]; then
    rm -f "$checkouts_file" "$subtitles_file" "$messages_file"
    if [ -f "$last_file" ]; then
      rm -f "$last_file" 2>/dev/null || true
      approval_notify_remove
    fi
    approval_notify_lock_release
    return 0
  fi

  checkouts_joined=$(sort -u "$checkouts_file" | awk 'NR > 1 { printf ", " } { printf "%s", $0 }')
  subtitles_joined=$(sort -u "$subtitles_file" | awk 'NR > 1 { printf ", " } { printf "%s", $0 }')
  messages_joined=$(sort -u "$messages_file" | awk 'NR > 1 { printf ", " } { printf "%s", $0 }')
  rm -f "$checkouts_file" "$subtitles_file" "$messages_file"

  title="${APPROVAL_WAIT_NOTIFY_PREFIX} · ${checkouts_joined}"
  subtitle="$subtitles_joined"
  message="$messages_joined"
  payload="${title}|${subtitle}|${message}"

  prev=""
  if [ -f "$last_file" ]; then
    prev=$(cat "$last_file" 2>/dev/null || true)
  fi
  if [ "$payload" != "$prev" ]; then
    printf '%s\n' "$payload" >"$last_file"
    approval_notify_send "$title" "$subtitle" "$message"
  fi

  approval_notify_lock_release
  return 0
}

approval_cleanup() {
  if [ -n "${APPROVAL_WAIT_TMP_DIR:-}" ] && [ -d "$APPROVAL_WAIT_TMP_DIR" ]; then
    rm -f "$APPROVAL_WAIT_TMP_DIR/stderr.log" "$APPROVAL_WAIT_TMP_DIR/stderr.fifo" 2>/dev/null || true
    rmdir "$APPROVAL_WAIT_TMP_DIR" 2>/dev/null || true
    APPROVAL_WAIT_TMP_DIR=""
  fi
  approval_lock_release
  approval_waiter_unregister
}

approval_run_with_retries() {
  checkout="$1"
  subtitle="$2"
  message="$3"
  classify_fn="$4"
  shift 4
  if [ "${1:-}" = "--" ]; then
    shift
  fi

  trap 'approval_cleanup' EXIT
  trap 'approval_cleanup; exit 130' INT
  trap 'approval_cleanup; exit 143' TERM

  approval_waiter_register "$checkout" "$subtitle" "$message"

  # If another checkout already holds the lock and sent a notification, update
  # the collated notification right away so all waiting checkouts are named.
  if [ -d "$APPROVAL_WAIT_STATE_DIR/lock" ] && [ -f "$APPROVAL_WAIT_STATE_DIR/last-notification" ]; then
    approval_notify_collated
  fi

  rc=1
  for delay in $APPROVAL_WAIT_RETRY_SCHEDULE; do
    if [ "$delay" -gt 0 ]; then
      approval_sleep "$delay"
    fi

    if ! approval_wait_until_active; then
      return 124
    fi

    approval_lock_acquire
    approval_notify_collated
    approval_play_prompt_sound

    APPROVAL_WAIT_TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/approval-wait-run.XXXXXX")
    stderr_file="$APPROVAL_WAIT_TMP_DIR/stderr.log"
    stderr_fifo="$APPROVAL_WAIT_TMP_DIR/stderr.fifo"
    mkfifo "$stderr_fifo"

    tee "$stderr_file" <"$stderr_fifo" >&2 &
    tee_pid=$!

    attempt_start=$(approval_now)
    set +e
    "$@" 2>"$stderr_fifo"
    rc=$?
    set -e
    wait "$tee_pid" 2>/dev/null || true
    attempt_end=$(approval_now)
    elapsed=$((attempt_end - attempt_start))

    approval_lock_release

    if [ "$rc" -eq 0 ]; then
      rm -f "$stderr_file" "$stderr_fifo" 2>/dev/null || true
      rmdir "$APPROVAL_WAIT_TMP_DIR" 2>/dev/null || true
      APPROVAL_WAIT_TMP_DIR=""
      return 0
    fi

    should_retry=1
    if "$classify_fn" "$rc" "$stderr_file" "$elapsed"; then
      should_retry=0
    fi

    rm -f "$stderr_file" "$stderr_fifo" 2>/dev/null || true
    rmdir "$APPROVAL_WAIT_TMP_DIR" 2>/dev/null || true
    APPROVAL_WAIT_TMP_DIR=""

    if [ "$should_retry" -ne 0 ]; then
      return "$rc"
    fi
  done

  return "$rc"
}
