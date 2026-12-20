#!/bin/bash
# Machine setup.
#
#   ./install.sh          # base: apps, mac defaults, shell, symlinks
#   ./install.sh --home   # base + home server (Plex, homebridge, Scrypted, ssh)
#
# Safe to re-run. Set NONINTERACTIVE=1 to skip prompts (bootstrap.sh does).

# Set the working directory to where the file is.
cd "$(dirname "$0")" || exit 1

HOME_SERVER=
for arg in "$@"; do
  case $arg in
  --home) HOME_SERVER=1 ;;
  *) echo "usage: $0 [--home]" >&2; exit 1 ;;
  esac
done

# Refuse to run as root: Homebrew won't install as root, and files in ~ would end up root-owned.
# The script calls sudo itself where it needs to.
if [[ $EUID -eq 0 ]]; then
  echo "Don't run this as root or with sudo; run it as your normal user." >&2
  exit 1
fi

case $(uname -s) in
Darwin) OS=darwin ;;
Linux) OS=linux ;;
*) echo "Unsupported OS $(uname -s)"; exit 1 ;;
esac

if [[ -n $HOME_SERVER && $OS != darwin ]]; then
  echo "--home is only supported on macOS." >&2
  exit 1
fi

# run echoes and runs.
run() {
  echo "$@" && "$@"
}

# Ask for sudo up front and keep it alive, so the run never stops partway for a password.
# Skip sudo -v when sudo already works without a password (bootstrap.sh's NOPASSWD rule):
# sudo -v still prompts if any other matching rule, like %admin ALL=(ALL) ALL, wants one.
sudo -n true 2>/dev/null || sudo -v || exit 1
while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &

# Computer name: ask for one if it's still a macOS default like "Stephen’s Mac mini" (or a
# migrated "Stephen’s MacBook Pro", or "Mac mini (2)"). COMPUTER_NAME=<name> sets it without asking.
if [[ $OS == darwin ]]; then
  CURRENT_NAME=$(scutil --get ComputerName 2>/dev/null)
  DEFAULT_NAME_RE="^(.+('|’)s )?(i?Mac|MacBook)( [A-Za-z]+)*( \([0-9]+\))?$"
  if [[ -z ${COMPUTER_NAME:-} && ( -z $CURRENT_NAME || $CURRENT_NAME =~ $DEFAULT_NAME_RE ) ]]; then
    if [[ -n ${NONINTERACTIVE:-} ]]; then
      echo "TODO: computer name is still the default (\"$CURRENT_NAME\"); re-run with COMPUTER_NAME=<name>."
    else
      read -r -p "Name this computer (currently \"$CURRENT_NAME\"): " COMPUTER_NAME
    fi
  fi
  if [[ -n ${COMPUTER_NAME:-} && $COMPUTER_NAME != "$CURRENT_NAME" ]]; then
    LOCAL_NAME=$(printf %s "$COMPUTER_NAME" | tr ' ' '-' | tr -cd 'A-Za-z0-9-')
    run sudo scutil --set ComputerName "$COMPUTER_NAME"
    run sudo scutil --set LocalHostName "$LOCAL_NAME" # <name>.local over mDNS
    run sudo scutil --set HostName "$LOCAL_NAME"
  fi
fi

# Accept the Xcode license early; until it's accepted, git, clang and brew builds fail.
# Only full Xcode has a license (xcodebuild fails with just the command line tools).
if [[ $OS == darwin ]] && xcodebuild -version >/dev/null 2>&1; then
  run sudo xcodebuild -license accept
fi

git config --global user.email "stephen@stephenwan.com"
git config --global user.name "Stephen Wan"

if [[ ! -f ~/.ssh/id_rsa ]]; then
	ssh-keygen -t rsa -b 4096 -C "stephen@stephenwan.com" -P "" -f ~/.ssh/id_rsa
fi

SSH_CONFIG_FILE="$HOME/.ssh/config"
mkdir -p "$(dirname "$SSH_CONFIG_FILE")"
touch $SSH_CONFIG_FILE
if ! grep -q "^AddKeysToAgent" "$SSH_CONFIG_FILE"; then
   temp_file=$(mktemp)
   echo "AddKeysToAgent yes" > "$temp_file"

   case $OSTYPE in
   darwin*)
       echo "UseKeychain yes" >> "$temp_file"
       ;;
   esac

   echo "" >> "$temp_file"

   cat "$SSH_CONFIG_FILE" >> "$temp_file"
   mv "$temp_file" "$SSH_CONFIG_FILE"

   echo "Added SSH agent configuration to ~/.ssh/config"
