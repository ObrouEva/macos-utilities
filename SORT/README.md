# SORT

Puts loose files where they belong. A native, local-only macOS app.

*Select, scan, preview, approve, done. No file is moved or renamed until you approve it.*

Installation: [by hand](../INSTALL.md#sort), or [with a coding agent](../AGENTS.md). Tested only on Apple silicon with macOS 15.6.1: see [what has been checked](../VALIDATION.md).

![Settings](docs/select.png)

![Preview, with sample files](docs/preview.png)

![Choosing a destination, with sample folders](docs/tree.png)

![Completion](docs/complete.png)

## Use

Open SORT from the menu bar, or with `⇧⌘O` from any app. The shortcut can be changed in Settings; while SORT runs, it comes before the same shortcut in the app in front, such as the Documents folder in Finder.

1. **Select** the folders, and how recently the files arrived in them. Downloads, Desktop and Screenshots are ticked at first. Documents is not: when you tick it, SORT looks at the loose files directly inside it, and never at its folders. Your choice is remembered.
2. **Preview** what SORT proposes. Untick a movement or a new name, change a destination, edit a name. Destinations are chosen in a tree of your real folders, which can be searched and starts with the ones used last. Protected folders are locked. A file can be renamed without being moved, and moved without being renamed.
3. **Approve.** This is the only control that changes anything.

**Move to Bin** is in the menu of each file. It only marks the file; it goes to the Bin of macOS when you approve, with everything else. SORT never suggests it.

**Several files at once.** Click, Command-click and Shift-click select files, as in Finder; so do the arrow keys and `⌘A`. The selection can get one destination, be marked for the Bin (`⌘⌫`), or be left untouched. Each file still has its own tick. `Space` opens Quick Look.

Unidentified files stay where they are unless you choose otherwise. Esc goes back one step.

Every approved organisation is kept in the history, behind the gear, and can be undone there, also after a restart. A file in the Bin can be brought back until you empty it.

## What it never does

- Delete a file, empty the Bin, or overwrite anything. If a name is taken, the file stays where it is.
- Move a file that changed since the scan, or that another application is writing.
- Touch a project: a folder that holds a repository, a vault, a development environment or a database, `~/Projects`, `~/Library`, hidden folders, `_to_delete`, and the folders listed under `protected` in the rules file.
- Work in the background, or use the network.

## How it decides

Rules look at the words in a name, the address a file came from, its type and the application that made it. The reason is shown next to each proposal. When rules disagree, nothing is proposed.

**Reading.** When that leaves a question, SORT opens the file on this Mac: PDF, Word, RTF, OpenDocument, Markdown and plain text, and the text in images and scanned pages. A rule's word counts if it is in the heading, near the top, or comes back at least three times. The text is held in memory during the scan and never stored. Reading documents and reading images can each be switched off in Settings.

**Names.** A name that means something is kept. For one that does not, such as `Untitled document (3)` or `IMG_0042`, SORT suggests the title or main heading found in the file, or the name it had where it was downloaded. Screenshots keep their date. If nothing is clear, it suggests nothing. The extension never changes.

**Personal records**, such as bank, health or identity documents, are never classified, named or compared. This relies on words in the name or text, so an unusual one can be missed: check the preview.

**Learning.** After you send three files with something in common to the same folder, SORT offers a rule. After you change three names under one rule in the same way, it offers that pattern. Nothing is added until you accept it, and every rule can be edited or removed in Settings. Two corrections pause a rule. Nothing is ever learned from what goes to the Bin.

## Duplicates and doubtful files

They have their own sections in the preview, which open and close. SORT only shows them: nothing here is ticked for the Bin until you say so.

- **Duplicates** have the same content, byte for byte, whatever their names. SORT looks in the folders you scan and in those your rules or earlier organisations use. It suggests which copy to keep: the one already in its folder, then the one with a clear, original name. **Others to Bin** marks the rest, but only files from the scan; a copy that is already organised is shown and never touched. If the copy that should stay changes before you approve, the others stay too.
- **Similar, not identical** are downloads of one name with different content, and pictures that look almost the same. Being alike proves nothing, so compare them.
- **To check** are files that are empty, cannot be read, or may be damaged, and pictures of one plain colour. Damage is checked for in PDF, Office, zip, picture and MP4 or QuickTime files, by their structure; a file can pass and still be faulty.

The space shown is the most that emptying the Bin can free: copies made in Finder may already share theirs. Files are read only if another one has the same size, first at both ends, then whole. Comparing can be switched off in Settings.

## Rules

Rules can be edited in Settings, or in `rules.json`:

```json
{
  "rules": [
    {
      "words": ["algebra"],
      "types": ["pdf"],
      "destination": "Documents/01 Courses/Mathematics",
      "name": "Algebra - {title}"
    }
  ],
  "protected": ["Documents/Vault"],
  "screenshots": "Pictures/Screenshots",
  "review": "Documents/To review"
}
```

`words`, `origins`, `types` and `creators` are conditions; all that are given must hold. `name` is a pattern for files with a generic name: `{title}` is the title found, `{date}` the date written in the document, `{month}` the month of the file. Without what it needs, no name is suggested. `"inside": false` looks for the words in names only.

`screenshots` is the folder scanned for screenshots. Without it, SORT uses the one set in macOS, or the Desktop. `review` is an existing folder that is offered first for files on the Desktop; without it, none is. At first there is one rule, which files screenshots in `Pictures/Screenshots`.

SORT adds folders only inside existing ones, at the third level or deeper.

## Data

The history, choices and rules are in `~/Library/Application Support/local.sort.app`: `sort.db` and `rules.json`. The history holds names and paths, never the text of a file.

## Build

Set to run on macOS 13 or later; only 15.6.1 is tested. Building requires the Xcode Command Line Tools. There are no other dependencies. Run every command from this folder, `SORT`.

```sh
tools/identity.sh     # once on each Mac: the certificate SORT is signed with
tools/build.sh        # writes dist/SORT.app
tools/install.sh      # puts it in ~/Applications
```

**Folder access.** macOS asks once for Downloads, Desktop and Documents, each when SORT first needs it. It remembers the answer together with the signature. Without a certificate the signature is that of the exact build, and macOS asks again after every update; with it, permissions last. The certificate is made on your Mac, in a keychain of its own, and is trusted for nothing else. `tools/install.sh` refuses a build that macOS would take for another application. SORT needs no Full Disk Access.

| | |
|---|---|
| `Sources/SortCore` | scanning, reading, comparing, rules, names, moves and history, without any interface |
| `Sources/Sort` | the application: window, shortcut, menu bar |
| `app` | Info.plist, with the version, and the icon |

```sh
tools/test.sh         # the core, in throwaway folders
tools/test-app.sh     # drives dist/SORT.app in a throwaway home folder
tools/test-stress.sh  # uses its preview at random, in many throwaway homes
SORT_HOME=/tmp/home SORT_DATA=/tmp/sort-dev <binary>
```

`tools/test-app.sh` needs Accessibility permission for the terminal. It puts one file of its own in your Bin, and takes it out again.

SORT contains no third-party code. It uses the frameworks and the SQLite library that come with macOS.
