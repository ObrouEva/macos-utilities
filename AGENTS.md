# Instructions for coding agents

Read this before building, installing or changing anything here. The commands are in [INSTALL.md](INSTALL.md), which people follow without an agent.

## Structure

Four independent macOS applications. Nothing is shared between them, and none needs another.

| Folder | Application | Language | Minimum set in the build, untested |
|---|---|---|---|
| `SESSION` | Work in 30-minute sessions, with a checklist | Rust and Tauri, plain web views | macOS 12 or later |
| `CAPTURE` | Quick notes from any app | Swift | macOS 13 or later |
| `SORT` | Files loose files after approval | Swift | macOS 13 or later |
| `CLIP` | Clipboard history | Swift | macOS 13 or later |

What has been checked, and what has not, is in [VALIDATION.md](VALIDATION.md).

Each folder has its own README, with use, data, limits and tests. Read the one of the application you install.

## Before you install

1. Ask which application the user wants. Install only that one.
2. Check the [requirements](INSTALL.md#requirements). Ask before installing a missing tool.
3. Look for `~/Applications/<NAME>.app` and `/Applications/<NAME>.app`. If one exists, stop and ask: replacing it is an [update](INSTALL.md#updating).
4. Tell the user which [permissions and shortcuts](INSTALL.md#permissions-and-shortcuts) the application will use.
5. For SORT and CLIP, say that `tools/identity.sh` makes a signing certificate and a keychain on this Mac.
6. Follow [Build and install](INSTALL.md#build-and-install) for that application only.

Never use `sudo`, turn off Gatekeeper or System Integrity Protection, grant a macOS permission for the user, or read or delete anything in `~/Library/Application Support/local.*.app`. None of it is needed.

## After you install

Let the user answer every question from macOS. Do not change settings, write SORT rules, or turn on Open at Login unless asked. Update or remove an application only when asked, and ask about its data separately.

## Tests

| Application | Core tests |
|---|---|
| `SESSION` | `cargo test --locked -p session-core` |
| `CAPTURE`, `SORT`, `CLIP` | `tools/test.sh` |

They use throwaway data. `tools/test-app.sh` takes over the keyboard and mouse and needs Accessibility permission: never run it without asking.

## Changing the code

- Work on one application at a time, and keep them independent.
- Keep names, bundle identifiers and data formats: they decide where the data is and which permissions hold.
- Add no network access, telemetry or dependency without agreement.
- Never commit personal data, databases, rules files, credentials or absolute home paths.
