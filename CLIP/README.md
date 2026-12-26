# CLIP

A searchable memory for the clipboard. A native, local-only macOS app.

*One shortcut brings back anything copied before. Nothing leaves this Mac.*

Installation: [by hand](../INSTALL.md#clip), or [with a coding agent](../AGENTS.md). Tested only on Apple silicon with macOS 15.6.1: see [what has been checked](../VALIDATION.md).

![History, with sample data](docs/history.png)

![Preview of an image, with sample data](docs/preview.png)

## Use

CLIP lives in the menu bar only, with no icon in the Dock, and watches the clipboard while it is hidden. A click on its icon opens or closes the history. A right-click shows the menu: pausing, Clear History, Settings, Open at Login and Quit. The history opens as a sidebar along the right edge of the rightmost external monitor, or of the only display, from the menu bar down to the bottom of the screen. It follows changes of resolution and monitors.

It opens with the keyboard, ready to search, while the app underneath stays active. Click in another app and the sidebar stays in view, on top, with the keyboard back in that app. `⌃⌥V` hides it from anywhere; Esc does so while the sidebar has the keyboard. A click in it takes the keyboard again. Copying an item also hides it.

| From any app | |
|---|---|
| Open or close the history | `⌃⌥V` |
| Pause or resume | `⌃⌥⇧V` |

| In the history | |
|---|---|
| Move | `↑` `↓`, Page Up, Page Down |
| Copy, close, and return to what you were doing | Return, `⌘C` or a double-click |
| Copy as plain text | Shift + Return |
| Close without changing the clipboard | Esc, Hide, or `⌃⌥V` again |
| Search | type; `⌘F` selects the search |
| All, Text, Images, Links, Code, Pinned | `⌘1` to `⌘6` |
| Preview; actual size | Space; `⌘0` or a click |
| Pin or unpin | `⌘P` |
| Select several | the circle beside each item; Command-click, Shift-click |
| Use elsewhere | drag into another app; Copy Text, Drag Images, Drag Text File |
| Delete, undo | `⌘⌫`, or Delete after an arrow; `⌘Z` |

- CLIP puts an item back on the clipboard. It never pastes by itself, except for the text of a mixed drop, if you turn that on.
- **Selecting.** A click on a circle adds the item or takes it out. The number selected is at the bottom, with Clear Selection. Return, `⌘P`, Delete and dragging then act on all of them. An arrow key, a search or another filter ends the selection. The highlight that is there from the start only shows where the keyboard is.
- **Dragging** works with one item or all that are selected. The sidebar and the selection stay, the keyboard stays with the app in front, and the history does not change. Esc cancels.
- **Several at once.** Texts are joined into one in the order in which you selected them, with their formatting, because most apps read only the first of several. A Shift range counts from top to bottom. No line break is added at the end. Several things copied at once are dragged as one text.
- **Text and images together** go in one drag. Images are attached at their original resolution, also as files; a TIFF becomes a PNG with the same pixels. The app that receives them decides what it takes, and many chats take only the files. Unless it asked for the whole as one document, or only for the text, CLIP then puts the text on the clipboard, replacing what was there, and says so: `⌘V` adds it.
- **In separate steps.** The selection stays until you clear it, and the bottom line offers Copy Text, which keeps the sidebar open, Drag Images, and Drag Text File, for apps that take only files. [Where what works](docs/compatibility.md).
- CLIP never sends a message or runs a command. The only key it can press for you is `⌘V`, in the case described next.
- Search ignores case and accents. Every word must appear, in any order. It covers the first 100,000 characters of a text, and not the words inside images.
- While you type a search, Space and Delete belong to the text. After an arrow key they belong to the list.
- Deletions can be undone, one by one, until the history is closed. Then they are final.
- The menu bar icon is dimmed and struck through while paused and has a dot while pinned items fill the storage. A pause also lasts through a restart of CLIP. What you copy during a pause is never kept.

## Adding the text after a mixed drop

Some chats take the images of a drop and leave the text. No drag can change that. With **Add text after a mixed drop** on, in Settings, CLIP adds the text to the message by pressing `⌘V` once. You see the whole draft and send it yourself. It is off until you turn it on.

It is made for the desktop apps of ChatGPT, where it is verified in daily use, and Claude, where it is not verified yet: see [Where what works](docs/compatibility.md). It acts only if all of this is certain:

- the drop landed in one of these apps, and the app is not excluded in Settings;
- exactly one message box that CLIP knows is near the place of the drop, and the keyboard is in it;
- the text is not there already. An app that takes it by itself does not get it twice;
- since the drop you pressed no key, did not click or scroll, copied nothing, and no other app came to the front.

Otherwise CLIP presses nothing. The text is on the clipboard, and CLIP says that `⌘V` adds it.

- **Never** in Terminal or any app that is not on the list, in a terminal inside one of these apps, in the prompt of Claude's code view, which can also take shell commands, or in a password field. It never presses Return. Dragging by hand works everywhere as before.
- **Permission.** macOS allows this only to apps listed in System Settings, under Privacy & Security, Accessibility. That permission is broad: it lets an app read and control others. CLIP uses it only after a mixed drop, for the app that received it, plus one request at the start of the drag that these apps describe their windows. It reads the message box in memory, to see whether the text is there, and keeps nothing of it. Turning the setting off stops all of this; the permission can be removed in System Settings.
- **Images.** CLIP cannot see whether an app attached them. It says how many the app did not ask for, and otherwise asks you to check them. It adds the text even if some images were not taken.
- **Limits.** CLIP knows the message boxes by their English names. After an update of these apps, or in another language, it may not find them, and `⌘V` remains. The text goes behind a draft that is already there, without a line break in between. Between the last check and the key there is a moment in which the app could still move the keyboard.

## Running all the time

With **Open at Login** on, in the menu or in Settings, macOS starts CLIP when you log in and again within seconds if it crashes. It does this with one small file, `~/Library/LaunchAgents/local.clip.app.agent.plist`, which goes when you turn the setting off.

- Closing the sidebar never ends CLIP. Quit does, and then it stays closed until you open it or log in again. Force Quit counts as a crash, so CLIP comes back.
- A pause stays a pause after a crash, a restart or a login.
- There is only ever one CLIP. Opening it again changes nothing.
- After five starts within five minutes without a proper end, it stays closed and says so.
- What is copied while CLIP is not running, also in the seconds after a crash, is not kept.

## What is kept

Plain text, RTF, RTFD, HTML, addresses, PNG, JPEG, HEIC, GIF, WebP and TIFF, each byte for byte. Types such as Code or Link only change how an item is shown.

- **Images** stay at their original resolution, in CLIP's own folder. No file appears on the Desktop, in Downloads or in Documents.
- **Duplicates.** A copy counts as the same only if its formats, their content and, for an image, its pixels, resolution, colour profile and other metadata are the same. It then moves to the top. Two similar pages stay two items, and so do plain and formatted copies of the same words. Images above 50 megapixels are compared as files.
- **TIFF** beside a PNG or JPEG is left out, because macOS makes it from them. A TIFF alone is compressed without loss.
- **Not kept:** files copied in Finder, PDF, private formats of single apps, and anything above 100 MB or 200 megapixels.
- If you copy twice within about half a second, only the second may be kept.

By default items stay for 30 days, up to 1,000 of them and 500 MB. Settings can change each limit. The oldest go first. Pinned items never expire, but they count. If they alone reach a limit they stay, and nothing new is kept until there is room; CLIP tells you once.

## Privacy

Nothing is sent anywhere. There is no network code, telemetry or third-party code. Contents are never written to a log.

These are never kept. They are refused in memory, before anything is written:

- whatever is copied while an excluded app is in front. Common password managers are excluded from the start; Settings changes the list;
- what an app marks as concealed, transient or generated;
- what looks like a credential: private keys, common access tokens and cloud keys, web tokens, logins in addresses, password hashes, network device passwords, and assignments such as `password=…`. The history says what kind it looked like, never what it was.

**What this cannot do**

- **Credentials get through.** A password on its own looks like any other word. Unknown formats, split secrets and text inside images are not recognised. Harmless code is sometimes refused. For sensitive work, pause CLIP or exclude the app.
- **macOS does not say who copied.** CLIP goes by which apps were in front since it last looked, so a background app, or a panel floating over another app, can be missed.
- **The data is not encrypted by CLIP.** Only your account can open the files (folders `0700`, files `0600`), but any program running as you can. Only FileVault protects them if someone has the Mac itself: turn it on in System Settings, under Privacy & Security.
- **Deleting has limits.** Removed rows are overwritten with zeros, the journal is emptied, and images and thumbnails are deleted. An SSD, or a local snapshot made by macOS, can still hold old blocks.
- The data is left out of Time Machine, so pinned items are not backed up either.
- Newer versions of macOS can ask whether an app may read the clipboard. If it is denied, CLIP says so.

## Data

Everything is in `~/Library/Application Support/local.clip.app/`: `clip.db`, `images` and `thumbnails`. While images or a text file are dragged, the files are in `dragged` beside them, as private as the rest. They go at once if the drag is cancelled, an hour after a drop so that uploads can finish, and when the item is removed or CLIP quits. After a crash they go at the next start. An app that receives a drop keeps its own copy, which CLIP cannot remove. Clear History, in the menu or Settings, removes all of it or all but the pinned items, after asking.

## Shortcuts

Both can be changed in Settings. While CLIP runs, they come before the shortcuts of the app in front. `⇧⌘V` stays free for pasting without formatting in the apps that offer it. CLIP refuses a combination used by macOS, the usual ones of SESSION, CAPTURE and SORT, and one that another app holds exclusively. macOS does not reveal a combination that another app shares without claiming it.

## Build

Set to run on macOS 13 or later; only 15.6.1 is tested. Building requires the Xcode Command Line Tools with the macOS 15.4 SDK or later. There are no other dependencies. Run every command from this folder, `CLIP`.

```sh
tools/identity.sh    # once: a certificate for this Mac only
tools/build.sh
tools/install.sh     # with CLIP closed: puts it in ~/Applications
```

The app is written to `dist/CLIP.app`, for the architecture of the Mac that builds it, and signed for this Mac only. The certificate keeps the Accessibility permission across updates; without it, macOS forgets the permission with every build. Its key stays in a keychain of its own, `local.clip.signing`, and nothing else trusts it. Open at Login is off until you turn it on. If you move the app, open it once.

| | |
|---|---|
| `Sources/ClipCore` | monitoring, formats, credentials, storage, expiry and the place of the sidebar, without any interface |
| `Sources/Clip` | the application: windows, shortcuts, menu bar |
| `app` | Info.plist, with the version, and the icon |

```sh
tools/test.sh                                             # the core
tools/test-app.sh                                         # drives dist/CLIP.app with real keys and drags
tools/test-cleanup.sh                                     # proves that ended tests leave nothing behind
CLIP_DATA=/tmp/clip-dev CLIP_PASTEBOARD=clip-dev <binary> # separate data and clipboard
```

The tests use made-up contents on clipboards with names of their own. They never read or change the real one. `tools/test-app.sh` stops if anyone touches the keyboard or mouse; the terminal needs Accessibility permission.

Each run has a caretaker, a separate process that ends its programs, closes its windows and removes its files, also when the run is interrupted, fails or is ended by force. It touches only what belongs to that run. macOS may ask once whether the terminal may control Terminal, TextEdit and Finder; without that, a window can stay open after an interruption.

CLIP contains no third-party code. It uses the frameworks and the SQLite library that come with macOS.
