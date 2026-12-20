#!/bin/bash
# Home server setup: everything from install.sh, plus home-server services.

# Set the working directory to where the file is.
cd "$(dirname "$0")" || exit 1

# Refuse to run as root: Homebrew won't install as root, and files in ~ would end up root-owned.
# The script calls sudo itself where it needs to.
if [[ $EUID -eq 0 ]]; then
  echo "Don't run this as root or with sudo; run it as your normal user." >&2
  exit 1
fi

# run echoes and runs.
run() {
  echo "$@" && "$@"
}

# Ask for sudo up front and keep it alive for the rest of the script.
sudo -v || exit 1
echo "Installing for home server..."
while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &

# Base install (brew, apps, shell, symlinks, ...).
./install.sh || exit 1

# Make sure brew is on PATH in this shell, even if install.sh just installed it.
eval "$(/opt/homebrew/bin/brew shellenv)"

# install.sh's brew step installs git; turn a tarball download into a real checkout.
if [[ ! -d .git ]]; then
  echo Converting into a git checkout...
  git init -q -b master
  git remote add origin https://github.com/stephen/dotfiles.git
  git remote set-url --push origin git@github.com:stephen/dotfiles.git # push over ssh
  git fetch -q origin master
  git reset -q origin/master # keeps local changes as uncommitted diffs
  git branch -q --set-upstream-to=origin/master
fi

echo Installing home server apps from homebrew...
run brew bundle -v --file=- <<-EOF
  cask "plex-media-server"
EOF

# pi-hole
echo Waiting for Docker to start...
open -a Docker
until docker info >/dev/null 2>&1; do sleep 3; done

SERVER_IP=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
export SERVER_IP
run docker compose -f ./configs/docker-compose.yml up -d

# Only point DNS at pi-hole once it's actually answering, otherwise we lose DNS.
echo Waiting for pi-hole DNS...
for _ in $(seq 1 40); do
  if dig +short +time=2 +tries=1 @127.0.0.1 apple.com | grep -q .; then
    PIHOLE_UP=1
    break
  fi
  sleep 3
done
if [[ -n $PIHOLE_UP ]]; then
  run sudo networksetup -setdnsservers Ethernet 127.0.0.1
else
  echo "pi-hole not answering on 127.0.0.1:53; leaving DNS settings alone."
fi

# homebridge (brew's node has a user-writable global prefix, so no sudo for npm)
run npm install -g --unsafe-perm homebridge homebridge-config-ui-x
run sudo hb-service install

# ring needs ffmpeg with fdk-aac codec. i couldn't figure out why this doesn't work
# in the brewfile.
run brew tap homebrew-ffmpeg/ffmpeg
run brew install homebrew-ffmpeg/ffmpeg/ffmpeg --with-fdk-aac
run npm install -g --unsafe-perm homebridge-ring
run npm install -g --unsafe-perm homebridge-xiaomi-roborock-vacuum@latest

# scrypted (cameras -> HomeKit, etc.), installed natively as a launch agent with Scrypted's
# own mac installer, not in Docker: HomeKit needs host networking, which Docker on mac lacks.
# Safe to re-run; it reinstalls and restarts the service. Web UI: https://localhost:10443
curl -fsSL https://raw.githubusercontent.com/koush/scrypted/main/install/local/install-scrypted-dependencies-mac.sh | bash

# setup ssh
open "x-apple.systempreferences:com.apple.preference.security"
read -r -p "Turn on full disk access for this terminal to enable ssh access. Press enter to continue..."
run sudo systemsetup -setremotelogin on

# shell for ssh
run ln -fsv "$(greadlink -f ./configs/robbyrussell-remote.zsh-theme)" ~/.oh-my-zsh/themes/robbyrussell-remote.zsh-theme

# ~/.zshrc is symlinked into this repo, so per-machine settings go in ~/.zshrc.local.
touch ~/.zshrc.local
if ! grep -q '^ZSH_THEME=' ~/.zshrc.local; then
  echo 'ZSH_THEME="robbyrussell-remote"' >> ~/.zshrc.local
fi

echo Done.
