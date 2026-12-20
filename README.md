# dotfiles

```bash
git clone https://github.com/stephen/dotfiles.git
./dotfiles/install.sh          # any mac
./dotfiles/install.sh --home   # plus home server: Plex, homebridge, Scrypted, ssh
```

Or let Claude Code drive it and fix failures as it goes (temporary passwordless sudo, removed on exit):
```bash
./dotfiles/bootstrap.sh        # laptop
./dotfiles/bootstrap.sh home   # home server (install.sh --home)
```

## SteerMouse / CursorSense
`install.sh` installs both and restores `configs/Device.smsetting` if it exists. Intended settings:
- CursorSense: Trackpad .875 / 1600, MX Vertical 0 / 1650
- SteerMouse: reverse scroll wheel for mouse

To update the saved settings after changing them in the apps:
```bash
cp ~/Library/Application\ Support/SteerMouse\ \&\ CursorSense/Device.smsetting ~/dotfiles/configs/
```
Both apps also need Accessibility permission (System Settings → Privacy & Security).

## Other manual followup
- Start rectangle 
