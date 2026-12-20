#!/bin/bash
# Hands-off setup for a new mac: installs Claude Code, gives this user temporary passwordless
# sudo, and has Claude run the install script, fixing anything that fails along the way.
#
#   ./bootstrap.sh         # laptop: install.sh
#   ./bootstrap.sh home    # home server: install.sh --home
#
# Passwordless sudo is removed when this script exits, and after 4 hours no matter what.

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
# Backstop in case this script gets killed before the trap runs.
sudo -b nohup sh -c "sleep 14400; rm -f $SUDOERS" >/dev/null 2>&1

if ! command -v claude >/dev/null 2>&1 && [[ ! -x ~/.local/bin/claude ]]; then
  echo "Installing Claude Code..."
  curl -fsSL https://claude.ai/install.sh | bash
fi
export PATH="$HOME/.local/bin:$PATH"

# NONINTERACTIVE: the install scripts and Homebrew's installer skip prompts.
export NONINTERACTIVE=1

# Interactive session so you can log in on first run and watch; Claude drives from there.
claude --permission-mode auto "Bootstrap this Mac: run $TARGET and get it to finish cleanly. Follow CLAUDE.md."
