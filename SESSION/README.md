# SESSION

An uninterrupted stream of work, in 30-minute intervals. A native, local-only macOS app.

*The checklist is a stream of intentions. The sessions are a record of execution. The timer measures investment, not limitations.*

Installation: [by hand](../INSTALL.md#session), or [with a coding agent](../AGENTS.md). Tested only on Apple silicon with macOS 15.6.1: see [what has been checked](../VALIDATION.md).

![Dashboard, with sample data](docs/dashboard.png)

## Three views, one record

**Widget**, for execution. A small panel in the top left corner of the left monitor, above every other app. Its buttons never take the keyboard from the app you are in; only its text fields do, and Esc gives it back.

![Widget, with sample data](docs/widget.png)

**Dashboard**, for perspective. Today's totals and timeline, the clock, the checklist, insights, and focus by week or month.

**Archive**, for reflection. Every day, week, month or date range, with search across accomplishments and insights.

## Use

| | |
|---|---|
| Hide or restore SESSION, from any app | `⌃⌥S` (change it in Settings) |
| Start, pause, resume | the button, or Space when not typing |
| Add to the checklist | Enter; Shift+Enter if it is already done |
| Edit | click the text; Enter keeps, Esc restores |
| Reorder | drag the handle, or `⌥↑` `⌥↓` while editing |
| Widget to dashboard | double-click the widget, or **Dashboard** |
| Settings, search | `⌘,` and `⌘F` in the dashboard |

- When a session reaches 30:00, the next one begins. Completed tasks are filed under the session that finished them; the others carry on.
- **End** before 30:00 keeps a partial session. Closed sessions can still receive forgotten accomplishments and insights: click their block.
- Paused time is never counted. If the timer runs for 10 minutes or more while the app is closed or the Mac is asleep, SESSION says how much was counted and offers to take it out.
- A session across midnight splits its focus time between the two days, and counts as completed on the day it ends.

## Data

Everything is in one SQLite file on your Mac, `~/Library/Application Support/local.session.app/session.db`. Nothing is sent anywhere. Settings can export a backup as JSON and merge one back without duplicates.

## Build

Set to run on macOS 12 or later; only 15.6.1 is tested. Building requires the Xcode Command Line Tools, Rust 1.89 or later, and Node.js for the Tauri command line. Run every command from this folder, `SESSION`.

```sh
npx @tauri-apps/cli@2 build -- --locked
```

The app is written to `target/release/bundle/macos/SESSION.app`. To install it:

```sh
mkdir -p ~/Applications
ditto target/release/bundle/macos/SESSION.app ~/Applications/SESSION.app
open ~/Applications/SESSION.app
```

It needs no macOS permission. To keep it at hand, right-click its Dock icon and choose **Options > Keep in Dock**.

| | |
|---|---|
| `core` | timer, sessions, checklist and storage, without any interface |
| `src-tauri` | macOS application: windows, panel, shortcut, sound |
| `ui` | the views, in plain HTML, CSS and JavaScript |

After changing a dependency, run `python3 tools/licenses.py > THIRD-PARTY-LICENSES.txt`.

```sh
cargo test -p session-core                    # tests
SESSION_DATA=/tmp/session-dev <app binary>    # run against separate data
```

## Acknowledgments

Built with [Tauri](https://tauri.app) and [SQLite](https://sqlite.org). The licenses of all included components are in [THIRD-PARTY-LICENSES.txt](THIRD-PARTY-LICENSES.txt), which also ships inside the app.