else
   echo "AddKeysToAgent already configured in ~/.ssh/config"
fi

case $OS in
darwin)
echo Setting up mac defaults...
# Pointer
defaults write -g com.apple.trackpad.scaling 0.875
defaults write -g com.apple.mouse.scaling -1

# Keyboard
defaults write -g ApplePressAndHoldEnabled -bool false
defaults write -g NSWindowShouldDragOnGesture -bool true
defaults write -g InitialKeyRepeat -int 10
defaults write -g KeyRepeat -int 1

# Dock: empty (no apps, no folder stacks), autohide, no recent apps.
defaults write com.apple.dock persistent-apps -array
defaults write com.apple.dock persistent-others -array
defaults write com.apple.dock autohide -bool true
defaults write com.apple.dock show-recents -bool false

# Finder: new windows open to home instead of Recents; list view by default.
# (Folders that already remember a view keep it.)
defaults write com.apple.finder NewWindowTarget -string PfHm
defaults write com.apple.finder NewWindowTargetPath -string "file://$HOME/"
defaults write com.apple.finder FXPreferredViewStyle -string Nlsv

# Keyboard
defaults write NSGlobalDomain AppleKeyboardUIMode -int 3 # Support tabbing between any controls.

# Widgets: clear the stock Notification Center/desktop widgets (Calendar, Weather, Photos...).
# Only when every widget there is a stock default, so a re-run leaves a customized set alone.
NC_PREFS="$HOME/Library/Containers/com.apple.notificationcenterui/Data/Library/Preferences/com.apple.notificationcenterui"
if [[ -f $NC_PREFS.plist ]] && /usr/bin/python3 -I - "$NC_PREFS.plist" <<'PY'
import plistlib, sys
DEFAULTS = {
    "com.apple.iCal.CalendarWidgetExtension", "com.apple.weather.widget",
    "com.apple.Photos.PhotosReliveWidget", "com.apple.reminders.WidgetExtension",
    "com.apple.ScreenTimeWidgetApplication.ScreenTimeWidgetExtension",
    "com.apple.stocks.widget", "com.apple.news.widget", "com.apple.tips.Widget",
}
def ids(o):  # bundle ids of widget extensions, nested in data-encoded plists
    if isinstance(o, bytes):
        try: yield from ids(plistlib.loads(o))
        except Exception: pass
    elif isinstance(o, dict):
        for v in o.values(): yield from ids(v)
    elif isinstance(o, list):
        for v in o: yield from ids(v)
    elif isinstance(o, str) and o.startswith("com.") and ("idget" in o or "Extension" in o):
        yield o
instances = plistlib.load(open(sys.argv[1], "rb")).get("widgets", {}).get("instances", [])
sys.exit(0 if instances and all(set(ids(i)) & DEFAULTS for i in instances) else 1)
PY
then
  echo "Removing the default widgets"
  defaults write "$NC_PREFS" widgets '<dict><key>instances</key><array/><key>vers</key><integer>1</integer></dict>'
  killall NotificationCenter chronod 2>/dev/null
fi

# Power: start up automatically after a power failure (System Settings → Energy). Desktops
# only; laptops don't offer it.
if pmset -g cap | grep -qw autorestart; then
  run sudo pmset -a autorestart 1
fi

# Dock and Finder only pick up their settings on restart.
killall Dock Finder 2>/dev/null

# brew installation will also add basic xcode tools (git).
echo Checking if brew installed...
if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi
if ! which brew >/dev/null 2>&1; then
  echo Installing brew.
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/master/install.sh)"
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi
if ! which brew >/dev/null 2>&1; then
  echo "brew is still missing after install; stopping." >&2
  exit 1
fi
if ! grep -qs 'brew shellenv' ~/.zprofile; then
  echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
fi

mkdir -p ~/bin/

echo Installing apps from homebrew...
run brew update
# brew refuses formulae from third-party taps until they're trusted.
run brew tap stripe/stripe-cli
run brew trust stripe/stripe-cli
run brew bundle -v --file=- <<-EOF

  tap "spotify/public"
  cask "spotify"
  cask "claude-code"

  cask "google-chrome"

  brew "lnav"
  cask "ghostty"
  brew "stripe/stripe-cli/stripe"
  brew "golang"
  brew "node"
  brew "direnv"
  brew "git"
  brew "mosh"
  brew "watchman"
  brew "jq"
  brew "mas"
  brew "coreutils"
  cask "docker-desktop"
  cask "lunar"
  cask "shifty"
  brew "ctop"
  cask "vlc"
  cask "visual-studio-code"
  cask "rectangle"
  cask "iterm2"
  cask "flux-app"
  cask "ngrok"
  cask "licecap"
  cask "steermouse"
  cask "cursorsense"
