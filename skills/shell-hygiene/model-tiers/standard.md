---
tier: standard
min-era: 2024
---

# Standard scaffolding and worked examples

Optional reference tables and step-by-step examples for models that benefit from explicit command-by-command translations.

## Target processes by PID

| Avoid                                                                                  | What it reaches                                        | Run instead                                                       |
| -------------------------------------------------------------------------------------- | ------------------------------------------------------ | ----------------------------------------------------------------- |
| `pkill <name>`, `pkill -f <pattern>`                                                   | every process matching, the agent's own shell included | `kill <pid>` for the PID you started                              |
| `killall <name>`                                                                       | every process with that name, any user session         | `kill <pid>`                                                      |
| `kill $(pgrep ...)`, `kill $(cat <pidfile>)`, `kill "$PID"`, `pgrep ... \| xargs kill` | an unseen PID, possibly reused or matching too much    | look first, then `kill <pid>` with the literal number             |
| `lsof -ti :<port> \| xargs kill`                                                       | whatever holds the port                                | `lsof -i :<port>` to see who holds it; stop it only if it's yours |
| `kill -9 <pid>` as the first try                                                       | skips the process's cleanup                            | `kill <pid>` (TERM), then `-9` only if it ignores TERM            |
| `kill -- -<pgid>`, `kill 0`                                                            | a whole process group                                  | `kill <pid>`                                                      |

Step-by-step lifecycle:

```bash
# 1. Record the PID when starting a background process
my-server --port 3000 > "$scratch/my-server.log" 2>&1 &
echo $! > "$scratch/my-server.pid"

# 2. Read and confirm the PID before signalling
cat "$scratch/my-server.pid"
ps -o pid,ppid,user,etime,command -p 48213

# 3. Signal the literal PID number
kill 48213
```

## Delete named paths

| Avoid                                                           | What it reaches                                     | Run instead                                                   |
| --------------------------------------------------------------- | --------------------------------------------------- | ------------------------------------------------------------- |
| `rm -rf "$DIR"/` or `rm -rf "$DIR/*"`                           | `/` or the working directory when `$DIR` is empty   | `rm -rf "${DIR:?}/name"`, which fails on an empty variable    |
| `rm -rf *`, `rm -rf .*`, `rm -rf ./*`                           | everything in the directory, others' files included | `ls`, then `rm` the named paths you created                   |
| `rm -rf ~/...`, `rm -rf /tmp/*`                                 | the user's files, other sessions' temp files        | delete your own paths; use the session's scratch directory    |
| `find ... -delete`, `find ... -exec rm`                         | every match, unseen                                 | run the same `find` with `-print` first, read it, then delete |
| `rsync --archive --delete src/ dst/` into an existing directory | every file in `dst` not in `src`                    | `rsync --dry-run --delete` to list first, or a fresh `dst`    |
| `mv` or `cp` over an existing path                              | the file already there                              | `mv -n` / `cp -n`, or check with `ls` first                   |
| `> file` on a file you didn't create                            | its contents                                        | write to a new path                                           |

## No machine-wide changes

| Ask before                                                      | What it changes                             | Use instead                                                               |
| --------------------------------------------------------------- | ------------------------------------------- | ------------------------------------------------------------------------- |
| `sudo ...`                                                      | anything, as root                           | the unprivileged way; ask if there isn't one                              |
| `chmod -R`, `chown -R` outside the project                      | permissions on shared paths                 | change the one file that needs it                                         |
| `brew upgrade`, `brew cleanup`, `brew install`                  | every project's Homebrew tools              | the project's dev shell or `nix shell`                                    |
| `npm install -g`, `pip install` outside a venv, `cargo install` | global tool versions                        | `npx`, a venv, the project's dev shell                                    |
| `nix-collect-garbage -d`, `nix store gc`                        | store paths other projects and sessions use | leave gc to the user                                                      |
| `docker system prune`, `docker volume prune`                    | every container, image and volume           | remove the containers you started, by id                                  |
| `launchctl`, `systemctl`, `brew services`                       | services for every session                  | run the service in the foreground for the task                            |
| `defaults write`, `git config --global`, `npm config set`       | settings for every program or repo          | project-local config                                                      |
| edits to `~/.zshrc`, `~/.bashrc`, `~/.config/...`, `~/.ssh/...` | every future shell or connection            | project files; on a declaratively managed machine, the user's config repo |

## Symbolic permission modes

| Avoid                            | What it also does                                        | Write instead                                          |
| -------------------------------- | -------------------------------------------------------- | ------------------------------------------------------ |
| `chmod 755 script.sh`            | clears group and other write, sets bits you didn't check | `chmod u+x script.sh`, or `chmod a+x` if all may run   |
| `chmod 644 file`                 | clears every execute bit, setuid and sticky              | `chmod go-w file`, or `chmod a-x file` if that's meant |
| `chmod 600 key`                  | nothing extra, but reads as a number to decode           | `chmod go-rwx key`, or `chmod u=rw,go= key`            |
| `chmod 775 dir`, `chmod 664 f`   | resets owner and other bits along with group             | `chmod g+w dir`, `chmod ug+rw f`                       |
| `chmod 777 path`                 | opens it to every user                                   | the narrowest grant that works: `chmod g+w path`       |
| `chmod -R 755 dir`               | gives every file execute and resets every mode below     | `chmod -R u+rwX,go+rX dir` (`X`: dirs and executables) |
| `install -m 755`, `mkdir -m 700` | sets a number on create                                  | `install -m u=rwx,go=rx`, `mkdir -m u=rwx,go=`         |

## Long options

| Short                         | Long                                            |
| ----------------------------- | ----------------------------------------------- |
| `rm -rfv build`               | `rm --recursive --force --verbose build` (GNU)  |
| `git push -u origin topic`    | `git push --set-upstream origin topic`          |
| `curl -sSL "$url"`            | `curl --silent --show-error --location "$url"`  |
| `rsync -anv src/ dst/`        | `rsync --archive --dry-run --verbose src/ dst/` |
| `grep -rn pattern .`          | `grep --recursive --line-number pattern .`      |
| `mkdir -p a/b`                | `mkdir --parents a/b` (GNU)                     |
| `git commit -a -m "Subject"`  | `git commit --all --message "Subject"`          |
| `/usr/bin/trash -v -s <path>` | `/usr/bin/trash --verbose --stopOnError <path>` |
