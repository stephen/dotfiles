#!/bin/bash
# Hands-off setup for a new mac: installs Claude Code, gives this user temporary passwordless
# sudo, and has Claude run the install script, fixing anything that fails along the way.
#
#   ./bootstrap.sh         # laptop: install.sh
#   ./bootstrap.sh home    # home server: install.sh --home
#
# Passwordless sudo is removed when this script exits, and after 4 hours no matter what.
#
# Continuable: if it's interrupted (Ctrl-C, closed terminal, reboot), run it again and it resumes
# the same Claude session, which checks how far the install got before carrying on.

set -euo pipefail
cd "$(dirname "$0")"

if [[ $EUID -eq 0 ]]; then
  echo "Don't run this as root or with sudo; run it as your normal user." >&2
  exit 1
fi

case ${1:-} in
"") TARGET=./install.sh ;;
home) TARGET="./install.sh --home" ;;
*) echo "usage: $0 [home]" >&2; exit 1 ;;
esac

SUDOERS=/etc/sudoers.d/claude-bootstrap
echo "Granting $USER temporary passwordless sudo..."
sudo -v
TMP=$(mktemp)
echo "$USER ALL=(ALL) NOPASSWD: ALL" >"$TMP"
sudo visudo -cqf "$TMP" # refuse to install a broken sudoers file
sudo install -m 440 -o root -g wheel "$TMP" "$SUDOERS"
rm -f "$TMP"

remove_sudo() {
  sudo rm -f "$SUDOERS"
  echo "Removed temporary passwordless sudo."
}
trap remove_sudo EXIT
# Backstop in case this script gets killed before the trap runs. Replace one left by an earlier
# run, so it can't pull sudo out from under this one.
sudo pkill -f "sleep 14400; rm -f $SUDOERS" || true
sudo -b nohup sh -c "sleep 14400; rm -f $SUDOERS" >/dev/null 2>&1

if ! command -v claude >/dev/null 2>&1 && [[ ! -x ~/.local/bin/claude ]]; then
  echo "Installing Claude Code..."
  curl -fsSL https://claude.ai/install.sh | bash
fi
export PATH="$HOME/.local/bin:$PATH"

###############################################################################
# Everything that needs a person, up front, so you can walk away once Claude starts.
# Each step is skipped when it's already done, so a resumed run asks nothing new.
###############################################################################

# Computer name (install.sh only TODOs it when NONINTERACTIVE). Same default-name test as install.sh.
CURRENT_NAME=$(scutil --get ComputerName 2>/dev/null || true)
DEFAULT_NAME_RE="^(.+('|’)s )?(i?Mac|MacBook)( [A-Za-z]+)*( \([0-9]+\))?$"
if [[ -z ${COMPUTER_NAME:-} && ( -z $CURRENT_NAME || $CURRENT_NAME =~ $DEFAULT_NAME_RE ) ]]; then
  read -r -p "Name this computer (currently \"$CURRENT_NAME\"): " COMPUTER_NAME
  export COMPUTER_NAME
fi

# GitHub ssh key, so Claude can push its fix branch.
if [[ ! -f ~/.ssh/id_rsa ]]; then
  mkdir -p ~/.ssh
  ssh-keygen -t rsa -b 4096 -C "stephen@stephenwan.com" -P "" -f ~/.ssh/id_rsa
fi
github_ok() {
  ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 |
    grep -q "successfully authenticated"
}
if ! github_ok; then
  pbcopy <~/.ssh/id_rsa.pub
  open "https://github.com/settings/ssh/new"
  read -r -p "Public key copied: add it on GitHub, then press enter... "
  github_ok || echo "Still can't reach GitHub over ssh; Claude will commit but may not be able to push."
fi

# App Store sign-in, for the mas installs. There's no reliable sign-in check, so only ask when
# some of install.sh's App Store apps aren't installed yet.
MAS_IDS=$(grep -oE 'mas install [0-9]+' install.sh | awk '{print $3}')
INSTALLED=$(mas list 2>/dev/null | awk '{print $1}' || true)
for id in $MAS_IDS; do
  if ! grep -qx "$id" <<<"$INSTALLED"; then
    open -a "App Store"
    read -r -p "Sign in to the App Store (skip if you already are), then press enter... "
    break
  fi
done

# Remote login (--home): systemsetup needs Full Disk Access for this terminal.
if [[ $TARGET == *--home* ]] && ! sudo systemsetup -getremotelogin 2>/dev/null | grep -q On; then
  if ! sudo systemsetup -setremotelogin on >/dev/null 2>&1; then
    open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    read -r -p "Give this terminal Full Disk Access (it may need a restart), then press enter... "
    sudo systemsetup -setremotelogin on || echo "Remote login still off; Claude will leave it as a TODO."
  fi
fi

# Server (home): restarts must come back unattended. FileVault blocks that at the unlock screen,
# and LaunchAgents/login items need automatic login. Both need the password, so do them now.
if [[ $TARGET == *--home* ]]; then
  if fdesetup isactive >/dev/null 2>&1; then
    open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    read -r -p "Server: turn off FileVault (Privacy & Security → FileVault), then press enter... "
  fi
  if ! defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser >/dev/null 2>&1; then
    open "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension"
    read -r -p "Server: set Automatically log in as → $USER (Users & Groups), then press enter... "
  fi
fi

echo "All set: handing off to Claude. Log in if it asks; after that you can walk away."

# NONINTERACTIVE: the install scripts and Homebrew's installer skip prompts.
export NONINTERACTIVE=1

# Install runs log here, so a resumed (or fresh) session can see what happened.
LOG_DIR="$HOME/Library/Logs/dotfiles-bootstrap"
mkdir -p "$LOG_DIR"
STATE_DIR="$HOME/.local/state/dotfiles-bootstrap"
SESSION_FILE="$STATE_DIR/session-id"
mkdir -p "$STATE_DIR"

START="Bootstrap this Mac: run $TARGET and get it to finish cleanly. Follow CLAUDE.md.
Run each install in the background, logging to $LOG_DIR/run-<n>.log (next free n), so it
survives this session being interrupted. When everything is done and reported, delete
$SESSION_FILE so the next ./bootstrap.sh starts a new session."
RESUME="You were interrupted and ./bootstrap.sh resumed this session. Before running anything,
check for an install still running (pgrep -fl install.sh) and read the newest log in $LOG_DIR,
then carry on bootstrapping: run $TARGET and get it to finish cleanly."

# Interactive session so you can log in on first run and watch; Claude drives from there.
SESSION_ID=$(cat "$SESSION_FILE" 2>/dev/null || true)
if [[ -n $SESSION_ID ]] && find ~/.claude/projects -name "$SESSION_ID.jsonl" 2>/dev/null | grep -q .; then
  echo "Resuming bootstrap session $SESSION_ID (delete $SESSION_FILE to start over)."
  claude --permission-mode auto --resume "$SESSION_ID" "$RESUME"
else
  SESSION_ID=$(uuidgen | tr 'A-Z' 'a-z')
  echo "$SESSION_ID" >"$SESSION_FILE"
  claude --permission-mode auto --session-id "$SESSION_ID" "$START"
fi