EOF

echo Installing apps from Mac App Store...
run mas install 1451685025 # wireguard
run mas install 775737590 # ia writer
run mas install 425424353 # unarchiver
run mas install 1475387142 # tailscale
;;
linux)

curl -fsSL https://pkgs.tailscale.com/stable/debian/buster.gpg | sudo apt-key add -
curl -fsSL https://pkgs.tailscale.com/stable/debian/buster.list | sudo tee /etc/apt/sources.list.d/tailscale.list

run sudo apt-get update
run sudo apt-get install -y \
  git \
  mosh \
  zsh \
  tmux \
  fasd \
  tailscale

esac

# A tarball download has no .git; now that git is installed, turn it into a real checkout.
if [[ ! -d .git ]]; then
  echo Converting into a git checkout...
  git init -q -b master
  git remote add origin https://github.com/stephen/dotfiles.git
  git remote set-url --push origin git@github.com:stephen/dotfiles.git # push over ssh
  git fetch -q origin master
  git reset -q origin/master # keeps local changes as uncommitted diffs
  git branch -q --set-upstream-to=origin/master
fi

if [[ ! -d ~/.oh-my-zsh ]]; then
  sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
fi
# sudo chsh doesn't prompt for the user's password the way plain chsh does.
if [[ $(basename "$SHELL") != zsh ]]; then
  run sudo chsh -s "$(which zsh)" "$USER"
fi

echo Installing fzf...
if [[ ! -d ~/.fzf ]]; then
  git clone --depth 1 https://github.com/junegunn/fzf.git ~/.fzf
fi
~/.fzf/install --all

echo Installing uv...
curl -LsSf https://astral.sh/uv/install.sh | sh

echo Symlinking configurations into home...

mkdir -p ~/.config/ghostty/
run ln -fsv "$(greadlink -f ./configs/.ghostty)" ~/.config/ghostty/config

case $OS in
darwin)

run ln -fsv "$(greadlink -f ./configs/com.knollsoft.Rectangle.plist)" ~/Library/Preferences/
run ln -fsv "$(greadlink -f .gitconfig)" ~
run ln -fsv "$(greadlink -f ./configs/.zshrc)" ~
# -n: replace an existing link to a directory instead of creating a link inside it.
run ln -fsnv "$(greadlink -f ./bin)" ~/bin-dotfiles

# SteerMouse + CursorSense share one settings file, keyed by each device's vendor/product id.
# Copied rather than symlinked (the apps rewrite it), and only if there's no local one yet.
SM_DIR="$HOME/Library/Application Support/SteerMouse & CursorSense"
if [[ -f ./configs/Device.smsetting ]]; then
  mkdir -p "$SM_DIR"
  run cp -nv ./configs/Device.smsetting "$SM_DIR/Device.smsetting"
fi

if ! which fasd >/dev/null 2>&1; then
  git clone --depth 1 https://github.com/clvv/fasd.git ~/.fasd-src
  run pushd ~/.fasd-src || exit
  PREFIX=. run make install
  run mv ~/.fasd-src/bin/fasd ~/bin/fasd
  run popd || exit
fi

;;
linux)

run ln -fsv "$(readlink -f .gitconfig)" ~
run ln -fsnv "$(readlink -f ./bin)" ~/bin-dotfiles

run git remote remove origin
run git remote add origin git@github.com:stephen/dotfiles.git

esac

if [[ -z $HOME_SERVER ]]; then
  echo Done.
  exit 0
fi

###############################################################################
# Home server (--home)
###############################################################################

echo Installing home server apps from homebrew...
run brew bundle -v --file=- <<-EOF
  cask "plex-media-server"
  cask "claude"
EOF

# homebridge (brew's node has a user-writable global prefix, so no sudo for npm).
# npm 11 skips dependencies' install scripts unless allowed: node-pty is the UI's terminal, the
# temperature sensors feed its stats, and ffmpeg-for-homebridge downloads the ffmpeg ring needs.
# (@scarf/scarf is telemetry; left out.)
NPM_ALLOW=--allow-scripts=@homebridge/node-pty-prebuilt-multiarch,macos-temperature-sensor,osx-temperature-sensor,ffmpeg-for-homebridge,protobufjs
run npm install -g "$NPM_ALLOW" homebridge homebridge-config-ui-x
run sudo hb-service install

# ring needs ffmpeg with fdk-aac; homebridge-ring brings its own static build
# (ffmpeg-for-homebridge, via @homebridge/camera-utils), so no brew ffmpeg needed.
run npm install -g "$NPM_ALLOW" homebridge-ring
run npm install -g "$NPM_ALLOW" homebridge-xiaomi-roborock-vacuum@latest

