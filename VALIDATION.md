# What has been checked

As of 27 December 2026, on one Mac: Apple silicon, macOS 15.6.1, Command Line Tools with Swift 6.1.2 and the macOS 15.5 SDK, Rust 1.101.0, Node.js 24.10.0. A complete installation in a new macOS account has not been tried yet.

## Done

- **Core tests** pass: SESSION 12, CAPTURE 29, SORT 84, CLIP 54. They cover the logic and the storage, not the windows.
- **Build and install.** The commands in [INSTALL.md](INSTALL.md) were run in the author's account, with an empty home folder and none of the author's settings, except `tools/identity.sh` and `open`. All four applications were built and copied to `~/Applications`, with a valid signature and no quarantine mark.
- **Download.** Without signing in to GitHub, the repository and its documents open, and the source downloads with the `git clone` command in INSTALL.md and as a ZIP file.

| Application | Built and copied | Signing certificate | First opening | Permissions |
|---|---|---|---|---|
| SESSION | yes, with Rust and Node.js already on the Mac | not used | not checked | needs none |
| CAPTURE | yes | not used | not checked | needs none |
| SORT | yes, without its certificate | not checked | not checked | not checked |
| CLIP | yes, without its certificate | not checked | not checked | not checked |

## Still to do, in a new macOS account

- Open each application for the first time.
- SORT and CLIP: run `tools/identity.sh`, then build and install with the certificate it makes.
- SORT: answer the requests for Downloads, Desktop and Documents, move a file and undo it.
- CLIP: keep and restore a copy, and give the Accessibility permission for "Add text after a mixed drop".
- SORT and CLIP: build and install again, and see that the permissions still hold.
- SESSION: install Rust and Node.js from nothing.
- Follow the steps for updating and removing.
- Run `tools/test-app.sh`, which uses the keyboard and mouse, on this version of the source.

## Not tested

- Any other version of macOS. The minimum versions in the READMEs, macOS 12 for SESSION and 13 for the others, are what the builds are set to. Nothing has been run on them.
- Intel Macs.
- Older tools than those above, including Rust 1.89 and the oldest SDKs named in the requirements.
- A Mac without the Command Line Tools at the start.
- SORT: reading text in images in languages other than French and English.
- CLIP: the text of a mixed drop in the Claude desktop app, and most other apps that receive a drag. [Where dragging and copying work](CLIP/docs/compatibility.md) says which were tried.
