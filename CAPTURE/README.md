# CAPTURE

An external extension of working memory. A native, local-only macOS app.

*One shortcut. One field. One searchable history. Capturing a thought never creates an obligation to process it.*

Installation: [by hand](../INSTALL.md#capture), or [with a coding agent](../AGENTS.md). Tested only on Apple silicon with macOS 15.6.1: see [what has been checked](../VALIDATION.md).

![Capture window, with sample text](docs/capture.png)

![History, with sample data](docs/history.png)

## Use

CAPTURE lives in the menu bar and stays available when its windows are closed.

| From any app | |
|---|---|
| Capture a thought | `⇧⌘S` |
| Open or close the history | `⇧⌘I` |

| In the capture window | |
|---|---|
| Keep, and return to what you were doing | Return |
| New line | Shift + Return |
| Leave, with the text waiting for next time | Esc, `⇧⌘S` again, or a click in another app |

| In the history | |
|---|---|
| Search | type; `⌘F` returns to it |
| Move to the captures | `↓` |
| Edit | Return or double-click; Return keeps, Esc restores |
| Copy, delete, undo a deletion | `⌘C`, Delete, `⌘Z` |
| Mark as completed, or not | click the square, or Space |

- Search ignores case and accents. Every word must appear, in any order.
- Deletions can be undone, one by one, until the history is closed.
- Completing is optional. A completed capture stays where it is, struck through. The word beside the search shows **All**, **Unchecked** or **Completed**; under a filter, a capture you have just marked stays in view until the list next changes.
- **Export** offers today, yesterday, the last 7 or 30 days, dates of your choice, or all captures, each with its count. Any of them can be copied as a bullet list, with timestamps or as a Markdown checklist, or written to a file as Markdown, plain text or a checklist. The checklist is the one that shows what is completed. Only the dates count, not the search or the filter.
- Days are those of your Mac's calendar and time zone. The last 7 days are today and the six before.

## Shortcuts

Both can be changed in Settings. While CAPTURE runs, they come before the shortcuts of the app in front: by default `⇧⌘S` replaces Save As or Duplicate, and `⇧⌘I` replaces iCloud Drive in Finder. Those commands stay in the menus.

CAPTURE refuses a combination used by macOS, the one that belongs to SESSION (`⌃⌥S`), and one that another app holds exclusively. macOS does not reveal a combination that another app shares without claiming it, so CAPTURE cannot warn about that case.

## Data

Everything is in one SQLite file on your Mac, `~/Library/Application Support/local.capture.app/capture.db`. Nothing is sent anywhere. A capture is on disk before its window closes.

Settings can back up to a JSON file and restore one. Restoring adds what is missing and never removes anything; where both sides have a capture, the latest edit wins and the checkbox stays as it is on your Mac.

The first time 1.1.0 opens data from 1.0.0, it saves a checked copy beside it, `capture-v1-….db`, and then adds the completion column. 1.0.0 cannot open the updated file. To go back, quit CAPTURE, run `tools/rollback.sh`, then put 1.0.0 in place. Every capture is kept, also those made since the update. Only completion is taken out, and a full copy that still has it stays beside the data as `capture-v2-….db`.

Do not put `capture-v1-….db` in the place of `capture.db`: what you captured since the update would be missing. The copy is there for the case where the data itself is damaged. Even then, move `capture.db` aside rather than deleting it.

## Build

Set to run on macOS 13 or later; only 15.6.1 is tested. Building requires the Xcode Command Line Tools with the macOS 15 SDK or later. There are no other dependencies. Run every command from this folder, `CAPTURE`.

```sh
tools/build.sh
```

The app is written to `dist/CAPTURE.app`, for the architecture of the Mac that builds it. To install it:

```sh
mkdir -p ~/Applications
ditto dist/CAPTURE.app ~/Applications/CAPTURE.app
open ~/Applications/CAPTURE.app
```

It needs no macOS permission.

| | |
|---|---|
| `Sources/CaptureCore` | storage, search, export and backup, without any interface |
| `Sources/Capture` | the application: windows, shortcuts, menu bar |
| `app` | Info.plist, with the version, and the icon |

```sh
tools/test.sh                             # storage, search, export, backup
tools/test-app.sh                         # drives dist/CAPTURE.app with real keys
CAPTURE_DATA=/tmp/capture-dev <binary>    # run against separate data
```

`tools/test-app.sh` works on throwaway data, beside an installed CAPTURE if one is running, and stops if anyone touches the keyboard or mouse. The terminal needs Accessibility permission.

CAPTURE contains no third-party code. It uses the frameworks and the SQLite library that come with macOS.
