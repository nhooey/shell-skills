# Target processes by PID

_Signal only a PID you started or have confirmed, written as a literal number, one at a time._

## Rules

- **Never signal by pattern or port.**
  Avoid `pkill`, `killall`, `pgrep ... | xargs kill`, `kill $(pgrep ...)`, `kill $(cat <pidfile>)`, `kill "$PID"`, `lsof -ti :<port> | xargs kill`, `kill -- -<pgid>`, and `kill 0`.
  Pattern matches hit the agent's own shell (`bash -c` containing the search word), other agent sessions, or the user's servers.
- **Record the PID when starting a process.**
  Save `$!` to a PID file in the session's scratch directory (see [delete-named-paths.md](delete-named-paths.md)) or note it in working state.
  When a background command is started through the agent's own task tool, stop it through that tool instead of searching for its PID.
- **Look first, then kill the literal number.**
  Confirm with `ps -o pid,ppid,user,etime,command -p <pid>` that the command line and start time match what you launched, then run `kill <pid>` with the literal number (no command substitution, variables, or pipes).
  Send TERM (`kill <pid>`) before `-9`.
- **Ask before stopping processes you did not start.**
  Read-only inspection (`pgrep -l <name>`, `ps aux | grep '[n]ame'`, `lsof -i :<port>`) is safe.
  Show the user the matching PIDs and command lines and ask which, if any, to stop.

For worked comparison tables and step-by-step commands, see [../model-tiers/standard.md](../model-tiers/standard.md).
For Claude Code Safety Net rules and deny-rule notes, see [../harness/claude-code.md](../harness/claude-code.md).
