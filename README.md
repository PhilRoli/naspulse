# <img src="Packaging/icon.png" width="48" height="48" align="absmiddle"> NASPulse

macOS menubar app that shows whether your NAS shares are mounted and brings them back automatically.

- Drive icon when all shares are mounted, drive with a cross when one is missing, red drive when the NAS is unreachable.
- Remounts missing shares at launch, after sleep, on network changes and every 30 seconds.
- Dropdown: free space per share, open, mount and unmount. A share you unmount here stays unmounted until you mount it again or restart the app.
- Never unmounts anything on its own, and never touches Time Machine's mount.
- Preferences: NAS address, user, shares, optional notifications, launch at login.

## Install
```sh
brew install --cask PhilRoli/tap/naspulse
```
On first launch, enter your NAS address, user and share names in Preferences.

Passwords stay in the macOS Keychain. Mount a share once with its password saved; after that NASPulse mounts it silently.
macOS asks once whether NASPulse may find devices on the local network. Without that permission the NAS always shows as unreachable.

## Development
```sh
swift test
./rebuild.sh
```
Built on [menubar-kit](https://github.com/PhilRoli/menubar-kit).
