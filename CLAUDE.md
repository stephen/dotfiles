# dotfiles

Mac setup. `install.sh` is the one script: the base setup (apps, mac defaults, shell, symlinks)
runs on every machine, and `install.sh --home` adds home-server services after it (Plex,
homebridge, Scrypted, ssh). Anything general belongs in the base part; only
server-specific things go in the `--home` section. `bootstrap.sh` starts a Claude session that
runs it on a fresh machine.

## Running the install (bootstrap)

You were started by `bootstrap.sh`, with `NONINTERACTIVE=1` and temporary passwordless sudo.
Before handing off, it already asked the user for everything that needs a person: the computer
name (exported as `COMPUTER_NAME`), a GitHub ssh key, App Store sign-in and, for `--home`, Full
Disk Access. The user has likely walked away, so don't wait on them for anything else you can do.

- Run the install in the background (`run_in_background`), with output going to
  `~/Library/Logs/dotfiles-bootstrap/run-<n>.log`, so it survives this session being interrupted.
- The session can be interrupted and resumed (re-running `bootstrap.sh` resumes it). After a
  resume, check for a run still going (`pgrep -fl install.sh`) and read the newest log first.
  Never start a second run while one is still going.

- Run as the normal user, never as root. The scripts refuse root, and Homebrew, Scrypted and
  oh-my-zsh must run as the user. Use `sudo` only for the specific commands that need it.
- Run the target script, read the output, and when a step fails, find the cause and fix it in
  the scripts, not just on this machine. The goal is that a fresh run on a new Mac succeeds.
  Then run the script again from the top. Keep every step safe to re-run.
- Run the scripts yourself; don't edit a script while a run of it is still going.
- GUI steps (System Settings toggles, Docker Desktop's first launch, App Store sign-in,
  Accessibility permission for SteerMouse/CursorSense): use computer use if it's available.
  When macOS asks for a password or Touch ID, or when computer use isn't available, ask the
  user. Never type or store passwords.
- If the run prints a TODO that the computer name is still the default, ask the user what to
  name it and re-run with `COMPUTER_NAME=<name>`.
- Finder's sidebar Recents has no defaults key: uncheck it in Finder → Settings → Sidebar.
- Never commit secrets.
- Commit fixes to a branch named `bootstrap/<hostname>-<date>` and push it. Don't push to master.
- When done, report what ran, what you fixed, and anything left for the user to do by hand.

## Conventions

- `run cmd...` echoes and runs a command.
- Configs live in `configs/` and are symlinked into `~` (use `ln -fsn` for directories).
  Files that apps rewrite (e.g. `Device.smsetting`) are copied with `cp -n` instead.
- Per-machine zsh settings go in `~/.zshrc.local`, not `configs/.zshrc`.