# scrypted (cameras -> HomeKit, etc.), installed natively as a launch agent with Scrypted's
# own mac installer, not in Docker: HomeKit needs host networking, which Docker on mac lacks.
# Web UI: https://localhost:10443
# Only on first install: the installer reinstalls its pinned Node (sudo installer) and restarts
# the service every time. Once installed, Scrypted updates itself from its web UI.
if [[ ! -f ~/Library/LaunchAgents/app.scrypted.server.plist ]]; then
  curl -fsSL https://raw.githubusercontent.com/koush/scrypted/main/install/local/install-scrypted-dependencies-mac.sh | bash
fi

# setup ssh
# systemsetup needs Full Disk Access for the terminal running this script.
if ! sudo systemsetup -getremotelogin 2>/dev/null | grep -q 'On'; then
  if [[ -z ${NONINTERACTIVE:-} ]]; then
    open "x-apple.systempreferences:com.apple.preference.security"
    read -r -p "Turn on full disk access for this terminal to enable ssh access. Press enter to continue..."
  fi
  run sudo systemsetup -setremotelogin on ||
    echo "TODO: give this terminal Full Disk Access, then run: sudo systemsetup -setremotelogin on"
fi

# Always on: come back by itself after a restart or power cut and start everything.
# Power-on after a power failure is in the base setup (pmset autorestart).
run sudo pmset -a sleep 0 womp 1 # never sleep; wake for network access
# homebridge is a LaunchDaemon and Scrypted a LaunchAgent; these are apps, so login items.
for app in "Plex Media Server" "Claude" "Google Chrome"; do
  if [[ -d "/Applications/$app.app" ]] &&
    ! osascript -e 'tell application "System Events" to get the name of every login item' | grep -q "$app"; then
    run osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"/Applications/$app.app\", hidden:true}"
  fi
done
# Remote Claude: a Remote Control server, kept running, so sessions from claude.ai/code or the
# phone can work on this Mac and use its Chrome (via the Claude in Chrome extension, which has to
# be signed in to the same account). launchd restarts it if it exits, e.g. after a long outage.
# It runs in this repo: Claude never trusts ~, and bootstrap.sh's session accepts the trust
# dialog here. Remote sessions start here but can work anywhere.
RC_LABEL=com.dotfiles.claude-remote-control
RC_PLIST="$HOME/Library/LaunchAgents/$RC_LABEL.plist"
RC_TMP=$(mktemp)
cat >"$RC_TMP" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$RC_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$(command -v claude)</string>
    <string>remote-control</string>
    <string>--chrome</string>
    <string>--permission-mode</string><string>auto</string>
    <string>--name</string><string>$(scutil --get LocalHostName)</string>
  </array>
  <key>WorkingDirectory</key><string>$PWD</string>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/claude-remote-control.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/claude-remote-control.log</string>
</dict>
</plist>
EOF
if ! cmp -s "$RC_TMP" "$RC_PLIST"; then
  mkdir -p "$(dirname "$RC_PLIST")"
  mv "$RC_TMP" "$RC_PLIST"
  launchctl bootout "gui/$UID/$RC_LABEL" 2>/dev/null
  run launchctl bootstrap "gui/$UID" "$RC_PLIST"
else
  rm -f "$RC_TMP"
fi

# Login items and LaunchAgents only start once someone logs in. With FileVault on (kept on
# purpose), a restart stops at the unlock screen: unlock it over ssh from the LAN (macOS 26+;
# Tailscale isn't up yet), which also logs in. For planned restarts: sudo fdesetup authrestart.
# Without FileVault, automatic login does it, and it needs the password, so it's manual.
if fdesetup isactive >/dev/null 2>&1; then
  echo "Note: FileVault is on; after a power cut, unlock with: ssh $(scutil --get LocalHostName).local"
elif ! defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser >/dev/null 2>&1; then
  echo "TODO: turn on automatic login (System Settings → Users & Groups), so services start after a restart."
fi

# shell for ssh
run ln -fsv "$(greadlink -f ./configs/robbyrussell-remote.zsh-theme)" ~/.oh-my-zsh/themes/robbyrussell-remote.zsh-theme

# ~/.zshrc is symlinked into this repo, so per-machine settings go in ~/.zshrc.local.
touch ~/.zshrc.local
if ! grep -q '^ZSH_THEME=' ~/.zshrc.local; then
  echo 'ZSH_THEME="robbyrussell-remote"' >> ~/.zshrc.local
fi

echo Done.
