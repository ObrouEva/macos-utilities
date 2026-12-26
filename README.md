# macOS Utilities

A collection of lightweight, native macOS utilities. Independent by design, purpose-built to reduce friction in everyday work.

| Application | What it does | Install |
|---|---|---|
| [SESSION](#session) | Times your work in 30-minute sessions, with a checklist, and records what you finished | [Steps](INSTALL.md#session) |
| [CAPTURE](#capture) | Saves a thought from any app with one shortcut, in a searchable history | [Steps](INSTALL.md#capture) |
| [SORT](#sort) | Proposes a place for loose files, and moves them only after you approve | [Steps](INSTALL.md#sort) |
| [CLIP](#clip) | Keeps a searchable history of the text and images you copy | [Steps](INSTALL.md#clip) |

Install one, or as many as you like. None needs another, and each has its own folder, build and data.

**Go to:** [Requirements](#requirements) · [Install by hand](#by-hand) · [Install with a coding agent](#with-a-coding-agent) · [Privacy](#privacy)

> [!IMPORTANT]
> There is no ready-made download: you build each application on your own Mac, with a few Terminal commands. So far this has been tried on **one Mac only**, with Apple silicon and macOS 15.6.1. Other versions of macOS and Intel Macs are untested, and a complete installation in a new user account is not verified yet. See [what has been checked](VALIDATION.md).

## The applications

### SESSION

Work runs in 30-minute sessions that follow one another until you pause or end them. A small widget stays above your other apps; the dashboard and archive show what you finished, by day, week or month. `⌃⌥S` hides or shows it.

<img src="SESSION/docs/dashboard.png" width="720" alt="SESSION's dashboard: today's totals, a row of sessions, a 30-minute clock and a checklist, with sample data">

[Install SESSION](INSTALL.md#session) · [Full description](SESSION/README.md)

### CAPTURE

Press `⇧⌘S` in any app, type, press Return, and you are back where you were. `⇧⌘I` opens the history, where you can search, edit, tick off and export.

<img src="CAPTURE/docs/capture.png" width="540" alt="CAPTURE's window: one text field with a sample note">

<img src="CAPTURE/docs/history.png" width="380" alt="CAPTURE's history: notes grouped by day, with times and checkboxes, with sample data">

[Install CAPTURE](INSTALL.md#capture) · [Full description](CAPTURE/README.md)

### SORT

Looks at loose files in Downloads, on the Desktop and among your screenshots, and proposes a folder for each, by rules you control. It can also suggest names and show duplicates. Nothing moves until you approve, and what you approved can be undone from the history. `⇧⌘O` opens it.

<img src="SORT/docs/preview.png" width="380" alt="SORT's preview: proposed destinations for sample files, duplicates, and a button to approve">

[Install SORT](INSTALL.md#sort) · [Full description](SORT/README.md)

### CLIP

`⌃⌥V` opens a sidebar with what you copied before, to search, copy again, or drag into another app, several items at once. It skips common password managers and what looks like a credential, but cannot catch everything: read [its limits](CLIP/README.md#privacy) before you use it.

<img src="CLIP/docs/history.png" width="240" alt="CLIP's sidebar: copied text, images, links and code, with sample data">

[Install CLIP](INSTALL.md#clip) · [Full description](CLIP/README.md)

## Requirements

| | SESSION | CAPTURE | SORT | CLIP |
|---|---|---|---|---|
| Mac | Apple silicon | Apple silicon | Apple silicon | Apple silicon |
| Tested on | macOS 15.6.1 | macOS 15.6.1 | macOS 15.6.1 | macOS 15.6.1 |
| Minimum set in the build, untested | macOS 12 | macOS 13 | macOS 13 | macOS 13 |
| Xcode Command Line Tools | yes | yes, with the macOS 15 SDK | yes | yes, with the macOS 15.4 SDK |
| Also needed | Rust 1.89 or later, Node.js | nothing | nothing | nothing |
| Free space to build | about 1 GB | about 0.3 GB | about 0.3 GB | about 0.3 GB |
| macOS permissions | none | none | Downloads, Desktop, Documents | none; Accessibility for one optional feature |

You need no Apple Developer account. "Tested" means the core tests and the build: [the details](VALIDATION.md).

## Install

### By hand

Get the source, then follow the steps for the application you want: [SESSION](INSTALL.md#session), [CAPTURE](INSTALL.md#capture), [SORT](INSTALL.md#sort) or [CLIP](INSTALL.md#clip).

```sh
git clone https://github.com/ObrouEva/macos-utilities.git
cd macos-utilities
```

### With a coding agent

Optional: it follows the same steps. Give it this, with the name of the application you want:

```text
Read AGENTS.md in https://github.com/ObrouEva/macos-utilities, then build and install CAPTURE only.
```

[INSTALL.md](INSTALL.md) also covers permissions, updating and removing.

## Privacy

All four work on your Mac only. None has network code or telemetry. The data is in `~/Library/Application Support` and is not encrypted by the applications.

## Versions

Each application has a version of its own, and changes independently of the others.

## Licence

[MIT](LICENSE). SESSION is built with open-source components under their own licences, listed in [THIRD-PARTY-LICENSES.txt](SESSION/THIRD-PARTY-LICENSES.txt). The other three contain no third-party code.
