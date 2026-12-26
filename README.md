# macOS Utilities

A collection of lightweight, native macOS utilities. Independent by design, purpose-built to reduce friction in everyday work.

| Application | Purpose |
|---|---|
| [SESSION](SESSION) | An uninterrupted stream of work, in 30-minute intervals |
| [CAPTURE](CAPTURE) | Spontaneous thoughts, kept without interrupting the work |
| [SORT](SORT) | Loose files, named and put in their place once you approve |
| [CLIP](CLIP) | A searchable history of copied text and images, to copy again or drag, several at once, into other apps such as AI chats |

Each application lives in its own folder, with its own source, dependencies, build and README. Nothing is shared between them, so install only what you want.

## Install

There are no ready-made downloads: each application is built on the Mac that uses it. That takes an Apple silicon Mac and the Xcode Command Line Tools, and for SESSION also Rust and Node.js. No Apple Developer account is needed.

**By hand.** Follow [INSTALL.md](INSTALL.md): a few Terminal commands for each application, with the exact requirements, the permissions, and how to update or remove it.

**With a coding agent, if you prefer.** Give it the address of this repository and name the application, for example: "Read AGENTS.md in this repository, then build and install CAPTURE." It follows the same steps.

**Status.** Built and tested on one Mac only, with macOS 15.6.1. A complete installation in a new account is still to be checked: see [what has been checked](VALIDATION.md).

## Privacy

All four work on your Mac only. None has network code or telemetry. The data is in `~/Library/Application Support` and is not encrypted by the applications. CLIP keeps what you copy: read [its limits](CLIP/README.md#privacy) first.

## Versions

Each application has a version of its own, and changes independently of the others.

## Licence

[MIT](LICENSE). SESSION is built with open-source components under their own licences, listed in [THIRD-PARTY-LICENSES.txt](SESSION/THIRD-PARTY-LICENSES.txt). The other three contain no third-party code.
