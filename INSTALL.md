# Installing by hand

Each application is built on the Mac that uses it, in a few Terminal commands. You need no Apple Developer account and no coding agent. Install only the applications you want: none needs another.

Go to: [Requirements](#requirements) · [Get the source](#get-the-source) · [SESSION](#session) · [CAPTURE](#capture) · [SORT](#sort) · [CLIP](#clip) · [Permissions and shortcuts](#permissions-and-shortcuts) · [Updating](#updating) · [Removing](#removing)

## Requirements

- An Apple silicon Mac. Intel is untested.
- `CAPTURE`, `SORT`, `CLIP`: the Xcode Command Line Tools (`xcode-select --install`) and nothing else. `CLIP` needs the macOS 15.4 SDK or later to build, `CAPTURE` the macOS 15 SDK. Check with `xcrun --show-sdk-version`.
- `SESSION`: the Command Line Tools, Rust 1.89 or later, from [rustup.rs](https://rustup.rs), and Node.js, from [nodejs.org](https://nodejs.org). Open a new Terminal window after installing them; `cargo --version` and `npx --version` should both answer. The first build downloads Rust packages and the Tauri command line, takes several minutes and needs about 1 GB of free space.

Built on macOS 15.6.1 with Swift 6.1.2, where the core tests pass. Other versions of macOS are untested, and so is a complete installation in a new account: see [what has been checked](VALIDATION.md).

## Get the source

```sh
git clone https://github.com/ObrouEva/macos-utilities.git
cd macos-utilities
```

## Build and install

Follow the steps of one application only, or of several, in any order. Start each block in the folder `macos-utilities`; `cd ..` takes you back to it. If the application is already installed, see [Updating](#updating) instead. An application built on the Mac that uses it needs no Apple Developer account, and gets no quarantine mark, so Gatekeeper is not expected to block it. Once installed, it no longer needs the source folder; keep that only for updates.

### SESSION

Needs Rust and Node.js: see [Requirements](#requirements).

```sh
cd SESSION
npx --yes @tauri-apps/cli@2 build -- --locked
mkdir -p ~/Applications
ditto target/release/bundle/macos/SESSION.app ~/Applications/SESSION.app
open ~/Applications/SESSION.app
```

SESSION has an icon in the Dock. `⌃⌥S` hides or shows it.

### CAPTURE

```sh
cd CAPTURE
tools/build.sh
mkdir -p ~/Applications
ditto dist/CAPTURE.app ~/Applications/CAPTURE.app
open ~/Applications/CAPTURE.app
```

CAPTURE has no icon in the Dock and opens no window: look for its icon in the menu bar, or press `⇧⌘S`.

### SORT

```sh
cd SORT
tools/identity.sh
tools/build.sh
tools/install.sh
open ~/Applications/SORT.app
```

`tools/identity.sh` makes a certificate for this Mac only, in a keychain of its own, with its password in the login keychain. It lets macOS recognise the application after an update, so that permissions last. Keep that keychain. This step works on the author's Mac and is not verified in a new account yet.

SORT opens its window and stays in the menu bar, with no icon in the Dock. macOS asks for each folder when SORT first needs it.

### CLIP

```sh
cd CLIP
tools/identity.sh
tools/build.sh
tools/install.sh
open ~/Applications/CLIP.app
```

`tools/identity.sh` makes a certificate for this Mac only, in a keychain of its own, with its password in the login keychain. It lets macOS recognise the application after an update, so that permissions last. Keep that keychain. This step works on the author's Mac and is not verified in a new account yet.

CLIP has no icon in the Dock and opens no window: click its icon in the menu bar, or press `⌃⌥V`. It keeps what you copy from the moment it runs.

## Permissions and shortcuts

macOS asks for each permission when it is first needed. If you say no, you can change it in System Settings, under Privacy & Security.

| Application | Permissions | Shortcuts at first |
|---|---|---|
| `SESSION` | none | `⌃⌥S` |
| `CAPTURE` | none | `⇧⌘S`, `⇧⌘I` |
| `SORT` | Downloads, Desktop and Documents, each when first needed | `⇧⌘O` |
| `CLIP` | Accessibility, only for the optional "Add text after a mixed drop". Newer versions of macOS may also ask about reading the clipboard | `⌃⌥V`, `⌃⌥⇧V` |

The shortcuts work in every app and come before the app's own: `⇧⌘S` replaces Save As. Each can be changed in Settings. Open at login is off until you turn it on; SESSION does not have it.

## Settings that depend on the Mac

- `SORT` finds the screenshots folder in the settings of macOS, or uses the Desktop, and files screenshots in `Pictures/Screenshots`. Its rules, protected folders and review folder are in `~/Library/Application Support/local.sort.app/rules.json`. See [its README](SORT/README.md#rules).
- `SORT` reads text in images in French and English.
- `CLIP` opens on the rightmost external display, `SESSION` puts its widget on the leftmost. Without an external display, both use the built-in one.

## Updating

Run `git pull` and quit the application. Your data stays in place. SESSION and CAPTURE can make a backup first, in Settings.

- `SORT`, `CLIP`: build again and run `tools/install.sh`. It refuses a build with another signature.
- `CAPTURE`, `SESSION`: build again, move the old application to the Bin, then copy the new one.

## Removing

Turn off Open at Login in the application, quit it, and move it to the Bin. Data is in `~/Library/Application Support/local.<name>.app`; deleting it cannot be undone.

SORT and CLIP leave their signing certificate behind: a keychain, `local.sort.signing` or `local.clip.signing`, in `~/Library/Keychains`, and its password, an entry of the same name in the login keychain. Remove both, in Keychain Access, only if you will not install the application again.
